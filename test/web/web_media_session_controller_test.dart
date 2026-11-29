import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_session/media_session.dart';
import 'package:media_session/src/web/web_media_session_controller.dart';

class _FakeWebBridge implements WebMediaSessionBridge {
  _FakeWebBridge({this.supported = true});

  final bool supported;
  final List<String> ops = <String>[];
  final Map<String, WebMediaActionHandler?> handlers =
      <String, WebMediaActionHandler?>{};
  final List<String> createdBlobs = <String>[];
  final List<String> revokedBlobs = <String>[];

  String? lastTitle;
  String? lastArtist;
  String? lastArtworkSrc;
  String? lastArtworkMimeType;
  String? lastPlaybackState;
  ({double duration, double rate, double position})? lastPositionState;
  int clearMetadataCount = 0;
  int clearPositionCount = 0;
  int _nextBlobId = 1;

  @override
  bool get isSupported => supported;

  @override
  void setMetadata({
    required String title,
    String? artist,
    String? artworkSrc,
    String? artworkMimeType,
  }) {
    ops.add('setMetadata');
    lastTitle = title;
    lastArtist = artist;
    lastArtworkSrc = artworkSrc;
    lastArtworkMimeType = artworkMimeType;
  }

  @override
  void clearMetadata() {
    ops.add('clearMetadata');
    clearMetadataCount++;
    lastTitle = null;
    lastArtist = null;
    lastArtworkSrc = null;
    lastArtworkMimeType = null;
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
    final url = 'blob:fake/${_nextBlobId++}:${mimeType ?? 'unknown'}';
    ops.add('createBlob:$url');
    createdBlobs.add(url);
    return url;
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
  });
}
