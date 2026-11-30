import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_session/media_session.dart';
import 'package:media_session/media_session_pigeon.dart';
import 'package:media_session/src/logging/media_session_logger.dart';
import 'package:media_session/src/messages.g.dart';
import 'package:media_session/src/pigeon_mapper.dart';

void main() {
  final initialLevel = MediaSessionLogger.level;
  final initialCallback = MediaSessionLogger.onLog;

  tearDown(() {
    MediaSessionLogger.level = initialLevel;
    MediaSessionLogger.onLog = initialCallback;
  });

  group('PigeonMapper', () {
    test('maps all enums exhaustively', () {
      for (final level in MediaSessionLogLevel.values) {
        expect(
          PigeonMapper.fromWireLogLevel(PigeonMapper.toWireLogLevel(level)),
          level,
        );
      }
      for (final mode in MediaRepeatMode.values) {
        expect(
          PigeonMapper.fromWireRepeatMode(PigeonMapper.toWireRepeatMode(mode)),
          mode,
        );
      }
      for (final action in MediaAction.values) {
        expect(
          PigeonMapper.fromWireMediaAction(
            PigeonMapper.toWireMediaAction(action),
          ),
          action,
        );
      }
      expect(
        PigeonMapper.toWireProcessingState(MediaProcessingState.buffering),
        WireProcessingState.buffering,
      );
      expect(
        PigeonMapper.toWireAudioFocusCategory(AudioFocusCategory.speech),
        WireAudioFocusCategory.speech,
      );
      expect(
        PigeonMapper.toWireAudioFocusDuckBehavior(
          AudioFocusDuckBehavior.pauseWhenDucked,
        ),
        WireAudioFocusDuckBehavior.pauseWhenDucked,
      );
      expect(
        PigeonMapper.fromWireInterruptionEvent(
          WireInterruptionEvent(
            type: WireInterruptionType.pauseTransient,
            begin: true,
          ),
        ),
        const MediaInterruptionEvent(
          type: MediaInterruptionType.pauseTransient,
          begin: true,
        ),
      );
    });

    test('maps config, media item without Dart data, and playback anchor', () {
      const config = MediaSessionConfig(
        androidNotificationChannelId: 'chan',
        androidNotificationChannelName: 'Channel',
        androidNotificationIcon: 'drawable/icon',
        androidStopForegroundOnPause: true,
        androidAutoResizeArtworkPx: 384,
      );
      final wireConfig = PigeonMapper.toWireSessionConfig(
        config,
        activeLogLevel: MediaSessionLogLevel.info,
      );
      expect(wireConfig.androidNotificationChannelId, 'chan');
      expect(wireConfig.androidNotificationIcon, 'drawable/icon');
      expect(wireConfig.androidStopForegroundOnPause, isTrue);
      expect(wireConfig.androidAutoResizeArtworkPx, 384);
      expect(wireConfig.logLevel, WireLogLevel.info);

      final item = MediaItem<String>(
        id: 'track-9',
        title: 'Horizon',
        subtitle: 'Artist',
        duration: const Duration(minutes: 3),
        artwork: MediaArtwork(
          Uint8List.fromList(<int>[9, 8, 7]),
          mimeType: 'image/webp',
        ),
        data: 'dart-only-object',
      );
      final wireItem = PigeonMapper.toWireMediaItem(item);
      expect(wireItem.id, 'track-9');
      expect(wireItem.title, 'Horizon');
      expect(wireItem.subtitle, 'Artist');
      expect(wireItem.durationMs, 180000);
      expect(wireItem.artworkUri, isNull);
      expect(wireItem.artworkBytes, Uint8List.fromList(<int>[9, 8, 7]));
      expect(wireItem.artworkMimeType, 'image/webp');

      final anchor = DateTime.utc(2026, 11, 29, 15, 30, 0);
      final baseState = MediaPlaybackState(
        playing: true,
        processingState: MediaProcessingState.ready,
        position: const Duration(seconds: 42),
        bufferedPosition: const Duration(seconds: 60),
        positionUpdatedAt: anchor,
        speed: 1.25,
        isLive: false,
        isLiked: true,
        repeatMode: MediaRepeatMode.all,
        shuffleEnabled: true,
        enabledActions: const <MediaAction>{
          MediaAction.pause,
          MediaAction.seek,
          MediaAction.skipToNext,
          MediaAction.toggleLike,
        },
        canGoNext: true,
      );
      final wireState = PigeonMapper.toWirePlaybackState(
        baseState,
        isSeek: true,
      );
      expect(wireState.playing, isTrue);
      expect(wireState.processingState, WireProcessingState.ready);
      expect(wireState.positionMs, 42000);
      expect(wireState.bufferedPositionMs, 60000);
      expect(wireState.speed, 1.25);
      expect(wireState.updateTimeMs, anchor.millisecondsSinceEpoch);
      expect(wireState.isLive, isFalse);
      expect(wireState.isSeek, isTrue);
      expect(wireState.isLiked, isTrue);
      expect(wireState.repeatMode, WireRepeatMode.all);
      expect(wireState.shuffleEnabled, isTrue);
      expect(
        wireState.enabledActions,
        containsAll(<WireMediaAction>[
          WireMediaAction.pause,
          WireMediaAction.seek,
          WireMediaAction.skipToNext,
          WireMediaAction.toggleLike,
        ]),
      );
      expect(
        wireState.primaryNotificationActions,
        containsAllInOrder(<WireMediaAction>[
          WireMediaAction.toggleLike,
          WireMediaAction.pause,
          WireMediaAction.skipToNext,
        ]),
      );
      expect(wireState.canGoNext, isTrue);
      expect(wireState.canGoPrevious, isFalse);

      final blockedNextWire = PigeonMapper.toWirePlaybackState(
        baseState.copyWith(canGoNext: false),
      );
      expect(
        blockedNextWire.primaryNotificationActions,
        isNot(contains(WireMediaAction.skipToNext)),
      );
    });
  });

  group('MediaSessionPigeon', () {
    test('delegates host calls and dispatches FlutterApi callbacks', () async {
      final host = _FakeHostApi();
      final platform = MediaSessionPigeon(
        hostApi: host,
        registerFlutterApi: false,
      );
      final events = <String>[];
      final logs = <String>[];

      MediaSessionLogger.level = MediaSessionLogLevel.verbose;
      MediaSessionLogger.onLog = (level, message) {
        logs.add('${level.name}:$message');
      };

      await platform.initialize(
        config: const MediaSessionConfig(),
        callbacks: MediaSessionPlatformCallbacks(
          onAction: (action) => events.add('action:${action.name}'),
          onSeek: (pos) => events.add('seek:${pos.inMilliseconds}'),
          onSetRepeatMode: (mode) => events.add('repeat:${mode.name}'),
          onSetShuffle: (enabled) => events.add('shuffle:$enabled'),
          onSetSpeed: (speed) => events.add('speed:$speed'),
          onInterruption: (event) =>
              events.add('interrupt:${event.type.name}:${event.begin}'),
          onBecomingNoisy: () => events.add('noisy'),
          onShowUiRequested: () => events.add('showUi'),
          onTaskRemoved: () => events.add('taskRemoved'),
        ),
      );

      await platform.setLogLevel(MediaSessionLogLevel.warning);
      await platform.updateItem(MediaItem<Object?>(id: '1', title: 'Track'));
      await platform.updatePlaybackState(
        const MediaPlaybackState(playing: true),
        isSeek: true,
      );
      expect(await platform.requestAudioFocus(), isTrue);
      await platform.abandonAudioFocus();

      final handler = platform.debugFlutterApiHandler!;
      handler.onAction(WireMediaAction.pause);
      handler.onSeek(-250);
      handler.onSeek(1234);
      handler.onSetRepeatMode(WireRepeatMode.one);
      handler.onSetShuffle(true);
      handler.onSetSpeed(1.5);
      handler.onInterruption(
        WireInterruptionEvent(type: WireInterruptionType.duck, begin: true),
      );
      handler.onBecomingNoisy();
      handler.onShowUiRequested();
      handler.onTaskRemoved();
      handler.onLog(WireLogLevel.info, 'SMTC', 'updated');

      await platform.dispose();

      expect(host.initializedConfig, isNotNull);
      expect(host.logLevels, <WireLogLevel>[WireLogLevel.warning]);
      expect(host.items.single?.id, '1');
      expect(host.states.single.isSeek, isTrue);
      expect(host.focusRequested, 1);
      expect(host.focusAbandoned, 1);
      expect(host.disposedCount, 1);
      expect(platform.debugFlutterApiHandler, isNull);
      expect(events, <String>[
        'action:pause',
        'seek:0',
        'seek:1234',
        'repeat:one',
        'shuffle:true',
        'speed:1.5',
        'interrupt:duck:true',
        'noisy',
        'showUi',
        'taskRemoved',
      ]);
      expect(logs, <String>['info:[SMTC] updated']);
    });
  });
}

class _FakeHostApi extends MediaSessionHostApi {
  WireSessionConfig? initializedConfig;
  final List<WireLogLevel> logLevels = <WireLogLevel>[];
  final List<WireMediaItem?> items = <WireMediaItem?>[];
  final List<WirePlaybackState> states = <WirePlaybackState>[];
  int focusRequested = 0;
  int focusAbandoned = 0;
  int disposedCount = 0;

  @override
  Future<void> initialize(WireSessionConfig config) async {
    initializedConfig = config;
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
    focusRequested++;
    return true;
  }

  @override
  Future<void> abandonAudioFocus() async {
    focusAbandoned++;
  }

  @override
  Future<void> disposeSession() async {
    disposedCount++;
  }
}
