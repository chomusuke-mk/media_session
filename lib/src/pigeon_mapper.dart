import 'logging/media_session_log_level.dart';
import 'messages.g.dart';
import 'models/audio_focus.dart';
import 'models/media_item.dart';
import 'models/media_notification_action_resolver.dart';
import 'models/media_playback_state.dart';
import 'models/media_session_config.dart';

/// Stateless conversion helpers translating public `media_session` models to
/// and from Pigeon wire DTOs.
abstract final class PigeonMapper {
  /// Converts a public [MediaSessionLogLevel] into [WireLogLevel].
  static WireLogLevel toWireLogLevel(MediaSessionLogLevel level) {
    return switch (level) {
      MediaSessionLogLevel.none => WireLogLevel.none,
      MediaSessionLogLevel.error => WireLogLevel.error,
      MediaSessionLogLevel.warning => WireLogLevel.warning,
      MediaSessionLogLevel.info => WireLogLevel.info,
      MediaSessionLogLevel.debug => WireLogLevel.debug,
      MediaSessionLogLevel.verbose => WireLogLevel.verbose,
    };
  }

  /// Converts a wire [WireLogLevel] into [MediaSessionLogLevel].
  static MediaSessionLogLevel fromWireLogLevel(WireLogLevel level) {
    return switch (level) {
      WireLogLevel.none => MediaSessionLogLevel.none,
      WireLogLevel.error => MediaSessionLogLevel.error,
      WireLogLevel.warning => MediaSessionLogLevel.warning,
      WireLogLevel.info => MediaSessionLogLevel.info,
      WireLogLevel.debug => MediaSessionLogLevel.debug,
      WireLogLevel.verbose => MediaSessionLogLevel.verbose,
    };
  }

  /// Converts a [MediaProcessingState] into [WireProcessingState].
  static WireProcessingState toWireProcessingState(
    MediaProcessingState state,
  ) {
    return switch (state) {
      MediaProcessingState.idle => WireProcessingState.idle,
      MediaProcessingState.loading => WireProcessingState.loading,
      MediaProcessingState.buffering => WireProcessingState.buffering,
      MediaProcessingState.ready => WireProcessingState.ready,
      MediaProcessingState.completed => WireProcessingState.completed,
      MediaProcessingState.error => WireProcessingState.error,
    };
  }

  /// Converts a [MediaRepeatMode] into [WireRepeatMode].
  static WireRepeatMode toWireRepeatMode(MediaRepeatMode mode) {
    return switch (mode) {
      MediaRepeatMode.off => WireRepeatMode.off,
      MediaRepeatMode.one => WireRepeatMode.one,
      MediaRepeatMode.all => WireRepeatMode.all,
    };
  }

  /// Converts a wire [WireRepeatMode] into [MediaRepeatMode].
  static MediaRepeatMode fromWireRepeatMode(WireRepeatMode mode) {
    return switch (mode) {
      WireRepeatMode.off => MediaRepeatMode.off,
      WireRepeatMode.one => MediaRepeatMode.one,
      WireRepeatMode.all => MediaRepeatMode.all,
    };
  }

  /// Converts a [MediaAction] into [WireMediaAction].
  static WireMediaAction toWireMediaAction(MediaAction action) {
    return switch (action) {
      MediaAction.play => WireMediaAction.play,
      MediaAction.pause => WireMediaAction.pause,
      MediaAction.stop => WireMediaAction.stop,
      MediaAction.seek => WireMediaAction.seek,
      MediaAction.skipToNext => WireMediaAction.skipToNext,
      MediaAction.skipToPrevious => WireMediaAction.skipToPrevious,
      MediaAction.seekForward => WireMediaAction.seekForward,
      MediaAction.seekBackward => WireMediaAction.seekBackward,
      MediaAction.toggleLike => WireMediaAction.toggleLike,
      MediaAction.setSpeed => WireMediaAction.setSpeed,
      MediaAction.setRepeatMode => WireMediaAction.setRepeatMode,
      MediaAction.setShuffle => WireMediaAction.setShuffle,
    };
  }

  /// Converts a wire [WireMediaAction] into [MediaAction].
  static MediaAction fromWireMediaAction(WireMediaAction action) {
    return switch (action) {
      WireMediaAction.play => MediaAction.play,
      WireMediaAction.pause => MediaAction.pause,
      WireMediaAction.stop => MediaAction.stop,
      WireMediaAction.seek => MediaAction.seek,
      WireMediaAction.skipToNext => MediaAction.skipToNext,
      WireMediaAction.skipToPrevious => MediaAction.skipToPrevious,
      WireMediaAction.seekForward => MediaAction.seekForward,
      WireMediaAction.seekBackward => MediaAction.seekBackward,
      WireMediaAction.toggleLike => MediaAction.toggleLike,
      WireMediaAction.setSpeed => MediaAction.setSpeed,
      WireMediaAction.setRepeatMode => MediaAction.setRepeatMode,
      WireMediaAction.setShuffle => MediaAction.setShuffle,
    };
  }

  /// Converts an [AudioFocusCategory] into [WireAudioFocusCategory].
  static WireAudioFocusCategory toWireAudioFocusCategory(
    AudioFocusCategory category,
  ) {
    return switch (category) {
      AudioFocusCategory.music => WireAudioFocusCategory.music,
      AudioFocusCategory.speech => WireAudioFocusCategory.speech,
      AudioFocusCategory.ambient => WireAudioFocusCategory.ambient,
    };
  }

  /// Converts an [AudioFocusDuckBehavior] into [WireAudioFocusDuckBehavior].
  static WireAudioFocusDuckBehavior toWireAudioFocusDuckBehavior(
    AudioFocusDuckBehavior behavior,
  ) {
    return switch (behavior) {
      AudioFocusDuckBehavior.duckOthers =>
        WireAudioFocusDuckBehavior.duckOthers,
      AudioFocusDuckBehavior.pauseWhenDucked =>
        WireAudioFocusDuckBehavior.pauseWhenDucked,
      AudioFocusDuckBehavior.ignore => WireAudioFocusDuckBehavior.ignore,
    };
  }

  /// Converts a wire [WireInterruptionType] into [MediaInterruptionType].
  static MediaInterruptionType fromWireInterruptionType(
    WireInterruptionType type,
  ) {
    return switch (type) {
      WireInterruptionType.pauseTransient =>
        MediaInterruptionType.pauseTransient,
      WireInterruptionType.pausePermanent =>
        MediaInterruptionType.pausePermanent,
      WireInterruptionType.duck => MediaInterruptionType.duck,
      WireInterruptionType.unknown => MediaInterruptionType.unknown,
    };
  }

  /// Converts a wire [WireInterruptionEvent] into [MediaInterruptionEvent].
  static MediaInterruptionEvent fromWireInterruptionEvent(
    WireInterruptionEvent event,
  ) {
    return MediaInterruptionEvent(
      type: fromWireInterruptionType(event.type),
      begin: event.begin,
    );
  }

  /// Converts an [AudioFocusConfig] into [WireAudioFocusConfig].
  static WireAudioFocusConfig toWireAudioFocusConfig(AudioFocusConfig config) {
    return WireAudioFocusConfig(
      category: toWireAudioFocusCategory(config.category),
      duckBehavior: toWireAudioFocusDuckBehavior(config.duckBehavior),
      autoPauseOnBecomingNoisy: config.autoPauseOnBecomingNoisy,
      pauseOthersOnPlay: config.pauseOthersOnPlay,
    );
  }

  /// Converts a [MediaSessionConfig] and active fallback [activeLogLevel] into
  /// [WireSessionConfig].
  static WireSessionConfig toWireSessionConfig(
    MediaSessionConfig config, {
    required MediaSessionLogLevel activeLogLevel,
  }) {
    return WireSessionConfig(
      androidNotificationChannelId: config.androidNotificationChannelId,
      androidNotificationChannelName: config.androidNotificationChannelName,
      androidNotificationIcon: config.androidNotificationIcon,
      androidStopForegroundOnPause: config.androidStopForegroundOnPause,
      androidAutoResizeArtworkPx: config.androidAutoResizeArtworkPx,
      audioFocus: toWireAudioFocusConfig(config.audioFocus),
      logLevel: toWireLogLevel(config.logLevel ?? activeLogLevel),
    );
  }

  /// Converts a generic [MediaItem] into its OS-only [WireMediaItem], dropping
  /// Dart domain data cleanly.
  static WireMediaItem toWireMediaItem(MediaItem<Object?> item) {
    return WireMediaItem(
      id: item.id,
      title: item.title,
      subtitle: item.subtitle,
      durationMs: item.duration?.inMilliseconds,
      artworkUri: item.artwork?.uri,
      artworkBytes: item.artwork?.bytes,
      artworkMimeType: item.artwork?.mimeType,
    );
  }

  /// Converts a [MediaPlaybackState] into [WirePlaybackState], tagging [isSeek]
  /// discontinuities, defaulting missing anchor timestamps from [fallbackNow],
  /// and attaching [resolvedActions] notification slot assignments.
  static WirePlaybackState toWirePlaybackState(
    MediaPlaybackState state, {
    bool isSeek = false,
    DateTime? fallbackNow,
    ResolvedNotificationActions? resolvedActions,
  }) {
    final anchorMs = (state.positionUpdatedAt ?? fallbackNow ?? DateTime.now())
        .toUtc()
        .millisecondsSinceEpoch;
    final resolved =
        resolvedActions ?? MediaNotificationActionResolver.resolve(state: state);
    return WirePlaybackState(
      playing: state.playing,
      processingState: toWireProcessingState(state.processingState),
      positionMs: state.position.inMilliseconds,
      bufferedPositionMs: state.bufferedPosition?.inMilliseconds,
      speed: state.speed,
      updateTimeMs: anchorMs,
      isLive: state.isLive,
      isSeek: isSeek,
      isLiked: state.isLiked,
      repeatMode: toWireRepeatMode(state.repeatMode),
      shuffleEnabled: state.shuffleEnabled,
      enabledActions: state.enabledActions
          .map(toWireMediaAction)
          .toList(growable: false),
      primaryNotificationActions: resolved.primary
          .map(toWireMediaAction)
          .toList(growable: false),
      overflowNotificationActions: resolved.overflow
          .map(toWireMediaAction)
          .toList(growable: false),
      canGoNext: state.canGoNext,
      canGoPrevious: state.canGoPrevious,
    );
  }
}
