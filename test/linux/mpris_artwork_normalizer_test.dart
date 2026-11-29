@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:media_session/src/linux/mpris_artwork_normalizer_io.dart';
import 'package:media_session/src/models/media_artwork.dart';

Uint8List _makeSolidPng({
  required int width,
  required int height,
  int r = 120,
  int g = 60,
  int b = 220,
  int a = 255,
}) {
  final rgba = Uint8List(width * height * 4);
  for (var i = 0; i < rgba.length; i += 4) {
    rgba[i] = r;
    rgba[i + 1] = g;
    rgba[i + 2] = b;
    rgba[i + 3] = a;
  }
  return MprisArtworkNormalizer.encodeRgbaToPng(rgba, width, height);
}

Future<({int width, int height})> _decodePngDimensions(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      return (width: descriptor.width, height: descriptor.height);
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;
  late Directory cacheDir;
  late Directory sourceDir;
  late MprisArtworkNormalizer normalizer;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('mpris_art_test_');
    cacheDir = Directory('${tempRoot.path}/cache')..createSync();
    sourceDir = Directory('${tempRoot.path}/src')..createSync();
    MprisArtworkNormalizer.cacheDirectoryOverride = cacheDir;
    normalizer = MprisArtworkNormalizer();
  });

  tearDown(() async {
    MprisArtworkNormalizer.cacheDirectoryOverride = null;
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  group('Fnv64 hashing and pixel helpers', () {
    test('produces deterministic, fixed-width hashes that separate collisions',
        () {
      final h1 = MprisArtworkNormalizer.fnv64HexFromString('a-b');
      final h2 = MprisArtworkNormalizer.fnv64HexFromString('a/b');
      final h3 = MprisArtworkNormalizer.fnv64HexFromString('ab');
      final h4 = MprisArtworkNormalizer.fnv64HexFromString('ba');

      expect(h1, hasLength(16));
      expect(h1, equals(MprisArtworkNormalizer.fnv64HexFromString('a-b')));
      expect(h1, isNot(equals(h2)));
      expect(h3, isNot(equals(h4)));
    });

    test('cropCenterSquareRgba extracts centered square for landscape & portrait',
        () {
      // 4x2 pixels labeled sequentially by R channel: 0..7.
      final landscape = Uint8List(4 * 2 * 4);
      for (var p = 0; p < 8; p++) {
        landscape[p * 4] = p;
        landscape[p * 4 + 3] = 255;
      }
      final croppedLandscape = MprisArtworkNormalizer.cropCenterSquareRgba(
        landscape,
        srcWidth: 4,
        srcHeight: 2,
      );
      expect(
        <int>[
          croppedLandscape[0],
          croppedLandscape[4],
          croppedLandscape[8],
          croppedLandscape[12],
        ],
        <int>[1, 2, 5, 6],
      );

      // 2x4 portrait: middle two rows are indices 2,3 and 4,5.
      final portrait = Uint8List(2 * 4 * 4);
      for (var p = 0; p < 8; p++) {
        portrait[p * 4] = p;
        portrait[p * 4 + 3] = 255;
      }
      final croppedPortrait = MprisArtworkNormalizer.cropCenterSquareRgba(
        portrait,
        srcWidth: 2,
        srcHeight: 4,
      );
      expect(
        <int>[
          croppedPortrait[0],
          croppedPortrait[4],
          croppedPortrait[8],
          croppedPortrait[12],
        ],
        <int>[2, 3, 4, 5],
      );
    });

    test('encodeRgbaToPng writes valid PNG readable by ImageDescriptor',
        () async {
      final png = _makeSolidPng(width: 96, height: 48);
      final dims = await _decodePngDimensions(png);
      expect(dims.width, 96);
      expect(dims.height, 48);
    });
  });

  group('MprisArtworkNormalizer.prepare', () {
    test('leaves square local PNG untouched with zero derived disk writes',
        () async {
      final squareFile = File('${sourceDir.path}/square.png');
      await squareFile.writeAsBytes(_makeSolidPng(width: 128, height: 128));

      final uri = await normalizer.prepare(MediaArtwork(squareFile.path));
      expect(uri, Uri.file(squareFile.path).toString());
      expect(cacheDir.listSync(), isEmpty);
    });

    test('center-crops landscape local PNG to 1:1 and caches subsequent calls',
        () async {
      final wideFile = File('${sourceDir.path}/wide.png');
      await wideFile.writeAsBytes(_makeSolidPng(width: 320, height: 160));

      final uri = await normalizer.prepare(MediaArtwork(wideFile.path));
      expect(uri, isNotNull);
      expect(uri, isNot(Uri.file(wideFile.path).toString()));

      final outFile = File(Uri.parse(uri!).toFilePath());
      expect(await outFile.exists(), isTrue);
      final dims = await _decodePngDimensions(await outFile.readAsBytes());
      expect(dims.width, 160);
      expect(dims.height, 160);

      final key = MprisArtworkNormalizer.keyForArtwork(
        MediaArtwork(wideFile.path),
      );
      expect(normalizer.getCachedUri(key), uri);
      expect(await normalizer.prepare(MediaArtwork(wideFile.path)), uri);
    });

    test('caps oversized portrait PNGs at 256x256 square PNG', () async {
      final tallFile = File('${sourceDir.path}/tall.png');
      await tallFile.writeAsBytes(_makeSolidPng(width: 400, height: 800));

      final uri = await normalizer.prepare(MediaArtwork(tallFile.path));
      expect(uri, isNotNull);
      final dims = await _decodePngDimensions(
        await File(Uri.parse(uri!).toFilePath()).readAsBytes(),
      );
      expect(dims.width, MprisArtworkNormalizer.maxSquareSize);
      expect(dims.height, MprisArtworkNormalizer.maxSquareSize);
    });

    test('skips local cropping when normalizeSquare is false', () async {
      final wideFile = File('${sourceDir.path}/wide_raw.png');
      await wideFile.writeAsBytes(_makeSolidPng(width: 320, height: 160));

      final uri = await normalizer.prepare(
        MediaArtwork(wideFile.path),
        normalizeSquare: false,
      );
      expect(uri, Uri.file(wideFile.path).toString());
      expect(cacheDir.listSync(), isEmpty);
    });

    test('persists in-memory bytes and data URIs as 1:1 PNGs and passes HTTP URLs',
        () async {
      final rawWide = _makeSolidPng(width: 120, height: 60);
      final memUri = await normalizer.prepare(MediaArtwork(rawWide));
      expect(memUri, isNotNull);
      final memDims = await _decodePngDimensions(
        await File(Uri.parse(memUri!).toFilePath()).readAsBytes(),
      );
      expect(memDims.width, 60);
      expect(memDims.height, 60);

      final rawNonSquareUri = await normalizer.prepare(
        MediaArtwork(rawWide, mimeType: 'image/png'),
        normalizeSquare: false,
      );
      expect(rawNonSquareUri, isNotNull);
      final rawDims = await _decodePngDimensions(
        await File(Uri.parse(rawNonSquareUri!).toFilePath()).readAsBytes(),
      );
      expect(rawDims.width, 120);
      expect(rawDims.height, 60);

      final dataUriString =
          'data:image/png;base64,${base64Encode(_makeSolidPng(width: 80, height: 40))}';
      final fromData = await normalizer.prepare(MediaArtwork(dataUriString));
      expect(fromData, isNotNull);
      final dataDims = await _decodePngDimensions(
        await File(Uri.parse(fromData!).toFilePath()).readAsBytes(),
      );
      expect(dataDims.width, 40);
      expect(dataDims.height, 40);

      const remoteUrl = 'https://cdn.example.com/album.jpg';
      expect(await normalizer.prepare(MediaArtwork(remoteUrl)), remoteUrl);
    });

    test('bounds disk cache strictly to at most 32 files', () async {
      for (var i = 0; i < 36; i++) {
        final png = _makeSolidPng(width: 16, height: 8, r: i * 5);
        await normalizer.prepare(MediaArtwork(png));
      }

      expect(cacheDir.listSync().length, lessThanOrEqualTo(32));
    });
  });
}
