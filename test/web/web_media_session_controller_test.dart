import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_session/media_session.dart';
import 'package:media_session/src/web/web_media_session_controller.dart';

class _FakeWebBridge implements WebMediaSessionBridge {
  _FakeWebBridge({
    this.supported = true,
    this.crossOriginIsolated = false,
    this.autoNormalize = false,
    this.onFetchArtworkBlobUrl,
  });

  final bool supported;
  final bool crossOriginIsolated;
  final bool autoNormalize;
  bool throwOnCreateBlob = false;
  Future<WebFetchedArtworkBlob?> Function(String url, bool normalizeSquare)?
      onFetchArtworkBlobUrl;

  final List<String> ops = <String>[];
  final Map<String, WebMediaActionHandler?> handlers =
      <String, WebMediaActionHandler?>{};
  final List<String> createdBlobs = <String>[];
  final List<String> fetchedUrls = <String>[];
  final List<String> revokedBlobs = <String>[];
  final List<
      ({
        String title,
        String? artist,
        String? artworkSrc,
        String? artworkMimeType,
        String? artworkSizes,
      })> metadataHistory = <({
    String title,
    String? artist,
    String? artworkSrc,
    String? artworkMimeType,
    String? artworkSizes,
  })>[];

  String? lastTitle;
  String? lastArtist;
  String? lastArtworkSrc;
  String? lastArtworkMimeType;
  String? lastArtworkSizes;
  bool? lastNormalizeSquare;
  String? lastPlaybackState;
  ({double duration, double rate, double position})? lastPositionState;
  int clearMetadataCount = 0;
  int clearPositionCount = 0;
  int _nextBlobId = 1;

  @override
  bool get isSupported => supported;

  @override
  bool get isCrossOriginIsolated => crossOriginIsolated;

  @override
  bool get shouldAutoNormalizeSquareArtwork => autoNormalize;

  @override
  void setMetadata({
    required String title,
    String? artist,
    String? artworkSrc,
    String? artworkMimeType,
    String? artworkSizes,
  }) {
    ops.add('setMetadata');
    metadataHistory.add((
      title: title,
      artist: artist,
      artworkSrc: artworkSrc,
      artworkMimeType: artworkMimeType,
      artworkSizes: artworkSizes,
    ));
    lastTitle = title;
    lastArtist = artist;
    lastArtworkSrc = artworkSrc;
    lastArtworkMimeType = artworkMimeType;
    lastArtworkSizes = artworkSizes;
  }

  @override
  void clearMetadata() {
    ops.add('clearMetadata');
    clearMetadataCount++;
    lastTitle = null;
    lastArtist = null;
    lastArtworkSrc = null;
    lastArtworkMimeType = null;
    lastArtworkSizes = null;
  }

  @override
  void setPlaybackState(String state) {
    ops.add('setPlaybackState:$state');
    lastPlaybackState = state;
  }

  @override
  void setPositionState({
    required double durationSeconds,
    required double playbackRate,
    required double positionSeconds,
  }) {
    ops.add('setPositionState');
    lastPositionState = (
      duration: durationSeconds,
      rate: playbackRate,
      position: positionSeconds,
    );
  }

  @override
  void clearPositionState() {
    ops.add('clearPositionState');
    clearPositionCount++;
    lastPositionState = null;
  }

  @override
  void setActionHandler(String action, WebMediaActionHandler? handler) {
    ops.add('setAction:$action:${handler != null}');
    if (handler == null) {
      handlers.remove(action);
    } else {
      handlers[action] = handler;
    }
  }

  @override
  String createBlobUrl(Uint8List bytes, {String? mimeType}) {
    if (throwOnCreateBlob) {
      throw StateError('Simulated blob creation failure');
    }
    final url = 'blob:fake/${_nextBlobId++}:${mimeType ?? 'unknown'}';
    ops.add('createBlob:$url');
    createdBlobs.add(url);
    return url;
  }

  @override
  Future<WebFetchedArtworkBlob?> prepareByteArtwork(
    Uint8List bytes, {
    String? mimeType,
    required bool normalizeSquare,
  }) async {
    lastNormalizeSquare = normalizeSquare;
    ops.add('prepareBytes:${mimeType ?? 'unknown'}:norm=$normalizeSquare');
    if (throwOnCreateBlob) {
      return null;
    }
    final url = 'blob:fake/${_nextBlobId++}:${mimeType ?? 'unknown'}';
    ops.add('createBlob:$url');
    createdBlobs.add(url);
    return (
      blobUrl: url,
      mimeType: mimeType,
      sizes: normalizeSquare ? '128x128' : null,
    );
  }

  @override
  Future<WebFetchedArtworkBlob?> fetchArtworkBlobUrl(
    String url, {
    required bool normalizeSquare,
  }) async {
    lastNormalizeSquare = normalizeSquare;
    ops.add('fetchArtwork:$url:norm=$normalizeSquare');
    fetchedUrls.add(url);
    if (onFetchArtworkBlobUrl != null) {
      return onFetchArtworkBlobUrl!(url, normalizeSquare);
    }
    final blobUrl = 'blob:fetched/${_nextBlobId++}';
    createdBlobs.add(blobUrl);
    return (
      blobUrl: blobUrl,
      mimeType: 'image/jpeg',
      sizes: normalizeSquare ? '400x400' : null,
    );
  }

  @override
  void revokeBlobUrl(String url) {
    ops.add('revokeBlob:$url');
    revokedBlobs.add(url);
  }
}

void main() {
  group('WebMediaSessionController', () {
    late DateTime clockNow;
    late _FakeWebBridge bridge;
    late WebMediaSessionController controller;
    late List<String> events;

    MediaSessionPlatformCallbacks buildCallbacks() {
      return MediaSessionPlatformCallbacks(
        onAction: (action) => events.add('action:${action.name}'),
        onSeek: (pos) => events.add('seek:${pos.inMilliseconds}'),
        onSetRepeatMode: (_) {},
        onSetShuffle: (_) {},
        onSetSpeed: (_) {},
        onInterruption: (_) {},
        onBecomingNoisy: () {},
        onShowUiRequested: () {},
        onTaskRemoved: () {},
      );
    }

    setUp(() {
      clockNow = DateTime.utc(2026, 11, 29, 18, 45, 0);
      bridge = _FakeWebBridge();
      events = <String>[];
      controller = WebMediaSessionController(
        bridge: bridge,
        clock: () => clockNow,
      );
    });

    test('completes safely with no DOM mutations when browser is unsupported',
        () async {
      final unsupportedBridge = _FakeWebBridge(supported: false);
      final safeController = WebMediaSessionController(
        bridge: unsupportedBridge,
        clock: () => clockNow,
      );

      await safeController.initialize(
        config: const MediaSessionConfig(),
        callbacks: buildCallbacks(),
      );
      await safeController.updateItem(
        MediaItem<Object?>(
          id: '1',
          title: 'Track',
          artwork: MediaArtwork(Uint8List.fromList(<int>[1, 2, 3])),
        ),
      );
      await safeController.updatePlaybackState(
        const MediaPlaybackState(playing: true),
      );
      expect(await safeController.requestAudioFocus(), isTrue);
      await safeController.abandonAudioFocus();
      await safeController.dispose();

      expect(unsupportedBridge.ops, isEmpty);
    });

    test('maps URIs cleanly and manages Blob URL lifetimes for byte artworks',
        () async {
      await controller.initialize(
        config: const MediaSessionConfig(),
        callbacks: buildCallbacks(),
      );

      await controller.updateItem(
        MediaItem<Object?>(
          id: 'asset-1',
          title: 'Asset Track',
          subtitle: 'Band',
          artwork: MediaArtwork('asset:///images/cover.png'),
        ),
      );
      expect(bridge.lastTitle, 'Asset Track');
      expect(bridge.lastArtist, 'Band');
      expect(bridge.lastArtworkSrc, 'assets/images/cover.png');

      await controller.updateItem(
        MediaItem<Object?>(
          id: 'pkg-1',
          title: 'Package Asset',
          artwork: MediaArtwork('package:ui_kit/cover.webp'),
        ),
      );
      expect(bridge.lastArtworkSrc, 'assets/packages/ui_kit/cover.webp');

      await controller.updateItem(
        MediaItem<Object?>(
          id: 'file-1',
          title: 'Local Native URI',
          artwork: MediaArtwork('file:///music/cover.png'),
        ),
      );
      expect(bridge.lastArtworkSrc, isNull);

      final jpegBytes = Uint8List.fromList(<int>[0xff, 0xd8, 0xff, 0xe0]);
      final artA = MediaArtwork(jpegBytes);
      await controller.updateItem(
        MediaItem<Object?>(id: 'mem-1', title: 'Jpeg Track', artwork: artA),
      );
      final firstBlob = controller.debugActiveBlobUrl;
      expect(firstBlob, 'blob:fake/1:image/jpeg');
      expect(bridge.lastArtworkSrc, firstBlob);
      expect(bridge.lastArtworkMimeType, 'image/jpeg');

      // Updating title while keeping identical byte artwork reuses Blob URL.
      await controller.updateItem(
        MediaItem<Object?>(id: 'mem-1', title: 'Jpeg Track v2', artwork: artA),
      );
      expect(bridge.createdBlobs, hasLength(1));
      expect(bridge.revokedBlobs, isEmpty);

      final pngBytes = Uint8List.fromList(<int>[0x89, 0x50, 0x4e, 0x47]);
      await controller.updateItem(
        MediaItem<Object?>(
          id: 'mem-2',
          title: 'Png Track',
          artwork: MediaArtwork(pngBytes),
        ),
      );
      expect(bridge.createdBlobs, hasLength(2));
      expect(bridge.revokedBlobs, <String>[firstBlob!]);

      final secondBlob = controller.debugActiveBlobUrl;
      await controller.updateItem(null);
      expect(controller.debugActiveBlobUrl, isNull);
      expect(bridge.clearMetadataCount, 1);
      expect(bridge.revokedBlobs, <String>[firstBlob, secondBlob!]);
    });

    test('guards W3C setPositionState against TypeError on pause, clamp, and live streams',
        () async {
      await controller.initialize(
        config: const MediaSessionConfig(),
        callbacks: buildCallbacks(),
      );

      await controller.updateItem(
        MediaItem<Object?>(
          id: 'bounded',
          title: 'Bounded',
          duration: const Duration(seconds: 100),
        ),
      );

      await controller.updatePlaybackState(
        MediaPlaybackState(
          playing: true,
          processingState: MediaProcessingState.ready,
          position: const Duration(seconds: 20),
          positionUpdatedAt: clockNow,
          speed: 1.5,
        ),
      );
      clockNow = clockNow.add(const Duration(seconds: 10));
      await controller.updatePlaybackState(
        MediaPlaybackState(
          playing: false,
          processingState: MediaProcessingState.ready,
          position: const Duration(seconds: 150),
          positionUpdatedAt: clockNow,
          speed: 0.0,
        ),
      );

      expect(bridge.lastPlaybackState, 'paused');
      expect(bridge.lastPositionState, isNotNull);
      expect(bridge.lastPositionState!.duration, 100.0);
      // Clamped to durationSeconds and strictly positive playbackRate (never 0).
      expect(bridge.lastPositionState!.position, 100.0);
      expect(bridge.lastPositionState!.rate, 1.0);

      // Idle clears playbackState to 'none' and live clears positionState.
      await controller.updatePlaybackState(
        const MediaPlaybackState(
          playing: false,
          processingState: MediaProcessingState.idle,
          isLive: true,
        ),
      );
      expect(bridge.lastPlaybackState, 'none');
      expect(bridge.lastPositionState, isNull);
      expect(bridge.clearPositionCount, greaterThanOrEqualTo(1));
    });

    test('diffs action handlers, handles optimistic seekto, and cleans up on dispose',
        () async {
      await controller.initialize(
        config: const MediaSessionConfig(),
        callbacks: buildCallbacks(),
      );
      final blobArt = MediaArtwork(<int>[0x89, 0x50, 0x4e, 0x47]);
      await controller.updateItem(
        MediaItem<Object?>(
          id: 'act-1',
          title: 'Track',
          duration: const Duration(seconds: 60),
          artwork: blobArt,
        ),
      );

      await controller.updatePlaybackState(
        MediaPlaybackState(
          playing: true,
          processingState: MediaProcessingState.ready,
          position: const Duration(seconds: 10),
          positionUpdatedAt: clockNow,
          canGoNext: true,
          enabledActions: const <MediaAction>{
            MediaAction.play,
            MediaAction.pause,
            MediaAction.seek,
            MediaAction.seekForward,
            MediaAction.skipToNext,
          },
        ),
      );

      expect(
        controller.debugRegisteredActions,
        containsAll(<String>['play', 'pause', 'seekto', 'seekforward', 'nexttrack']),
      );

      bridge.handlers['play']!(null);
      bridge.handlers['pause']!(null);
      bridge.handlers['nexttrack']!(null);
      bridge.handlers['seekforward']!(null);
      bridge.handlers['seekto']!(
        const WebMediaActionDetails(seekTimeSeconds: 95.0, fastSeek: true),
      );
      bridge.handlers['seekto']!(
        const WebMediaActionDetails(seekTimeSeconds: double.nan),
      );

      // Optimistic position update clamped to 60s before dispatching onSeek.
      expect(bridge.lastPositionState?.position, 60.0);
      expect(events, <String>[
        'action:play',
        'action:pause',
        'action:skipToNext',
        'action:seekForward',
        'seek:60000',
      ]);

      // Removing seekForward unregisters only that action handler.
      await controller.updatePlaybackState(
        const MediaPlaybackState(
          playing: false,
          processingState: MediaProcessingState.ready,
          enabledActions: <MediaAction>{MediaAction.play},
        ),
      );
      expect(controller.debugRegisteredActions, <String>{'play'});
      expect(bridge.handlers.containsKey('seekforward'), isFalse);

      final blobBeforeDispose = controller.debugActiveBlobUrl!;
      await controller.dispose();
      await controller.dispose();

      expect(controller.debugRegisteredActions, isEmpty);
      expect(bridge.handlers, isEmpty);
      expect(bridge.lastPlaybackState, 'none');
      expect(bridge.lastTitle, isNull);
      expect(bridge.revokedBlobs, contains(blobBeforeDispose));
    });

    test('still publishes text metadata and controls when createBlobUrl throws',
        () async {
      bridge.throwOnCreateBlob = true;
      await controller.initialize(
        config: const MediaSessionConfig(),
        callbacks: buildCallbacks(),
      );

      await controller.updateItem(
        MediaItem<Object?>(
          id: 'err-blob-1',
          title: 'Aurora Arpeggio',
          subtitle: 'Ensemble',
          duration: const Duration(seconds: 30),
          artwork: MediaArtwork(
            Uint8List.fromList(<int>[0x89, 0x50, 0x4e, 0x47]),
            mimeType: 'image/png',
          ),
        ),
      );

      expect(bridge.lastTitle, 'Aurora Arpeggio');
      expect(bridge.lastArtist, 'Ensemble');
      expect(bridge.lastArtworkSrc, isNull);
      expect(bridge.lastPositionState?.duration, 30.0);
      expect(controller.debugRegisteredActions, contains('play'));
    });

    test('resolves HTTPS artwork to same-origin Blob when crossOriginIsolated is true',
        () async {
      final isolatedBridge = _FakeWebBridge(crossOriginIsolated: true);
      final isolatedController = WebMediaSessionController(
        bridge: isolatedBridge,
        clock: () => clockNow,
      );
      await isolatedController.initialize(
        config: const MediaSessionConfig(),
        callbacks: buildCallbacks(),
      );

      final art = MediaArtwork('https://cdn.example.com/cover.jpg');
      await isolatedController.updateItem(
        MediaItem<Object?>(
          id: 'remote-1',
          title: 'Deep Focus Live',
          subtitle: 'Synth Radio',
          artwork: art,
        ),
      );

      // First call immediately sets text metadata without triggering blocked URL.
      expect(isolatedBridge.metadataHistory.first.title, 'Deep Focus Live');
      expect(isolatedBridge.metadataHistory.first.artworkSrc, isNull);

      // Flush microtask queue so async CORS fetch completes.
      await pumpEventQueue();
      expect(isolatedBridge.fetchedUrls, <String>['https://cdn.example.com/cover.jpg']);
      expect(isolatedBridge.lastArtworkSrc, 'blob:fetched/1');
      expect(isolatedBridge.lastArtworkMimeType, 'image/jpeg');
      expect(isolatedController.debugActiveBlobUrl, 'blob:fetched/1');

      // Identical remote artwork reuses existing resolved blob URL.
      await isolatedController.updateItem(
        MediaItem<Object?>(
          id: 'remote-1',
          title: 'Deep Focus Live (Updated)',
          subtitle: 'Synth Radio',
          artwork: art,
        ),
      );
      expect(isolatedBridge.fetchedUrls, hasLength(1));
      expect(isolatedBridge.lastArtworkSrc, 'blob:fetched/1');

      await isolatedController.dispose();
      expect(isolatedBridge.revokedBlobs, contains('blob:fetched/1'));
    });

    test('revokes stale remote Blob if track changes or controller disposes mid-fetch',
        () async {
      final firstCompleter = Completer<WebFetchedArtworkBlob?>();
      final isolatedBridge = _FakeWebBridge(
        crossOriginIsolated: true,
        onFetchArtworkBlobUrl: (url, _) {
          if (url.endsWith('/first.jpg')) {
            return firstCompleter.future;
          }
          return Future<WebFetchedArtworkBlob?>.value((
            blobUrl: 'blob:fetched/second',
            mimeType: 'image/png',
            sizes: '256x256',
          ));
        },
      );
      final isolatedController = WebMediaSessionController(
        bridge: isolatedBridge,
        clock: () => clockNow,
      );
      await isolatedController.initialize(
        config: const MediaSessionConfig(),
        callbacks: buildCallbacks(),
      );

      await isolatedController.updateItem(
        MediaItem<Object?>(
          id: 't1',
          title: 'Track 1',
          artwork: MediaArtwork('https://cdn.example.com/first.jpg'),
        ),
      );
      await isolatedController.updateItem(
        MediaItem<Object?>(
          id: 't2',
          title: 'Track 2',
          artwork: MediaArtwork('https://cdn.example.com/second.png'),
        ),
      );
      await pumpEventQueue();

      expect(isolatedBridge.lastTitle, 'Track 2');
      expect(isolatedBridge.lastArtworkSrc, 'blob:fetched/second');

      // Stale first fetch resolves now: must be revoked immediately without overwriting.
      firstCompleter.complete((
        blobUrl: 'blob:fetched/stale',
        mimeType: 'image/jpeg',
        sizes: '256x256',
      ));
      await pumpEventQueue();

      expect(isolatedBridge.lastTitle, 'Track 2');
      expect(isolatedBridge.lastArtworkSrc, 'blob:fetched/second');
      expect(isolatedBridge.revokedBlobs, contains('blob:fetched/stale'));

      await isolatedController.dispose();
      expect(isolatedBridge.revokedBlobs, contains('blob:fetched/second'));
    });

    test('falls back to original HTTPS URL when CORS fetch returns null',
        () async {
      final isolatedBridge = _FakeWebBridge(
        crossOriginIsolated: true,
        onFetchArtworkBlobUrl: (_, __) async => null,
      );
      final isolatedController = WebMediaSessionController(
        bridge: isolatedBridge,
        clock: () => clockNow,
      );
      await isolatedController.initialize(
        config: const MediaSessionConfig(),
        callbacks: buildCallbacks(),
      );

      await isolatedController.updateItem(
        MediaItem<Object?>(
          id: 'corp-only',
          title: 'CORP Only Track',
          artwork: MediaArtwork(
            'https://cdn.example.com/corp-image.jpg',
            mimeType: 'image/jpeg',
          ),
        ),
      );
      await pumpEventQueue();

      expect(
        isolatedBridge.lastArtworkSrc,
        'https://cdn.example.com/corp-image.jpg',
      );
      expect(isolatedBridge.lastArtworkMimeType, 'image/jpeg');
    });

    test('unregisters blocked next/prev and live seek actions strictly',
        () async {
      await controller.initialize(
        config: const MediaSessionConfig(),
        callbacks: buildCallbacks(),
      );
      await controller.updateItem(
        MediaItem<Object?>(
          id: 'queue-item',
          title: 'Track 1',
          duration: const Duration(seconds: 60),
        ),
      );

      await controller.updatePlaybackState(
        const MediaPlaybackState(
          playing: true,
          processingState: MediaProcessingState.ready,
          canGoNext: true,
          canGoPrevious: false,
          enabledActions: <MediaAction>{
            MediaAction.play,
            MediaAction.pause,
            MediaAction.skipToNext,
            MediaAction.skipToPrevious,
            MediaAction.seek,
            MediaAction.seekForward,
            MediaAction.seekBackward,
          },
        ),
      );
      expect(controller.debugRegisteredActions, contains('nexttrack'));
      expect(controller.debugRegisteredActions, isNot(contains('previoustrack')));
      expect(
        controller.debugRegisteredActions,
        containsAll(<String>['seekto', 'seekforward', 'seekbackward']),
      );

      await controller.updatePlaybackState(
        const MediaPlaybackState(
          playing: true,
          processingState: MediaProcessingState.ready,
          isLive: true,
          canGoNext: false,
          canGoPrevious: true,
          enabledActions: <MediaAction>{
            MediaAction.play,
            MediaAction.pause,
            MediaAction.skipToNext,
            MediaAction.skipToPrevious,
            MediaAction.seek,
            MediaAction.seekForward,
            MediaAction.seekBackward,
          },
        ),
      );
      expect(controller.debugRegisteredActions, contains('previoustrack'));
      expect(controller.debugRegisteredActions, isNot(contains('nexttrack')));
      expect(controller.debugRegisteredActions, isNot(contains('seekto')));
      expect(controller.debugRegisteredActions, isNot(contains('seekforward')));
      expect(controller.debugRegisteredActions, isNot(contains('seekbackward')));
    });

    test('normalizes data URI & bytes by host auto-detection vs explicit override',
        () async {
      // Linux host auto mode (webNormalizeArtworkSquare: null): crops 1:1.
      final linuxAutoBridge = _FakeWebBridge(autoNormalize: true);
      final linuxController = WebMediaSessionController(
        bridge: linuxAutoBridge,
        clock: () => clockNow,
      );
      await linuxController.initialize(
        config: const MediaSessionConfig(),
        callbacks: buildCallbacks(),
      );

      await linuxController.updateItem(
        MediaItem<Object?>(
          id: 'data-1',
          title: 'Horizon 16:9',
          artwork: MediaArtwork('data:image/png;base64,AAAA'),
        ),
      );
      expect(linuxAutoBridge.fetchedUrls, <String>['data:image/png;base64,AAAA']);
      expect(linuxAutoBridge.lastNormalizeSquare, isTrue);
      expect(linuxAutoBridge.lastArtworkSrc, 'blob:fetched/1');
      expect(linuxAutoBridge.lastArtworkSizes, '400x400');

      // Windows/macOS/Android auto mode (autoNormalize: false): preserves aspect ratio
      // while routing data: URIs through blob preparation for Chromium size enforcement.
      final windowsAutoBridge = _FakeWebBridge(autoNormalize: false);
      final windowsController = WebMediaSessionController(
        bridge: windowsAutoBridge,
        clock: () => clockNow,
      );
      await windowsController.initialize(
        config: const MediaSessionConfig(),
        callbacks: buildCallbacks(),
      );

      await windowsController.updateItem(
        MediaItem<Object?>(
          id: 'data-win',
          title: 'Horizon Windows',
          artwork: MediaArtwork('data:image/png;base64,AAAA'),
        ),
      );
      expect(
        windowsAutoBridge.fetchedUrls,
        <String>['data:image/png;base64,AAAA'],
      );
      expect(windowsAutoBridge.lastNormalizeSquare, isFalse);
      expect(windowsAutoBridge.lastArtworkSrc, 'blob:fetched/1');
      expect(windowsAutoBridge.lastArtworkSizes, isNull);

      final fallbackBridge = _FakeWebBridge(
        autoNormalize: false,
        onFetchArtworkBlobUrl: (_, __) async => null,
      );
      final fallbackController = WebMediaSessionController(
        bridge: fallbackBridge,
        clock: () => clockNow,
      );
      await fallbackController.initialize(
        config: const MediaSessionConfig(),
        callbacks: buildCallbacks(),
      );
      await fallbackController.updateItem(
        MediaItem<Object?>(
          id: 'data-fallback',
          title: 'Horizon Data Fallback',
          artwork: MediaArtwork('data:image/png;base64,AAAA'),
        ),
      );
      expect(fallbackBridge.lastArtworkSrc, 'data:image/png;base64,AAAA');
      await fallbackController.dispose();

      await windowsController.updateItem(
        MediaItem<Object?>(
          id: 'bytes-win',
          title: 'Raw Rect Windows',
          artwork: MediaArtwork(Uint8List.fromList(<int>[0x89, 0x50, 0x4e, 0x47])),
        ),
      );
      expect(windowsAutoBridge.lastNormalizeSquare, isFalse);
      expect(windowsAutoBridge.lastArtworkSizes, isNull);

      // Explicit webNormalizeArtworkSquare: true forces 1:1 even on Windows.
      await windowsController.initialize(
        config: const MediaSessionConfig(webNormalizeArtworkSquare: true),
        callbacks: buildCallbacks(),
      );
      await windowsController.updateItem(
        MediaItem<Object?>(
          id: 'bytes-win-forced',
          title: 'Raw Square Forced',
          artwork: MediaArtwork(Uint8List.fromList(<int>[0x89, 0x50, 0x4e, 0x47])),
        ),
      );
      expect(windowsAutoBridge.lastNormalizeSquare, isTrue);
      expect(windowsAutoBridge.lastArtworkSizes, '128x128');

      await linuxController.dispose();
      await windowsController.dispose();
    });
  });
}
