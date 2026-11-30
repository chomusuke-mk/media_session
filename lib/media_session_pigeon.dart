import 'package:meta/meta.dart';

import 'media_session_platform_interface.dart';
import 'src/logging/media_session_log_level.dart';
import 'src/logging/media_session_logger.dart';
import 'src/messages.g.dart';
import 'src/models/media_item.dart';
import 'src/models/media_notification_action_resolver.dart';
import 'src/models/media_playback_state.dart';
import 'src/models/media_session_config.dart';
import 'src/pigeon_mapper.dart';

/// Pigeon-backed [MediaSessionPlatform] implementation for Android, iOS, macOS,
/// and Windows.
class MediaSessionPigeon extends MediaSessionPlatform {
  /// Creates a [MediaSessionPigeon] platform instance, optionally injecting a
  /// custom [hostApi] and disabling platform channel handler registration when
  /// [registerFlutterApi] is `false` during unit tests.
  MediaSessionPigeon({
    @visibleForTesting MediaSessionHostApi? hostApi,
    @visibleForTesting bool registerFlutterApi = true,
  })  : _hostApi = hostApi ?? MediaSessionHostApi(),
        _registerFlutterApi = registerFlutterApi;

  final MediaSessionHostApi _hostApi;
  final bool _registerFlutterApi;
  _MediaSessionFlutterApiHandler? _flutterApiHandler;

  /// Exposes the active incoming [MediaSessionFlutterApi] handler for unit
  /// tests simulating host-to-Dart invocations.
  @visibleForTesting
  MediaSessionFlutterApi? get debugFlutterApiHandler => _flutterApiHandler;

  @override
  Future<void> initialize({
    required MediaSessionConfig config,
    required MediaSessionPlatformCallbacks callbacks,
  }) async {
    final handler = _MediaSessionFlutterApiHandler(callbacks);
    _flutterApiHandler = handler;
    if (_registerFlutterApi) {
      MediaSessionFlutterApi.setUp(handler);
    }
    await _hostApi.initialize(
      PigeonMapper.toWireSessionConfig(
        config,
        activeLogLevel: MediaSessionLogger.level,
      ),
    );
  }

  @override
  Future<void> setLogLevel(MediaSessionLogLevel level) {
    return _hostApi.setLogLevel(PigeonMapper.toWireLogLevel(level));
  }

  @override
  Future<void> updateItem(MediaItem<Object?>? item) {
    return _hostApi.updateItem(
      item == null ? null : PigeonMapper.toWireMediaItem(item),
    );
  }

  @override
  Future<void> updatePlaybackState(
    MediaPlaybackState state, {
    bool isSeek = false,
    ResolvedNotificationActions? resolvedActions,
  }) {
    return _hostApi.updatePlaybackState(
      PigeonMapper.toWirePlaybackState(
        state,
        isSeek: isSeek,
        resolvedActions: resolvedActions,
      ),
    );
  }

  @override
  Future<bool> requestAudioFocus() => _hostApi.requestAudioFocus();

  @override
  Future<void> abandonAudioFocus() => _hostApi.abandonAudioFocus();

  @override
  Future<void> dispose() async {
    try {
      await _hostApi.disposeSession();
    } finally {
      _flutterApiHandler = null;
      if (_registerFlutterApi) {
        MediaSessionFlutterApi.setUp(null);
      }
    }
  }
}

final class _MediaSessionFlutterApiHandler implements MediaSessionFlutterApi {
  _MediaSessionFlutterApiHandler(this._callbacks);

  final MediaSessionPlatformCallbacks _callbacks;

  @override
  void onAction(WireMediaAction action) {
    _callbacks.onAction(PigeonMapper.fromWireMediaAction(action));
  }

  @override
  void onSeek(int positionMs) {
    final clampedMs = positionMs < 0 ? 0 : positionMs;
    _callbacks.onSeek(Duration(milliseconds: clampedMs));
  }

  @override
  void onSetRepeatMode(WireRepeatMode mode) {
    _callbacks.onSetRepeatMode(PigeonMapper.fromWireRepeatMode(mode));
  }

  @override
  void onSetShuffle(bool enabled) {
    _callbacks.onSetShuffle(enabled);
  }

  @override
  void onSetSpeed(double speed) {
    _callbacks.onSetSpeed(speed);
  }

  @override
  void onInterruption(WireInterruptionEvent event) {
    _callbacks.onInterruption(PigeonMapper.fromWireInterruptionEvent(event));
  }

  @override
  void onBecomingNoisy() {
    _callbacks.onBecomingNoisy();
  }

  @override
  void onShowUiRequested() {
    _callbacks.onShowUiRequested();
  }

  @override
  void onTaskRemoved() {
    _callbacks.onTaskRemoved();
  }

  @override
  void onLog(WireLogLevel level, String tag, String message) {
    MediaSessionLogger.logNative(
      PigeonMapper.fromWireLogLevel(level),
      tag,
      message,
    );
  }
}
