import 'package:flutter_test/flutter_test.dart';
import 'package:media_session/media_session.dart';
import 'package:media_session/media_session_pigeon.dart';
import 'package:media_session/src/logging/media_session_logger.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _RecordingMediaSessionPlatform extends MediaSessionPlatform
    with MockPlatformInterfaceMixin {
  MediaSessionConfig? lastConfig;
  MediaSessionPlatformCallbacks? callbacks;
  final List<MediaSessionLogLevel> logLevels = <MediaSessionLogLevel>[];
  final List<MediaItem<Object?>?> items = <MediaItem<Object?>?>[];
  final List<(MediaPlaybackState, bool)> states = <(MediaPlaybackState, bool)>[];
  final List<ResolvedNotificationActions?> resolvedActionsHistory =
      <ResolvedNotificationActions?>[];
  int focusRequests = 0;
  int focusAbandons = 0;
  int disposeCalls = 0;
  bool grantFocus = true;

  @override
  Future<void> initialize({
    required MediaSessionConfig config,
    required MediaSessionPlatformCallbacks callbacks,
  }) async {
    lastConfig = config;
    this.callbacks = callbacks;
  }

  @override
  Future<void> setLogLevel(MediaSessionLogLevel level) async {
    logLevels.add(level);
  }

  @override
  Future<void> updateItem(MediaItem<Object?>? item) async {
    items.add(item);
  }

  @override
  Future<void> updatePlaybackState(
    MediaPlaybackState state, {
    bool isSeek = false,
    ResolvedNotificationActions? resolvedActions,
  }) async {
    states.add((state, isSeek));
    resolvedActionsHistory.add(resolvedActions);
  }

  @override
  Future<bool> requestAudioFocus() async {
    focusRequests++;
    return grantFocus;
  }

  @override
  Future<void> abandonAudioFocus() async {
    focusAbandons++;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }
}

class _UnimplementedLogLevelPlatform extends _RecordingMediaSessionPlatform {
  @override
  Future<void> setLogLevel(MediaSessionLogLevel level) {
    throw UnimplementedError('setLogLevel not implemented');
  }
}

class _RecordingDelegate<T> extends MediaSessionDelegate<T> {
  final List<String> log = <String>[];
  MediaItem<T>? lastItem;
  Duration? lastSeekPosition;
  bool throwOnPlay = false;

  @override
  Future<void> onPlay(MediaItem<T>? currentItem) async {
    lastItem = currentItem;
    if (throwOnPlay) {
      throw StateError('Simulated delegate failure');
    }
    log.add('play:${currentItem?.data}');
  }

  @override
  Future<void> onPause(MediaItem<T>? currentItem) async {
    lastItem = currentItem;
    log.add('pause:${currentItem?.data}');
  }

  @override
  Future<void> onStop(MediaItem<T>? currentItem) async {
    log.add('stop:${currentItem?.data}');
  }

  @override
  Future<void> onSkipToNext(MediaItem<T>? currentItem) async {
    log.add('next:${currentItem?.data}');
  }

  @override
  Future<void> onSkipToPrevious(MediaItem<T>? currentItem) async {
    log.add('prev:${currentItem?.data}');
  }

  @override
  Future<void> onToggleLike(MediaItem<T>? currentItem) async {
    log.add('like:${currentItem?.data}');
  }

  @override
  Future<void> onSeek(Duration position, MediaItem<T>? currentItem) async {
    lastSeekPosition = position;
    log.add('seek:${position.inMilliseconds}:${currentItem?.data}');
  }

  @override
  Future<void> onSetRepeatMode(MediaRepeatMode mode) async {
    log.add('repeat:${mode.name}');
  }

  @override
  Future<void> onSetShuffle(bool enabled) async {
    log.add('shuffle:$enabled');
  }

  @override
  Future<void> onSetSpeed(double speed) async {
    log.add('speed:$speed');
  }

  @override
  Future<void> onInterruption(MediaInterruptionEvent event) async {
    log.add('interrupt:${event.type.name}:${event.begin}');
  }

  @override
  Future<void> onBecomingNoisy() async {
    log.add('noisy');
  }

  @override
  Future<void> onShowUiRequested() async {
    log.add('showUi');
  }

  @override
  Future<void> onTaskRemoved() async {
    log.add('taskRemoved');
  }
}

void main() {
  final initialPlatform = MediaSessionPlatform.instance;
  final initialLogLevel = MediaSessionLogger.level;
  final initialLogSink = MediaSessionLogger.onLog;

  tearDown(() {
    MediaSessionPlatform.instance = initialPlatform;
    MediaSessionLogger.level = initialLogLevel;
    MediaSessionLogger.onLog = initialLogSink;
  });

  test('Pigeon implementation is the default platform instance', () {
    expect(initialPlatform, isA<MediaSessionPigeon>());
  });

  test('Platform instance can be overridden with a mock', () {
    final mock = _RecordingMediaSessionPlatform();
    MediaSessionPlatform.instance = mock;
    expect(MediaSessionPlatform.instance, same(mock));
  });

  group('MediaSession<T>', () {
    late _RecordingMediaSessionPlatform platform;
    late DateTime now;
    late MediaSession<int> session;
    late _RecordingDelegate<int> delegate;

    setUp(() {
      platform = _RecordingMediaSessionPlatform();
      MediaSessionPlatform.instance = platform;
      now = DateTime.utc(2026, 11, 29, 10, 0, 0);
      session = MediaSession<int>(clock: () => now);
      delegate = _RecordingDelegate<int>();
    });

    test('enforces lifecycle and argument preconditions', () async {
      await expectLater(
        () => session.updateItem(MediaItem<int>(id: '1', title: 'A')),
        throwsStateError,
      );
      await expectLater(
        () => session.updatePlaybackState(const MediaPlaybackState()),
        throwsStateError,
      );
      await expectLater(
        () => session.updatePosition(Duration.zero),
        throwsStateError,
      );
      await expectLater(() => session.requestAudioFocus(), throwsStateError);
      await expectLater(() => session.abandonAudioFocus(), throwsStateError);

      await session.initialize(delegate: delegate);

      await expectLater(
        () => session.updatePlaybackState(
          const MediaPlaybackState(position: Duration(seconds: -1)),
        ),
        throwsArgumentError,
      );
      await expectLater(
        () => session.updatePlaybackState(
          const MediaPlaybackState(bufferedPosition: Duration(seconds: -1)),
        ),
        throwsArgumentError,
      );
      await expectLater(
        () => session.updatePlaybackState(
          const MediaPlaybackState(speed: -0.5),
        ),
        throwsArgumentError,
      );
      await expectLater(
        () => session.updatePlaybackState(
          const MediaPlaybackState(speed: double.nan),
        ),
        throwsArgumentError,
      );
      await expectLater(
        () => session.updatePosition(const Duration(seconds: -2)),
        throwsArgumentError,
      );

      await session.dispose();
      await session.dispose();
      expect(session.isDisposed, isTrue);
      expect(platform.disposeCalls, 1);

      await expectLater(
        () => session.initialize(delegate: delegate),
        throwsStateError,
      );
    });

    test('deduplicates domain-only item changes and forwards metadata updates',
        () async {
      await session.initialize(
        delegate: delegate,
        config: const MediaSessionConfig(logLevel: MediaSessionLogLevel.info),
      );
      expect(MediaSession.logLevel, MediaSessionLogLevel.info);

      await session.updateItem(null);
      expect(platform.items, isEmpty);

      final first = MediaItem<int>(
        id: '1',
        title: 'First',
        subtitle: 'Sub',
        duration: const Duration(seconds: 60),
        data: 101,
      );
      await session.updateItem(first);
      expect(platform.items, hasLength(1));

      await session.updateItem(first.copyWith(data: 202));
      expect(platform.items, hasLength(1));
      expect(session.currentItem?.data, 202);

      await session.updateItem(first.copyWith(title: 'First (Remastered)', data: 202));
      expect(platform.items, hasLength(2));

      await session.updateItem(null);
      expect(platform.items, hasLength(3));
      expect(platform.items.last, isNull);
    });

    test('extrapolates progress, detects live streams, and deduplicates minor drift',
        () async {
      await session.initialize(delegate: delegate);
      await session.updateItem(
        MediaItem<int>(
          id: 'track',
          title: 'Song',
          duration: const Duration(seconds: 120),
          data: 7,
        ),
      );

      await session.updatePlaybackState(
        const MediaPlaybackState(
          playing: true,
          processingState: MediaProcessingState.ready,
          position: Duration(seconds: 10),
          speed: 1.0,
          enabledActions: <MediaAction>{MediaAction.pause, MediaAction.seek},
        ),
      );
      expect(platform.states, hasLength(1));

      now = now.add(const Duration(seconds: 10));
      expect(session.extrapolatedPosition, const Duration(seconds: 20));

      // Minor 120 ms drift should not cross the platform bridge.
      await session.updatePosition(const Duration(milliseconds: 20120));
      expect(platform.states, hasLength(1));

      // Major >= 500 ms jump should cross the platform bridge marked as a seek.
      await session.updatePosition(const Duration(seconds: 40));
      expect(platform.states, hasLength(2));
      expect(platform.states.last.$2, isTrue);

      // Item with null duration automatically flags state as live.
      await session.updateItem(MediaItem<int>(id: 'radio', title: 'Live'));
      await session.updatePosition(const Duration(seconds: 45));
      expect(platform.states.last.$1.isLive, isTrue);
    });

    test('forwards audio focus, typed callbacks, optimistic seeks, and errors safely',
        () async {
      final recordedErrors = <String>[];
      MediaSession.onLog = (level, msg) {
        if (level == MediaSessionLogLevel.error) {
          recordedErrors.add(msg);
        }
      };

      await session.initialize(delegate: delegate);
      await session.updateItem(
        MediaItem<int>(
          id: 'song-42',
          title: 'Starlight',
          duration: const Duration(seconds: 90),
          data: 42,
        ),
      );

      expect(await session.requestAudioFocus(), isTrue);
      await session.abandonAudioFocus();
      expect(platform.focusRequests, 1);
      expect(platform.focusAbandons, 1);

      final callbacks = platform.callbacks!;
      callbacks.onAction(MediaAction.play);
      callbacks.onAction(MediaAction.pause);
      callbacks.onAction(MediaAction.skipToNext);
      callbacks.onAction(MediaAction.skipToPrevious);
      callbacks.onAction(MediaAction.stop);
      callbacks.onAction(MediaAction.toggleLike);
      callbacks.onSeek(const Duration(seconds: 250));
      callbacks.onSetRepeatMode(MediaRepeatMode.all);
      callbacks.onSetShuffle(true);
      callbacks.onSetSpeed(1.5);
      callbacks.onInterruption(
        const MediaInterruptionEvent(
          type: MediaInterruptionType.duck,
          begin: true,
        ),
      );
      callbacks.onBecomingNoisy();
      callbacks.onShowUiRequested();
      callbacks.onTaskRemoved();

      await Future<void>.delayed(Duration.zero);

      expect(session.playbackState.position, const Duration(seconds: 90));
      expect(delegate.lastSeekPosition, const Duration(seconds: 90));
      expect(delegate.log, <String>[
        'play:42',
        'pause:42',
        'next:42',
        'prev:42',
        'stop:42',
        'like:42',
        'seek:90000:42',
        'repeat:all',
        'shuffle:true',
        'speed:1.5',
        'interrupt:duck:true',
        'noisy',
        'showUi',
        'taskRemoved',
      ]);

      delegate.throwOnPlay = true;
      callbacks.onAction(MediaAction.play);
      await Future<void>.delayed(Duration.zero);
      expect(recordedErrors, isNotEmpty);
    });

    test('MediaSession.setLogLevel propagates level and tolerates UnimplementedError',
        () async {
      await MediaSession.setLogLevel(MediaSessionLogLevel.warning);
      expect(MediaSession.logLevel, MediaSessionLogLevel.warning);
      expect(platform.logLevels, <MediaSessionLogLevel>[
        MediaSessionLogLevel.warning,
      ]);

      MediaSessionPlatform.instance = _UnimplementedLogLevelPlatform();
      await MediaSession.setLogLevel(MediaSessionLogLevel.error);
      expect(MediaSession.logLevel, MediaSessionLogLevel.error);
    });

    test('re-initializing resets deduplication and old session dispose does not tear down active session',
        () async {
      await session.initialize(
        delegate: delegate,
        config: const MediaSessionConfig(maxNotificationActions: 5),
      );
      await session.updateItem(
        MediaItem<int>(
          id: 't1',
          title: 'Track 1',
          duration: const Duration(seconds: 60),
          data: 1,
        ),
      );
      const state = MediaPlaybackState(
        playing: true,
        processingState: MediaProcessingState.ready,
        position: Duration(seconds: 5),
        enabledActions: <MediaAction>{
          MediaAction.toggleLike,
          MediaAction.skipToPrevious,
          MediaAction.pause,
          MediaAction.skipToNext,
          MediaAction.setShuffle,
        },
        canGoNext: true,
        canGoPrevious: true,
      );
      await session.updatePlaybackState(state);
      expect(platform.resolvedActionsHistory.last?.primary.length, 5);

      // Re-initialize in place with 3 max slots and push same state again.
      await session.initialize(
        delegate: delegate,
        config: const MediaSessionConfig(maxNotificationActions: 3),
      );
      await session.updatePlaybackState(state);
      expect(platform.states.length, 2);
      expect(platform.resolvedActionsHistory.last?.primary.length, 3);

      // Superseding with session2 and disposing session must not dispose platform.
      final session2 = MediaSession<int>(clock: () => now);
      final delegate2 = _RecordingDelegate<int>();
      await session2.initialize(delegate: delegate2);
      await session.dispose();
      expect(platform.disposeCalls, 0);

      await session2.updateItem(
        MediaItem<int>(id: 't2', title: 'Track 2', data: 2),
      );
      await session2.updatePlaybackState(state);
      expect(platform.items.last?.id, 't2');
      platform.callbacks!.onAction(MediaAction.pause);
      await Future<void>.delayed(Duration.zero);
      expect(delegate2.log, contains('pause:2'));

      await session2.dispose();
      expect(platform.disposeCalls, 1);
    });

    test('strips skipToNext/Previous when blocked and strips seek actions when live',
        () async {
      await session.initialize(delegate: delegate);
      await session.updateItem(
        MediaItem<int>(
          id: 'live-track',
          title: 'Live Station',
          data: 7,
        ),
      );

      await session.updatePlaybackState(
        const MediaPlaybackState(
          playing: true,
          processingState: MediaProcessingState.ready,
          canGoNext: false,
          canGoPrevious: false,
          enabledActions: <MediaAction>{
            MediaAction.play,
            MediaAction.pause,
            MediaAction.seek,
            MediaAction.seekForward,
            MediaAction.seekBackward,
            MediaAction.skipToNext,
            MediaAction.skipToPrevious,
            MediaAction.toggleLike,
          },
        ),
      );

      final syncedState = platform.states.last.$1;
      expect(syncedState.isLive, isTrue);
      expect(syncedState.canGoNext, isFalse);
      expect(syncedState.canGoPrevious, isFalse);
      expect(
        syncedState.enabledActions,
        const <MediaAction>{
          MediaAction.play,
          MediaAction.pause,
          MediaAction.toggleLike,
        },
      );
      expect(
        platform.resolvedActionsHistory.last?.primary,
        const <MediaAction>[
          MediaAction.toggleLike,
          MediaAction.pause,
        ],
      );
    });
  });
}
