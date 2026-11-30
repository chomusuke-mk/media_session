import 'package:flutter_test/flutter_test.dart';
import 'package:media_session/media_session.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _CapturingPlatform extends MediaSessionPlatform
    with MockPlatformInterfaceMixin {
  MediaPlaybackState? lastState;
  ResolvedNotificationActions? lastResolved;

  @override
  Future<void> initialize({
    required MediaSessionConfig config,
    required MediaSessionPlatformCallbacks callbacks,
  }) async {}

  @override
  Future<void> updatePlaybackState(
    MediaPlaybackState state, {
    bool isSeek = false,
    ResolvedNotificationActions? resolvedActions,
  }) async {
    lastState = state;
    lastResolved = resolvedActions;
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  final initialPlatform = MediaSessionPlatform.instance;

  tearDown(() {
    MediaSessionPlatform.instance = initialPlatform;
  });

  group('MediaNotificationActionResolver', () {
    test('selects top 5 priority slots while keeping default user display order',
        () {
      const state = MediaPlaybackState(
        playing: true,
        processingState: MediaProcessingState.ready,
        isLiked: true,
        shuffleEnabled: true,
        canGoNext: true,
        canGoPrevious: true,
        enabledActions: <MediaAction>{
          MediaAction.play,
          MediaAction.pause,
          MediaAction.stop,
          MediaAction.seek,
          MediaAction.skipToNext,
          MediaAction.skipToPrevious,
          MediaAction.seekForward,
          MediaAction.seekBackward,
          MediaAction.toggleLike,
          MediaAction.setSpeed,
          MediaAction.setRepeatMode,
          MediaAction.setShuffle,
        },
      );

      final resolved = MediaNotificationActionResolver.resolve(state: state);
      expect(resolved.primary, const <MediaAction>[
        MediaAction.toggleLike,
        MediaAction.skipToPrevious,
        MediaAction.pause,
        MediaAction.skipToNext,
        MediaAction.setShuffle,
      ]);
      expect(resolved.overflow, const <MediaAction>[
        MediaAction.seekBackward,
        MediaAction.seekForward,
        MediaAction.setRepeatMode,
        MediaAction.stop,
      ]);
    });

    test('breaks priority ties using caller configured action order', () {
      const state = MediaPlaybackState(
        playing: false,
        processingState: MediaProcessingState.ready,
        canGoNext: true,
        canGoPrevious: true,
      );

      final resolved = MediaNotificationActionResolver.resolve(
        state: state,
        configuredOrder: const <MediaAction>[
          MediaAction.toggleLike,
          MediaAction.skipToPrevious,
          MediaAction.play,
          MediaAction.skipToNext,
          MediaAction.setRepeatMode,
          MediaAction.setShuffle,
        ],
        maxSlots: 5,
      );

      expect(resolved.primary, const <MediaAction>[
        MediaAction.toggleLike,
        MediaAction.skipToPrevious,
        MediaAction.play,
        MediaAction.skipToNext,
        MediaAction.setRepeatMode,
      ]);
      expect(resolved.overflow, const <MediaAction>[MediaAction.setShuffle]);
    });

    test('promotes seekForward and seekBackward automatically when skip is unimplemented',
        () {
      final podcastDelegate = MediaSessionDelegate<String>.callbacks(
        onPlay: (_) {},
        onPause: (_) {},
        onSeekForward: (_) {},
        onSeekBackward: (_) {},
        onToggleLike: (_) {},
        onSetShuffle: (_) {},
      );

      final resolved = MediaNotificationActionResolver.resolve(
        state: const MediaPlaybackState(
          playing: true,
          processingState: MediaProcessingState.ready,
          canGoNext: true,
          canGoPrevious: true,
        ),
        implementedActions: podcastDelegate.implementedActions,
        maxSlots: 5,
      );

      expect(resolved.primary, const <MediaAction>[
        MediaAction.toggleLike,
        MediaAction.seekBackward,
        MediaAction.pause,
        MediaAction.seekForward,
        MediaAction.setShuffle,
      ]);
      expect(resolved.overflow, isEmpty);
    });

    test('disables skipToPrevious/skipToNext when canGoPrevious/canGoNext are false and disables live seek',
        () {
      final firstTrackResolved = MediaNotificationActionResolver.resolve(
        state: const MediaPlaybackState(
          playing: true,
          processingState: MediaProcessingState.ready,
          canGoNext: true,
          canGoPrevious: false,
          enabledActions: <MediaAction>{
            MediaAction.play,
            MediaAction.pause,
            MediaAction.skipToPrevious,
            MediaAction.skipToNext,
            MediaAction.seekForward,
          },
        ),
        implementedActions: const <MediaAction>{
          MediaAction.play,
          MediaAction.pause,
          MediaAction.skipToPrevious,
          MediaAction.skipToNext,
          MediaAction.seekForward,
        },
      );
      expect(
        firstTrackResolved.primary,
        const <MediaAction>[
          MediaAction.pause,
          MediaAction.seekForward,
          MediaAction.skipToNext,
        ],
      );

      final liveLastTrackResolved = MediaNotificationActionResolver.resolve(
        state: const MediaPlaybackState(
          playing: true,
          processingState: MediaProcessingState.ready,
          isLive: true,
          canGoNext: false,
          canGoPrevious: true,
          enabledActions: <MediaAction>{
            MediaAction.pause,
            MediaAction.skipToPrevious,
            MediaAction.skipToNext,
            MediaAction.seekBackward,
            MediaAction.seekForward,
            MediaAction.toggleLike,
          },
        ),
      );
      expect(
        liveLastTrackResolved.primary,
        const <MediaAction>[
          MediaAction.toggleLike,
          MediaAction.skipToPrevious,
          MediaAction.pause,
        ],
      );
    });
  });

  group('MediaSessionDelegate.callbacks auto-filtering', () {
    test('filters out unimplemented actions in MediaSession and routes onToggleLike',
        () async {
      final platform = _CapturingPlatform();
      MediaSessionPlatform.instance = platform;

      var likedCalled = false;
      final session = MediaSession<String>();
      final delegate = MediaSessionDelegate<String>.callbacks(
        onPlay: (_) {},
        onPause: (_) {},
        onSkipToNext: (_) {},
        onToggleLike: (_) {
          likedCalled = true;
        },
      );

      expect(delegate.implementedActions, const <MediaAction>{
        MediaAction.play,
        MediaAction.pause,
        MediaAction.skipToNext,
        MediaAction.toggleLike,
      });

      await session.initialize(delegate: delegate);
      await session.updatePlaybackState(
        const MediaPlaybackState(
          playing: false,
          processingState: MediaProcessingState.ready,
          isLiked: true,
          canGoNext: true,
          canGoPrevious: true,
          enabledActions: <MediaAction>{
            MediaAction.play,
            MediaAction.pause,
            MediaAction.skipToNext,
            MediaAction.skipToPrevious,
            MediaAction.toggleLike,
            MediaAction.setShuffle,
            MediaAction.setRepeatMode,
          },
        ),
      );

      expect(platform.lastState?.enabledActions, const <MediaAction>{
        MediaAction.play,
        MediaAction.pause,
        MediaAction.skipToNext,
        MediaAction.toggleLike,
      });
      expect(platform.lastState?.canGoPrevious, isFalse);
      expect(platform.lastResolved?.primary, const <MediaAction>[
        MediaAction.toggleLike,
        MediaAction.play,
        MediaAction.skipToNext,
      ]);

      await delegate.onToggleLike(null);
      expect(likedCalled, isTrue);

      await session.dispose();
    });
  });
}
