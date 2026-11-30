@TestOn('browser')
library;

import 'dart:convert';
import 'dart:js_interop';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:media_session/media_session.dart';
import 'package:media_session/media_session_web.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final pngBytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  );

  test('MediaArtwork.bytes converts cleanly to JSUint8Array and decodes on Web',
      () async {
    final artwork = MediaArtwork(pngBytes, mimeType: 'image/png');
    final bytes = artwork.bytes!;

    expect(identical(artwork.bytes, bytes), isTrue);

    final jsArray = bytes.toJS;
    expect(jsArray.toDart.length, pngBytes.length);

    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    expect(frame.image.width, 1);
    expect(frame.image.height, 1);
    frame.image.dispose();
    codec.dispose();
  });

  test('MediaSessionWeb handles byte and unmodifiable-view artwork without throwing',
      () async {
    final platform = MediaSessionWeb();
    await platform.initialize(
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

    await platform.updateItem(
      MediaItem<Object?>(
        id: 'web-track-1',
        title: 'Aurora Arpeggio',
        subtitle: 'Media Session Ensemble',
        duration: const Duration(seconds: 18),
        artwork: MediaArtwork(pngBytes, mimeType: 'image/png'),
      ),
    );

    await platform.updateItem(
      MediaItem<Object?>(
        id: 'web-track-unmodifiable',
        title: 'Unmodifiable Source Track',
        subtitle: 'Media Session Ensemble',
        artwork: MediaArtwork(
          pngBytes.asUnmodifiableView(),
          mimeType: 'image/png',
        ),
      ),
    );

    await platform.updatePlaybackState(
      const MediaPlaybackState(
        playing: true,
        processingState: MediaProcessingState.ready,
        enabledActions: <MediaAction>{MediaAction.play, MediaAction.pause},
      ),
    );

    await platform.dispose();
  });
}
