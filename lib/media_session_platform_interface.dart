import 'package:flutter/foundation.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'media_session_pigeon.dart';
import 'src/logging/media_session_log_level.dart';
import 'src/models/audio_focus.dart';
import 'src/models/media_item.dart';
import 'src/models/media_notification_action_resolver.dart';
import 'src/models/media_playback_state.dart';
import 'src/models/media_session_config.dart';

/// Immutable bundle of callbacks invoked by platform backends when OS media
/// controls, timeline scrubbers, or audio-focus listeners emit events.
@immutable
class MediaSessionPlatformCallbacks {
  /// Creates a [MediaSessionPlatformCallbacks] container forwarding OS events
  /// back to a [MediaSession] controller.
  const MediaSessionPlatformCallbacks({
    required this.onAction,
    required this.onSeek,
    required this.onSetRepeatMode,
    required this.onSetShuffle,
    required this.onSetSpeed,
    required this.onInterruption,
    required this.onBecomingNoisy,
    required this.onShowUiRequested,
    required this.onTaskRemoved,
  });

  /// Invoked when the OS emits a [MediaAction] transport command.
  final void Function(MediaAction action) onAction;

  /// Invoked when the user scrubs to a timeline [Duration] position.
  final void Function(Duration position) onSeek;

  /// Invoked when the user changes OS repeat mode to [MediaRepeatMode].
  final void Function(MediaRepeatMode mode) onSetRepeatMode;

  /// Invoked when the user toggles OS shuffle state.
  final void Function(bool enabled) onSetShuffle;

  /// Invoked when the OS changes playback speed multiplier.
  final void Function(double speed) onSetSpeed;

  /// Invoked when OS audio focus interrupts or resumes playback.
  final void Function(MediaInterruptionEvent event) onInterruption;

  /// Invoked when audio output hardware disconnects (`AUDIO_BECOMING_NOISY`).
  final VoidCallback onBecomingNoisy;

  /// Invoked when the user taps the media notification or triggers MPRIS Raise.
  final VoidCallback onShowUiRequested;

  /// Invoked on Android when the application task is removed from Recents.
  final VoidCallback onTaskRemoved;
}

/// Platform interface contract for [MediaSession] backends across Android,
/// iOS, macOS, Windows, Linux, and Web.
abstract class MediaSessionPlatform extends PlatformInterface {
  /// Constructs a [MediaSessionPlatform] validated against [_token].
  MediaSessionPlatform() : super(token: _token);

  static final Object _token = Object();

  static MediaSessionPlatform _instance = MediaSessionPigeon();

  /// The active [MediaSessionPlatform] implementation.
  ///
  /// Defaults to [MediaSessionPigeon].
  static MediaSessionPlatform get instance => _instance;

  /// Replaces the active [MediaSessionPlatform] implementation with [instance].
  ///
  /// Platform packages and registrations must pass an [instance] extending
  /// [MediaSessionPlatform].
  static set instance(MediaSessionPlatform instance) {
    PlatformInterface.verifyToken(instance, _token);
    _instance = instance;
  }

  /// Initializes the platform backend with [config] and registers [callbacks]
  /// for OS-initiated events.
  Future<void> initialize({
    required MediaSessionConfig config,
    required MediaSessionPlatformCallbacks callbacks,
  }) {
    throw UnimplementedError('initialize() has not been implemented.');
  }

  /// Updates the native diagnostic logger verbosity threshold to [level].
  Future<void> setLogLevel(MediaSessionLogLevel level) {
    throw UnimplementedError('setLogLevel() has not been implemented.');
  }

  /// Pushes the active OS presentation payload [item], or clears active media
  /// metadata when [item] is `null`.
  Future<void> updateItem(MediaItem<Object?>? item) {
    throw UnimplementedError('updateItem() has not been implemented.');
  }

  /// Synchronizes the OS playback [state] and timeline anchor, marking explicit
  /// timeline discontinuities with [isSeek] and optionally supplying resolved
  /// ordered notification buttons in [resolvedActions].
  Future<void> updatePlaybackState(
    MediaPlaybackState state, {
    bool isSeek = false,
    ResolvedNotificationActions? resolvedActions,
  }) {
    throw UnimplementedError('updatePlaybackState() has not been implemented.');
  }

  /// Requests OS audio focus and returns whether focus was granted.
  Future<bool> requestAudioFocus() {
    throw UnimplementedError('requestAudioFocus() has not been implemented.');
  }

  /// Abandons OS audio focus held by the current session.
  Future<void> abandonAudioFocus() {
    throw UnimplementedError('abandonAudioFocus() has not been implemented.');
  }

  /// Releases native session bindings, notifications, and command handlers.
  Future<void> dispose() {
    throw UnimplementedError('dispose() has not been implemented.');
  }
}
