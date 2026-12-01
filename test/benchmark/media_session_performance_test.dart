@TestOn('linux')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_session/media_session.dart';
import 'package:media_session/src/linux/mpris_artwork_normalizer_io.dart';
import 'package:media_session/src/logging/media_session_logger.dart';
import 'package:media_session/src/pigeon_mapper.dart';
import 'package:media_session/src/web/web_media_session_controller.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _BenchPlatform extends MediaSessionPlatform with MockPlatformInterfaceMixin {
  int itemUpdates = 0;
  int stateUpdates = 0;

  @override
  Future<void> initialize({
    required MediaSessionConfig config,
    required MediaSessionPlatformCallbacks callbacks,
  }) async {}

  @override
  Future<void> setLogLevel(MediaSessionLogLevel level) async {}

  @override
  Future<void> updateItem(MediaItem<Object?>? item) async {
    itemUpdates++;
  }

  @override
  Future<void> updatePlaybackState(
    MediaPlaybackState state, {
    bool isSeek = false,
    ResolvedNotificationActions? resolvedActions,
  }) async {
    stateUpdates++;
  }

  @override
  Future<bool> requestAudioFocus() async => true;

  @override
  Future<void> abandonAudioFocus() async {}

  @override
  Future<void> dispose() async {}
}

class _BenchWebBridge implements WebMediaSessionBridge {
  int setActionCalls = 0;
  int blobCreateCalls = 0;
  int blobRevokeCalls = 0;
  final Map<String, WebMediaActionHandler?> _handlers =
      <String, WebMediaActionHandler?>{};
  int _nextBlob = 1;

  @override
  bool get isSupported => true;

  @override
  bool get isCrossOriginIsolated => false;

  @override
  bool get shouldAutoNormalizeSquareArtwork => false;

  @override
  void setMetadata({
    required String title,
    String? artist,
    String? artworkSrc,
    String? artworkMimeType,
    String? artworkSizes,
  }) {}

  @override
  void clearMetadata() {}

  @override
  void setPlaybackState(String state) {}

  @override
  void setPositionState({
    required double durationSeconds,
    required double playbackRate,
    required double positionSeconds,
  }) {}

  @override
  void clearPositionState() {}

  @override
  void setActionHandler(String action, WebMediaActionHandler? handler) {
    setActionCalls++;
    if (handler == null) {
      _handlers.remove(action);
    } else {
      _handlers[action] = handler;
    }
  }

  @override
  String createBlobUrl(Uint8List bytes, {String? mimeType}) {
    blobCreateCalls++;
    return 'blob:bench/${_nextBlob++}';
  }

  @override
  Future<WebFetchedArtworkBlob?> prepareByteArtwork(
    Uint8List bytes, {
    String? mimeType,
    required bool normalizeSquare,
  }) async {
    blobCreateCalls++;
    return (
      blobUrl: 'blob:bench/${_nextBlob++}',
      mimeType: mimeType,
      sizes: null,
    );
  }

  @override
  Future<WebFetchedArtworkBlob?> fetchArtworkBlobUrl(
    String url, {
    required bool normalizeSquare,
  }) async =>
      null;

  @override
  void revokeBlobUrl(String url) {
    blobRevokeCalls++;
  }
}

Uint8List _makeSolidPng(int width, int height) {
  final rgba = Uint8List(width * height * 4);
  for (var i = 0; i < rgba.length; i += 4) {
    rgba[i] = 30;
    rgba[i + 1] = 144;
    rgba[i + 2] = 255;
    rgba[i + 3] = 255;
  }
  return MprisArtworkNormalizer.encodeRgbaToPng(rgba, width, height);
}

void _logBench(String line) {
  // ignore: avoid_print
  print('[BENCH] $line');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Performance benchmarks (Dart core, Linux MPRIS2, Web controller)', () {
    late MediaSessionPlatform previousPlatform;
    late MediaSessionLogLevel previousLevel;
    late MediaSessionLogCallback? previousOnLog;

    setUp(() {
      previousPlatform = MediaSessionPlatform.instance;
      previousLevel = MediaSessionLogger.level;
      previousOnLog = MediaSessionLogger.onLog;
      MediaSessionLogger.level = MediaSessionLogLevel.error;
      MediaSessionLogger.onLog = null;
    });

    tearDown(() {
      MediaSessionPlatform.instance = previousPlatform;
      MediaSessionLogger.level = previousLevel;
      MediaSessionLogger.onLog = previousOnLog;
    });

    test('Dart core hot paths: dedup ticks, 512KB artwork, action resolver, Pigeon mapper, logger',
        () async {
      final platform = _BenchPlatform();
      MediaSessionPlatform.instance = platform;

      var now = DateTime.utc(2026, 11, 30, 12, 0, 0);
      final session = MediaSession<int>(clock: () => now);
      await session.initialize(
        delegate: MediaSessionDelegate<int>.callbacks(
          onPlay: (_) {},
          onPause: (_) {},
          onStop: (_) {},
          onSkipToNext: (_) {},
          onSkipToPrevious: (_) {},
          onSeek: (_, __) {},
          onToggleLike: (_) {},
          onSetRepeatMode: (_) {},
          onSetShuffle: (_) {},
        ),
        config: const MediaSessionConfig(
          notificationActions: <MediaAction>[
            MediaAction.toggleLike,
            MediaAction.skipToPrevious,
            MediaAction.play,
            MediaAction.pause,
            MediaAction.skipToNext,
            MediaAction.setRepeatMode,
          ],
          maxNotificationActions: 5,
        ),
      );

      final bigBytes = Uint8List(512 * 1024);
      for (var i = 0; i < bigBytes.length; i++) {
        bigBytes[i] = i & 0xFF;
      }
      final bigArtwork = MediaArtwork(bigBytes, mimeType: 'image/png');
      final item = MediaItem<int>(
        id: 'track-512k',
        title: 'Bench Track',
        subtitle: 'Bench Artist',
        duration: const Duration(minutes: 4),
        artwork: bigArtwork,
        data: 1,
      );
      await session.updateItem(item);
      expect(platform.itemUpdates, 1);

      const baseState = MediaPlaybackState(
        playing: true,
        processingState: MediaProcessingState.ready,
        position: Duration(seconds: 10),
        speed: 1.0,
        canGoNext: true,
        canGoPrevious: true,
        enabledActions: <MediaAction>{
          MediaAction.play,
          MediaAction.pause,
          MediaAction.stop,
          MediaAction.seek,
          MediaAction.skipToNext,
          MediaAction.skipToPrevious,
          MediaAction.toggleLike,
          MediaAction.setRepeatMode,
          MediaAction.setShuffle,
        },
      );
      await session.updatePlaybackState(baseState);
      expect(platform.stateUpdates, 1);

      // Warmup.
      for (var i = 0; i < 200; i++) {
        now = now.add(const Duration(milliseconds: 10));
        await session.updatePosition(
          Duration(seconds: 10, milliseconds: (i + 1) * 10),
        );
      }

      // 1. 10,000 drift-deduplicated updatePosition() ticks.
      final posSw = Stopwatch()..start();
      final baseOffsetMs = 200 * 10;
      for (var i = 0; i < 10000; i++) {
        now = now.add(const Duration(milliseconds: 10));
        await session.updatePosition(
          Duration(seconds: 10, milliseconds: baseOffsetMs + (i + 1) * 10),
        );
      }
      posSw.stop();
      expect(platform.stateUpdates, 1);
      _logBench(
        'dart_core.updatePosition_dedup_10k: total=${posSw.elapsedMicroseconds}us '
        'avg=${(posSw.elapsedMicroseconds / 10000).toStringAsFixed(3)}us/op',
      );

      // 2. 10,000 unchanged updateItem() calls carrying 512 KB artwork.
      final freshEqualItem = MediaItem<int>(
        id: 'track-512k',
        title: 'Bench Track',
        subtitle: 'Bench Artist',
        duration: const Duration(minutes: 4),
        artwork: bigArtwork,
        data: 2,
      );
      final itemSw = Stopwatch()..start();
      for (var i = 0; i < 10000; i++) {
        await session.updateItem(i.isEven ? item : freshEqualItem);
      }
      itemSw.stop();
      expect(platform.itemUpdates, 1);
      _logBench(
        'dart_core.updateItem_dedup_512kb_10k: total=${itemSw.elapsedMicroseconds}us '
        'avg=${(itemSw.elapsedMicroseconds / 10000).toStringAsFixed(3)}us/op',
      );

      // 2b. Fast O(1) inequality rejection via sampled hash on two distinct 512 KB wrappers.
      final otherBytes = Uint8List.fromList(bigBytes)..[bigBytes.length ~/ 2] ^= 1;
      final otherArtwork = MediaArtwork(otherBytes, mimeType: 'image/png');
      var eqSink = false;
      final artEqSw = Stopwatch()..start();
      for (var i = 0; i < 50000; i++) {
        eqSink ^= (bigArtwork == otherArtwork);
      }
      artEqSw.stop();
      expect(eqSink, isFalse);
      _logBench(
        'dart_core.artwork_mismatch_512kb_50k: total=${artEqSw.elapsedMicroseconds}us '
        'avg=${(artEqSw.elapsedMicroseconds / 50000).toStringAsFixed(3)}us/op',
      );

      // 3. 20,000 MediaNotificationActionResolver.resolve calls.
      const configuredOrder = <MediaAction>[
        MediaAction.toggleLike,
        MediaAction.skipToPrevious,
        MediaAction.play,
        MediaAction.pause,
        MediaAction.skipToNext,
        MediaAction.setRepeatMode,
      ];
      var resolvedCount = 0;
      for (var i = 0; i < 500; i++) {
        resolvedCount += MediaNotificationActionResolver.resolve(
          state: baseState,
          configuredOrder: configuredOrder,
          maxSlots: 5,
        ).primary.length;
      }
      final resolverSw = Stopwatch()..start();
      for (var i = 0; i < 20000; i++) {
        final r = MediaNotificationActionResolver.resolve(
          state: baseState,
          configuredOrder: configuredOrder,
          maxSlots: 5,
        );
        resolvedCount += r.primary.length;
      }
      resolverSw.stop();
      expect(resolvedCount, 20500 * 5);
      _logBench(
        'dart_core.action_resolver_20k: total=${resolverSw.elapsedMicroseconds}us '
        'avg=${(resolverSw.elapsedMicroseconds / 20000).toStringAsFixed(3)}us/op',
      );

      // 4. 20,000 PigeonMapper.toWirePlaybackState conversions.
      final resolved = MediaNotificationActionResolver.resolve(
        state: baseState,
        configuredOrder: configuredOrder,
        maxSlots: 5,
      );
      var wirePosSum = 0;
      final wireSw = Stopwatch()..start();
      for (var i = 0; i < 20000; i++) {
        final wire = PigeonMapper.toWirePlaybackState(
          baseState,
          fallbackNow: now,
          resolvedActions: resolved,
        );
        wirePosSum += wire.positionMs;
      }
      wireSw.stop();
      expect(wirePosSum, greaterThan(0));
      _logBench(
        'dart_core.pigeon_to_wire_state_20k: total=${wireSw.elapsedMicroseconds}us '
        'avg=${(wireSw.elapsedMicroseconds / 20000).toStringAsFixed(3)}us/op',
      );

      // 5. 100,000 disabled logger short-circuit calls.
      var sink = 0;
      final logSw = Stopwatch()..start();
      for (var i = 0; i < 100000; i++) {
        if (MediaSessionLogger.isEnabled(MediaSessionLogLevel.verbose)) {
          MediaSessionLogger.verbose('tick $i', tag: 'bench');
          sink++;
        }
      }
      logSw.stop();
      expect(sink, 0);
      _logBench(
        'dart_core.logger_disabled_100k: total=${logSw.elapsedMicroseconds}us '
        'avg=${(logSw.elapsedMicroseconds / 100000).toStringAsFixed(4)}us/op',
      );

      await session.dispose();
    });

    test('Linux MPRIS2 burst coalescing & artwork normalizer cold vs LRU warm',
        () async {
      final tempRoot = await Directory.systemTemp.createTemp('mpris_bench_');
      final cacheDir = Directory('${tempRoot.path}/cache')..createSync();
      final srcDir = Directory('${tempRoot.path}/src')..createSync();
      MprisArtworkNormalizer.cacheDirectoryOverride = cacheDir;

      var now = DateTime.utc(2026, 11, 30, 12, 0, 0);
      final normalizer = MprisArtworkNormalizer();
      final linux = MediaSessionLinux(
        clientFactory: () => throw const SocketException('Bench offline D-Bus'),
        clock: () => now,
        metadataDebounce: const Duration(milliseconds: 40),
        stateCoalesce: const Duration(milliseconds: 12),
        artworkNormalizer: normalizer,
      );

      try {
        await linux.initialize(
          config: const MediaSessionConfig(
            linuxMprisBusName: 'org.mpris.MediaPlayer2.bench',
            linuxDesktopEntry: 'tachyon',
          ),
          callbacks: MediaSessionPlatformCallbacks(
            onAction: (_) {},
            onSeek: (_) {},
            onSetRepeatMode: (_) {},
            onSetShuffle: (_) {},
            onSetSpeed: (_) {},
            onInterruption: (_) {},
            onBecomingNoisy: () {},
            onShowUiRequested: () {},
            onTaskRemoved: () {},
          ),
        );

        // 1. Burst coalescing: 2,000 state updates + 200 track swaps before flush.
        final burstSw = Stopwatch()..start();
        for (var i = 0; i < 200; i++) {
          await linux.updateItem(
            MediaItem<Object?>(
              id: 'burst-$i',
              title: 'Track $i',
              duration: const Duration(minutes: 3),
            ),
          );
          for (var j = 0; j < 10; j++) {
            await linux.updatePlaybackState(
              MediaPlaybackState(
                playing: true,
                processingState: MediaProcessingState.ready,
                position: Duration(milliseconds: (i * 10 + j) * 20),
                positionUpdatedAt: now,
                canGoNext: true,
                canGoPrevious: i > 0,
              ),
            );
          }
        }
        burstSw.stop();
        await linux.flushPendingSignalsForTest();
        expect(linux.debugEmittedSignalCount, lessThanOrEqualTo(5));
        _logBench(
          'linux.burst_coalesce_2200_ops: enqueue=${burstSw.elapsedMicroseconds}us '
          'emitted_signals=${linux.debugEmittedSignalCount}',
        );

        // 2. MprisArtworkNormalizer.keyForArtwork cached Expando hit vs uncached raw.
        final payload512k = Uint8List(512 * 1024);
        for (var i = 0; i < payload512k.length; i++) {
          payload512k[i] = (i * 13) & 0xFF;
        }
        final cachedArtwork = MediaArtwork(payload512k);
        // Seed Expando once (simulating initial track metadata compute).
        final seededKey = MprisArtworkNormalizer.keyForArtwork(cachedArtwork);
        expect(seededKey, startsWith('sq:bytes:'));

        final keyWarmSw = Stopwatch()..start();
        for (var i = 0; i < 5000; i++) {
          final k = MprisArtworkNormalizer.keyForArtwork(cachedArtwork);
          if (k.isEmpty) fail('unexpected empty key');
        }
        keyWarmSw.stop();
        _logBench(
          'linux.artwork_key_cached_512kb_5k: total=${keyWarmSw.elapsedMicroseconds}us '
          'avg=${(keyWarmSw.elapsedMicroseconds / 5000).toStringAsFixed(3)}us/op',
        );

        // 3. Cold rectangular 320x180 PNG -> 180x180 normalize + warm LRU hits.
        final wideFile = File('${srcDir.path}/wide_320x180.png');
        await wideFile.writeAsBytes(_makeSolidPng(320, 180));
        final fileArtwork = MediaArtwork(wideFile.path);

        final coldSw = Stopwatch()..start();
        final normalizedUri = await normalizer.prepare(
          fileArtwork,
          normalizeSquare: true,
        );
        coldSw.stop();
        expect(normalizedUri, isNotNull);
        expect(normalizedUri, isNot(Uri.file(wideFile.path).toString()));

        final lruSw = Stopwatch()..start();
        for (var i = 0; i < 1000; i++) {
          final hit = await normalizer.prepare(
            fileArtwork,
            normalizeSquare: true,
          );
          if (hit == null) fail('unexpected cache miss');
        }
        lruSw.stop();
        _logBench(
          'linux.artwork_normalize_cold_320x180: ${coldSw.elapsedMicroseconds}us '
          '| lru_warm_1k: total=${lruSw.elapsedMicroseconds}us '
          'avg=${(lruSw.elapsedMicroseconds / 1000).toStringAsFixed(3)}us/op',
        );
      } finally {
        await linux.dispose();
        MprisArtworkNormalizer.cacheDirectoryOverride = null;
        if (await tempRoot.exists()) {
          await tempRoot.delete(recursive: true);
        }
      }
    });

    test('Web controller action diffing & Blob reuse throughput (10k state + 1k item)',
        () async {
      final bridge = _BenchWebBridge();
      var now = DateTime.utc(2026, 11, 30, 12, 0, 0);
      final controller = WebMediaSessionController(
        bridge: bridge,
        clock: () => now,
      );

      await controller.initialize(
        config: const MediaSessionConfig(),
        callbacks: MediaSessionPlatformCallbacks(
          onAction: (_) {},
          onSeek: (_) {},
          onSetRepeatMode: (_) {},
          onSetShuffle: (_) {},
          onSetSpeed: (_) {},
          onInterruption: (_) {},
          onBecomingNoisy: () {},
          onShowUiRequested: () {},
          onTaskRemoved: () {},
        ),
      );

      final art = MediaArtwork(
        Uint8List.fromList(const <int>[0x89, 0x50, 0x4e, 0x47, 1, 2, 3, 4]),
        mimeType: 'image/png',
      );
      await controller.updateItem(
        MediaItem<Object?>(
          id: 'web-bench-1',
          title: 'Web Bench',
          duration: const Duration(minutes: 3),
          artwork: art,
        ),
      );

      const steadyState = MediaPlaybackState(
        playing: true,
        processingState: MediaProcessingState.ready,
        position: Duration(seconds: 15),
        canGoNext: true,
        canGoPrevious: true,
        enabledActions: <MediaAction>{
          MediaAction.play,
          MediaAction.pause,
          MediaAction.stop,
          MediaAction.seek,
          MediaAction.skipToNext,
          MediaAction.skipToPrevious,
        },
      );
      await controller.updatePlaybackState(steadyState);
      final initialActionCalls = bridge.setActionCalls;
      expect(initialActionCalls, 6);

      final stateSw = Stopwatch()..start();
      for (var i = 0; i < 10000; i++) {
        await controller.updatePlaybackState(
          steadyState.copyWith(
            position: Duration(seconds: 15, milliseconds: i),
            positionUpdatedAt: now,
          ),
        );
      }
      stateSw.stop();
      expect(bridge.setActionCalls, initialActionCalls);
      _logBench(
        'web_ctrl.updatePlaybackState_steady_10k: total=${stateSw.elapsedMicroseconds}us '
        'avg=${(stateSw.elapsedMicroseconds / 10000).toStringAsFixed(3)}us/op '
        'action_calls_delta=${bridge.setActionCalls - initialActionCalls}',
      );

      final itemSw = Stopwatch()..start();
      for (var i = 0; i < 1000; i++) {
        await controller.updateItem(
          MediaItem<Object?>(
            id: 'web-bench-1',
            title: 'Web Bench #$i',
            duration: const Duration(minutes: 3),
            artwork: art,
          ),
        );
      }
      itemSw.stop();
      expect(bridge.blobCreateCalls, 1);
      expect(bridge.blobRevokeCalls, 0);
      _logBench(
        'web_ctrl.updateItem_blob_reuse_1k: total=${itemSw.elapsedMicroseconds}us '
        'avg=${(itemSw.elapsedMicroseconds / 1000).toStringAsFixed(3)}us/op '
        'blobs_created=${bridge.blobCreateCalls}',
      );

      await controller.dispose();
    });
  });
}
