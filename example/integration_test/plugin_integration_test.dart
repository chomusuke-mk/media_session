import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_session/media_session.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('MediaSession<T> completes lifecycle and state synchronization', (
    WidgetTester tester,
  ) async {
    final session = MediaSession<String>();
    final delegate = MediaSessionDelegate<String>.callbacks(
      onPlay: (_) {},
      onPause: (_) {},
      onStop: (_) {},
      onSkipToNext: (_) {},
      onSkipToPrevious: (_) {},
      onSeek: (_, _) {},
      onToggleLike: (_) {},
    );

    await session.initialize(
      delegate: delegate,
      config: const MediaSessionConfig(
        androidNotificationChannelId: 'dev.chomusuke.media_session.it',
        androidNotificationChannelName: 'Integration Test',
      ),
    );
    await session.updateItem(
      MediaItem<String>(
        id: 'it-1',
        title: 'Integration Track',
        subtitle: 'Runner',
        duration: Duration(seconds: 60),
        data: 'domain-payload',
      ),
    );
    await session.updatePlaybackState(
      const MediaPlaybackState(
        playing: false,
        processingState: MediaProcessingState.ready,
        position: Duration(seconds: 5),
        isLiked: true,
        canGoNext: true,
      ),
    );
    await session.updatePosition(const Duration(seconds: 12), isSeek: true);
    expect(session.currentItem?.data, 'domain-payload');
    await session.dispose();
  });
}
