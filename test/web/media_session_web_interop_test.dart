@TestOn('browser')
library;

import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:media_session/media_session.dart';
import 'package:media_session/media_session_web.dart';
import 'package:web/web.dart' as web;

MediaSessionPlatformCallbacks _noopCallbacks() {
  return MediaSessionPlatformCallbacks(
    onAction: (_) {},
    onSeek: (_) {},
    onSetRepeatMode: (_) {},
    onSetShuffle: (_) {},
    onSetSpeed: (_) {},
    onInterruption: (_) {},
    onBecomingNoisy: () {},
    onShowUiRequested: () {},
    onTaskRemoved: () {},
  );
}

Uint8List _buildTestPng(int width, int height) {
  final raw = BytesBuilder(copy: false);
  for (var y = 0; y < height; y++) {
    raw.addByte(0);
    for (var x = 0; x < width; x++) {
      raw
        ..addByte(32)
        ..addByte(120)
        ..addByte(220);
    }
  }
  final rawBytes = raw.takeBytes();

  final zlibOut = BytesBuilder(copy: false)..add(const <int>[0x78, 0x01]);
  const maxBlock = 65535;
  var offset = 0;
  while (offset < rawBytes.length || offset == 0) {
    final remaining = rawBytes.length - offset;
    final len = remaining > maxBlock ? maxBlock : remaining;
    final isFinal = offset + len >= rawBytes.length;
    final nlen = (~len) & 0xFFFF;
    zlibOut
      ..addByte(isFinal ? 1 : 0)
      ..addByte(len & 0xFF)
      ..addByte((len >> 8) & 0xFF)
      ..addByte(nlen & 0xFF)
      ..addByte((nlen >> 8) & 0xFF);
    if (len > 0) {
      zlibOut.add(Uint8List.sublistView(rawBytes, offset, offset + len));
    }
    offset += len;
    if (isFinal) break;
  }
  const modAdler = 65521;
  var s1 = 1;
  var s2 = 0;
  for (final byte in rawBytes) {
    s1 = (s1 + byte) % modAdler;
    s2 = (s2 + s1) % modAdler;
  }
  final adler = ((s2 << 16) | s1) & 0xFFFFFFFF;
  zlibOut
    ..addByte((adler >> 24) & 0xFF)
    ..addByte((adler >> 16) & 0xFF)
    ..addByte((adler >> 8) & 0xFF)
    ..addByte(adler & 0xFF);

  void writeChunk(BytesBuilder out, String type, Uint8List data) {
    final lenBytes = ByteData(4)..setUint32(0, data.length, Endian.big);
    final typeBytes = ascii.encode(type);
    out
      ..add(lenBytes.buffer.asUint8List())
      ..add(typeBytes)
      ..add(data);
    final crcInput = Uint8List(4 + data.length)
      ..setRange(0, 4, typeBytes)
      ..setRange(4, 4 + data.length, data);
    var crc = 0xFFFFFFFF;
    for (final byte in crcInput) {
      crc ^= byte;
      for (var bit = 0; bit < 8; bit++) {
        crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
      }
    }
    crc ^= 0xFFFFFFFF;
    final crcBytes = ByteData(4)..setUint32(0, crc, Endian.big);
    out.add(crcBytes.buffer.asUint8List());
  }

  final png = BytesBuilder(copy: false)
    ..add(const <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  final ihdr = ByteData(13)
    ..setUint32(0, width, Endian.big)
    ..setUint32(4, height, Endian.big)
    ..setUint8(8, 8)
    ..setUint8(9, 2)
    ..setUint8(10, 0)
    ..setUint8(11, 0)
    ..setUint8(12, 0);
  writeChunk(png, 'IHDR', ihdr.buffer.asUint8List());
  writeChunk(png, 'IDAT', zlibOut.takeBytes());
  writeChunk(png, 'IEND', Uint8List(0));
  return png.takeBytes();
}

Future<(int width, int height)> _decodeImageDimensions(String src) async {
  final response = await web.window.fetch(src.toJS).toDart;
  expect(response.ok, isTrue);
  final blob = await response.blob().toDart;
  final bitmap = await web.window.createImageBitmap(blob).toDart;
  try {
    return (bitmap.width, bitmap.height);
  } finally {
    bitmap.close();
  }
}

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
      callbacks: _noopCallbacks(),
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

  test(
      'MediaSessionWeb normalizes 192x108 to >=128px (128x128 when square-cropped, 228x128 when preserving aspect ratio)',
      () async {
    final rectPng = _buildTestPng(192, 108);
    final rectDataUri = 'data:image/png;base64,${base64Encode(rectPng)}';
    final platform = MediaSessionWeb();

    // Explicit square normalization: raw bytes 192x108 -> upscaled to 128x128 floor.
    await platform.initialize(
      config: const MediaSessionConfig(webNormalizeArtworkSquare: true),
      callbacks: _noopCallbacks(),
    );
    await platform.updateItem(
      MediaItem<Object?>(
        id: 'rect-bytes',
        title: 'Widescreen Bytes',
        artwork: MediaArtwork(rectPng, mimeType: 'image/png'),
      ),
    );

    final metaBytes = web.window.navigator.mediaSession.metadata;
    expect(metaBytes, isNotNull);
    final artBytes = metaBytes!.artwork.toDart;
    expect(artBytes, hasLength(1));
    expect(artBytes.first.sizes, '128x128');
    expect(await _decodeImageDimensions(artBytes.first.src), (128, 128));

    // Explicit square normalization: data: URI 192x108 -> upscaled to 128x128 floor.
    await platform.updateItem(
      MediaItem<Object?>(
        id: 'rect-data',
        title: 'Widescreen Data URI',
        artwork: MediaArtwork(rectDataUri),
      ),
    );
    final metaData = web.window.navigator.mediaSession.metadata;
    expect(metaData, isNotNull);
    final artData = metaData!.artwork.toDart;
    expect(artData, hasLength(1));
    expect(artData.first.sizes, '128x128');
    expect(await _decodeImageDimensions(artData.first.src), (128, 128));

    // Linux auto-detection (webNormalizeArtworkSquare: null) also crops to 1:1 with 128px floor.
    if (defaultTargetPlatform == TargetPlatform.linux) {
      await platform.initialize(
        config: const MediaSessionConfig(),
        callbacks: _noopCallbacks(),
      );
      await platform.updateItem(
        MediaItem<Object?>(
          id: 'rect-auto-linux',
          title: 'Linux Auto Square',
          artwork: MediaArtwork(rectPng, mimeType: 'image/png'),
        ),
      );
      final metaAuto = web.window.navigator.mediaSession.metadata;
      expect(metaAuto, isNotNull);
      final artAuto = metaAuto!.artwork.toDart;
      expect(artAuto.first.sizes, '128x128');
      expect(await _decodeImageDimensions(artAuto.first.src), (128, 128));
    }

    // Disabled square cropping preserves 16:9 aspect ratio while upscaling <128px height to 228x128.
    await platform.initialize(
      config: const MediaSessionConfig(webNormalizeArtworkSquare: false),
      callbacks: _noopCallbacks(),
    );
    await platform.updateItem(
      MediaItem<Object?>(
        id: 'rect-unscaled-bytes',
        title: 'Widescreen Aspect Preserved Bytes',
        artwork: MediaArtwork(rectPng, mimeType: 'image/png'),
      ),
    );
    final metaRawBytes = web.window.navigator.mediaSession.metadata;
    expect(metaRawBytes, isNotNull);
    final artRawBytes = metaRawBytes!.artwork.toDart;
    expect(artRawBytes, hasLength(1));
    expect(artRawBytes.first.sizes, '228x128');
    expect(await _decodeImageDimensions(artRawBytes.first.src), (228, 128));

    await platform.updateItem(
      MediaItem<Object?>(
        id: 'rect-unscaled-data',
        title: 'Widescreen Aspect Preserved Data URI',
        artwork: MediaArtwork(rectDataUri),
      ),
    );
    final metaRawData = web.window.navigator.mediaSession.metadata;
    expect(metaRawData, isNotNull);
    final artRawData = metaRawData!.artwork.toDart;
    expect(artRawData, hasLength(1));
    expect(artRawData.first.sizes, '228x128');
    expect(await _decodeImageDimensions(artRawData.first.src), (228, 128));

    await platform.dispose();
  });

  test(
      'MediaSessionWeb keeps >=128px images untouched when square-crop is off and upscales small squares to 128x128',
      () async {
    final mediumRect = _buildTestPng(256, 144);
    final smallSquare = _buildTestPng(64, 64);
    final platform = MediaSessionWeb();

    // >=128px shortest side stays untouched when square-crop is off.
    await platform.initialize(
      config: const MediaSessionConfig(webNormalizeArtworkSquare: false),
      callbacks: _noopCallbacks(),
    );
    await platform.updateItem(
      MediaItem<Object?>(
        id: 'rect-256x144-raw',
        title: 'Medium Wide',
        artwork: MediaArtwork(mediumRect, mimeType: 'image/png'),
      ),
    );
    final rawMeta = web.window.navigator.mediaSession.metadata!;
    final rawArt = rawMeta.artwork.toDart.first;
    expect(rawArt.sizes, '256x144');
    expect(await _decodeImageDimensions(rawArt.src), (256, 144));

    // >=128px shortest side center-crops cleanly when square-crop is enabled.
    await platform.initialize(
      config: const MediaSessionConfig(webNormalizeArtworkSquare: true),
      callbacks: _noopCallbacks(),
    );
    await platform.updateItem(
      MediaItem<Object?>(
        id: 'rect-256x144-crop',
        title: 'Medium Crop',
        artwork: MediaArtwork(mediumRect, mimeType: 'image/png'),
      ),
    );
    final cropMeta = web.window.navigator.mediaSession.metadata!;
    final cropArt = cropMeta.artwork.toDart.first;
    expect(cropArt.sizes, '144x144');
    expect(await _decodeImageDimensions(cropArt.src), (144, 144));

    // Undersized 64x64 square upscales to 128x128.
    await platform.updateItem(
      MediaItem<Object?>(
        id: 'square-64x64',
        title: 'Small Square',
        artwork: MediaArtwork(smallSquare, mimeType: 'image/png'),
      ),
    );
    final smallMeta = web.window.navigator.mediaSession.metadata!;
    final smallArt = smallMeta.artwork.toDart.first;
    expect(smallArt.sizes, '128x128');
    expect(await _decodeImageDimensions(smallArt.src), (128, 128));

    await platform.dispose();
  });
}
