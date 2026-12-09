import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_session/media_session.dart';
import 'package:media_session_example/demo_audio_engine.dart';
import 'package:media_session_example/demo_media_factory.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'MediaSession<T> exercises native lifecycle, artworks, state matrix, audio focus, and rapid switching',
    (WidgetTester tester) async {
      final session = MediaSession<ExampleTrack>();
      final originalSink = MediaSession.onLog;
      final originalLogLevel = MediaSession.logLevel;
      final capturedLogs = <String>[];

      addTearDown(() async {
        MediaSession.onLog = originalSink;
        await MediaSession.setLogLevel(originalLogLevel);
        await session.dispose();
      });

      MediaSession.onLog = (level, message) {
        capturedLogs.add('${level.name}:$message');
      };

      final delegate = MediaSessionDelegate<ExampleTrack>.callbacks(
        onPlay: (_) {},
        onPause: (_) {},
        onStop: (_) {},
        onSkipToNext: (_) {},
        onSkipToPrevious: (_) {},
        onSeek: (_, _) {},
        onSeekForward: (_) {},
        onSeekBackward: (_) {},
        onToggleLike: (_) {},
        onSetRepeatMode: (_) {},
        onSetShuffle: (_) {},
        onSetSpeed: (_) {},
        onInterruption: (_) {},
        onBecomingNoisy: () {},
      );

      await session.initialize(
        delegate: delegate,
        config: const MediaSessionConfig(
          androidNotificationChannelId: 'dev.chomusuke.media_session.it',
          androidNotificationChannelName: 'Integration Test',
          maxNotificationActions: 4,
          audioFocus: AudioFocusConfig(
            category: AudioFocusCategory.music,
            duckBehavior: AudioFocusDuckBehavior.duckOthers,
            autoPauseOnBecomingNoisy: true,
            pauseOthersOnPlay: true,
          ),
          logLevel: MediaSessionLogLevel.debug,
        ),
      );
      expect(session.isInitialized, isTrue);

      await MediaSession.setLogLevel(MediaSessionLogLevel.verbose);
      expect(MediaSession.logLevel, MediaSessionLogLevel.verbose);

      final pngBytes = buildDemoPngBytes(
        width: 96,
        height: 96,
        topColor: const (36, 98, 224),
        bottomColor: const (18, 214, 178),
        emblemColor: const (255, 255, 255),
      );
      final widescreenPngBytes = buildDemoPngBytes(
        width: 160,
        height: 90,
        topColor: const (216, 74, 114),
        bottomColor: const (244, 158, 66),
        emblemColor: const (255, 248, 240),
      );
      final dataUri =
          'data:image/png;base64,${base64Encode(widescreenPngBytes)}';

      final tracks = buildDemoTracks();
      final bytesTrack = tracks[0];
      final bytesItem = MediaItem<ExampleTrack>(
        id: 'it-bytes-1',
        title: 'Integration PNG Track',
        subtitle: 'Runner',
        duration: const Duration(seconds: 90),
        artwork: MediaArtwork(pngBytes, mimeType: 'image/png'),
        data: bytesTrack,
      );
      final dataUriItem = MediaItem<ExampleTrack>(
        id: 'it-data-2',
        title: 'Integration Data URI Track',
        subtitle: 'Tachyon',
        duration: const Duration(seconds: 120),
        artwork: MediaArtwork(dataUri),
        data: tracks[1],
      );
      final liveItem = MediaItem<ExampleTrack>(
        id: 'it-live-3',
        title: 'Integration Live Stream',
        subtitle: 'Live FM',
        data: tracks[2],
      );

      await session.updateItem(bytesItem);
      expect(session.currentItem?.id, 'it-bytes-1');
      expect(session.currentItem?.data?.bpm, bytesTrack.bpm);

      final granted = await session.requestAudioFocus();
      if (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.linux) {
        expect(granted, isTrue);
      }

      const fullActions = <MediaAction>{
        MediaAction.play,
        MediaAction.pause,
        MediaAction.stop,
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
        MediaAction.skipToNext,
        MediaAction.skipToPrevious,
        MediaAction.toggleLike,
        MediaAction.setRepeatMode,
        MediaAction.setShuffle,
        MediaAction.setSpeed,
      };

      for (final processingState in <MediaProcessingState>[
        MediaProcessingState.loading,
        MediaProcessingState.buffering,
        MediaProcessingState.ready,
        MediaProcessingState.completed,
        MediaProcessingState.error,
        MediaProcessingState.idle,
      ]) {
        await session.updatePlaybackState(
          MediaPlaybackState(
            playing: processingState == MediaProcessingState.ready,
            processingState: processingState,
            position: const Duration(seconds: 15),
            bufferedPosition: const Duration(seconds: 40),
            speed: processingState == MediaProcessingState.ready ? 1.25 : 1.0,
            isLiked: processingState == MediaProcessingState.ready,
            repeatMode: MediaRepeatMode.one,
            shuffleEnabled: processingState == MediaProcessingState.ready,
            enabledActions: fullActions,
            canGoNext: true,
            canGoPrevious: true,
          ),
        );
        expect(session.playbackState.processingState, processingState);
      }

      await session.updatePosition(
        const Duration(seconds: 45),
        bufferedPosition: const Duration(seconds: 75),
        isSeek: true,
      );
      expect(session.playbackState.position, const Duration(seconds: 45));

      for (final mode in MediaRepeatMode.values) {
        await session.updatePlaybackState(
          session.playbackState.copyWith(
            playing: false,
            processingState: MediaProcessingState.ready,
            repeatMode: mode,
            shuffleEnabled: mode == MediaRepeatMode.all,
            speed: mode == MediaRepeatMode.one ? 1.5 : 0.75,
            isLiked: mode != MediaRepeatMode.off,
          ),
        );
        expect(session.playbackState.repeatMode, mode);
      }

      // Live item must flag state as live and strip seek/skip actions.
      await session.updateItem(liveItem);
      await session.updatePlaybackState(
        const MediaPlaybackState(
          playing: true,
          processingState: MediaProcessingState.ready,
          position: Duration(seconds: 12),
          enabledActions: fullActions,
          canGoNext: false,
          canGoPrevious: false,
        ),
      );
      expect(session.playbackState.isLive, isTrue);
      expect(
        session.playbackState.enabledActions,
        isNot(contains(MediaAction.seek)),
      );

      // Rapidly cycle items to exercise async artwork cancellation/replacement.
      final rapidItems = <MediaItem<ExampleTrack>>[
        bytesItem,
        dataUriItem,
        bytesItem.copyWith(id: 'rapid-a', title: 'Rapid A'),
        MediaItem<ExampleTrack>(
          id: 'rapid-b-no-art',
          title: 'Rapid B',
          duration: const Duration(seconds: 30),
          data: tracks[0],
        ),
        dataUriItem.copyWith(id: 'rapid-c', title: 'Rapid C'),
      ];
      for (final item in rapidItems) {
        await session.updateItem(item);
      }
      expect(session.currentItem?.id, 'rapid-c');

      await session.updateItem(null);
      expect(session.currentItem, isNull);

      await session.abandonAudioFocus();
      await session.dispose();
      await session.dispose(); // Idempotent second dispose
      expect(session.isDisposed, isTrue);
      expect(capturedLogs, isNotEmpty);
    },
  );

  testWidgets(
    'MediaSession integrates end-to-end with MiniaudioDemoEngine playback',
    (WidgetTester tester) async {
      final tracks = buildDemoTracks();
      final engine = MiniaudioDemoEngine();
      final session = MediaSession<ExampleTrack>();
      final actionsHandled = <String>[];

      addTearDown(() async {
        await session.dispose();
        await engine.disposeEngine();
      });

      final delegate = MediaSessionDelegate<ExampleTrack>.callbacks(
        onPlay: (_) async {
          actionsHandled.add('play');
          await engine.play();
        },
        onPause: (_) async {
          actionsHandled.add('pause');
          await engine.pause();
        },
        onStop: (_) async {
          actionsHandled.add('stop');
          await engine.stop();
        },
        onSkipToNext: (_) async {
          actionsHandled.add('next');
          await engine.next();
        },
        onSkipToPrevious: (_) async {
          actionsHandled.add('prev');
          await engine.previous();
        },
        onSeek: (pos, _) async {
          actionsHandled.add('seek:${pos.inMilliseconds}');
          await engine.seek(pos);
        },
      );

      await engine.initialize(tracks);
      await session.initialize(
        delegate: delegate,
        config: const MediaSessionConfig(
          androidNotificationChannelId: 'dev.chomusuke.media_session.e2e',
          androidNotificationChannelName: 'Engine E2E',
          logLevel: MediaSessionLogLevel.info,
        ),
      );

      Future<void> syncFromEngine({bool isSeek = false}) async {
        final track = engine.currentTrack;
        await session.updateItem(track?.toMediaItem());
        await session.updatePlaybackState(
          MediaPlaybackState(
            playing: engine.isPlaying,
            processingState: engine.isBuffering
                ? MediaProcessingState.buffering
                : MediaProcessingState.ready,
            position: engine.position,
            speed: engine.speed,
            isLive: track?.isLiveStream ?? false,
            repeatMode: engine.repeatMode,
            shuffleEnabled: engine.isShuffled,
            canGoNext: engine.currentIndex < engine.tracks.length - 1,
            canGoPrevious: engine.currentIndex > 0,
            enabledActions: const <MediaAction>{
              MediaAction.play,
              MediaAction.pause,
              MediaAction.stop,
              MediaAction.seek,
              MediaAction.skipToNext,
              MediaAction.skipToPrevious,
              MediaAction.setRepeatMode,
              MediaAction.setShuffle,
              MediaAction.setSpeed,
            },
          ),
          isSeek: isSeek,
        );
      }

      await session.requestAudioFocus();
      await engine.play(index: 0);
      await tester.pump(const Duration(milliseconds: 150));
      await syncFromEngine();
      expect(session.currentItem?.id, tracks[0].id);
      expect(engine.errorMessage, isNull);

      await engine.seek(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 100));
      await syncFromEngine(isSeek: true);
      expect(session.playbackState.position.inSeconds, greaterThanOrEqualTo(2));

      await engine.next();
      await tester.pump(const Duration(milliseconds: 150));
      await syncFromEngine();
      expect(engine.currentIndex, 1);
      expect(session.currentItem?.id, tracks[1].id);

      await engine.setRepeatMode(MediaRepeatMode.all);
      await engine.setShuffle(true);
      await engine.setSpeed(1.25);
      await engine.setDucking(true);
      await tester.pump(const Duration(milliseconds: 50));
      await syncFromEngine();
      expect(session.playbackState.repeatMode, MediaRepeatMode.all);
      expect(session.playbackState.shuffleEnabled, isTrue);

      await engine.setDucking(false);
      await engine.pause();
      await tester.pump(const Duration(milliseconds: 50));
      await syncFromEngine();

      await engine.stop();
      await syncFromEngine();
      await session.abandonAudioFocus();
      expect(actionsHandled, isEmpty);
    },
  );
}
