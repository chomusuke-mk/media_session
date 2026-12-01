import 'dart:async';

import 'package:meta/meta.dart';

import 'media_session_platform_interface.dart';
import 'src/logging/media_session_log_level.dart';
import 'src/logging/media_session_logger.dart';
import 'src/models/media_item.dart';
import 'src/models/media_notification_action_resolver.dart';
import 'src/models/media_playback_state.dart';
import 'src/models/media_session_config.dart';
import 'src/models/media_session_delegate.dart';

export 'media_session_platform_interface.dart';
export 'src/linux/media_session_linux_io.dart'
    if (dart.library.js_interop) 'src/linux/media_session_linux_stub.dart';
export 'src/logging/media_session_log_level.dart' show MediaSessionLogLevel;
export 'src/logging/media_session_logger.dart' show MediaSessionLogCallback;
export 'src/models/audio_focus.dart';
export 'src/models/media_artwork.dart';
export 'src/models/media_item.dart';
export 'src/models/media_notification_action_resolver.dart';
export 'src/models/media_playback_state.dart';
export 'src/models/media_session_config.dart';
export 'src/models/media_session_delegate.dart';

/// Unified generic entry point for cross-platform system media controls, OS
/// media notifications, background playback lifecycle, and audio focus.
///
/// The type parameter [T] represents the caller-owned domain object attached
/// to [MediaItem] instances (such as a song, podcast episode, or video model),
/// preserved by reference in Dart without forcing an opinionated metadata
/// schema.
class MediaSession<T> {
  /// Creates a [MediaSession] controller bound to caller domain objects of
  /// type [T], optionally injecting a deterministic [clock] for testing.
  MediaSession({
    @visibleForTesting DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const int _driftResyncThresholdMs = 500;
  static MediaSession<Object?>? _activeOwner;

  final DateTime Function() _clock;
  MediaSessionConfig _config = const MediaSessionConfig();
  MediaSessionDelegate<T>? _delegate;
  MediaItem<T>? _currentItem;
  MediaPlaybackState _playbackState = const MediaPlaybackState();
  bool _initialized = false;
  bool _disposed = false;
  bool _hasDispatchedState = false;

  /// Current global minimum log verbosity across Dart and native backends.
  static MediaSessionLogLevel get logLevel => MediaSessionLogger.level;

  /// Updates the active global log verbosity threshold [level] and propagates
  /// it to the active [MediaSessionPlatform] backend.
  static Future<void> setLogLevel(MediaSessionLogLevel level) async {
    MediaSessionLogger.level = level;
    try {
      await MediaSessionPlatform.instance.setLogLevel(level);
    } on UnimplementedError catch (_) {
      // Safe no-op when a platform stub or test mock omits setLogLevel().
    }
  }

  /// Optional global log callback receiving filtered messages emitted by Dart
  /// or forwarded from native backends.
  static MediaSessionLogCallback? get onLog => MediaSessionLogger.onLog;

  /// Replaces the global custom log sink callback with [callback].
  static set onLog(MediaSessionLogCallback? callback) {
    MediaSessionLogger.onLog = callback;
  }

  /// Most recently configured [MediaItem], or `null` if cleared or unset.
  MediaItem<T>? get currentItem => _currentItem;

  /// Latest anchored [MediaPlaybackState] synchronized with OS media controls.
  MediaPlaybackState get playbackState => _playbackState;

  /// Whether [initialize] has completed and [dispose] has not been called.
  bool get isInitialized => _initialized;

  /// Whether [dispose] has been called on this session instance.
  bool get isDisposed => _disposed;

  /// Extrapolated playback position at the current clock time, bounded to the
  /// active item's duration when finite.
  Duration get extrapolatedPosition => _playbackState.extrapolatePosition(
        at: _clock(),
        duration: _currentItem?.duration,
      );

  /// Initializes the platform backend with [config] and binds OS control and
  /// interruption callbacks to [delegate].
  ///
  /// Throws a [StateError] if called after [dispose], or an [ArgumentError] if
  /// [config] carries an invalid configuration value.
  Future<void> initialize({
    required MediaSessionDelegate<T> delegate,
    MediaSessionConfig config = const MediaSessionConfig(),
  }) async {
    if (_disposed) {
      throw StateError(
        'Cannot initialize MediaSession<$T> after dispose() has been called.',
      );
    }
    if (config.androidAutoResizeArtworkPx <= 0) {
      throw ArgumentError.value(
        config.androidAutoResizeArtworkPx,
        'config.androidAutoResizeArtworkPx',
        'Artwork resize pixel bound must be strictly positive.',
      );
    }
    if (config.maxNotificationActions <= 0) {
      throw ArgumentError.value(
        config.maxNotificationActions,
        'config.maxNotificationActions',
        'Maximum notification button slots must be strictly positive.',
      );
    }
    if (config.logLevel != null) {
      MediaSessionLogger.level = config.logLevel!;
    }
    _config = config;
    _delegate = delegate;
    _hasDispatchedState = false;
    _activeOwner = this;
    await MediaSessionPlatform.instance.initialize(
      config: config,
      callbacks: _buildCallbacks(),
    );
    _initialized = true;
    MediaSessionLogger.info('Initialized MediaSession<$T>', tag: 'session');
  }

  /// Updates the active OS presentation payload from [item], preserving `item?.data`
  /// locally by reference and deduplicating identical OS metadata updates.
  ///
  /// Throws a [StateError] if the session is uninitialized or disposed.
  Future<void> updateItem(MediaItem<T>? item) async {
    _requireActive('updateItem');
    final previous = _currentItem;
    _currentItem = item;

    if (previous == null && item == null) {
      if (MediaSessionLogger.isEnabled(MediaSessionLogLevel.verbose)) {
        MediaSessionLogger.verbose(
          'Skipping redundant null updateItem().',
          tag: 'session',
        );
      }
      return;
    }
    if (item != null && previous != null && item.hasSamePlatformPayload(previous)) {
      if (MediaSessionLogger.isEnabled(MediaSessionLogLevel.verbose)) {
        MediaSessionLogger.verbose(
          'Item payload unchanged for "${item.id}"; updated Dart domain object only.',
          tag: 'session',
        );
      }
      return;
    }

    MediaSessionLogger.debug(
      item == null ? 'Clearing active MediaItem' : 'Updating MediaItem "${item.id}"',
      tag: 'session',
    );
    await MediaSessionPlatform.instance.updateItem(item);
  }

  /// Updates the active playback [state] across OS controls, filtering actions
  /// unimplemented by the active [MediaSessionDelegate], resolving ordered
  /// notification buttons, and deduplicating minor timeline drift under 500 ms
  /// when [isSeek] is `false`.
  ///
  /// Throws a [StateError] if uninitialized/disposed or an [ArgumentError] if
  /// [state] contains negative positions or a negative/non-finite speed.
  Future<void> updatePlaybackState(
    MediaPlaybackState state, {
    bool isSeek = false,
  }) async {
    _requireActive('updatePlaybackState');
    if (state.position.isNegative) {
      throw ArgumentError.value(
        state.position,
        'state.position',
        'Playback position must not be negative.',
      );
    }
    if (state.bufferedPosition != null && state.bufferedPosition!.isNegative) {
      throw ArgumentError.value(
        state.bufferedPosition,
        'state.bufferedPosition',
        'Buffered position must not be negative.',
      );
    }
    if (!state.speed.isFinite || state.speed < 0.0) {
      throw ArgumentError.value(
        state.speed,
        'state.speed',
        'Playback speed must be finite and non-negative.',
      );
    }

    final anchor = (state.positionUpdatedAt ?? _clock()).toUtc();
    final effectiveIsLive =
        state.isLive || (_currentItem != null && _currentItem!.duration == null);
    final clampedPosition = _clampPosition(
      state.position,
      _currentItem?.duration,
      isLive: effectiveIsLive,
    );

    final implemented = _delegate?.implementedActions;
    final hasExplicitActions = state.enabledActions.isNotEmpty;
    final nextPermitted = !hasExplicitActions ||
        state.enabledActions.contains(MediaAction.skipToNext);
    final prevPermitted = !hasExplicitActions ||
        state.enabledActions.contains(MediaAction.skipToPrevious);
    final effectiveCanGoNext = state.canGoNext &&
        nextPermitted &&
        (implemented == null || implemented.contains(MediaAction.skipToNext));
    final effectiveCanGoPrevious = state.canGoPrevious &&
        prevPermitted &&
        (implemented == null ||
            implemented.contains(MediaAction.skipToPrevious));

    final Set<MediaAction> effectiveEnabled;
    if (_hasDispatchedState &&
        identical(state.enabledActions, _playbackState.enabledActions) &&
        effectiveCanGoNext == _playbackState.canGoNext &&
        effectiveCanGoPrevious == _playbackState.canGoPrevious &&
        effectiveIsLive == _playbackState.isLive) {
      effectiveEnabled = _playbackState.enabledActions;
    } else if (!hasExplicitActions && implemented == null) {
      effectiveEnabled = state.enabledActions;
    } else {
      final candidateSource =
          hasExplicitActions ? state.enabledActions : implemented!;
      final filtered = <MediaAction>{};
      for (final action in candidateSource) {
        if (hasExplicitActions &&
            implemented != null &&
            !implemented.contains(action)) {
          continue;
        }
        if (action == MediaAction.skipToNext && !effectiveCanGoNext) {
          continue;
        }
        if (action == MediaAction.skipToPrevious && !effectiveCanGoPrevious) {
          continue;
        }
        if (effectiveIsLive &&
            (action == MediaAction.seek ||
                action == MediaAction.seekForward ||
                action == MediaAction.seekBackward)) {
          continue;
        }
        filtered.add(action);
      }
      effectiveEnabled = filtered;
    }

    final normalizedState = state.copyWith(
      position: clampedPosition,
      positionUpdatedAt: anchor,
      isLive: effectiveIsLive,
      enabledActions: effectiveEnabled,
      canGoNext: effectiveCanGoNext,
      canGoPrevious: effectiveCanGoPrevious,
    );

    var emitAsSeek = isSeek;
    if (_hasDispatchedState &&
        !isSeek &&
        _playbackState.hasSameControlFields(normalizedState)) {
      final projected = _playbackState.extrapolatePosition(
        at: anchor,
        duration: _currentItem?.duration,
      );
      final driftMs =
          (projected.inMilliseconds - normalizedState.position.inMilliseconds)
              .abs();
      if (driftMs < _driftResyncThresholdMs) {
        _playbackState = normalizedState;
        if (MediaSessionLogger.isEnabled(MediaSessionLogLevel.verbose)) {
          MediaSessionLogger.verbose(
            'Skipped redundant state update (drift ${driftMs}ms < ${_driftResyncThresholdMs}ms).',
            tag: 'session',
          );
        }
        return;
      }
      emitAsSeek = true;
    }

    final resolvedActions = MediaNotificationActionResolver.resolve(
      state: normalizedState,
      configuredOrder: _config.notificationActions,
      implementedActions: implemented,
      maxSlots: _config.maxNotificationActions,
    );

    _playbackState = normalizedState;
    _hasDispatchedState = true;
    await MediaSessionPlatform.instance.updatePlaybackState(
      normalizedState,
      isSeek: emitAsSeek,
      resolvedActions: resolvedActions,
    );
  }

  /// Convenience wrapper updating the timeline anchor to [position] (and
  /// optional [bufferedPosition]) while preserving current transport flags.
  ///
  /// Throws a [StateError] if uninitialized/disposed or an [ArgumentError] if
  /// [position] is negative.
  Future<void> updatePosition(
    Duration position, {
    Duration? bufferedPosition,
    bool isSeek = false,
  }) {
    _requireActive('updatePosition');
    if (position.isNegative) {
      throw ArgumentError.value(
        position,
        'position',
        'Playback position must not be negative.',
      );
    }
    return updatePlaybackState(
      _playbackState.copyWith(
        position: position,
        positionUpdatedAt: _clock().toUtc(),
        bufferedPosition: bufferedPosition ?? _playbackState.bufferedPosition,
      ),
      isSeek: isSeek,
    );
  }

  /// Requests OS audio focus and returns whether focus was granted.
  ///
  /// Throws a [StateError] if the session is uninitialized or disposed.
  Future<bool> requestAudioFocus() {
    _requireActive('requestAudioFocus');
    return MediaSessionPlatform.instance.requestAudioFocus();
  }

  /// Releases OS audio focus held by the current session.
  ///
  /// Throws a [StateError] if the session is uninitialized or disposed.
  Future<void> abandonAudioFocus() {
    _requireActive('abandonAudioFocus');
    return MediaSessionPlatform.instance.abandonAudioFocus();
  }

  /// Releases platform listeners, notifications, and session bindings.
  ///
  /// Safe to call multiple times; subsequent calls are no-ops.
  Future<void> dispose() async {
    if (_disposed) return;
    final ownsPlatform = identical(_activeOwner, this);
    _disposed = true;
    _initialized = false;
    _hasDispatchedState = false;
    _delegate = null;
    _currentItem = null;
    if (!ownsPlatform) {
      MediaSessionLogger.debug(
        'Disposing superseded MediaSession<$T> without tearing down active platform session.',
        tag: 'session',
      );
      return;
    }
    _activeOwner = null;
    MediaSessionLogger.info('Disposing MediaSession<$T>', tag: 'session');
    await MediaSessionPlatform.instance.dispose();
  }

  void _requireActive(String methodName) {
    if (_disposed) {
      throw StateError(
        'Cannot call $methodName() after MediaSession<$T>.dispose().',
      );
    }
    if (!_initialized) {
      throw StateError(
        'Cannot call $methodName() before MediaSession<$T>.initialize().',
      );
    }
  }

  Duration _clampPosition(
    Duration value,
    Duration? duration, {
    required bool isLive,
  }) {
    if (value < Duration.zero) return Duration.zero;
    if (!isLive &&
        duration != null &&
        !duration.isNegative &&
        value > duration) {
      return duration;
    }
    return value;
  }

  MediaSessionPlatformCallbacks _buildCallbacks() {
    return MediaSessionPlatformCallbacks(
      onAction: _handleAction,
      onSeek: _handleSeek,
      onSetRepeatMode: (mode) => _dispatchDelegate(
        'onSetRepeatMode',
        (delegate) => delegate.onSetRepeatMode(mode),
      ),
      onSetShuffle: (enabled) => _dispatchDelegate(
        'onSetShuffle',
        (delegate) => delegate.onSetShuffle(enabled),
      ),
      onSetSpeed: (speed) => _dispatchDelegate(
        'onSetSpeed',
        (delegate) => delegate.onSetSpeed(speed),
      ),
      onInterruption: (event) => _dispatchDelegate(
        'onInterruption',
        (delegate) => delegate.onInterruption(event),
      ),
      onBecomingNoisy: () => _dispatchDelegate(
        'onBecomingNoisy',
        (delegate) => delegate.onBecomingNoisy(),
      ),
      onShowUiRequested: () => _dispatchDelegate(
        'onShowUiRequested',
        (delegate) => delegate.onShowUiRequested(),
      ),
      onTaskRemoved: () => _dispatchDelegate(
        'onTaskRemoved',
        (delegate) => delegate.onTaskRemoved(),
      ),
    );
  }

  void _handleAction(MediaAction action) {
    switch (action) {
      case MediaAction.play:
        _dispatchDelegate('onPlay', (d) => d.onPlay(_currentItem));
      case MediaAction.pause:
        _dispatchDelegate('onPause', (d) => d.onPause(_currentItem));
      case MediaAction.stop:
        _dispatchDelegate('onStop', (d) => d.onStop(_currentItem));
      case MediaAction.seek:
        _handleSeek(extrapolatedPosition);
      case MediaAction.skipToNext:
        _dispatchDelegate('onSkipToNext', (d) => d.onSkipToNext(_currentItem));
      case MediaAction.skipToPrevious:
        _dispatchDelegate(
          'onSkipToPrevious',
          (d) => d.onSkipToPrevious(_currentItem),
        );
      case MediaAction.seekForward:
        _dispatchDelegate('onSeekForward', (d) => d.onSeekForward(_currentItem));
      case MediaAction.seekBackward:
        _dispatchDelegate(
          'onSeekBackward',
          (d) => d.onSeekBackward(_currentItem),
        );
      case MediaAction.toggleLike:
        _dispatchDelegate('onToggleLike', (d) => d.onToggleLike(_currentItem));
      case MediaAction.setSpeed:
      case MediaAction.setRepeatMode:
      case MediaAction.setShuffle:
        MediaSessionLogger.debug(
          'Parameterized action $action requires value callback.',
          tag: 'session',
        );
    }
  }

  void _handleSeek(Duration rawPosition) {
    final clamped = _clampPosition(
      rawPosition,
      _currentItem?.duration,
      isLive: _playbackState.isLive,
    );
    _playbackState = _playbackState.copyWith(
      position: clamped,
      positionUpdatedAt: _clock().toUtc(),
    );
    _dispatchDelegate('onSeek', (d) => d.onSeek(clamped, _currentItem));
  }

  void _dispatchDelegate(
    String operation,
    Future<void> Function(MediaSessionDelegate<T> delegate) callback,
  ) {
    final delegate = _delegate;
    if (_disposed || !_initialized || delegate == null) {
      return;
    }
    Future<void>.sync(() => callback(delegate)).catchError((
      Object error,
      StackTrace stackTrace,
    ) {
      MediaSessionLogger.error(
        'Delegate $operation failed: $error\n$stackTrace',
        tag: 'delegate',
      );
    });
  }
}
