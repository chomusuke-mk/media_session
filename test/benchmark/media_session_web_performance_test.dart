@TestOn('browser')
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_session/media_session.dart';
import 'package:media_session/media_session_web.dart';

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

Uint8List _buildSolidRgbPng(int width, int height) {
  final raw = BytesBuilder(copy: false);
  for (var y = 0; y < height; y++) {
    raw.addByte(0);
    for (var x = 0; x < width; x++) {
      raw
        ..addByte(24)
        ..addByte(140)
        ..addByte(210);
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

void _logBench(String line) {
  // ignore: avoid_print
  print('[WEB_BENCH] $line');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Browser navigator.mediaSession state updates, Blob reuse, and canvas crop benchmark',
      () async {
    final platform = MediaSessionWeb();
    await platform.initialize(
      config: const MediaSessionConfig(webNormalizeArtworkSquare: false),
      callbacks: _noopCallbacks(),
    );

    final smallPng = _buildSolidRgbPng(64, 64);
    final cachedArtwork = MediaArtwork(smallPng, mimeType: 'image/png');
    final baseTime = DateTime.utc(2026, 11, 30, 12, 0, 0);

    await platform.updateItem(
      MediaItem<Object?>(
        id: 'web-real-1',
        title: 'Real Browser Track',
        subtitle: 'Chomusuke',
        duration: const Duration(minutes: 3),
        artwork: cachedArtwork,
      ),
    );

    final steadyState = MediaPlaybackState(
      playing: true,
      processingState: MediaProcessingState.ready,
      position: const Duration(seconds: 12),
      positionUpdatedAt: baseTime,
      canGoNext: true,
      canGoPrevious: true,
      enabledActions: const <MediaAction>{
        MediaAction.play,
        MediaAction.pause,
        MediaAction.stop,
        MediaAction.seek,
        MediaAction.skipToNext,
        MediaAction.skipToPrevious,
      },
    );

    // Warmup.
    for (var i = 0; i < 50; i++) {
      await platform.updatePlaybackState(
        steadyState.copyWith(position: Duration(seconds: 12, milliseconds: i)),
      );
    }

    // 1. 2,000 browser state + position + action-diff updates.
    final stateSw = Stopwatch()..start();
    for (var i = 0; i < 2000; i++) {
      await platform.updatePlaybackState(
        steadyState.copyWith(
          position: Duration(seconds: 12, milliseconds: i),
        ),
      );
    }
    stateSw.stop();
    _logBench(
      'web_browser.updatePlaybackState_2k: total=${stateSw.elapsedMicroseconds}us '
      'avg=${(stateSw.elapsedMicroseconds / 2000).toStringAsFixed(2)}us/op',
    );

    // 2. 200 updateItem calls reusing identical MediaArtwork Blob URL.
    final reuseSw = Stopwatch()..start();
    for (var i = 0; i < 200; i++) {
      await platform.updateItem(
        MediaItem<Object?>(
          id: 'web-real-1',
          title: 'Real Browser Track #$i',
          subtitle: 'Chomusuke',
          duration: const Duration(minutes: 3),
          artwork: cachedArtwork,
        ),
      );
    }
    reuseSw.stop();
    _logBench(
      'web_browser.updateItem_blob_reuse_200: total=${reuseSw.elapsedMicroseconds}us '
      'avg=${(reuseSw.elapsedMicroseconds / 200).toStringAsFixed(2)}us/op',
    );

    // 3. 10 cold rectangular 320x180 PNG -> 180x180 canvas crop + toBlob normalizations.
    await platform.initialize(
      config: const MediaSessionConfig(webNormalizeArtworkSquare: true),
      callbacks: _noopCallbacks(),
    );
    final widePng = _buildSolidRgbPng(320, 180);
    final cropSw = Stopwatch()..start();
    for (var i = 0; i < 10; i++) {
      final copy = Uint8List.fromList(widePng);
      await platform.updateItem(
        MediaItem<Object?>(
          id: 'web-crop-$i',
          title: 'Crop Track $i',
          duration: const Duration(minutes: 3),
          artwork: MediaArtwork(copy, mimeType: 'image/png'),
        ),
      );
    }
    cropSw.stop();
    _logBench(
      'web_browser.canvas_square_crop_320x180_10: total=${cropSw.elapsedMilliseconds}ms '
      'avg=${(cropSw.elapsedMicroseconds / 10 / 1000.0).toStringAsFixed(2)}ms/op',
    );

    await platform.dispose();
  });
}
