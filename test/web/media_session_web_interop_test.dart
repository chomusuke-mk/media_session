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
      'MediaSessionWeb crops 192x108 bytes & data URI to 108x108 when enabled and preserves 192x108 when disabled',
      () async {
    final rectPng = _buildTestPng(192, 108);
    final rectDataUri = 'data:image/png;base64,${base64Encode(rectPng)}';
    final platform = MediaSessionWeb();

    // Explicit square normalization: raw bytes 192x108 -> 108x108.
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
    expect(artBytes.first.sizes, '108x108');
    expect(await _decodeImageDimensions(artBytes.first.src), (108, 108));

    // Explicit square normalization: data: URI 192x108 -> 108x108.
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
    expect(artData.first.sizes, '108x108');
    expect(await _decodeImageDimensions(artData.first.src), (108, 108));

    // Linux auto-detection (webNormalizeArtworkSquare: null) also crops to 1:1.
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
      expect(artAuto.first.sizes, '108x108');
      expect(await _decodeImageDimensions(artAuto.first.src), (108, 108));
    }

    // Disabled normalization preserves original 192x108 dimensions.
    await platform.initialize(
      config: const MediaSessionConfig(webNormalizeArtworkSquare: false),
      callbacks: _noopCallbacks(),
    );
    await platform.updateItem(
      MediaItem<Object?>(
        id: 'rect-unscaled',
        title: 'Widescreen Original',
        artwork: MediaArtwork(rectPng, mimeType: 'image/png'),
      ),
    );
    final metaRaw = web.window.navigator.mediaSession.metadata;
    expect(metaRaw, isNotNull);
    final artRaw = metaRaw!.artwork.toDart;
    expect(artRaw, hasLength(1));
    expect(await _decodeImageDimensions(artRaw.first.src), (192, 108));

    await platform.dispose();
  });
}
