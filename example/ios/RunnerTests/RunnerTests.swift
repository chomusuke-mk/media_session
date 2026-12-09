import AVFoundation
import CoreGraphics
import Flutter
import Foundation
import ImageIO
import MediaPlayer
import Testing
import UIKit
import UniformTypeIdentifiers

@testable import media_session

/// Swift unit tests exercising the shared Darwin `media_session` components on iOS.
struct RunnerTests {
  @Test func pluginInstantiatesCleanly() {
    let plugin = MediaSessionPlugin()
    #expect(type(of: plugin) == MediaSessionPlugin.self)
  }

  @Test func loggerFiltersByThresholdAndSkipsDisabledClosures() {
    let logger = DarwinMediaLogger()
    logger.level = .warning

    var forwarded: [(WireLogLevel, String, String)] = []
    logger.dartForwarder = { level, tag, message in
      forwarded.append((level, tag, message))
    }

    var debugEvaluated = false
    logger.debug(tag: "test") {
      debugEvaluated = true
      return "should not evaluate"
    }
    logger.warning(tag: "test") { "warn message" }
    logger.error(tag: "test") { "error message" }

    #expect(debugEvaluated == false)
    #expect(logger.isEnabled(.verbose) == false)
    #expect(logger.isEnabled(.warning) == true)
    #expect(forwarded.count == 2)
    #expect(forwarded[0].0 == .warning)
    #expect(forwarded[1].0 == .error)
  }

  @Test func extrapolatePositionScalesClampsAndFreezesOnPause() {
    let playingState = makeState(
      playing: true,
      processingState: .ready,
      positionMs: 10_000,
      speed: 2.0,
      updateTimeMs: 100_000
    )

    let projected = DarwinNowPlayingMapper.extrapolatePositionSeconds(
      state: playingState,
      durationMs: 120_000,
      nowMs: 105_000
    )
    #expect(abs(projected - 20.0) < 0.001)

    let clamped = DarwinNowPlayingMapper.extrapolatePositionSeconds(
      state: playingState,
      durationMs: 25_000,
      nowMs: 120_000
    )
    #expect(abs(clamped - 25.0) < 0.001)

    let liveAdvance = DarwinNowPlayingMapper.extrapolatePositionSeconds(
      state: makeState(
        playing: true,
        processingState: .ready,
        positionMs: 10_000,
        speed: 1.0,
        updateTimeMs: 100_000,
        isLive: true
      ),
      durationMs: 25_000,
      nowMs: 150_000
    )
    #expect(abs(liveAdvance - 60.0) < 0.001)

    let paused = DarwinNowPlayingMapper.extrapolatePositionSeconds(
      state: makeState(
        playing: false,
        processingState: .ready,
        positionMs: 10_000,
        speed: 2.0,
        updateTimeMs: 100_000
      ),
      durationMs: 120_000,
      nowMs: 150_000
    )
    #expect(abs(paused - 10.0) < 0.001)
  }

  @Test func buildNowPlayingInfoFreezesPausedRateAndReExtrapolates() {
    let item = makeItem(id: "track-1", title: "Track", subtitle: "Artist", durationMs: 180_000)

    let idleInfo = DarwinNowPlayingMapper.buildNowPlayingInfo(
      item: nil,
      state: makeState(playing: false, processingState: .idle),
      artwork: nil,
      nowMs: 100_000
    )
    #expect(idleInfo.isEmpty)

    let pausedInfo = DarwinNowPlayingMapper.buildNowPlayingInfo(
      item: item,
      state: makeState(playing: false, processingState: .buffering, positionMs: 15_000, speed: 1.5),
      artwork: nil,
      nowMs: 105_000
    )
    #expect((pausedInfo[MPNowPlayingInfoPropertyPlaybackRate] as? NSNumber)?.doubleValue == 0.0)
    #expect((pausedInfo[MPMediaItemPropertyTitle] as? String) == "Track")
    #expect((pausedInfo[MPMediaItemPropertyArtist] as? String) == "Artist")

    let rebuiltPlayingInfo = DarwinNowPlayingMapper.buildNowPlayingInfo(
      item: item,
      state: makeState(
        playing: true,
        processingState: .ready,
        positionMs: 20_000,
        speed: 1.0,
        updateTimeMs: 200_000
      ),
      artwork: nil,
      nowMs: 204_000
    )
    let elapsed = (rebuiltPlayingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? NSNumber)?.doubleValue ?? -1
    #expect(abs(elapsed - 24.0) < 0.001)
    #expect((rebuiltPlayingInfo[MPNowPlayingInfoPropertyIsLiveStream] as? NSNumber)?.boolValue == false)
  }

  @Test func resolveCommandCapabilitiesFiltersActionsAndLiveSeekability() {
    let explicit = makeState(
      playing: true,
      processingState: .ready,
      isLiked: true,
      enabledActions: [.pause, .toggleLike, .seek, .skipToNext],
      canGoNext: true,
      canGoPrevious: false
    )
    let boundedCaps = DarwinNowPlayingMapper.resolveCommandCapabilities(
      state: explicit,
      durationMs: 120_000
    )
    #expect(boundedCaps.play == false)
    #expect(boundedCaps.pause == true)
    #expect(boundedCaps.togglePlayPause == true)
    #expect(boundedCaps.like == true)
    #expect(boundedCaps.isLiked == true)
    #expect(boundedCaps.changePlaybackPosition == true)
    #expect(boundedCaps.nextTrack == true)
    #expect(boundedCaps.previousTrack == false)
    #expect(boundedCaps.skipForward == false)

    let liveCaps = DarwinNowPlayingMapper.resolveCommandCapabilities(
      state: explicit,
      durationMs: nil
    )
    #expect(liveCaps.changePlaybackPosition == false)

    let fallbackCaps = DarwinNowPlayingMapper.resolveCommandCapabilities(
      state: makeState(
        playing: false,
        processingState: .ready,
        isLiked: false,
        enabledActions: [],
        primaryActions: [.toggleLike, .seekForward, .play, .seekBackward],
        canGoPrevious: true
      ),
      durationMs: 60_000
    )
    #expect(fallbackCaps.like == true)
    #expect(fallbackCaps.skipForward == true)
    #expect(fallbackCaps.skipBackward == true)
    #expect(fallbackCaps.previousTrack == true)
  }

  @Test func repeatShuffleAndAudioFocusHelpersRoundTrip() {
    for mode in WireRepeatMode.allCases {
      let mpMode = DarwinNowPlayingMapper.toMPRepeatType(mode)
      #expect(DarwinNowPlayingMapper.fromMPRepeatType(mpMode) == mode)
    }

    #expect(DarwinNowPlayingMapper.fromMPShuffleType(DarwinNowPlayingMapper.toMPShuffleType(enabled: true)) == true)
    #expect(DarwinNowPlayingMapper.fromMPShuffleType(DarwinNowPlayingMapper.toMPShuffleType(enabled: false)) == false)

    #expect(DarwinAudioFocusManager.mapSecondaryAudioHint(isBegin: true, duckBehavior: .duckOthers) == WireInterruptionEvent(type: .duck, begin: true))
    #expect(DarwinAudioFocusManager.mapSecondaryAudioHint(isBegin: false, duckBehavior: .pauseWhenDucked) == WireInterruptionEvent(type: .pauseTransient, begin: false))
    #expect(DarwinAudioFocusManager.mapSecondaryAudioHint(isBegin: true, duckBehavior: .ignore) == nil)
    #expect(DarwinAudioFocusManager.mapInterruptionEnded(shouldResume: true) == WireInterruptionEvent(type: .pauseTransient, begin: false))
    #expect(DarwinAudioFocusManager.mapInterruptionEnded(shouldResume: false) == WireInterruptionEvent(type: .pausePermanent, begin: false))
  }

  @Test func artworkLoaderDecodesDownscalesCachesAndRejectsInvalidPayloads() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("media_session_ios_test_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let pngFileUrl = tempDir.appendingPathComponent("cover.png")
    let assetFileUrl = tempDir.appendingPathComponent("asset_cover.png")
    let pngData = try #require(makeTestPngData(width: 128, height: 64))
    try pngData.write(to: pngFileUrl)
    try pngData.write(to: assetFileUrl)

    let logger = DarwinMediaLogger()
    logger.level = .error
    let loader = DarwinArtworkLoader(
      logger: logger,
      maxPixelSize: 32,
      assetResolver: { path in
        return path == "covers/demo.png" ? assetFileUrl : nil
      }
    )

    let bytesItem = makeItem(
      id: "art-bytes",
      title: "Bytes Artwork",
      artworkBytes: FlutterStandardTypedData(bytes: pngData),
      artworkMimeType: "image/png"
    )
    let bytesKey = try #require(loader.cacheKey(for: bytesItem))
    #expect(bytesKey.hasPrefix("bytes:\(pngData.count):"))
    #expect(loader.cachedArtwork(forKey: bytesKey) == nil)

    let decodedBytesArt = try #require(await loader.loadArtwork(for: bytesItem))
    #expect(decodedBytesArt.bounds.width <= 32.0)
    #expect(decodedBytesArt.bounds.height <= 32.0)
    #expect(decodedBytesArt.image(at: CGSize(width: 32, height: 32)) != nil)

    let cachedArt = try #require(loader.cachedArtwork(forKey: bytesKey))
    #expect(cachedArt === decodedBytesArt)
    let reloadedArt = try #require(await loader.loadArtwork(for: bytesItem))
    #expect(reloadedArt === decodedBytesArt)

    loader.clearCache()
    #expect(loader.cachedArtwork(forKey: bytesKey) == nil)

    let dataUriItem = makeItem(
      id: "art-data",
      title: "Data URI",
      artworkUri: "data:image/png;base64,\(pngData.base64EncodedString())"
    )
    let dataUriArt = try #require(await loader.loadArtwork(for: dataUriItem))
    #expect(dataUriArt.bounds.width <= 32.0)

    let fileUriItem = makeItem(
      id: "art-file-uri",
      title: "File URI",
      artworkUri: pngFileUrl.absoluteString
    )
    #expect(await loader.loadArtwork(for: fileUriItem) != nil)

    let rawPathItem = makeItem(
      id: "art-raw-path",
      title: "Raw Path",
      artworkUri: pngFileUrl.path
    )
    #expect(await loader.loadArtwork(for: rawPathItem) != nil)

    let assetUriItem = makeItem(
      id: "art-asset-uri",
      title: "Asset URI",
      artworkUri: "asset://covers/demo.png"
    )
    #expect(await loader.loadArtwork(for: assetUriItem) != nil)

    let bareAssetItem = makeItem(
      id: "art-bare-asset",
      title: "Bare Asset",
      artworkUri: "covers/demo.png"
    )
    #expect(await loader.loadArtwork(for: bareAssetItem) != nil)

    let corruptItem = makeItem(
      id: "art-corrupt",
      title: "Corrupt",
      artworkBytes: FlutterStandardTypedData(bytes: Data([0x00, 0x01, 0x02, 0x03]))
    )
    #expect(await loader.loadArtwork(for: corruptItem) == nil)

    let missingFileItem = makeItem(
      id: "art-missing",
      title: "Missing",
      artworkUri: tempDir.appendingPathComponent("does_not_exist.png").absoluteString
    )
    #expect(await loader.loadArtwork(for: missingFileItem) == nil)

    let unsupportedSchemeItem = makeItem(
      id: "art-ftp",
      title: "FTP",
      artworkUri: "ftp://example.com/cover.png"
    )
    #expect(await loader.loadArtwork(for: unsupportedSchemeItem) == nil)
  }

  @Test func artworkLoaderHandlesRemoteHttpSuccessStatusErrorsAndSizeLimits() async throws {
    let validPng = try #require(makeTestPngData(width: 24, height: 24))
    let oversizedPng = validPng + Data(repeating: 0x00, count: 4096)

    let okUrl = URL(string: "https://mock.local/\(UUID().uuidString)/ok.png")!
    let notFoundUrl = URL(string: "https://mock.local/\(UUID().uuidString)/404.png")!
    let largeUrl = URL(string: "https://mock.local/\(UUID().uuidString)/large.png")!

    MockURLProtocol.register(url: okUrl, statusCode: 200, data: validPng)
    MockURLProtocol.register(url: notFoundUrl, statusCode: 404, data: Data())
    MockURLProtocol.register(url: largeUrl, statusCode: 200, data: oversizedPng)
    defer {
      MockURLProtocol.unregister(url: okUrl)
      MockURLProtocol.unregister(url: notFoundUrl)
      MockURLProtocol.unregister(url: largeUrl)
    }

    let sessionConfig = URLSessionConfiguration.ephemeral
    sessionConfig.protocolClasses = [MockURLProtocol.self]
    let urlSession = URLSession(configuration: sessionConfig)
    defer { urlSession.invalidateAndCancel() }

    let logger = DarwinMediaLogger()
    logger.level = .error
    let loader = DarwinArtworkLoader(
      logger: logger,
      maxPixelSize: 64,
      maxDownloadBytes: 2048,
      urlSession: urlSession
    )

    let okArtwork = try #require(
      await loader.loadArtwork(
        for: makeItem(id: "http-ok", title: "OK", artworkUri: okUrl.absoluteString)
      )
    )
    #expect(okArtwork.bounds.width <= 64.0)

    #expect(
      await loader.loadArtwork(
        for: makeItem(id: "http-404", title: "404", artworkUri: notFoundUrl.absoluteString)
      ) == nil
    )

    #expect(
      await loader.loadArtwork(
        for: makeItem(id: "http-big", title: "Too Big", artworkUri: largeUrl.absoluteString)
      ) == nil
    )
  }

  @Test func unattachedPluginForwardsHostApiSafely() throws {
    let plugin = MediaSessionPlugin()
    try plugin.initialize(config: makeSessionConfig())
    try plugin.setLogLevel(level: .info)
    try plugin.updateItem(item: makeItem(id: "u1", title: "Unattached"))
    try plugin.updatePlaybackState(state: makeState(playing: true, processingState: .ready))
    #expect(try plugin.requestAudioFocus() == false)
    try plugin.abandonAudioFocus()
    try plugin.disposeSession()
  }
}

/// Serialized main-actor tests exercising `DarwinMediaSessionController`,
/// `MPNowPlayingInfoCenter`, `MPRemoteCommandCenter`, and iOS `AVAudioSession`.
@MainActor
@Suite(.serialized)
struct DarwinControllerIntegrationTests {
  @Test func initializeAndSetLogLevelConfigureRemoteCenterAndForwardLogs() async throws {
    let messenger = MockBinaryMessenger()
    let controller = DarwinMediaSessionController(binaryMessenger: messenger)
    defer { try? controller.disposeSession() }

    try controller.initialize(config: makeSessionConfig(logLevel: .verbose))
    #expect(controller.mediaLogger.level == .verbose)

    let center = MPRemoteCommandCenter.shared()
    #expect(center.skipForwardCommand.preferredIntervals.map(\.doubleValue) == [15.0])
    #expect(center.skipBackwardCommand.preferredIntervals.map(\.doubleValue) == [15.0])
    #expect(
      center.changePlaybackRateCommand.supportedPlaybackRates.map(\.doubleValue)
        == [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
    )

    try controller.setLogLevel(level: .debug)
    #expect(controller.mediaLogger.level == .debug)

    let forwarded = await waitUntil(timeoutNs: 1_000_000_000) {
      messenger.recordedMessages.contains {
        $0.channel == "dev.flutter.pigeon.media_session.MediaSessionFlutterApi.onLog"
      }
    }
    #expect(forwarded == true)
  }

  @Test func updateItemAndPlaybackStateSyncNowPlayingCenterAcrossLifecycle() async throws {
    let messenger = MockBinaryMessenger()
    let controller = DarwinMediaSessionController(binaryMessenger: messenger)
    defer { try? controller.disposeSession() }

    try controller.initialize(config: makeSessionConfig(logLevel: .error))

    let item = makeItem(
      id: "np-1",
      title: "Midnight Signal",
      subtitle: "Chomusuke",
      durationMs: 240_000
    )
    try controller.updateItem(item: item)

    let nowMs = DarwinNowPlayingMapper.currentEpochMs()
    try controller.updatePlaybackState(
      state: makeState(
        playing: true,
        processingState: .ready,
        positionMs: 30_000,
        speed: 1.5,
        updateTimeMs: nowMs
      )
    )

    let center = MPNowPlayingInfoCenter.default()
    let playingInfo = try #require(center.nowPlayingInfo)
    #expect(playingInfo[MPMediaItemPropertyTitle] as? String == "Midnight Signal")
    #expect(playingInfo[MPMediaItemPropertyArtist] as? String == "Chomusuke")
    #expect(playingInfo[MPNowPlayingInfoPropertyExternalContentIdentifier] as? String == "np-1")
    #expect(
      abs(((playingInfo[MPMediaItemPropertyPlaybackDuration] as? NSNumber)?.doubleValue ?? 0) - 240.0)
        < 0.01
    )
    #expect((playingInfo[MPNowPlayingInfoPropertyIsLiveStream] as? NSNumber)?.boolValue == false)
    #expect(
      abs(((playingInfo[MPNowPlayingInfoPropertyPlaybackRate] as? NSNumber)?.doubleValue ?? 0) - 1.5)
        < 0.01
    )

    try controller.updatePlaybackState(
      state: makeState(playing: false, processingState: .buffering, positionMs: 45_000, speed: 1.5)
    )
    #expect(
      ((center.nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] as? NSNumber)?.doubleValue ?? -1)
        == 0.0
    )

    try controller.updatePlaybackState(state: makeState(playing: false, processingState: .idle))
    try controller.updateItem(item: nil)
    #expect(center.nowPlayingInfo == nil)
  }

  @Test func asyncArtworkLoadingPopulatesNowPlayingAndCancelsStaleGenerations() async throws {
    let messenger = MockBinaryMessenger()
    let controller = DarwinMediaSessionController(binaryMessenger: messenger)
    defer { try? controller.disposeSession() }

    try controller.initialize(config: makeSessionConfig(logLevel: .error))

    let pngData = try #require(makeTestPngData(width: 64, height: 64))
    let itemWithArtwork = makeItem(
      id: "art-track-1",
      title: "Artwork Loaded",
      durationMs: 120_000,
      artworkBytes: FlutterStandardTypedData(bytes: pngData),
      artworkMimeType: "image/png"
    )
    try controller.updateItem(item: itemWithArtwork)

    let loaded = await waitUntil(timeoutNs: 2_000_000_000) {
      MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] != nil
    }
    #expect(loaded == true)

    let artwork = try #require(
      MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork]
        as? MPMediaItemArtwork
    )
    #expect(artwork.image(at: CGSize(width: 64, height: 64)) != nil)

    let noArtworkItem = makeItem(id: "plain-track", title: "Plain Track", durationMs: 90_000)
    try controller.updateItem(item: noArtworkItem)
    #expect(MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] == nil)

    try controller.updateItem(item: itemWithArtwork)
    #expect(MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] != nil)

    let otherPng = try #require(makeTestPngData(width: 48, height: 48))
    let rapidArtItem = makeItem(
      id: "rapid-art",
      title: "Rapid Art",
      durationMs: 60_000,
      artworkBytes: FlutterStandardTypedData(bytes: otherPng)
    )
    let rapidPlainItem = makeItem(
      id: "rapid-plain",
      title: "Track B",
      durationMs: 60_000
    )
    try controller.updateItem(item: rapidArtItem)
    try controller.updateItem(item: rapidPlainItem)

    try await Task.sleep(nanoseconds: 150_000_000)
    let finalInfo = try #require(MPNowPlayingInfoCenter.default().nowPlayingInfo)
    #expect(finalInfo[MPMediaItemPropertyTitle] as? String == "Track B")
    #expect(finalInfo[MPMediaItemPropertyArtwork] == nil)
  }

  @Test func remoteCommandCapabilitiesAndIncrementalDiffingSyncCommandCenter() async throws {
    let messenger = MockBinaryMessenger()
    let controller = DarwinMediaSessionController(binaryMessenger: messenger)
    defer { try? controller.disposeSession() }

    try controller.initialize(config: makeSessionConfig(logLevel: .error))
    try controller.updateItem(
      item: makeItem(id: "cmd-track", title: "Commands", durationMs: 180_000)
    )

    try controller.updatePlaybackState(
      state: makeState(
        playing: true,
        processingState: .ready,
        isLiked: true,
        repeatMode: .one,
        shuffleEnabled: true,
        enabledActions: [
          .pause,
          .stop,
          .seek,
          .skipToNext,
          .skipToPrevious,
          .seekForward,
          .seekBackward,
          .toggleLike,
          .setRepeatMode,
          .setShuffle,
          .setSpeed,
        ],
        canGoNext: true,
        canGoPrevious: true
      )
    )

    let center = MPRemoteCommandCenter.shared()
    #expect(center.playCommand.isEnabled == false)
    #expect(center.pauseCommand.isEnabled == true)
    #expect(center.togglePlayPauseCommand.isEnabled == true)
    #expect(center.stopCommand.isEnabled == true)
    #expect(center.nextTrackCommand.isEnabled == true)
    #expect(center.previousTrackCommand.isEnabled == true)
    #expect(center.skipForwardCommand.isEnabled == true)
    #expect(center.skipBackwardCommand.isEnabled == true)
    #expect(center.likeCommand.isEnabled == true)
    #expect(center.likeCommand.isActive == true)
    #expect(center.likeCommand.localizedTitle == "Unlike")
    #expect(center.likeCommand.localizedShortTitle == "Unlike")
    #expect(center.changePlaybackPositionCommand.isEnabled == true)
    #expect(center.changeRepeatModeCommand.isEnabled == true)
    #expect(center.changeRepeatModeCommand.currentRepeatType == .one)
    #expect(center.changeShuffleModeCommand.isEnabled == true)
    #expect(center.changeShuffleModeCommand.currentShuffleType == .items)
    #expect(center.changePlaybackRateCommand.isEnabled == true)

    try controller.updatePlaybackState(
      state: makeState(
        playing: false,
        processingState: .ready,
        isLive: true,
        isLiked: false,
        repeatMode: .all,
        shuffleEnabled: false,
        enabledActions: [
          .play,
          .seek,
          .seekForward,
          .toggleLike,
          .setRepeatMode,
          .setShuffle,
        ],
        canGoNext: false,
        canGoPrevious: false
      )
    )

    #expect(center.playCommand.isEnabled == true)
    #expect(center.pauseCommand.isEnabled == false)
    #expect(center.likeCommand.isActive == false)
    #expect(center.likeCommand.localizedTitle == "Like")
    #expect(center.likeCommand.localizedShortTitle == "Like")
    #expect(center.changePlaybackPositionCommand.isEnabled == false)
    #expect(center.skipForwardCommand.isEnabled == false)
    #expect(center.changeRepeatModeCommand.currentRepeatType == .all)
    #expect(center.changeShuffleModeCommand.currentShuffleType == .off)
  }

  @Test func handleSeekSecondsClampsOptimisticallyUpdatesNowPlayingAndDispatchesOnSeek() async throws {
    let messenger = MockBinaryMessenger()
    let controller = DarwinMediaSessionController(binaryMessenger: messenger)
    defer { try? controller.disposeSession() }

    try controller.initialize(config: makeSessionConfig(logLevel: .error))
    try controller.updateItem(
      item: makeItem(id: "seek-track", title: "Seekable", durationMs: 120_000)
    )
    try controller.updatePlaybackState(
      state: makeState(playing: true, processingState: .ready, positionMs: 10_000)
    )

    await controller.handleSeekSeconds(999.0)
    let upperElapsed =
      (MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyElapsedPlaybackTime]
        as? NSNumber)?.doubleValue ?? -1
    #expect(abs(upperElapsed - 120.0) < 0.01)

    await controller.handleSeekSeconds(-10.0)
    let lowerElapsed =
      (MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyElapsedPlaybackTime]
        as? NSNumber)?.doubleValue ?? -1
    #expect(abs(lowerElapsed - 0.0) < 0.01)

    let seekArgs = messenger.recordedMessages
      .filter { $0.channel == "dev.flutter.pigeon.media_session.MediaSessionFlutterApi.onSeek" }
      .compactMap { ($0.args as? [Any?])?.first as? Int64 }
    #expect(seekArgs == [120_000, 0])
  }

  @Test func pigeonHostApiChannelRoundTripAndDisposeCleanup() async throws {
    let messenger = MockBinaryMessenger()
    let controller = DarwinMediaSessionController(binaryMessenger: messenger)
    MediaSessionHostApiSetup.setUp(binaryMessenger: messenger, api: controller)
    defer {
      MediaSessionHostApiSetup.setUp(binaryMessenger: messenger, api: nil)
      try? controller.disposeSession()
    }

    let initReply = await messenger.invokeHostChannel(
      "dev.flutter.pigeon.media_session.MediaSessionHostApi.initialize",
      args: [makeSessionConfig(logLevel: .warning)]
    )
    #expect(initReply?.count == 1)

    let logReply = await messenger.invokeHostChannel(
      "dev.flutter.pigeon.media_session.MediaSessionHostApi.setLogLevel",
      args: [WireLogLevel.info]
    )
    #expect(logReply?.count == 1)
    #expect(controller.mediaLogger.level == .info)

    let itemReply = await messenger.invokeHostChannel(
      "dev.flutter.pigeon.media_session.MediaSessionHostApi.updateItem",
      args: [makeItem(id: "wire-1", title: "Wire Song", durationMs: 90_000)]
    )
    #expect(itemReply?.count == 1)

    let stateReply = await messenger.invokeHostChannel(
      "dev.flutter.pigeon.media_session.MediaSessionHostApi.updatePlaybackState",
      args: [
        makeState(
          playing: true,
          processingState: .ready,
          positionMs: 5_000,
          enabledActions: [.pause, .seek]
        )
      ]
    )
    #expect(stateReply?.count == 1)
    #expect(MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyTitle] as? String == "Wire Song")

    let focusReply = await messenger.invokeHostChannel(
      "dev.flutter.pigeon.media_session.MediaSessionHostApi.requestAudioFocus",
      args: nil
    )
    #expect(focusReply?.first as? Bool == true)

    let abandonReply = await messenger.invokeHostChannel(
      "dev.flutter.pigeon.media_session.MediaSessionHostApi.abandonAudioFocus",
      args: nil
    )
    #expect(abandonReply?.count == 1)

    let disposeReply = await messenger.invokeHostChannel(
      "dev.flutter.pigeon.media_session.MediaSessionHostApi.disposeSession",
      args: nil
    )
    #expect(disposeReply?.count == 1)
    #expect(MPNowPlayingInfoCenter.default().nowPlayingInfo == nil)
    #expect(MPRemoteCommandCenter.shared().pauseCommand.isEnabled == false)
    #expect(MPRemoteCommandCenter.shared().changePlaybackPositionCommand.isEnabled == false)
  }

  @Test func iosAudioFocusManagerActivatesSessionAndMapsNotifications() async throws {
    let logger = DarwinMediaLogger()
    logger.level = .debug

    var interruptions: [WireInterruptionEvent] = []
    var noisyCount = 0
    let manager = DarwinAudioFocusManager(
      logger: logger,
      onInterruption: { interruptions.append($0) },
      onBecomingNoisy: { noisyCount += 1 }
    )
    defer { manager.dispose() }

    #expect(manager.requestFocus() == true)
    let session = AVAudioSession.sharedInstance()
    #expect(session.category == .playback)

    manager.updateConfig(
      WireAudioFocusConfig(
        category: .speech,
        duckBehavior: .pauseWhenDucked,
        autoPauseOnBecomingNoisy: true,
        pauseOthersOnPlay: false
      )
    )
    #expect(session.mode == .spokenAudio)

    manager.updateConfig(
      WireAudioFocusConfig(
        category: .ambient,
        duckBehavior: .duckOthers,
        autoPauseOnBecomingNoisy: true,
        pauseOthersOnPlay: false
      )
    )
    #expect(session.categoryOptions.contains(.mixWithOthers))

    let center = NotificationCenter.default

    // 1. Standard interruption began -> transient pause begin=true
    center.post(
      name: AVAudioSession.interruptionNotification,
      object: session,
      userInfo: [
        AVAudioSessionInterruptionTypeKey: NSNumber(
          value: AVAudioSession.InterruptionType.began.rawValue
        )
      ]
    )
    // 2. Ignored reason (.appWasSuspended)
    center.post(
      name: AVAudioSession.interruptionNotification,
      object: session,
      userInfo: [
        AVAudioSessionInterruptionTypeKey: NSNumber(
          value: AVAudioSession.InterruptionType.began.rawValue
        ),
        AVAudioSessionInterruptionReasonKey: NSNumber(
          value: AVAudioSession.InterruptionReason.appWasSuspended.rawValue
        ),
      ]
    )
    // 3. Ended with .shouldResume -> transient begin=false
    center.post(
      name: AVAudioSession.interruptionNotification,
      object: session,
      userInfo: [
        AVAudioSessionInterruptionTypeKey: NSNumber(
          value: AVAudioSession.InterruptionType.ended.rawValue
        ),
        AVAudioSessionInterruptionOptionKey: NSNumber(
          value: AVAudioSession.InterruptionOptions.shouldResume.rawValue
        ),
      ]
    )
    // 4. Ended without .shouldResume -> permanent begin=false
    center.post(
      name: AVAudioSession.interruptionNotification,
      object: session,
      userInfo: [
        AVAudioSessionInterruptionTypeKey: NSNumber(
          value: AVAudioSession.InterruptionType.ended.rawValue
        ),
        AVAudioSessionInterruptionOptionKey: NSNumber(value: 0),
      ]
    )
    // 5. Secondary audio silence hints for .duckOthers, .pauseWhenDucked, and .ignore
    center.post(
      name: AVAudioSession.silenceSecondaryAudioHintNotification,
      object: session,
      userInfo: [
        AVAudioSessionSilenceSecondaryAudioHintTypeKey: NSNumber(
          value: AVAudioSession.SilenceSecondaryAudioHintType.begin.rawValue
        )
      ]
    )
    try await Task.sleep(nanoseconds: 30_000_000)

    manager.updateConfig(
      WireAudioFocusConfig(
        category: .music,
        duckBehavior: .pauseWhenDucked,
        autoPauseOnBecomingNoisy: true,
        pauseOthersOnPlay: true
      )
    )
    center.post(
      name: AVAudioSession.silenceSecondaryAudioHintNotification,
      object: session,
      userInfo: [
        AVAudioSessionSilenceSecondaryAudioHintTypeKey: NSNumber(
          value: AVAudioSession.SilenceSecondaryAudioHintType.end.rawValue
        )
      ]
    )
    try await Task.sleep(nanoseconds: 30_000_000)

    manager.updateConfig(
      WireAudioFocusConfig(
        category: .music,
        duckBehavior: .ignore,
        autoPauseOnBecomingNoisy: true,
        pauseOthersOnPlay: true
      )
    )
    center.post(
      name: AVAudioSession.silenceSecondaryAudioHintNotification,
      object: session,
      userInfo: [
        AVAudioSessionSilenceSecondaryAudioHintTypeKey: NSNumber(
          value: AVAudioSession.SilenceSecondaryAudioHintType.begin.rawValue
        )
      ]
    )

    // 6. Route changes: .oldDeviceUnavailable vs .newDeviceAvailable and autoPause=false
    center.post(
      name: AVAudioSession.routeChangeNotification,
      object: session,
      userInfo: [
        AVAudioSessionRouteChangeReasonKey: NSNumber(
          value: AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue
        )
      ]
    )
    center.post(
      name: AVAudioSession.routeChangeNotification,
      object: session,
      userInfo: [
        AVAudioSessionRouteChangeReasonKey: NSNumber(
          value: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
        )
      ]
    )
    try await Task.sleep(nanoseconds: 30_000_000)

    manager.updateConfig(
      WireAudioFocusConfig(
        category: .music,
        duckBehavior: .duckOthers,
        autoPauseOnBecomingNoisy: false,
        pauseOthersOnPlay: true
      )
    )
    center.post(
      name: AVAudioSession.routeChangeNotification,
      object: session,
      userInfo: [
        AVAudioSessionRouteChangeReasonKey: NSNumber(
          value: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
        )
      ]
    )
    try await Task.sleep(nanoseconds: 30_000_000)

    #expect(
      interruptions == [
        WireInterruptionEvent(type: .pauseTransient, begin: true),
        WireInterruptionEvent(type: .pauseTransient, begin: false),
        WireInterruptionEvent(type: .pausePermanent, begin: false),
        WireInterruptionEvent(type: .duck, begin: true),
        WireInterruptionEvent(type: .pauseTransient, begin: false),
      ]
    )
    #expect(noisyCount == 1)

    // After dispose(), notifications must not trigger callbacks.
    manager.dispose()
    center.post(
      name: AVAudioSession.routeChangeNotification,
      object: session,
      userInfo: [
        AVAudioSessionRouteChangeReasonKey: NSNumber(
          value: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
        )
      ]
    )
    try await Task.sleep(nanoseconds: 30_000_000)
    #expect(noisyCount == 1)
  }

  @Test func iosControllerForwardsAudioSessionNotificationsOverPigeon() async throws {
    let messenger = MockBinaryMessenger()
    let controller = DarwinMediaSessionController(binaryMessenger: messenger)
    defer { try? controller.disposeSession() }

    try controller.initialize(config: makeSessionConfig(logLevel: .error))
    #expect(try controller.requestAudioFocus() == true)

    let session = AVAudioSession.sharedInstance()
    let center = NotificationCenter.default
    center.post(
      name: AVAudioSession.interruptionNotification,
      object: session,
      userInfo: [
        AVAudioSessionInterruptionTypeKey: NSNumber(
          value: AVAudioSession.InterruptionType.began.rawValue
        )
      ]
    )
    center.post(
      name: AVAudioSession.routeChangeNotification,
      object: session,
      userInfo: [
        AVAudioSessionRouteChangeReasonKey: NSNumber(
          value: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
        )
      ]
    )

    let receivedBoth = await waitUntil(timeoutNs: 1_000_000_000) {
      let channels = Set(messenger.recordedMessages.map(\.channel))
      return channels.contains("dev.flutter.pigeon.media_session.MediaSessionFlutterApi.onInterruption")
        && channels.contains("dev.flutter.pigeon.media_session.MediaSessionFlutterApi.onBecomingNoisy")
    }
    #expect(receivedBoth == true)

    let interruptionEvents = messenger.recordedMessages
      .filter { $0.channel == "dev.flutter.pigeon.media_session.MediaSessionFlutterApi.onInterruption" }
      .compactMap { ($0.args as? [Any?])?.first as? WireInterruptionEvent }
    #expect(interruptionEvents.contains(WireInterruptionEvent(type: .pauseTransient, begin: true)))
  }
}

// MARK: - Test Helpers

private func makeSessionConfig(logLevel: WireLogLevel = .debug) -> WireSessionConfig {
  return WireSessionConfig(
    androidNotificationChannelId: "dev.chomusuke.media_session.test",
    androidNotificationChannelName: "Test Channel",
    androidNotificationIcon: nil,
    androidStopForegroundOnPause: false,
    androidAutoResizeArtworkPx: 512,
    audioFocus: WireAudioFocusConfig(
      category: .music,
      duckBehavior: .duckOthers,
      autoPauseOnBecomingNoisy: true,
      pauseOthersOnPlay: true
    ),
    logLevel: logLevel
  )
}

private func makeItem(
  id: String,
  title: String,
  subtitle: String? = nil,
  durationMs: Int64? = nil,
  artworkUri: String? = nil,
  artworkBytes: FlutterStandardTypedData? = nil,
  artworkMimeType: String? = nil
) -> WireMediaItem {
  return WireMediaItem(
    id: id,
    title: title,
    subtitle: subtitle,
    durationMs: durationMs,
    artworkUri: artworkUri,
    artworkBytes: artworkBytes,
    artworkMimeType: artworkMimeType
  )
}

private func makeState(
  playing: Bool,
  processingState: WireProcessingState,
  positionMs: Int64 = 0,
  speed: Double = 1.0,
  updateTimeMs: Int64 = 0,
  isLive: Bool = false,
  isLiked: Bool = false,
  repeatMode: WireRepeatMode = .off,
  shuffleEnabled: Bool = false,
  enabledActions: [WireMediaAction] = [],
  primaryActions: [WireMediaAction] = [],
  canGoNext: Bool = false,
  canGoPrevious: Bool = false
) -> WirePlaybackState {
  return WirePlaybackState(
    playing: playing,
    processingState: processingState,
    positionMs: positionMs,
    bufferedPositionMs: nil,
    speed: speed,
    updateTimeMs: updateTimeMs,
    isLive: isLive,
    isSeek: false,
    isLiked: isLiked,
    repeatMode: repeatMode,
    shuffleEnabled: shuffleEnabled,
    enabledActions: enabledActions,
    primaryNotificationActions: primaryActions,
    overflowNotificationActions: [],
    canGoNext: canGoNext,
    canGoPrevious: canGoPrevious
  )
}

private func makeTestPngData(width: Int, height: Int) -> Data? {
  let colorSpace = CGColorSpaceCreateDeviceRGB()
  let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
  guard let context = CGContext(
    data: nil,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: width * 4,
    space: colorSpace,
    bitmapInfo: bitmapInfo
  ) else {
    return nil
  }
  context.setFillColor(red: 0.14, green: 0.38, blue: 0.88, alpha: 1.0)
  context.fill(CGRect(x: 0, y: 0, width: width, height: height))
  guard let cgImage = context.makeImage() else {
    return nil
  }
  let mutableData = NSMutableData()
  guard let destination = CGImageDestinationCreateWithData(
    mutableData,
    UTType.png.identifier as CFString,
    1,
    nil
  ) else {
    return nil
  }
  CGImageDestinationAddImage(destination, cgImage, nil)
  guard CGImageDestinationFinalize(destination) else {
    return nil
  }
  return mutableData as Data
}

@MainActor
private func waitUntil(
  timeoutNs: UInt64,
  stepNs: UInt64 = 10_000_000,
  condition: () -> Bool
) async -> Bool {
  var elapsed: UInt64 = 0
  while elapsed <= timeoutNs {
    if condition() {
      return true
    }
    try? await Task.sleep(nanoseconds: stepNs)
    elapsed += stepNs
  }
  return condition()
}

private final class MockURLProtocol: URLProtocol, @unchecked Sendable {
  private static let lock = NSLock()
  private static var stubs: [URL: (Int, Data)] = [:]

  static func register(url: URL, statusCode: Int, data: Data) {
    lock.lock()
    stubs[url] = (statusCode, data)
    lock.unlock()
  }

  static func unregister(url: URL) {
    lock.lock()
    stubs.removeValue(forKey: url)
    lock.unlock()
  }

  override class func canInit(with request: URLRequest) -> Bool {
    return request.url != nil
  }

  override class func canonicalRequest(for request: URLRequest) -> URLRequest {
    return request
  }

  override func startLoading() {
    guard let url = request.url else {
      client?.urlProtocol(self, didFailWithError: URLError(.badURL))
      return
    }
    Self.lock.lock()
    let stub = Self.stubs[url]
    Self.lock.unlock()

    guard let (statusCode, data) = stub else {
      client?.urlProtocol(self, didFailWithError: URLError(.fileDoesNotExist))
      return
    }

    let response = HTTPURLResponse(
      url: url,
      statusCode: statusCode,
      httpVersion: "HTTP/1.1",
      headerFields: ["Content-Length": "\(data.count)"]
    )!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    if !data.isEmpty {
      client?.urlProtocol(self, didLoad: data)
    }
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}

private final class MockBinaryMessenger: NSObject, FlutterBinaryMessenger, @unchecked Sendable {
  private let lock = NSLock()
  private var handlers: [String: FlutterBinaryMessageHandler] = [:]
  private var connectionChannels: [FlutterBinaryMessengerConnection: String] = [:]
  private var nextConnectionId: FlutterBinaryMessengerConnection = 0
  private var _recordedMessages: [(channel: String, args: Any?)] = []

  var recordedMessages: [(channel: String, args: Any?)] {
    lock.lock()
    defer { lock.unlock() }
    return _recordedMessages
  }

  func send(onChannel channel: String, message: Data?) {
    record(channel: channel, message: message)
  }

  func send(
    onChannel channel: String,
    message: Data?,
    binaryReply callback: FlutterBinaryReply? = nil
  ) {
    record(channel: channel, message: message)
    if let callback = callback {
      let okReply = MessagesPigeonCodec.shared.encode([nil] as [Any?])
      callback(okReply)
    }
  }

  func setMessageHandlerOnChannel(
    _ channel: String,
    binaryMessageHandler handler: FlutterBinaryMessageHandler? = nil
  ) -> FlutterBinaryMessengerConnection {
    lock.lock()
    defer { lock.unlock() }
    nextConnectionId += 1
    let connectionId = nextConnectionId
    if let handler = handler {
      handlers[channel] = handler
      connectionChannels[connectionId] = channel
    } else {
      handlers.removeValue(forKey: channel)
    }
    return connectionId
  }

  func cleanUpConnection(_ connection: FlutterBinaryMessengerConnection) {
    lock.lock()
    if let channel = connectionChannels.removeValue(forKey: connection) {
      handlers.removeValue(forKey: channel)
    }
    lock.unlock()
  }

  func invokeHostChannel(_ channel: String, args: [Any?]?) async -> [Any?]? {
    guard let handler = handler(for: channel) else { return nil }
    let encodedArgs = args.flatMap { MessagesPigeonCodec.shared.encode($0) }
    return await withCheckedContinuation { continuation in
      handler(encodedArgs) { replyData in
        guard let replyData = replyData else {
          continuation.resume(returning: nil)
          return
        }
        let decoded = MessagesPigeonCodec.shared.decode(replyData) as? [Any?]
        continuation.resume(returning: decoded)
      }
    }
  }

  private func handler(for channel: String) -> FlutterBinaryMessageHandler? {
    lock.lock()
    defer { lock.unlock() }
    return handlers[channel]
  }

  private func record(channel: String, message: Data?) {
    let decodedArgs: Any?
    if let message = message {
      decodedArgs = MessagesPigeonCodec.shared.decode(message)
    } else {
      decodedArgs = nil
    }
    lock.lock()
    _recordedMessages.append((channel: channel, args: decodedArgs))
    lock.unlock()
  }
}
