import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_session/media_session.dart';
import 'package:media_session/media_session_pigeon.dart';
import 'package:media_session/src/logging/media_session_logger.dart';
import 'package:media_session/src/messages.g.dart';

class _FakeMediaSessionHostApi extends MediaSessionHostApi {
  WireSessionConfig? lastConfig;
  final List<WireLogLevel> logLevels = <WireLogLevel>[];
  final List<WireMediaItem?> items = <WireMediaItem?>[];
  final List<WirePlaybackState> states = <WirePlaybackState>[];
  int requestAudioFocusCalls = 0;
  int abandonAudioFocusCalls = 0;
  int disposeSessionCalls = 0;

  bool audioFocusGrantResult = true;
  bool throwOnDispose = false;

  @override
  Future<void> initialize(WireSessionConfig config) async {
    lastConfig = config;
  }

  @override
  Future<void> setLogLevel(WireLogLevel level) async {
    logLevels.add(level);
  }

  @override
  Future<void> updateItem(WireMediaItem? item) async {
    items.add(item);
  }

  @override
  Future<void> updatePlaybackState(WirePlaybackState state) async {
    states.add(state);
  }

  @override
  Future<bool> requestAudioFocus() async {
    requestAudioFocusCalls++;
    return audioFocusGrantResult;
  }

  @override
  Future<void> abandonAudioFocus() async {
    abandonAudioFocusCalls++;
  }

  @override
  Future<void> disposeSession() async {
    disposeSessionCalls++;
    if (throwOnDispose) {
      throw StateError('Simulated native dispose failure');
    }
  }
}

void main() {
  final initialLevel = MediaSessionLogger.level;
  final initialSink = MediaSessionLogger.onLog;

  tearDown(() {
    MediaSessionLogger.level = initialLevel;
    MediaSessionLogger.onLog = initialSink;
  });

  group('MediaSessionPigeon bridge contract', () {
    test('serializes outgoing items with PNG bytes, resolved slots, and focus results',
        () async {
      final fakeHost = _FakeMediaSessionHostApi();
      final platform = MediaSessionPigeon(
        hostApi: fakeHost,
        registerFlutterApi: false,
      );

      MediaSessionLogger.level = MediaSessionLogLevel.info;
      await platform.initialize(
        config: const MediaSessionConfig(
          androidNotificationChannelId: 'chan.darwin',
          androidNotificationChannelName: 'Darwin Test',
          maxNotificationActions: 4,
          audioFocus: AudioFocusConfig(
            category: AudioFocusCategory.speech,
            duckBehavior: AudioFocusDuckBehavior.pauseWhenDucked,
            autoPauseOnBecomingNoisy: false,
            pauseOthersOnPlay: false,
          ),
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

      expect(fakeHost.lastConfig?.androidNotificationChannelId, 'chan.darwin');
      expect(fakeHost.lastConfig?.logLevel, WireLogLevel.info);
      expect(
        fakeHost.lastConfig?.audioFocus.category,
        WireAudioFocusCategory.speech,
      );
      expect(
        fakeHost.lastConfig?.audioFocus.duckBehavior,
        WireAudioFocusDuckBehavior.pauseWhenDucked,
      );
      expect(fakeHost.lastConfig?.audioFocus.autoPauseOnBecomingNoisy, isFalse);
      expect(fakeHost.lastConfig?.audioFocus.pauseOthersOnPlay, isFalse);

      await platform.setLogLevel(MediaSessionLogLevel.verbose);
      expect(fakeHost.logLevels, <WireLogLevel>[WireLogLevel.verbose]);

      final pngBytes = Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 1, 2]);
      await platform.updateItem(
        MediaItem<String>(
          id: 'pigeon-track-1',
          title: 'Wire Track',
          subtitle: 'Wire Artist',
          duration: const Duration(seconds: 95),
          artwork: MediaArtwork(pngBytes, mimeType: 'image/png'),
          data: 'ignore-me-across-wire',
        ),
      );
      await platform.updateItem(null);

      expect(fakeHost.items, hasLength(2));
      expect(fakeHost.items.first?.id, 'pigeon-track-1');
      expect(fakeHost.items.first?.artworkBytes, pngBytes);
      expect(fakeHost.items.first?.artworkMimeType, 'image/png');
      expect(fakeHost.items.last, isNull);

      const resolved = ResolvedNotificationActions(
        primary: <MediaAction>[
          MediaAction.toggleLike,
          MediaAction.pause,
          MediaAction.skipToNext,
        ],
        overflow: <MediaAction>[
          MediaAction.setRepeatMode,
          MediaAction.setShuffle,
        ],
      );
      await platform.updatePlaybackState(
        const MediaPlaybackState(
          playing: true,
          processingState: MediaProcessingState.ready,
          position: Duration(seconds: 30),
          bufferedPosition: Duration(seconds: 45),
          speed: 1.25,
          isLiked: true,
          repeatMode: MediaRepeatMode.all,
          shuffleEnabled: true,
          enabledActions: <MediaAction>{
            MediaAction.pause,
            MediaAction.seek,
            MediaAction.skipToNext,
            MediaAction.toggleLike,
            MediaAction.setRepeatMode,
            MediaAction.setShuffle,
          },
          canGoNext: true,
          canGoPrevious: false,
        ),
        isSeek: true,
        resolvedActions: resolved,
      );

      final wireState = fakeHost.states.single;
      expect(wireState.isSeek, isTrue);
      expect(wireState.bufferedPositionMs, 45000);
      expect(wireState.primaryNotificationActions, <WireMediaAction>[
        WireMediaAction.toggleLike,
        WireMediaAction.pause,
        WireMediaAction.skipToNext,
      ]);
      expect(wireState.overflowNotificationActions, <WireMediaAction>[
        WireMediaAction.setRepeatMode,
        WireMediaAction.setShuffle,
      ]);
      expect(
        wireState.enabledActions,
        containsAll(<WireMediaAction>[
          WireMediaAction.pause,
          WireMediaAction.seek,
          WireMediaAction.skipToNext,
          WireMediaAction.toggleLike,
          WireMediaAction.setRepeatMode,
          WireMediaAction.setShuffle,
        ]),
      );

      fakeHost.audioFocusGrantResult = false;
      expect(await platform.requestAudioFocus(), isFalse);
      fakeHost.audioFocusGrantResult = true;
      expect(await platform.requestAudioFocus(), isTrue);
      await platform.abandonAudioFocus();
      expect(fakeHost.requestAudioFocusCalls, 2);
      expect(fakeHost.abandonAudioFocusCalls, 1);

      fakeHost.throwOnDispose = true;
      await expectLater(platform.dispose(), throwsStateError);
      expect(fakeHost.disposeSessionCalls, 1);
      expect(platform.debugFlutterApiHandler, isNull);
    });

    test('dispatches all incoming Wire enums, clamps negative seeks, and filters logs',
        () async {
      final fakeHost = _FakeMediaSessionHostApi();
      final platform = MediaSessionPigeon(
        hostApi: fakeHost,
        registerFlutterApi: false,
      );

      final actions = <MediaAction>[];
      final seeks = <Duration>[];
      final repeatModes = <MediaRepeatMode>[];
      final shuffles = <bool>[];
      final speeds = <double>[];
      final interruptions = <MediaInterruptionEvent>[];
      var noisyCount = 0;
      var showUiCount = 0;
      var taskRemovedCount = 0;

      final recordedLogs = <(MediaSessionLogLevel, String)>[];
      MediaSessionLogger.level = MediaSessionLogLevel.warning;
      MediaSessionLogger.onLog = (level, msg) {
        recordedLogs.add((level, msg));
      };

      await platform.initialize(
        config: const MediaSessionConfig(),
        callbacks: MediaSessionPlatformCallbacks(
          onAction: actions.add,
          onSeek: seeks.add,
          onSetRepeatMode: repeatModes.add,
          onSetShuffle: shuffles.add,
          onSetSpeed: speeds.add,
          onInterruption: interruptions.add,
          onBecomingNoisy: () => noisyCount++,
          onShowUiRequested: () => showUiCount++,
          onTaskRemoved: () => taskRemovedCount++,
        ),
      );

      final handler = platform.debugFlutterApiHandler!;
      for (final wireAction in WireMediaAction.values) {
        handler.onAction(wireAction);
      }
      expect(actions, MediaAction.values);

      handler.onSeek(-999);
      handler.onSeek(0);
      handler.onSeek(42_500);
      expect(seeks, const <Duration>[
        Duration.zero,
        Duration.zero,
        Duration(milliseconds: 42_500),
      ]);

      for (final wireMode in WireRepeatMode.values) {
        handler.onSetRepeatMode(wireMode);
      }
      expect(repeatModes, MediaRepeatMode.values);

      handler.onSetShuffle(false);
      handler.onSetShuffle(true);
      expect(shuffles, <bool>[false, true]);

      handler.onSetSpeed(0.75);
      handler.onSetSpeed(2.0);
      expect(speeds, <double>[0.75, 2.0]);

      for (final type in WireInterruptionType.values) {
        handler.onInterruption(WireInterruptionEvent(type: type, begin: true));
        handler.onInterruption(WireInterruptionEvent(type: type, begin: false));
      }
      expect(interruptions, hasLength(WireInterruptionType.values.length * 2));
      expect(interruptions.first.type, MediaInterruptionType.pauseTransient);
      expect(interruptions.first.begin, isTrue);
      expect(interruptions.last.type, MediaInterruptionType.unknown);
      expect(interruptions.last.begin, isFalse);

      handler.onBecomingNoisy();
      handler.onShowUiRequested();
      handler.onTaskRemoved();
      expect(noisyCount, 1);
      expect(showUiCount, 1);
      expect(taskRemovedCount, 1);

      handler.onLog(WireLogLevel.verbose, 'darwin', 'filtered out');
      handler.onLog(WireLogLevel.info, 'darwin', 'also filtered');
      handler.onLog(WireLogLevel.warning, 'darwin', 'keep warn');
      handler.onLog(WireLogLevel.error, '', 'keep empty-tag error');
      expect(recordedLogs, <(MediaSessionLogLevel, String)>[
        (MediaSessionLogLevel.warning, '[darwin] keep warn'),
        (MediaSessionLogLevel.error, '[native] keep empty-tag error'),
      ]);

      await platform.dispose();
      expect(platform.debugFlutterApiHandler, isNull);
    });
  });
}
