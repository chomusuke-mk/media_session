import Foundation
import MediaPlayer

#if os(iOS)
  import Flutter
#elseif os(macOS)
  import FlutterMacOS
#endif

/// Coordinates Apple `MPNowPlayingInfoCenter`, `MPRemoteCommandCenter`, artwork
/// loading, audio focus policies, and Pigeon `MediaSessionHostApi` /
/// `MediaSessionFlutterApi` communication for both iOS and macOS.
internal final class DarwinMediaSessionController: MediaSessionHostApi {
  private static let tag = "darwin"

  private let flutterApi: MediaSessionFlutterApi
  private let logger: DarwinMediaLogger
  private let artworkLoader: DarwinArtworkLoader
  private lazy var audioFocusManager = DarwinAudioFocusManager(
    logger: logger,
    onInterruption: { [weak self] event in
      self?.dispatchToFlutter { api in
        try await api.onInterruption(event: event)
      }
    },
    onBecomingNoisy: { [weak self] in
      self?.dispatchToFlutter { api in
        try await api.onBecomingNoisy()
      }
    }
  )

  private var currentItem: WireMediaItem?
  private var playbackState = DarwinMediaSessionController.idlePlaybackState()
  private var currentArtwork: MPMediaItemArtwork?
  private var currentArtworkKey: String?
  private var artworkTask: Task<Void, Never>?
  private var artworkGeneration: UInt64 = 0
  private var commandTargets: [(MPRemoteCommand, Any)] = []
  private var lastCommandCapabilities: DarwinCommandCapabilities?
  private var lastRepeatType: MPRepeatType?
  private var lastShuffleType: MPShuffleType?

  /// Creates a controller bound to `binaryMessenger` and optional Flutter
  /// bundle `assetResolver`.
  ///
  /// - Parameters:
  ///   - binaryMessenger: Active Flutter binary messenger.
  ///   - assetResolver: Optional resolver translating asset paths into bundle URLs.
  init(
    binaryMessenger: FlutterBinaryMessenger,
    assetResolver: ((String) -> URL?)? = nil
  ) {
    let logger = DarwinMediaLogger()
    self.logger = logger
    self.flutterApi = MediaSessionFlutterApi(binaryMessenger: binaryMessenger)
    self.artworkLoader = DarwinArtworkLoader(
      logger: logger,
      assetResolver: assetResolver
    )
    logger.dartForwarder = { [weak self] level, tag, message in
      Task { @MainActor [weak self] in
        guard let api = self?.flutterApi else { return }
        try? await api.onLog(level: level, tag: tag, message: message)
      }
    }
  }

  deinit {
    try? disposeSession()
  }

  /// Returns the shared logger instance used across Darwin components.
  var mediaLogger: DarwinMediaLogger { logger }

  // MARK: - MediaSessionHostApi

  /// Configures logger threshold, audio-focus policy, and OS remote commands.
  ///
  /// - Parameter config: Session initialization parameters from Dart.
  func initialize(config: WireSessionConfig) throws {
    logger.level = config.logLevel
    audioFocusManager.updateConfig(config.audioFocus)
    teardownRemoteCommands()
    registerRemoteCommands()
    syncNowPlayingCenter()
    syncRemoteCommands()
    logger.info(tag: Self.tag) { "Initialized Darwin MediaSession controller" }
  }

  /// Updates the active Darwin diagnostic logger threshold to `level`.
  ///
  /// - Parameter level: New `WireLogLevel` cutoff.
  func setLogLevel(level: WireLogLevel) throws {
    logger.level = level
    logger.debug(tag: Self.tag) { "Updated Darwin log level -> \(level)" }
  }

  /// Updates active Now Playing metadata and schedules bounded artwork loading.
  ///
  /// - Parameter item: Active `WireMediaItem`, or `nil` to clear OS metadata.
  func updateItem(item: WireMediaItem?) throws {
    artworkTask?.cancel()
    artworkTask = nil
    artworkGeneration &+= 1
    let requestGeneration = artworkGeneration

    currentItem = item

    guard let item = item else {
      currentArtwork = nil
      currentArtworkKey = nil
      syncNowPlayingCenter()
      syncRemoteCommands()
      logger.debug(tag: Self.tag) { "Cleared active Darwin MediaItem" }
      return
    }

    let nextKey = artworkLoader.cacheKey(for: item)
    if nextKey == nil {
      currentArtwork = nil
      currentArtworkKey = nil
    } else if let key = nextKey, key == currentArtworkKey, currentArtwork != nil {
      syncNowPlayingCenter()
      syncRemoteCommands()
      return
    } else if let key = nextKey, let cached = artworkLoader.cachedArtwork(forKey: key) {
      currentArtwork = cached
      currentArtworkKey = key
      syncNowPlayingCenter()
      syncRemoteCommands()
      return
    } else if nextKey != currentArtworkKey {
      currentArtwork = nil
      currentArtworkKey = nextKey
    }

    syncNowPlayingCenter()
    syncRemoteCommands()

    guard nextKey != nil else { return }

    let loader = artworkLoader
    artworkTask = Task { [weak self] in
      let loadedArtwork = await loader.loadArtwork(for: item)
      await MainActor.run { [weak self] in
        guard let self = self,
          self.artworkGeneration == requestGeneration,
          !Task.isCancelled
        else {
          return
        }
        self.currentArtwork = loadedArtwork
        // Recompute ElapsedPlaybackTime at completion so slow loads never rewind.
        self.syncNowPlayingCenter()
      }
    }
  }

  /// Synchronizes Now Playing timing state and enabled `MPRemoteCommandCenter`
  /// capabilities from `state`.
  ///
  /// - Parameter state: Latest `WirePlaybackState` snapshot from Dart.
  func updatePlaybackState(state: WirePlaybackState) throws {
    playbackState = state
    syncNowPlayingCenter()
    syncRemoteCommands()
  }

  /// Requests OS audio focus according to the active audio-focus policy.
  ///
  /// - Returns: `true` if focus was granted.
  func requestAudioFocus() throws -> Bool {
    return audioFocusManager.requestFocus()
  }

  /// Releases previously held OS audio focus.
  func abandonAudioFocus() throws {
    audioFocusManager.abandonFocus()
  }

  /// Cancels pending artwork jobs, detaches remote command targets, clears
  /// Now Playing metadata, and releases audio-focus observers.
  func disposeSession() throws {
    artworkTask?.cancel()
    artworkTask = nil
    artworkGeneration &+= 1

    teardownRemoteCommands()
    let center = MPNowPlayingInfoCenter.default()
    center.nowPlayingInfo = nil
    #if os(macOS)
      center.playbackState = .stopped
    #endif

    audioFocusManager.dispose()
    artworkLoader.clearCache()
    currentItem = nil
    currentArtwork = nil
    currentArtworkKey = nil
    playbackState = Self.idlePlaybackState()
    logger.info(tag: Self.tag) { "Disposed Darwin MediaSession resources" }
  }

  // MARK: - Now Playing & Remote Command Synchronization

  private func syncNowPlayingCenter() {
    let nowMs = DarwinNowPlayingMapper.currentEpochMs()
    let info = DarwinNowPlayingMapper.buildNowPlayingInfo(
      item: currentItem,
      state: playbackState,
      artwork: currentArtwork,
      nowMs: nowMs
    )
    let center = MPNowPlayingInfoCenter.default()
    center.nowPlayingInfo = info.isEmpty ? nil : info
    #if os(macOS)
      center.playbackState = DarwinNowPlayingMapper.nowPlayingPlaybackState(
        for: playbackState
      )
    #endif
  }

  private func syncRemoteCommands() {
    let capabilities = DarwinNowPlayingMapper.resolveCommandCapabilities(
      state: playbackState,
      durationMs: currentItem?.durationMs
    )
    let repeatType = DarwinNowPlayingMapper.toMPRepeatType(playbackState.repeatMode)
    let shuffleType = DarwinNowPlayingMapper.toMPShuffleType(
      enabled: playbackState.shuffleEnabled
    )
    let previousCaps = lastCommandCapabilities
    let center = MPRemoteCommandCenter.shared()

    if previousCaps?.play != capabilities.play {
      center.playCommand.isEnabled = capabilities.play
    }
    if previousCaps?.pause != capabilities.pause {
      center.pauseCommand.isEnabled = capabilities.pause
    }
    if previousCaps?.togglePlayPause != capabilities.togglePlayPause {
      center.togglePlayPauseCommand.isEnabled = capabilities.togglePlayPause
    }
    if previousCaps?.stop != capabilities.stop {
      center.stopCommand.isEnabled = capabilities.stop
    }
    if previousCaps?.nextTrack != capabilities.nextTrack {
      center.nextTrackCommand.isEnabled = capabilities.nextTrack
    }
    if previousCaps?.previousTrack != capabilities.previousTrack {
      center.previousTrackCommand.isEnabled = capabilities.previousTrack
    }
    if previousCaps?.skipForward != capabilities.skipForward {
      center.skipForwardCommand.isEnabled = capabilities.skipForward
    }
    if previousCaps?.skipBackward != capabilities.skipBackward {
      center.skipBackwardCommand.isEnabled = capabilities.skipBackward
    }

    if previousCaps?.like != capabilities.like {
      center.likeCommand.isEnabled = capabilities.like
    }
    if previousCaps?.isLiked != capabilities.isLiked {
      center.likeCommand.isActive = capabilities.isLiked
      let title = capabilities.isLiked ? "Unlike" : "Like"
      center.likeCommand.localizedTitle = title
      center.likeCommand.localizedShortTitle = title
    }

    if previousCaps?.changePlaybackPosition != capabilities.changePlaybackPosition {
      center.changePlaybackPositionCommand.isEnabled =
        capabilities.changePlaybackPosition
    }
    if previousCaps?.changeRepeatMode != capabilities.changeRepeatMode {
      center.changeRepeatModeCommand.isEnabled = capabilities.changeRepeatMode
    }
    if lastRepeatType != repeatType {
      center.changeRepeatModeCommand.currentRepeatType = repeatType
    }
    if previousCaps?.changeShuffleMode != capabilities.changeShuffleMode {
      center.changeShuffleModeCommand.isEnabled = capabilities.changeShuffleMode
    }
    if lastShuffleType != shuffleType {
      center.changeShuffleModeCommand.currentShuffleType = shuffleType
    }
    if previousCaps?.changePlaybackRate != capabilities.changePlaybackRate {
      center.changePlaybackRateCommand.isEnabled = capabilities.changePlaybackRate
    }

    lastCommandCapabilities = capabilities
    lastRepeatType = repeatType
    lastShuffleType = shuffleType
  }

  private func registerRemoteCommands() {
    let center = MPRemoteCommandCenter.shared()
    center.skipForwardCommand.preferredIntervals = [15]
    center.skipBackwardCommand.preferredIntervals = [15]
    center.changePlaybackRateCommand.supportedPlaybackRates = [
      NSNumber(value: 0.5),
      NSNumber(value: 0.75),
      NSNumber(value: 1.0),
      NSNumber(value: 1.25),
      NSNumber(value: 1.5),
      NSNumber(value: 2.0),
    ]

    bindSimpleAction(center.playCommand, action: .play)
    bindSimpleAction(center.pauseCommand, action: .pause)
    bindSimpleAction(center.stopCommand, action: .stop)
    bindSimpleAction(center.nextTrackCommand, action: .skipToNext)
    bindSimpleAction(center.previousTrackCommand, action: .skipToPrevious)
    bindSimpleAction(center.skipForwardCommand, action: .seekForward)
    bindSimpleAction(center.skipBackwardCommand, action: .seekBackward)
    bindSimpleAction(center.likeCommand, action: .toggleLike)

    bindCommand(center.togglePlayPauseCommand) { [weak self] _ in
      self?.dispatchToFlutter { [weak self] api in
        let action: WireMediaAction =
          self?.playbackState.playing == true ? .pause : .play
        try await api.onAction(action: action)
      }
      return .success
    }

    bindCommand(center.changePlaybackPositionCommand) { [weak self] event in
      guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent
      else {
        return .commandFailed
      }
      let targetSeconds = positionEvent.positionTime
      Task { @MainActor [weak self] in
        await self?.handleSeekSeconds(targetSeconds)
      }
      return .success
    }

    bindCommand(center.changeRepeatModeCommand) { [weak self] event in
      guard let repeatEvent = event as? MPChangeRepeatModeCommandEvent else {
        return .commandFailed
      }
      let mode = DarwinNowPlayingMapper.fromMPRepeatType(repeatEvent.repeatType)
      self?.dispatchToFlutter { api in
        try await api.onSetRepeatMode(mode: mode)
      }
      return .success
    }

    bindCommand(center.changeShuffleModeCommand) { [weak self] event in
      guard let shuffleEvent = event as? MPChangeShuffleModeCommandEvent else {
        return .commandFailed
      }
      let enabled = DarwinNowPlayingMapper.fromMPShuffleType(
        shuffleEvent.shuffleType
      )
      self?.dispatchToFlutter { api in
        try await api.onSetShuffle(enabled: enabled)
      }
      return .success
    }

    bindCommand(center.changePlaybackRateCommand) { [weak self] event in
      guard let rateEvent = event as? MPChangePlaybackRateCommandEvent else {
        return .commandFailed
      }
      let speed = Double(rateEvent.playbackRate)
      self?.dispatchToFlutter { api in
        try await api.onSetSpeed(speed: speed)
      }
      return .success
    }
  }

  private func teardownRemoteCommands() {
    for (command, token) in commandTargets {
      command.removeTarget(token)
      command.isEnabled = false
    }
    commandTargets.removeAll()
    lastCommandCapabilities = nil
    lastRepeatType = nil
    lastShuffleType = nil
  }

  private func bindSimpleAction(
    _ command: MPRemoteCommand,
    action: WireMediaAction
  ) {
    bindCommand(command) { [weak self] _ in
      self?.dispatchToFlutter { api in
        try await api.onAction(action: action)
      }
      return .success
    }
  }

  private func bindCommand(
    _ command: MPRemoteCommand,
    handler: @escaping (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus
  ) {
    let token = command.addTarget(handler: handler)
    commandTargets.append((command, token))
  }

  // MARK: - Main-Actor Dispatch & Optimistic Scrubbing

  @MainActor
  internal func handleSeekSeconds(_ targetSeconds: TimeInterval) async {
    var clampedMs = Int64((targetSeconds * 1000.0).rounded())
    if clampedMs < 0 {
      clampedMs = 0
    }
    if let durationMs = currentItem?.durationMs,
      durationMs > 0,
      clampedMs > durationMs
    {
      clampedMs = durationMs
    }

    // Optimistically anchor the Now Playing scrubber so OS UIs do not snap
    // back before Dart updates the underlying player.
    playbackState.positionMs = clampedMs
    playbackState.updateTimeMs = DarwinNowPlayingMapper.currentEpochMs()
    playbackState.isSeek = true
    syncNowPlayingCenter()

    do {
      try await flutterApi.onSeek(positionMs: clampedMs)
    } catch {
      logger.debug(tag: Self.tag) {
        "Failed dispatching onSeek(\(clampedMs)): \(error.localizedDescription)"
      }
    }
  }

  private func dispatchToFlutter(
    _ block: @escaping @MainActor (MediaSessionFlutterApi) async throws -> Void
  ) {
    Task { @MainActor [weak self] in
      guard let self = self else { return }
      do {
        try await block(self.flutterApi)
      } catch {
        self.logger.debug(tag: Self.tag) {
          "FlutterApi dispatch error: \(error.localizedDescription)"
        }
      }
    }
  }

  private static func idlePlaybackState() -> WirePlaybackState {
    return WirePlaybackState(
      playing: false,
      processingState: .idle,
      positionMs: 0,
      bufferedPositionMs: nil,
      speed: 1.0,
      updateTimeMs: 0,
      isLive: false,
      isSeek: false,
      isLiked: false,
      repeatMode: .off,
      shuffleEnabled: false,
      enabledActions: [],
      primaryNotificationActions: [],
      overflowNotificationActions: [],
      canGoNext: false,
      canGoPrevious: false
    )
  }
}
