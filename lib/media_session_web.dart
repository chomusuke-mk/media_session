import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;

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
  static const int _minBrowserArtworkPx = 128;
  static const int _maxNormalizedSquarePx = 512;
  static const int _maxUpscaledDimensionPx = 2048;
  static const double _squareAspectTolerance = 1.02;

  bool? _cachedSupported;
  bool? _cachedCrossOriginIsolated;

  web.MediaSession? get _session {
    if (!isSupported) return null;
    return web.window.navigator.mediaSession;
  }

  @override
  bool get isSupported {
    final cached = _cachedSupported;
    if (cached != null) return cached;
    try {
      final navigator = web.window.navigator;
      if (!navigator.hasProperty('mediaSession'.toJS).toDart) {
        _cachedSupported = false;
        return false;
      }
      final raw = navigator.getProperty<JSAny?>('mediaSession'.toJS);
      final supported = raw != null && !raw.isUndefinedOrNull;
      _cachedSupported = supported;
      return supported;
    } catch (_) {
      _cachedSupported = false;
      return false;
    }
  }

  @override
  bool get isCrossOriginIsolated {
    final cached = _cachedCrossOriginIsolated;
    if (cached != null) return cached;
    try {
      final isolated = web.window.crossOriginIsolated;
      _cachedCrossOriginIsolated = isolated;
      return isolated;
    } catch (_) {
      _cachedCrossOriginIsolated = false;
      return false;
    }
  }

  @override
  bool get shouldAutoNormalizeSquareArtwork =>
      defaultTargetPlatform == TargetPlatform.linux;

  @override
  void setMetadata({
    required String title,
    String? artist,
    String? artworkSrc,
    String? artworkMimeType,
    String? artworkSizes,
  }) {
    final session = _session;
    if (session == null) return;

    final artworkList = <web.MediaImage>[];
    if (artworkSrc != null && artworkSrc.isNotEmpty) {
      if (artworkMimeType != null &&
          artworkMimeType.isNotEmpty &&
          artworkSizes != null &&
          artworkSizes.isNotEmpty) {
        artworkList.add(
          web.MediaImage(
            src: artworkSrc,
            type: artworkMimeType,
            sizes: artworkSizes,
          ),
        );
      } else if (artworkMimeType != null && artworkMimeType.isNotEmpty) {
        artworkList.add(
          web.MediaImage(
            src: artworkSrc,
            type: artworkMimeType,
          ),
        );
      } else if (artworkSizes != null && artworkSizes.isNotEmpty) {
        artworkList.add(
          web.MediaImage(
            src: artworkSrc,
            sizes: artworkSizes,
          ),
        );
      } else {
        artworkList.add(web.MediaImage(src: artworkSrc));
      }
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
  Future<WebFetchedArtworkBlob?> prepareByteArtwork(
    Uint8List bytes, {
    String? mimeType,
    required bool normalizeSquare,
  }) async {
    final parts = <web.BlobPart>[_toJsUint8Array(bytes)].toJS;
    final cleanMime = mimeType?.trim();
    final blob = (cleanMime != null && cleanMime.isNotEmpty)
        ? web.Blob(parts, web.BlobPropertyBag(type: cleanMime))
        : web.Blob(parts);
    return _prepareArtworkBlob(
      blob,
      fallbackMimeType: cleanMime,
      normalizeSquare: normalizeSquare,
    );
  }

  @override
  Future<WebFetchedArtworkBlob?> fetchArtworkBlobUrl(
    String url, {
    required bool normalizeSquare,
  }) async {
    try {
      final isDataUri = url.trim().toLowerCase().startsWith('data:');
      final response = await (isDataUri
              ? web.window.fetch(url.toJS)
              : web.window.fetch(
                  url.toJS,
                  web.RequestInit(mode: 'cors', credentials: 'omit'),
                ))
          .toDart;
      if (!response.ok) return null;
      final blob = await response.blob().toDart;
      if (blob.size <= 0) return null;
      return await _prepareArtworkBlob(
        blob,
        normalizeSquare: normalizeSquare,
      );
    } catch (e) {
      MediaSessionLogger.debug(
        'Skipping blob resolution for artwork "$url": $e',
        tag: 'web',
      );
      return null;
    }
  }

  Future<WebFetchedArtworkBlob> _prepareArtworkBlob(
    web.Blob blob, {
    String? fallbackMimeType,
    required bool normalizeSquare,
  }) async {
    final rawType = blob.type.trim();
    final effectiveMime = rawType.isNotEmpty ? rawType : fallbackMimeType;

    web.ImageBitmap? bitmap;
    try {
      bitmap = await web.window.createImageBitmap(blob).toDart;
      final width = bitmap.width;
      final height = bitmap.height;
      if (width <= 0 || height <= 0) {
        return (
          blobUrl: web.URL.createObjectURL(blob),
          mimeType: effectiveMime,
          sizes: null,
        );
      }

      final minSide = math.min(width, height);
      final maxSide = math.max(width, height);

      if (normalizeSquare) {
        if (minSide >= _minBrowserArtworkPx &&
            maxSide <= _maxNormalizedSquarePx &&
            (maxSide / minSide) <= _squareAspectTolerance) {
          return (
            blobUrl: web.URL.createObjectURL(blob),
            mimeType: effectiveMime,
            sizes: '${width}x$height',
          );
        }

        final targetSide =
            minSide.clamp(_minBrowserArtworkPx, _maxNormalizedSquarePx);
        return await _renderScaledCanvasBlob(
          bitmap,
          fallbackBlob: blob,
          effectiveMime: effectiveMime,
          sx: (width - minSide) / 2.0,
          sy: (height - minSide) / 2.0,
          sw: minSide,
          sh: minSide,
          outWidth: targetSide,
          outHeight: targetSide,
        );
      }

      if (minSide >= _minBrowserArtworkPx) {
        return (
          blobUrl: web.URL.createObjectURL(blob),
          mimeType: effectiveMime,
          sizes: '${width}x$height',
        );
      }

      final scale = _minBrowserArtworkPx / minSide;
      final scaledWidth = math.max(_minBrowserArtworkPx, (width * scale).round());
      final scaledHeight =
          math.max(_minBrowserArtworkPx, (height * scale).round());
      if (math.max(scaledWidth, scaledHeight) > _maxUpscaledDimensionPx) {
        return await _renderScaledCanvasBlob(
          bitmap,
          fallbackBlob: blob,
          effectiveMime: effectiveMime,
          sx: (width - minSide) / 2.0,
          sy: (height - minSide) / 2.0,
          sw: minSide,
          sh: minSide,
          outWidth: _minBrowserArtworkPx,
          outHeight: _minBrowserArtworkPx,
        );
      }

      return await _renderScaledCanvasBlob(
        bitmap,
        fallbackBlob: blob,
        effectiveMime: effectiveMime,
        sx: 0.0,
        sy: 0.0,
        sw: width,
        sh: height,
        outWidth: scaledWidth,
        outHeight: scaledHeight,
      );
    } catch (e) {
      MediaSessionLogger.debug(
        'Skipping artwork normalization on Web: $e',
        tag: 'web',
      );
      return (
        blobUrl: web.URL.createObjectURL(blob),
        mimeType: effectiveMime,
        sizes: null,
      );
    } finally {
      try {
        bitmap?.close();
      } catch (_) {}
    }
  }

  Future<WebFetchedArtworkBlob> _renderScaledCanvasBlob(
    web.ImageBitmap bitmap, {
    required web.Blob fallbackBlob,
    required String? effectiveMime,
    required double sx,
    required double sy,
    required num sw,
    required num sh,
    required int outWidth,
    required int outHeight,
  }) async {
    final canvas = web.HTMLCanvasElement()
      ..width = outWidth
      ..height = outHeight;
    final ctx = canvas.getContext('2d') as web.CanvasRenderingContext2D?;
    if (ctx == null) {
      return (
        blobUrl: web.URL.createObjectURL(fallbackBlob),
        mimeType: effectiveMime,
        sizes: null,
      );
    }
    ctx.imageSmoothingEnabled = true;
    ctx.drawImage(
      bitmap,
      sx,
      sy,
      sw,
      sh,
      0,
      0,
      outWidth,
      outHeight,
    );

    final outMime = (effectiveMime?.toLowerCase() == 'image/jpeg')
        ? 'image/jpeg'
        : 'image/png';
    final encodedBlob = await _canvasToBlob(canvas, outMime);
    if (encodedBlob == null || encodedBlob.size <= 0) {
      return (
        blobUrl: web.URL.createObjectURL(fallbackBlob),
        mimeType: effectiveMime,
        sizes: null,
      );
    }
    final encodedType = encodedBlob.type.trim();
    return (
      blobUrl: web.URL.createObjectURL(encodedBlob),
      mimeType: encodedType.isNotEmpty ? encodedType : outMime,
      sizes: '${outWidth}x$outHeight',
    );
  }

  static Future<web.Blob?> _canvasToBlob(
    web.HTMLCanvasElement canvas,
    String mimeType,
  ) {
    final completer = Completer<web.Blob?>();
    final callback = ((web.Blob? blob) {
      if (!completer.isCompleted) {
        completer.complete(blob);
      }
    }).toJS;
    if (mimeType == 'image/jpeg') {
      canvas.toBlob(callback, mimeType, 0.92.toJS);
    } else {
      canvas.toBlob(callback, mimeType);
    }
    return completer.future;
  }

  @override
  void revokeBlobUrl(String url) {
    try {
      web.URL.revokeObjectURL(url);
    } catch (_) {}
  }
}
