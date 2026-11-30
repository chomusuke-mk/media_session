import 'dart:async';

import 'audio_focus.dart';
import 'media_item.dart';
import 'media_playback_state.dart';

/// Delegate receiving OS transport commands, scrubber seeks, and audio-focus
/// lifecycle events for a [MediaSession] typed with caller items of type [T].
///
/// Subclasses implement the six core transport methods (or use
/// [MediaSessionDelegate.callbacks] for closure-based configuration) and may
/// selectively override optional callbacks such as [onToggleLike],
/// [onSetRepeatMode], [onInterruption], or [onTaskRemoved].
abstract class MediaSessionDelegate<T> {
  /// Creates a [MediaSessionDelegate].
  const MediaSessionDelegate();

  /// Creates a closure-backed [MediaSessionDelegate] that automatically infers
  /// [implementedActions] from whichever handlers (`onPlay`, `onPause`, `onStop`,
  /// `onSkipToNext`, `onSkipToPrevious`, `onSeek`, `onSeekForward`,
  /// `onSeekBackward`, `onToggleLike`, `onSetRepeatMode`, `onSetShuffle`,
  /// `onSetSpeed`, `onInterruption`, `onBecomingNoisy`, `onShowUiRequested`,
  /// `onTaskRemoved`) are supplied as non-null callbacks.
  ///
  /// Unprovided actions are automatically filtered out of OS notifications and
  /// remote command centers so users are never shown unresponsive buttons.
  factory MediaSessionDelegate.callbacks({
    FutureOr<void> Function(MediaItem<T>? currentItem)? onPlay,
    FutureOr<void> Function(MediaItem<T>? currentItem)? onPause,
    FutureOr<void> Function(MediaItem<T>? currentItem)? onStop,
    FutureOr<void> Function(MediaItem<T>? currentItem)? onSkipToNext,
    FutureOr<void> Function(MediaItem<T>? currentItem)? onSkipToPrevious,
    FutureOr<void> Function(Duration position, MediaItem<T>? currentItem)?
        onSeek,
    FutureOr<void> Function(MediaItem<T>? currentItem)? onSeekForward,
    FutureOr<void> Function(MediaItem<T>? currentItem)? onSeekBackward,
    FutureOr<void> Function(MediaItem<T>? currentItem)? onToggleLike,
    FutureOr<void> Function(MediaRepeatMode mode)? onSetRepeatMode,
    FutureOr<void> Function(bool enabled)? onSetShuffle,
    FutureOr<void> Function(double speed)? onSetSpeed,
    FutureOr<void> Function(MediaInterruptionEvent event)? onInterruption,
    FutureOr<void> Function()? onBecomingNoisy,
    FutureOr<void> Function()? onShowUiRequested,
    FutureOr<void> Function()? onTaskRemoved,
  }) = _CallbackMediaSessionDelegate<T>;

  /// Optional explicit set of [MediaAction] values implemented by this
  /// delegate.
  ///
  /// When non-null, `MediaSession` automatically filters unsupported actions
  /// out of enabled transport controls and OS notification slots. Subclasses
  /// built via [MediaSessionDelegate.callbacks] populate this automatically
  /// from non-null handlers; subclass overrides return `null` by default to
  /// leave action availability governed solely by
  /// [MediaPlaybackState.enabledActions].
  Set<MediaAction>? get implementedActions => null;

  /// Called when the OS requests starting or resuming playback for
  /// [currentItem].
  Future<void> onPlay(MediaItem<T>? currentItem);

  /// Called when the OS requests pausing playback for [currentItem].
  Future<void> onPause(MediaItem<T>? currentItem);

  /// Called when the OS requests stopping playback and ending the session for
  /// [currentItem].
  Future<void> onStop(MediaItem<T>? currentItem);

  /// Called when the user invokes Next from OS media controls for
  /// [currentItem].
  Future<void> onSkipToNext(MediaItem<T>? currentItem);

  /// Called when the user invokes Previous from OS media controls for
  /// [currentItem].
  Future<void> onSkipToPrevious(MediaItem<T>? currentItem);

  /// Called when the user scrubs an OS timeline bar to [position] for
  /// [currentItem].
  Future<void> onSeek(Duration position, MediaItem<T>? currentItem);

  /// Called when an OS control triggers a short skip-forward action for
  /// [currentItem].
  Future<void> onSeekForward(MediaItem<T>? currentItem) async {}

  /// Called when an OS control triggers a short skip-backward action for
  /// [currentItem].
  Future<void> onSeekBackward(MediaItem<T>? currentItem) async {}

  /// Called when the user toggles the favorite / like heart button on OS
  /// media controls for [currentItem].
  Future<void> onToggleLike(MediaItem<T>? currentItem) async {}

  /// Called when the user switches the OS repeat toggle to [mode].
  Future<void> onSetRepeatMode(MediaRepeatMode mode) async {}

  /// Called when the user switches the OS shuffle toggle to [enabled].
  Future<void> onSetShuffle(bool enabled) async {}

  /// Called when the OS requests changing playback speed to [speed].
  Future<void> onSetSpeed(double speed) async {}

  /// Called when Android or iOS raises or ends an audio-focus interruption
  /// [event].
  Future<void> onInterruption(MediaInterruptionEvent event) async {}

  /// Called when wired or Bluetooth output disconnects (`AUDIO_BECOMING_NOISY`
  /// on Android or route unavailability on iOS).
  Future<void> onBecomingNoisy() async {}

  /// Called when the user taps the media notification or triggers MPRIS
  /// `Raise`.
  Future<void> onShowUiRequested() async {}

  /// Called on Android when the user swipes the application task out of
  /// Recents.
  Future<void> onTaskRemoved() async {}
}

final class _CallbackMediaSessionDelegate<T> extends MediaSessionDelegate<T> {
  _CallbackMediaSessionDelegate({
    FutureOr<void> Function(MediaItem<T>? currentItem)? onPlay,
    FutureOr<void> Function(MediaItem<T>? currentItem)? onPause,
    FutureOr<void> Function(MediaItem<T>? currentItem)? onStop,
    FutureOr<void> Function(MediaItem<T>? currentItem)? onSkipToNext,
    FutureOr<void> Function(MediaItem<T>? currentItem)? onSkipToPrevious,
    FutureOr<void> Function(Duration position, MediaItem<T>? currentItem)?
        onSeek,
    FutureOr<void> Function(MediaItem<T>? currentItem)? onSeekForward,
    FutureOr<void> Function(MediaItem<T>? currentItem)? onSeekBackward,
    FutureOr<void> Function(MediaItem<T>? currentItem)? onToggleLike,
    FutureOr<void> Function(MediaRepeatMode mode)? onSetRepeatMode,
    FutureOr<void> Function(bool enabled)? onSetShuffle,
    FutureOr<void> Function(double speed)? onSetSpeed,
    FutureOr<void> Function(MediaInterruptionEvent event)? onInterruption,
    FutureOr<void> Function()? onBecomingNoisy,
    FutureOr<void> Function()? onShowUiRequested,
    FutureOr<void> Function()? onTaskRemoved,
  })  : _onPlay = onPlay,
        _onPause = onPause,
        _onStop = onStop,
        _onSkipToNext = onSkipToNext,
        _onSkipToPrevious = onSkipToPrevious,
        _onSeek = onSeek,
        _onSeekForward = onSeekForward,
        _onSeekBackward = onSeekBackward,
        _onToggleLike = onToggleLike,
        _onSetRepeatMode = onSetRepeatMode,
        _onSetShuffle = onSetShuffle,
        _onSetSpeed = onSetSpeed,
        _onInterruption = onInterruption,
        _onBecomingNoisy = onBecomingNoisy,
        _onShowUiRequested = onShowUiRequested,
        _onTaskRemoved = onTaskRemoved,
        _implementedActions = Set<MediaAction>.unmodifiable(<MediaAction>{
          if (onPlay != null) MediaAction.play,
          if (onPause != null) MediaAction.pause,
          if (onStop != null) MediaAction.stop,
          if (onSeek != null) MediaAction.seek,
          if (onSkipToNext != null) MediaAction.skipToNext,
          if (onSkipToPrevious != null) MediaAction.skipToPrevious,
          if (onSeekForward != null) MediaAction.seekForward,
          if (onSeekBackward != null) MediaAction.seekBackward,
          if (onToggleLike != null) MediaAction.toggleLike,
          if (onSetRepeatMode != null) MediaAction.setRepeatMode,
          if (onSetShuffle != null) MediaAction.setShuffle,
          if (onSetSpeed != null) MediaAction.setSpeed,
        });

  final FutureOr<void> Function(MediaItem<T>? currentItem)? _onPlay;
  final FutureOr<void> Function(MediaItem<T>? currentItem)? _onPause;
  final FutureOr<void> Function(MediaItem<T>? currentItem)? _onStop;
  final FutureOr<void> Function(MediaItem<T>? currentItem)? _onSkipToNext;
  final FutureOr<void> Function(MediaItem<T>? currentItem)? _onSkipToPrevious;
  final FutureOr<void> Function(Duration position, MediaItem<T>? currentItem)?
      _onSeek;
  final FutureOr<void> Function(MediaItem<T>? currentItem)? _onSeekForward;
  final FutureOr<void> Function(MediaItem<T>? currentItem)? _onSeekBackward;
  final FutureOr<void> Function(MediaItem<T>? currentItem)? _onToggleLike;
  final FutureOr<void> Function(MediaRepeatMode mode)? _onSetRepeatMode;
  final FutureOr<void> Function(bool enabled)? _onSetShuffle;
  final FutureOr<void> Function(double speed)? _onSetSpeed;
  final FutureOr<void> Function(MediaInterruptionEvent event)? _onInterruption;
  final FutureOr<void> Function()? _onBecomingNoisy;
  final FutureOr<void> Function()? _onShowUiRequested;
  final FutureOr<void> Function()? _onTaskRemoved;
  final Set<MediaAction> _implementedActions;

  @override
  Set<MediaAction> get implementedActions => _implementedActions;

  @override
  Future<void> onPlay(MediaItem<T>? currentItem) async =>
      await _onPlay?.call(currentItem);

  @override
  Future<void> onPause(MediaItem<T>? currentItem) async =>
      await _onPause?.call(currentItem);

  @override
  Future<void> onStop(MediaItem<T>? currentItem) async =>
      await _onStop?.call(currentItem);

  @override
  Future<void> onSkipToNext(MediaItem<T>? currentItem) async =>
      await _onSkipToNext?.call(currentItem);

  @override
  Future<void> onSkipToPrevious(MediaItem<T>? currentItem) async =>
      await _onSkipToPrevious?.call(currentItem);

  @override
  Future<void> onSeek(Duration position, MediaItem<T>? currentItem) async =>
      await _onSeek?.call(position, currentItem);

  @override
  Future<void> onSeekForward(MediaItem<T>? currentItem) async =>
      await _onSeekForward?.call(currentItem);

  @override
  Future<void> onSeekBackward(MediaItem<T>? currentItem) async =>
      await _onSeekBackward?.call(currentItem);

  @override
  Future<void> onToggleLike(MediaItem<T>? currentItem) async =>
      await _onToggleLike?.call(currentItem);

  @override
  Future<void> onSetRepeatMode(MediaRepeatMode mode) async =>
      await _onSetRepeatMode?.call(mode);

  @override
  Future<void> onSetShuffle(bool enabled) async =>
      await _onSetShuffle?.call(enabled);

  @override
  Future<void> onSetSpeed(double speed) async => await _onSetSpeed?.call(speed);

  @override
  Future<void> onInterruption(MediaInterruptionEvent event) async =>
      await _onInterruption?.call(event);

  @override
  Future<void> onBecomingNoisy() async => await _onBecomingNoisy?.call();

  @override
  Future<void> onShowUiRequested() async => await _onShowUiRequested?.call();

  @override
  Future<void> onTaskRemoved() async => await _onTaskRemoved?.call();
}
