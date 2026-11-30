import Foundation
import MediaPlayer

/// Resolved `MPRemoteCommandCenter` capability flags derived from
/// `WirePlaybackState` enabled actions and notification button preferences.
internal struct DarwinCommandCapabilities: Equatable {
  /// Whether `playCommand` should accept events.
  let play: Bool
  /// Whether `pauseCommand` should accept events.
  let pause: Bool
  /// Whether `togglePlayPauseCommand` should accept events.
  let togglePlayPause: Bool
  /// Whether `stopCommand` should accept events.
  let stop: Bool
  /// Whether `nextTrackCommand` should accept events.
  let nextTrack: Bool
  /// Whether `previousTrackCommand` should accept events.
  let previousTrack: Bool
  /// Whether `skipForwardCommand` should accept events.
  let skipForward: Bool
  /// Whether `skipBackwardCommand` should accept events.
  let skipBackward: Bool
  /// Whether `likeCommand` should accept events.
  let like: Bool
  /// Active favorite / like highlight state assigned to `likeCommand.isActive`.
  let isLiked: Bool
  /// Whether interactive timeline scrubbing (`changePlaybackPositionCommand`) is enabled.
  let changePlaybackPosition: Bool
  /// Whether `changeRepeatModeCommand` should accept events.
  let changeRepeatMode: Bool
  /// Whether `changeShuffleModeCommand` should accept events.
  let changeShuffleMode: Bool
  /// Whether `changePlaybackRateCommand` should accept events.
  let changePlaybackRate: Bool
}

/// Pure functions mapping `WireMediaItem` and `WirePlaybackState` payloads to
/// Apple `MPNowPlayingInfoCenter` metadata dictionaries, timestamp-extrapolated
/// progress values, and `MPRemoteCommandCenter` capability flags.
internal enum DarwinNowPlayingMapper {
  /// Returns the current UTC wall-clock timestamp in milliseconds.
  ///
  /// - Returns: Epoch milliseconds suitable for anchoring `WirePlaybackState`.
  static func currentEpochMs() -> Int64 {
    return Int64((Date().timeIntervalSince1970 * 1000.0).rounded())
  }

  /// Determines whether playback should be treated as an unbounded live stream.
  ///
  /// - Parameters:
  ///   - state: Latest synchronized playback state.
  ///   - durationMs: Optional active item duration in milliseconds.
  /// - Returns: `true` if `state.isLive` is set or no positive finite duration exists.
  static func isEffectivelyLive(
    state: WirePlaybackState,
    durationMs: Int64?
  ) -> Bool {
    if state.isLive {
      return true
    }
    guard let durationMs = durationMs else {
      return true
    }
    return durationMs <= 0
  }

  /// Computes the extrapolated playback elapsed time in seconds at `nowMs`.
  ///
  /// While actively playing in `.ready` with a positive playback rate, elapsed
  /// time advances proportionally to `(nowMs - state.updateTimeMs) * state.speed`.
  /// Paused, buffering, loading, or completed states hold cleanly at
  /// `state.positionMs`. Bounded items clamp to `[0, durationMs]`.
  ///
  /// - Parameters:
  ///   - state: Anchored playback state snapshot from Dart.
  ///   - durationMs: Optional item duration in milliseconds.
  ///   - nowMs: Current UTC epoch timestamp in milliseconds.
  /// - Returns: Extrapolated elapsed playback time in seconds.
  static func extrapolatePositionSeconds(
    state: WirePlaybackState,
    durationMs: Int64?,
    nowMs: Int64
  ) -> TimeInterval {
    let baseSeconds = Double(max(Int64(0), state.positionMs)) / 1000.0
    var projected = baseSeconds

    if state.playing,
      state.processingState == .ready,
      state.speed > 0.0,
      state.updateTimeMs > 0,
      nowMs > state.updateTimeMs
    {
      let elapsedSeconds = Double(nowMs - state.updateTimeMs) / 1000.0
      projected += elapsedSeconds * state.speed
    }

    if projected < 0.0 {
      projected = 0.0
    }

    if !isEffectivelyLive(state: state, durationMs: durationMs),
      let durationMs = durationMs,
      durationMs > 0
    {
      let maxSeconds = Double(durationMs) / 1000.0
      if projected > maxSeconds {
        projected = maxSeconds
      }
    }

    return projected
  }

  /// Returns the effective Now Playing `playbackRate` (`0.0` when paused,
  /// buffering, loading, completed, or errored so Lock Screen / Control Center
  /// progress bars freeze immediately).
  ///
  /// - Parameter state: Latest synchronized playback state.
  /// - Returns: Active speed when advancing, or `0.0` otherwise.
  static func playbackRate(for state: WirePlaybackState) -> Double {
    if state.playing && state.processingState == .ready && state.speed > 0.0 {
      return state.speed
    }
    return 0.0
  }

  /// Maps `state` onto `MPNowPlayingPlaybackState` for macOS Now Playing
  /// synchronization.
  ///
  /// - Parameter state: Latest synchronized playback state.
  /// - Returns: Corresponding `MPNowPlayingPlaybackState`.
  static func nowPlayingPlaybackState(
    for state: WirePlaybackState
  ) -> MPNowPlayingPlaybackState {
    switch state.processingState {
    case .idle, .completed, .error:
      return .stopped
    case .loading, .buffering:
      return .paused
    case .ready:
      return state.playing ? .playing : .paused
    }
  }

  /// Builds a complete `MPNowPlayingInfoCenter.nowPlayingInfo` dictionary for
  /// `item` and `state` at `nowMs`.
  ///
  /// Always recomputes `MPNowPlayingInfoPropertyElapsedPlaybackTime` at `nowMs`
  /// so asynchronous artwork arrivals or repeat/shuffle toggles never rewind
  /// the OS scrubber back to an earlier anchor.
  ///
  /// - Parameters:
  ///   - item: Active media item, or `nil` when cleared.
  ///   - state: Latest synchronized playback state.
  ///   - artwork: Optional resolved `MPMediaItemArtwork` thumbnail.
  ///   - nowMs: Current UTC epoch timestamp in milliseconds.
  /// - Returns: Dictionary for `MPNowPlayingInfoCenter.default().nowPlayingInfo`.
  static func buildNowPlayingInfo(
    item: WireMediaItem?,
    state: WirePlaybackState,
    artwork: MPMediaItemArtwork?,
    nowMs: Int64
  ) -> [String: Any] {
    guard item != nil || state.processingState != .idle || state.playing else {
      return [:]
    }

    let effectiveIsLive = isEffectivelyLive(
      state: state,
      durationMs: item?.durationMs
    )
    let elapsedSeconds = extrapolatePositionSeconds(
      state: state,
      durationMs: item?.durationMs,
      nowMs: nowMs
    )
    let rate = playbackRate(for: state)
    let defaultRate = state.speed > 0.0 ? state.speed : 1.0

    var info: [String: Any] = [
      MPMediaItemPropertyTitle: item?.title ?? "",
      MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
      MPNowPlayingInfoPropertyIsLiveStream: NSNumber(value: effectiveIsLive),
      MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsedSeconds,
      MPNowPlayingInfoPropertyDefaultPlaybackRate: defaultRate,
      MPNowPlayingInfoPropertyPlaybackRate: rate,
    ]

    if let item = item {
      if !item.id.isEmpty {
        info[MPNowPlayingInfoPropertyExternalContentIdentifier] = item.id
      }
      if let subtitle = item.subtitle, !subtitle.isEmpty {
        info[MPMediaItemPropertyArtist] = subtitle
      }
      if !effectiveIsLive, let durationMs = item.durationMs, durationMs > 0 {
        info[MPMediaItemPropertyPlaybackDuration] = Double(durationMs) / 1000.0
      }
    }

    if let artwork = artwork {
      info[MPMediaItemPropertyArtwork] = artwork
    }

    return info
  }

  /// Resolves enabled `MPRemoteCommandCenter` commands strictly from
  /// `state.enabledActions`, queue flags, notification action lists, and
  /// live-stream seekability.
  ///
  /// - Parameters:
  ///   - state: Latest synchronized playback state.
  ///   - durationMs: Optional active item duration in milliseconds.
  /// - Returns: Immutable ``DarwinCommandCapabilities`` flags.
  static func resolveCommandCapabilities(
    state: WirePlaybackState,
    durationMs: Int64?
  ) -> DarwinCommandCapabilities {
    let effectiveIsLive = isEffectivelyLive(state: state, durationMs: durationMs)

    if state.enabledActions.isEmpty {
      let configured = Set(
        state.primaryNotificationActions + state.overflowNotificationActions
      )
      return DarwinCommandCapabilities(
        play: true,
        pause: true,
        togglePlayPause: true,
        stop: true,
        nextTrack: state.canGoNext,
        previousTrack: state.canGoPrevious,
        skipForward: configured.contains(.seekForward),
        skipBackward: configured.contains(.seekBackward),
        like: configured.contains(.toggleLike),
        isLiked: state.isLiked,
        changePlaybackPosition: !effectiveIsLive,
        changeRepeatMode: true,
        changeShuffleMode: true,
        changePlaybackRate: true
      )
    }

    let enabled = Set(state.enabledActions)
    let play = enabled.contains(.play)
    let pause = enabled.contains(.pause)
    return DarwinCommandCapabilities(
      play: play,
      pause: pause,
      togglePlayPause: play || pause,
      stop: enabled.contains(.stop),
      nextTrack: state.canGoNext && enabled.contains(.skipToNext),
      previousTrack: state.canGoPrevious && enabled.contains(.skipToPrevious),
      skipForward: !effectiveIsLive && enabled.contains(.seekForward),
      skipBackward: !effectiveIsLive && enabled.contains(.seekBackward),
      like: enabled.contains(.toggleLike),
      isLiked: state.isLiked,
      changePlaybackPosition: !effectiveIsLive && enabled.contains(.seek),
      changeRepeatMode: enabled.contains(.setRepeatMode),
      changeShuffleMode: enabled.contains(.setShuffle),
      changePlaybackRate: enabled.contains(.setSpeed)
    )
  }

  /// Converts a Pigeon repeat mode into Apple's `MPRepeatType`.
  ///
  /// - Parameter mode: Pigeon repeat mode.
  /// - Returns: Equivalent `MPRepeatType`.
  static func toMPRepeatType(_ mode: WireRepeatMode) -> MPRepeatType {
    switch mode {
    case .off:
      return .off
    case .one:
      return .one
    case .all:
      return .all
    }
  }

  /// Converts Apple's `MPRepeatType` back into a Pigeon `WireRepeatMode`.
  ///
  /// - Parameter repeatType: Apple repeat mode from a command event.
  /// - Returns: Equivalent `WireRepeatMode`.
  static func fromMPRepeatType(_ repeatType: MPRepeatType) -> WireRepeatMode {
    switch repeatType {
    case .off:
      return .off
    case .one:
      return .one
    case .all:
      return .all
    @unknown default:
      return .off
    }
  }

  /// Converts a Pigeon shuffle flag into Apple's `MPShuffleType`.
  ///
  /// - Parameter enabled: Whether shuffle playback is enabled.
  /// - Returns: `.items` when enabled, `.off` when disabled.
  static func toMPShuffleType(enabled: Bool) -> MPShuffleType {
    return enabled ? .items : .off
  }

  /// Converts Apple's `MPShuffleType` back into a Boolean shuffle flag.
  ///
  /// - Parameter shuffleType: Apple shuffle type from a command event.
  /// - Returns: `true` for item/collection shuffling, `false` for `.off`.
  static func fromMPShuffleType(_ shuffleType: MPShuffleType) -> Bool {
    switch shuffleType {
    case .off:
      return false
    case .items, .collections:
      return true
    @unknown default:
      return false
    }
  }
}
