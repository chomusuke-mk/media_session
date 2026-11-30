import Cocoa
import FlutterMacOS
import Foundation
import MediaPlayer
import Testing

@testable import media_session

/// Swift unit tests exercising the shared Darwin `media_session` components on macOS.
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
    #expect((pausedInfo[MPNowPlayingInfoPropertyPlaybackRate] as? Double) == 0.0)
    #expect((pausedInfo[MPMediaItemPropertyTitle] as? String) == "Track")
    #expect((pausedInfo[MPMediaItemPropertyArtist] as? String) == "Artist")
    #expect(DarwinNowPlayingMapper.nowPlayingPlaybackState(for: makeState(playing: false, processingState: .buffering)) == .paused)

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
    let elapsed = rebuiltPlayingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double ?? -1
    #expect(abs(elapsed - 24.0) < 0.001)
    #expect((rebuiltPlayingInfo[MPNowPlayingInfoPropertyIsLiveStream] as? NSNumber)?.boolValue == false)
    #expect(DarwinNowPlayingMapper.nowPlayingPlaybackState(for: makeState(playing: true, processingState: .ready)) == .playing)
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
}

private func makeItem(
  id: String,
  title: String,
  subtitle: String? = nil,
  durationMs: Int64? = nil
) -> WireMediaItem {
  return WireMediaItem(
    id: id,
    title: title,
    subtitle: subtitle,
    durationMs: durationMs,
    artworkUri: nil,
    artworkBytes: nil,
    artworkMimeType: nil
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
    repeatMode: .off,
    shuffleEnabled: false,
    enabledActions: enabledActions,
    primaryNotificationActions: primaryActions,
    overflowNotificationActions: [],
    canGoNext: canGoNext,
    canGoPrevious: canGoPrevious
  )
}
