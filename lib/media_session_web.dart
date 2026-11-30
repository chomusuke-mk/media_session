import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';
import 'package:flutter_web_plugins/flutter_web_plugins.dart';
import 'package:web/web.dart' as web;

import 'media_session_platform_interface.dart';
import 'src/logging/media_session_log_level.dart';
import 'src/logging/media_session_logger.dart';
import 'src/models/media_item.dart';
import 'src/models/media_notification_action_resolver.dart';
import 'src/models/media_playback_state.dart';
import 'src/models/media_session_config.dart';
import 'src/web/web_media_session_controller.dart';

extension type _JsMediaSessionActionDetails._(JSObject _) implements JSObject {
  external JSNumber? get seekTime;
  external JSNumber? get seekOffset;
  external JSBoolean? get fastSeek;
}

/// Web (`navigator.mediaSession`) implementation of [MediaSessionPlatform].
class MediaSessionWeb extends MediaSessionPlatform {
  /// Creates a [MediaSessionWeb] platform instance backed by the active
  /// browser `navigator.mediaSession` API.
  MediaSessionWeb()
      : _controller = WebMediaSessionController(
          bridge: _BrowserMediaSessionBridge(),
        );

  final WebMediaSessionController _controller;

  /// Registers [MediaSessionWeb] with Flutter's web plugin [registrar] as the
  /// active platform implementation.
  static void registerWith(Registrar registrar) {
    MediaSessionPlatform.instance = MediaSessionWeb();
  }

  @override
  Future<void> initialize({
    required MediaSessionConfig config,
    required MediaSessionPlatformCallbacks callbacks,
  }) =>
      _controller.initialize(config: config, callbacks: callbacks);

  @override
  Future<void> setLogLevel(MediaSessionLogLevel level) =>
      _controller.setLogLevel(level);

  @override
  Future<void> updateItem(MediaItem<Object?>? item) =>
      _controller.updateItem(item);

  @override
  Future<void> updatePlaybackState(
    MediaPlaybackState state, {
    bool isSeek = false,
    ResolvedNotificationActions? resolvedActions,
  }) =>
      _controller.updatePlaybackState(
        state,
        isSeek: isSeek,
        resolvedActions: resolvedActions,
      );

  @override
  Future<bool> requestAudioFocus() => _controller.requestAudioFocus();

  @override
  Future<void> abandonAudioFocus() => _controller.abandonAudioFocus();

  @override
  Future<void> dispose() => _controller.dispose();
}

final class _BrowserMediaSessionBridge implements WebMediaSessionBridge {
  web.MediaSession? get _session {
    if (!isSupported) return null;
    return web.window.navigator.mediaSession;
  }

  @override
  bool get isSupported {
    try {
      final navigator = web.window.navigator;
      if (!navigator.hasProperty('mediaSession'.toJS).toDart) {
        return false;
      }
      final raw = navigator.getProperty<JSAny?>('mediaSession'.toJS);
      return raw != null && !raw.isUndefinedOrNull;
    } catch (_) {
      return false;
    }
  }

  @override
  bool get isCrossOriginIsolated {
    try {
      return web.window.crossOriginIsolated;
    } catch (_) {
      return false;
    }
  }

  @override
  void setMetadata({
    required String title,
    String? artist,
    String? artworkSrc,
    String? artworkMimeType,
  }) {
    final session = _session;
    if (session == null) return;

    final artworkList = <web.MediaImage>[];
    if (artworkSrc != null && artworkSrc.isNotEmpty) {
      artworkList.add(
        artworkMimeType != null && artworkMimeType.isNotEmpty
            ? web.MediaImage(src: artworkSrc, type: artworkMimeType)
            : web.MediaImage(src: artworkSrc),
      );
    }

    try {
      final init = web.MediaMetadataInit(
        title: title,
        artist: artist ?? '',
        artwork: artworkList.toJS,
      );
      session.metadata = web.MediaMetadata(init);
    } catch (e) {
      MediaSessionLogger.warn(
        'Failed setting browser MediaMetadata: $e',
        tag: 'web',
      );
    }
  }

  @override
  void clearMetadata() {
    final session = _session;
    if (session == null) return;
    try {
      session.metadata = null;
    } catch (_) {}
  }

  @override
  void setPlaybackState(String state) {
    final session = _session;
    if (session == null) return;
    try {
      session.playbackState = state;
    } catch (e) {
      MediaSessionLogger.warn(
        'Failed updating browser playbackState="$state": $e',
        tag: 'web',
      );
    }
  }

  @override
  void setPositionState({
    required double durationSeconds,
    required double playbackRate,
    required double positionSeconds,
  }) {
    final session = _session;
    if (session == null) return;
    try {
      session.setPositionState(
        web.MediaPositionState(
          duration: durationSeconds,
          playbackRate: playbackRate,
          position: positionSeconds,
        ),
      );
    } catch (e) {
      MediaSessionLogger.warn(
        'Rejected browser MediaPositionState('
        'duration=$durationSeconds, rate=$playbackRate, pos=$positionSeconds): $e',
        tag: 'web',
      );
    }
  }

  @override
  void clearPositionState() {
    final session = _session;
    if (session == null) return;
    try {
      session.setPositionState();
    } catch (_) {}
  }

  @override
  void setActionHandler(String action, WebMediaActionHandler? handler) {
    final session = _session;
    if (session == null) return;
    try {
      if (handler == null) {
        session.setActionHandler(action, null);
        return;
      }
      final jsCallback = ((JSAny? rawDetails) {
        WebMediaActionDetails? parsed;
        if (rawDetails != null && !rawDetails.isUndefinedOrNull) {
          try {
            final details = rawDetails as _JsMediaSessionActionDetails;
            parsed = WebMediaActionDetails(
              seekTimeSeconds: details.seekTime?.toDartDouble,
              seekOffsetSeconds: details.seekOffset?.toDartDouble,
              fastSeek: details.fastSeek?.toDart,
            );
          } catch (_) {}
        }
        handler(parsed);
      }).toJS;
      session.setActionHandler(action, jsCallback);
    } catch (e) {
      MediaSessionLogger.debug(
        'Browser rejected action handler "$action": $e',
        tag: 'web',
      );
    }
  }

  @override
  String createBlobUrl(Uint8List bytes, {String? mimeType}) {
    final parts = <web.BlobPart>[_toJsUint8Array(bytes)].toJS;
    final blob = mimeType != null && mimeType.isNotEmpty
        ? web.Blob(parts, web.BlobPropertyBag(type: mimeType))
        : web.Blob(parts);
    return web.URL.createObjectURL(blob);
  }

  static JSUint8Array _toJsUint8Array(Uint8List bytes) {
    try {
      return bytes.toJS;
    } catch (_) {
      return Uint8List.fromList(bytes).toJS;
    }
  }

  @override
  Future<WebFetchedArtworkBlob?> fetchArtworkBlobUrl(String url) async {
    try {
      final response = await web.window
          .fetch(
            url.toJS,
            web.RequestInit(mode: 'cors', credentials: 'omit'),
          )
          .toDart;
      if (!response.ok) return null;
      final blob = await response.blob().toDart;
      if (blob.size <= 0) return null;
      final blobUrl = web.URL.createObjectURL(blob);
      final detectedType = blob.type.trim();
      return (
        blobUrl: blobUrl,
        mimeType: detectedType.isNotEmpty ? detectedType : null,
      );
    } catch (e) {
      MediaSessionLogger.debug(
        'Skipping CORS blob resolution for artwork "$url": $e',
        tag: 'web',
      );
      return null;
    }
  }

  @override
  void revokeBlobUrl(String url) {
    try {
      web.URL.revokeObjectURL(url);
    } catch (_) {}
  }
}
