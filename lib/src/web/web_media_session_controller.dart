import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../media_session_platform_interface.dart';
import '../logging/media_session_log_level.dart';
import '../logging/media_session_logger.dart';
import '../models/media_artwork.dart';
import '../models/media_item.dart';
import '../models/media_notification_action_resolver.dart';
import '../models/media_playback_state.dart';
import '../models/media_session_config.dart';

/// Parsed action parameters passed by browser `navigator.mediaSession`
/// action handlers.
@immutable
class WebMediaActionDetails {
  /// Creates a [WebMediaActionDetails] payload extracted from browser events.
  const WebMediaActionDetails({
    this.seekTimeSeconds,
    this.seekOffsetSeconds,
    this.fastSeek,
  });

  /// Target seek time in seconds provided for `'seekto'` events.
  final double? seekTimeSeconds;

  /// Optional relative jump offset in seconds provided for seek-step events.
  final double? seekOffsetSeconds;

  /// Whether the user is actively scrubbing continuously during `'seekto'`.
  final bool? fastSeek;
}

/// Result returned when resolving or square-normalizing artwork into a
/// same-origin object URL, with optional MIME type and `WxH` dimensions.
typedef WebFetchedArtworkBlob = ({
  String blobUrl,
  String? mimeType,
  String? sizes,
});

/// Callback invoked by [WebMediaSessionBridge] when the browser triggers an OS
/// or page media control action, carrying optional event [details].
typedef WebMediaActionHandler = void Function(WebMediaActionDetails? details);

/// Abstract DOM bridge decoupling [WebMediaSessionController] from concrete
/// `dart:js_interop` calls so Web logic can be thoroughly unit-tested on both
/// Dart VM and browser targets.
abstract interface class WebMediaSessionBridge {
  /// Whether `navigator.mediaSession` is available in the active browser
  /// context.
  bool get isSupported;

  /// Whether the hosting page runs under cross-origin isolation
  /// (`COOP: same-origin` + `COEP: require-corp`), where browser
  /// `MediaSession` artwork fetches fail unless remote URLs carry CORP headers
  /// or are resolved to same-origin `blob:` URLs via CORS.
  bool get isCrossOriginIsolated;

  /// Whether the current host OS browser defaults to auto-normalizing artwork
  /// into 1:1 square thumbnails (true on Linux browsers backed by MPRIS).
  bool get shouldAutoNormalizeSquareArtwork;

  /// Assigns `navigator.mediaSession.metadata` from [title], optional
  /// [artist], optional [artworkSrc], optional [artworkMimeType], and optional
  /// [artworkSizes] (`WxH`).
  void setMetadata({
    required String title,
    String? artist,
    String? artworkSrc,
    String? artworkMimeType,
    String? artworkSizes,
  });

  /// Clears `navigator.mediaSession.metadata` to `null`.
  void clearMetadata();

  /// Assigns `navigator.mediaSession.playbackState` to [state] (`'none'`,
  /// `'paused'`, or `'playing'`).
  void setPlaybackState(String state);

  /// Updates `navigator.mediaSession.setPositionState` with [durationSeconds],
  /// strictly positive [playbackRate], and bounded [positionSeconds].
  void setPositionState({
    required double durationSeconds,
    required double playbackRate,
    required double positionSeconds,
  });

  /// Clears the browser timeline state (`setPositionState()` with no payload).
  void clearPositionState();

  /// Registers or unregisters a handler [handler] for browser [action].
  void setActionHandler(String action, WebMediaActionHandler? handler);

  /// Allocates an object URL backed by encoded [bytes] and optional [mimeType].
  String createBlobUrl(Uint8List bytes, {String? mimeType});

  /// Prepares raw encoded image [bytes] into an object URL, optionally
  /// center-cropping non-square images to 1:1 when [normalizeSquare] is `true`.
  Future<WebFetchedArtworkBlob?> prepareByteArtwork(
    Uint8List bytes, {
    String? mimeType,
    required bool normalizeSquare,
  });

  /// Fetches a remote or inline `data:` image [url] and wraps it in a
  /// same-origin `blob:` URL, optionally center-cropping non-square images to
  /// 1:1 when [normalizeSquare] is `true`. Returns `null` if unavailable.
  Future<WebFetchedArtworkBlob?> fetchArtworkBlobUrl(
    String url, {
    required bool normalizeSquare,
  });

  /// Revokes a previously allocated Blob object [url] to release browser RAM.
  void revokeBlobUrl(String url);
}

/// Pure-Dart state machine coordinating `navigator.mediaSession` metadata,
/// Blob artwork lifecycle, timeline bounds, and action handlers.
class WebMediaSessionController {
  /// Creates a [WebMediaSessionController] backed by [bridge] and optional
  /// deterministic [clock] for timeline calculations.
  WebMediaSessionController({
    required WebMediaSessionBridge bridge,
    DateTime Function()? clock,
  })  : _bridge = bridge,
        _clock = clock ?? DateTime.now;

  final WebMediaSessionBridge _bridge;
  final DateTime Function() _clock;

  MediaSessionPlatformCallbacks? _callbacks;
  MediaItem<Object?>? _currentItem;
  MediaPlaybackState _playbackState = const MediaPlaybackState();
  bool _initialized = false;
  bool _disposed = false;

  String? _activeBlobUrl;
  String? _activeBlobMimeType;
  String? _activeBlobSizes;
  MediaArtwork? _lastBlobArtwork;
  bool _normalizeArtworkSquare = true;
  int _itemGeneration = 0;
  final Set<String> _registeredActions = <String>{};

  /// Active Blob URL currently owned by this controller, if any.
  @visibleForTesting
  String? get debugActiveBlobUrl => _activeBlobUrl;

  /// Currently registered browser `MediaSessionAction` names.
  @visibleForTesting
  Set<String> get debugRegisteredActions =>
      Set<String>.unmodifiable(_registeredActions);

  /// Initializes the Web session with [config] and [callbacks].
  Future<void> initialize({
    required MediaSessionConfig config,
    required MediaSessionPlatformCallbacks callbacks,
  }) async {
    _disposed = false;
    _callbacks = callbacks;
    _initialized = true;
    final nextNormalize =
        config.webNormalizeArtworkSquare ?? _bridge.shouldAutoNormalizeSquareArtwork;
    if (_normalizeArtworkSquare != nextNormalize) {
      _revokeActiveBlobUrl();
    }
    _normalizeArtworkSquare = nextNormalize;

    if (!_bridge.isSupported) {
      MediaSessionLogger.warn(
        'navigator.mediaSession is unavailable in this browser context.',
        tag: 'web',
      );
      return;
    }

    MediaSessionLogger.info(
      'Web navigator.mediaSession backend initialized.',
      tag: 'web',
    );
  }

  /// Records logger threshold synchronization to [level].
  Future<void> setLogLevel(MediaSessionLogLevel level) async {
    MediaSessionLogger.debug(
      'Web logger level synchronized to ${level.name}.',
      tag: 'web',
    );
  }

  /// Pushes active metadata and artwork from [item] into `MediaMetadata`,
  /// managing object URL lifetimes for raw byte artworks and cross-origin
  /// isolated remote artworks.
  Future<void> updateItem(MediaItem<Object?>? item) async {
    final generation = ++_itemGeneration;
    if (_disposed || !_initialized) return;
    _currentItem = item;

    if (!_bridge.isSupported) return;

    if (item == null) {
      _revokeActiveBlobUrl();
      _bridge.clearMetadata();
      _syncPositionState();
      _syncActionHandlers();
      return;
    }

    String? artworkSrc;
    String? artworkMimeType;
    String? artworkSizes;
    final artwork = item.artwork;
    if (artwork == null) {
      _revokeActiveBlobUrl();
    } else if (artwork.bytes != null) {
      final bytes = artwork.bytes!;
      final inferredMime = _inferMimeType(bytes, explicit: artwork.mimeType);
      if (_lastBlobArtwork == artwork && _activeBlobUrl != null) {
        artworkSrc = _activeBlobUrl;
        artworkMimeType = _activeBlobMimeType ?? inferredMime;
        artworkSizes = _activeBlobSizes;
      } else {
        WebFetchedArtworkBlob? prepared;
        try {
          prepared = await _bridge.prepareByteArtwork(
            bytes,
            mimeType: inferredMime,
            normalizeSquare: _normalizeArtworkSquare,
          );
        } catch (e) {
          MediaSessionLogger.warn(
            'Failed preparing byte artwork on Web: $e',
            tag: 'web',
          );
        }

        if (_disposed ||
            !_initialized ||
            !_bridge.isSupported ||
            generation != _itemGeneration) {
          if (prepared != null && prepared.blobUrl.isNotEmpty) {
            _bridge.revokeBlobUrl(prepared.blobUrl);
          }
          return;
        }

        if (prepared != null && prepared.blobUrl.isNotEmpty) {
          _revokeActiveBlobUrl();
          _activeBlobUrl = prepared.blobUrl;
          _activeBlobMimeType = prepared.mimeType ?? inferredMime;
          _activeBlobSizes = prepared.sizes;
          _lastBlobArtwork = artwork;
          artworkSrc = _activeBlobUrl;
          artworkMimeType = _activeBlobMimeType;
          artworkSizes = _activeBlobSizes;
        } else {
          try {
            final nextUrl = _bridge.createBlobUrl(bytes, mimeType: inferredMime);
            _revokeActiveBlobUrl();
            _activeBlobUrl = nextUrl;
            _activeBlobMimeType = inferredMime;
            _activeBlobSizes = null;
            _lastBlobArtwork = artwork;
            artworkSrc = nextUrl;
            artworkMimeType = inferredMime;
          } catch (e) {
            MediaSessionLogger.warn(
              'Failed creating artwork Blob URL on Web: $e',
              tag: 'web',
            );
            _revokeActiveBlobUrl();
            artworkSrc = null;
            artworkMimeType = inferredMime;
          }
        }
      }
    } else if (artwork.uri != null) {
      final resolved = _resolveWebArtworkUri(artwork.uri!);
      final lowerResolved = resolved?.toLowerCase();
      final isDataUri =
          lowerResolved != null && lowerResolved.startsWith('data:');
      final isRemoteHttp = resolved != null &&
          lowerResolved != null &&
          (lowerResolved.startsWith('http://') ||
              lowerResolved.startsWith('https://'));

      if (resolved != null && isDataUri && _normalizeArtworkSquare) {
        if (_lastBlobArtwork == artwork && _activeBlobUrl != null) {
          artworkSrc = _activeBlobUrl;
          artworkMimeType = _activeBlobMimeType ?? artwork.mimeType;
          artworkSizes = _activeBlobSizes;
        } else {
          WebFetchedArtworkBlob? prepared;
          try {
            prepared = await _bridge.fetchArtworkBlobUrl(
              resolved,
              normalizeSquare: true,
            );
          } catch (e) {
            MediaSessionLogger.debug(
              'Failed normalizing data URI artwork on Web: $e',
              tag: 'web',
            );
          }

          if (_disposed ||
              !_initialized ||
              !_bridge.isSupported ||
              generation != _itemGeneration) {
            if (prepared != null && prepared.blobUrl.isNotEmpty) {
              _bridge.revokeBlobUrl(prepared.blobUrl);
            }
            return;
          }

          if (prepared != null && prepared.blobUrl.isNotEmpty) {
            _revokeActiveBlobUrl();
            _activeBlobUrl = prepared.blobUrl;
            _activeBlobMimeType = prepared.mimeType ?? artwork.mimeType;
            _activeBlobSizes = prepared.sizes;
            _lastBlobArtwork = artwork;
            artworkSrc = _activeBlobUrl;
            artworkMimeType = _activeBlobMimeType;
            artworkSizes = _activeBlobSizes;
          } else {
            _revokeActiveBlobUrl();
            artworkSrc = resolved;
            artworkMimeType = artwork.mimeType;
          }
        }
      } else if (resolved != null &&
          isRemoteHttp &&
          (_bridge.isCrossOriginIsolated || _normalizeArtworkSquare)) {
        if (_lastBlobArtwork == artwork && _activeBlobUrl != null) {
          artworkSrc = _activeBlobUrl;
          artworkMimeType = _activeBlobMimeType ?? artwork.mimeType;
          artworkSizes = _activeBlobSizes;
        } else {
          _revokeActiveBlobUrl();
          _bridge.setMetadata(
            title: item.title,
            artist: item.subtitle,
          );
          _syncPositionState();
          _syncActionHandlers();
          unawaited(
            _loadCrossOriginArtwork(
              generation: generation,
              item: item,
              artwork: artwork,
              url: resolved,
            ),
          );
          return;
        }
      } else {
        _revokeActiveBlobUrl();
        artworkSrc = resolved;
        artworkMimeType = artwork.mimeType;
      }
    }

    _bridge.setMetadata(
      title: item.title,
      artist: item.subtitle,
      artworkSrc: artworkSrc,
      artworkMimeType: artworkMimeType,
      artworkSizes: artworkSizes,
    );
    _syncPositionState();
    _syncActionHandlers();
  }

  /// Synchronizes `playbackState`, timeline `setPositionState`, and browser
  /// action handlers from [state], honoring [isSeek] diagnostics and optional
  /// [resolvedActions].
  Future<void> updatePlaybackState(
    MediaPlaybackState state, {
    bool isSeek = false,
    ResolvedNotificationActions? resolvedActions,
  }) async {
    if (_disposed || !_initialized) return;
    _playbackState = state;

    if (!_bridge.isSupported) return;

    final webState = state.playing
        ? 'playing'
        : (state.processingState == MediaProcessingState.idle
            ? 'none'
            : 'paused');
    _bridge.setPlaybackState(webState);
    _syncPositionState();
    _syncActionHandlers();

    if (MediaSessionLogger.isEnabled(MediaSessionLogLevel.verbose)) {
      MediaSessionLogger.verbose(
        'Web state synced (state=$webState, isSeek=$isSeek)',
        tag: 'web',
      );
    }
  }

  /// Acknowledges audio focus requests (the browser manages tab audio focus).
  Future<bool> requestAudioFocus() async {
    MediaSessionLogger.verbose(
      'Audio focus is managed by the browser on Web targets.',
      tag: 'web',
    );
    return true;
  }

  /// Completes audio focus abandonment cleanly on Web targets.
  Future<void> abandonAudioFocus() async {}

  /// Unregisters all browser action handlers, clears metadata/timeline state,
  /// and revokes any allocated Blob URLs.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _initialized = false;
    _itemGeneration++;
    _callbacks = null;
    _currentItem = null;

    if (_bridge.isSupported) {
      for (final action in _registeredActions.toList(growable: false)) {
        _bridge.setActionHandler(action, null);
      }
      _registeredActions.clear();
      _bridge.clearPositionState();
      _bridge.clearMetadata();
      _bridge.setPlaybackState('none');
      _revokeActiveBlobUrl();
    } else {
      _registeredActions.clear();
      _activeBlobUrl = null;
      _activeBlobMimeType = null;
      _activeBlobSizes = null;
      _lastBlobArtwork = null;
    }

    MediaSessionLogger.info('Disposed Web navigator.mediaSession backend', tag: 'web');
  }

  void _revokeActiveBlobUrl() {
    final url = _activeBlobUrl;
    _activeBlobUrl = null;
    _activeBlobMimeType = null;
    _activeBlobSizes = null;
    _lastBlobArtwork = null;
    if (url != null && url.isNotEmpty) {
      _bridge.revokeBlobUrl(url);
    }
  }

  Future<void> _loadCrossOriginArtwork({
    required int generation,
    required MediaItem<Object?> item,
    required MediaArtwork artwork,
    required String url,
  }) async {
    WebFetchedArtworkBlob? fetched;
    try {
      fetched = await _bridge.fetchArtworkBlobUrl(
        url,
        normalizeSquare: _normalizeArtworkSquare,
      );
    } catch (e) {
      MediaSessionLogger.debug(
        'Cross-origin artwork fetch failed for "$url": $e',
        tag: 'web',
      );
    }

    if (_disposed ||
        !_initialized ||
        !_bridge.isSupported ||
        generation != _itemGeneration) {
      if (fetched != null && fetched.blobUrl.isNotEmpty) {
        _bridge.revokeBlobUrl(fetched.blobUrl);
      }
      return;
    }

    if (fetched != null && fetched.blobUrl.isNotEmpty) {
      _revokeActiveBlobUrl();
      _activeBlobUrl = fetched.blobUrl;
      _activeBlobMimeType = fetched.mimeType ?? artwork.mimeType;
      _activeBlobSizes = fetched.sizes;
      _lastBlobArtwork = artwork;
      _bridge.setMetadata(
        title: item.title,
        artist: item.subtitle,
        artworkSrc: _activeBlobUrl,
        artworkMimeType: _activeBlobMimeType,
        artworkSizes: _activeBlobSizes,
      );
    } else {
      // Fall back to the remote URL when CORS is unavailable (e.g. hosts that
      // send Cross-Origin-Resource-Policy: cross-origin without ACAO).
      _bridge.setMetadata(
        title: item.title,
        artist: item.subtitle,
        artworkSrc: url,
        artworkMimeType: artwork.mimeType,
      );
    }
  }

  void _syncPositionState() {
    if (!_bridge.isSupported) return;
    final duration = _currentItem?.duration;
    if (_playbackState.isLive || duration == null || duration <= Duration.zero) {
      _bridge.clearPositionState();
      return;
    }

    final durationSeconds =
        duration.inMicroseconds / Duration.microsecondsPerSecond;
    final extrapolated = _playbackState.extrapolatePosition(
      at: _clock(),
      duration: duration,
    );
    final positionSeconds =
        (extrapolated.inMicroseconds / Duration.microsecondsPerSecond)
            .clamp(0.0, durationSeconds);

    // W3C MediaSession.setPositionState throws TypeError when playbackRate <= 0;
    // timeline freezing when paused relies on playbackState = 'paused'.
    final effectiveRate =
        (_playbackState.speed.isFinite && _playbackState.speed > 0.0)
            ? _playbackState.speed
            : 1.0;

    _bridge.setPositionState(
      durationSeconds: durationSeconds,
      playbackRate: effectiveRate,
      positionSeconds: positionSeconds,
    );
  }

  void _syncActionHandlers() {
    if (!_bridge.isSupported) return;
    final desired = _computeDesiredActions();
    if (desired.length == _registeredActions.length &&
        _registeredActions.containsAll(desired)) {
      return;
    }

    final toRemove =
        _registeredActions.difference(desired).toList(growable: false);
    for (final action in toRemove) {
      _bridge.setActionHandler(action, null);
      _registeredActions.remove(action);
    }

    final toAdd =
        desired.difference(_registeredActions).toList(growable: false);
    for (final action in toAdd) {
      _bridge.setActionHandler(
        action,
        (details) => _handleBrowserAction(action, details),
      );
      _registeredActions.add(action);
    }
  }

  Set<String> _computeDesiredActions() {
    final duration = _currentItem?.duration;
    final canSeekBounded =
        !_playbackState.isLive && duration != null && duration > Duration.zero;
    final desired = <String>{};

    if (_playbackState.enabledActions.isEmpty) {
      desired.addAll(const <String>['play', 'pause', 'stop']);
      if (_playbackState.canGoNext) desired.add('nexttrack');
      if (_playbackState.canGoPrevious) desired.add('previoustrack');
      if (canSeekBounded) desired.add('seekto');
      return desired;
    }

    for (final action in _playbackState.enabledActions) {
      switch (action) {
        case MediaAction.play:
          desired.add('play');
        case MediaAction.pause:
          desired.add('pause');
        case MediaAction.stop:
          desired.add('stop');
        case MediaAction.skipToNext:
          if (_playbackState.canGoNext) desired.add('nexttrack');
        case MediaAction.skipToPrevious:
          if (_playbackState.canGoPrevious) desired.add('previoustrack');
        case MediaAction.seek:
          if (canSeekBounded) desired.add('seekto');
        case MediaAction.seekForward:
          if (!_playbackState.isLive) desired.add('seekforward');
        case MediaAction.seekBackward:
          if (!_playbackState.isLive) desired.add('seekbackward');
        case MediaAction.toggleLike:
        case MediaAction.setSpeed:
        case MediaAction.setRepeatMode:
        case MediaAction.setShuffle:
          break;
      }
    }

    return desired;
  }

  void _handleBrowserAction(String action, WebMediaActionDetails? details) {
    if (_disposed || !_initialized) return;
    final callbacks = _callbacks;
    if (callbacks == null) return;

    switch (action) {
      case 'play':
        callbacks.onAction(MediaAction.play);
      case 'pause':
        callbacks.onAction(MediaAction.pause);
      case 'stop':
        callbacks.onAction(MediaAction.stop);
      case 'nexttrack':
        callbacks.onAction(MediaAction.skipToNext);
      case 'previoustrack':
        callbacks.onAction(MediaAction.skipToPrevious);
      case 'seekforward':
        callbacks.onAction(MediaAction.seekForward);
      case 'seekbackward':
        callbacks.onAction(MediaAction.seekBackward);
      case 'seekto':
        final seekSeconds = details?.seekTimeSeconds;
        if (seekSeconds == null || !seekSeconds.isFinite) return;
        var target = Duration(
          microseconds:
              (seekSeconds * Duration.microsecondsPerSecond).round(),
        );
        if (target < Duration.zero) target = Duration.zero;
        final duration = _currentItem?.duration;
        if (!_playbackState.isLive &&
            duration != null &&
            duration > Duration.zero &&
            target > duration) {
          target = duration;
        }
        _playbackState = _playbackState.copyWith(
          position: target,
          positionUpdatedAt: _clock().toUtc(),
        );
        _syncPositionState();
        callbacks.onSeek(target);
    }
  }

  static String _inferMimeType(Uint8List bytes, {String? explicit}) {
    final trimmed = explicit?.trim();
    if (trimmed != null && trimmed.isNotEmpty) return trimmed;
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4e &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xff &&
        bytes[1] == 0xd8 &&
        bytes[2] == 0xff) {
      return 'image/jpeg';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38) {
      return 'image/gif';
    }
    return 'image/png';
  }

  static String? _resolveWebArtworkUri(String rawUri) {
    final trimmed = rawUri.trim();
    if (trimmed.isEmpty) return null;
    final lower = trimmed.toLowerCase();

    if (lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('data:') ||
        lower.startsWith('blob:')) {
      return trimmed;
    }

    if (lower.startsWith('asset://')) {
      var rel = trimmed.substring('asset://'.length);
      while (rel.startsWith('/')) {
        rel = rel.substring(1);
      }
      if (rel.isEmpty) return null;
      return rel.startsWith('assets/') ? rel : 'assets/$rel';
    }

    if (lower.startsWith('package:')) {
      final rel = trimmed.substring('package:'.length);
      return rel.isEmpty ? null : 'assets/packages/$rel';
    }

    if (lower.startsWith('file://') ||
        lower.startsWith('content://') ||
        lower.startsWith('android.resource://')) {
      MediaSessionLogger.debug(
        'Native artwork URI scheme is unavailable in browser context: "$trimmed"',
        tag: 'web',
      );
      return null;
    }

    return trimmed;
  }
}
