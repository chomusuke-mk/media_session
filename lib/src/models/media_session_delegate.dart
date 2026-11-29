import 'audio_focus.dart';
import 'media_item.dart';
import 'media_playback_state.dart';

/// Delegate receiving OS transport commands, scrubber seeks, and audio-focus
/// lifecycle events for a [MediaSession] typed with caller items of type [T].
///
/// Subclasses implement the six core transport methods and may selectively
/// override optional callbacks such as [onSetRepeatMode], [onInterruption], or
/// [onTaskRemoved].
abstract class MediaSessionDelegate<T> {
  /// Creates a [MediaSessionDelegate].
  const MediaSessionDelegate();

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
