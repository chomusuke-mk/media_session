import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data' show ByteData, BytesBuilder, Endian, Uint32List;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../logging/media_session_logger.dart';
import '../models/media_artwork.dart';

/// Normalizes [MediaArtwork] inputs on Linux into bounded 1:1 square PNG
/// `file://` URIs suitable for MPRIS2 `mpris:artUrl`.
///
/// Desktop notification shells such as GNOME Shell stretch rectangular artwork
/// to fit a fixed square box. Already-square local files are forwarded directly
/// with zero re-encoding or extra disk writes, while non-square local files,
/// inline `data:` URIs, and in-memory byte arrays are center-cropped to `1:1`
/// (at most [maxSquareSize] pixels) and persisted in a bounded LRU disk cache.
class MprisArtworkNormalizer {
  /// Creates an [MprisArtworkNormalizer] instance.
  MprisArtworkNormalizer();

  /// Maximum width and height in pixels for normalized square MPRIS artwork.
  static const int maxSquareSize = 256;

  static const double _squareAspectTolerance = 1.02;
  static const int _maxMemoryEntries = 128;
  static const int _maxDiskEntries = 32;
  static const int _isolateEncodePixelThreshold = 128 * 128;
  static final RegExp _schemeRegex = RegExp(r'^([A-Za-z][A-Za-z0-9+.-]*):');
  static final Expando<String> _artworkBytesDigestCache =
      Expando<String>('mpris_art_fnv64');

  /// Optional test override replacing the default system temporary cache
  /// directory.
  @visibleForTesting
  static Directory? cacheDirectoryOverride;

  final LinkedHashMap<String, String> _resolvedCache =
      LinkedHashMap<String, String>();
  final Map<String, Future<String?>> _inFlight = <String, Future<String?>>{};

  /// Computes a deterministic 64-bit FNV-1a hexadecimal digest over [bytes]
  /// using two independent 32-bit lanes and zero external crypto packages.
  static String fnv64HexFromBytes(List<int> bytes) {
    var h1 = 0x811c9dc5;
    var h2 = 0x9e3779b9;
    for (var i = 0; i < bytes.length; i++) {
      final b = bytes[i] & 0xff;
      h1 = ((h1 ^ b) * 0x01000193) & 0xffffffff;
      h2 = ((h2 ^ ((b + i) & 0xff)) * 0x01000193) & 0xffffffff;
    }
    return '${h1.toRadixString(16).padLeft(8, '0')}'
        '${h2.toRadixString(16).padLeft(8, '0')}';
  }

  /// Computes a deterministic 64-bit FNV-1a hexadecimal digest over UTF-8
  /// encoded [input].
  static String fnv64HexFromString(String input) =>
      fnv64HexFromBytes(utf8.encode(input));

  static String _digestForArtworkBytes(MediaArtwork artwork, Uint8List bytes) {
    final cached = _artworkBytesDigestCache[artwork];
    if (cached != null) return cached;
    final digest = fnv64HexFromBytes(bytes);
    _artworkBytesDigestCache[artwork] = digest;
    return digest;
  }

  /// Builds a deterministic cache key for [artwork] scoped by whether square
  /// normalization ([normalizeSquare]) is requested.
  static String keyForArtwork(
    MediaArtwork artwork, {
    bool normalizeSquare = true,
  }) {
    final mode = normalizeSquare ? 'sq' : 'raw';
    final bytes = artwork.bytes;
    if (bytes != null) {
      return '$mode:bytes:${_digestForArtworkBytes(artwork, bytes)}:${bytes.length}';
    }
    return '$mode:uri:${artwork.uri ?? ''}';
  }

  /// Resolves a [rawUri] string or local filesystem path into a canonical
  /// `http://`, `https://`, or `file://` [Uri], returning `null` for schemes
  /// unsuitable as direct MPRIS `mpris:artUrl` targets (such as `data:`, `blob:`,
  /// `content:`, or `asset:`).
  static Uri? resolveLocalOrRemoteUri(String rawUri) {
    final trimmed = rawUri.trim();
    if (trimmed.isEmpty) return null;

    final schemeMatch = _schemeRegex.firstMatch(trimmed);
    if (schemeMatch != null) {
      final scheme = schemeMatch.group(1)!.toLowerCase();
      // Guard single-letter Windows drive prefixes if malformed strings appear.
      if (scheme.length > 1) {
        if (scheme == 'http' || scheme == 'https' || scheme == 'file') {
          return Uri.tryParse(trimmed);
        }
        return null;
      }
    }

    return Uri.file(File(trimmed).absolute.path);
  }

  /// Returns a previously resolved `mpris:artUrl` URI for [key] in $O(1)$,
  /// refreshing its LRU rank when found.
  String? getCachedUri(String key) {
    final hit = _resolvedCache.remove(key);
    if (hit == null) return null;
    _resolvedCache[key] = hit;
    return hit;
  }

  /// Clears in-memory cache mappings while letting active file writes settle.
  void clearMemoryCache() {
    _resolvedCache.clear();
    _inFlight.clear();
  }

  /// Resolves [artwork] into a distortion-free `mpris:artUrl` URI string,
  /// optionally applying 1:1 center-cropping when [normalizeSquare] is `true`.
  ///
  /// Concurrent calls with the same effective key share one in-flight operation.
  Future<String?> prepare(
    MediaArtwork artwork, {
    bool normalizeSquare = true,
  }) async {
    final cacheKey = keyForArtwork(artwork, normalizeSquare: normalizeSquare);
    final cached = getCachedUri(cacheKey);
    if (cached != null) return cached;

    final pending = _inFlight[cacheKey];
    if (pending != null) return pending;

    final future = _prepareImpl(
      cacheKey,
      artwork,
      normalizeSquare: normalizeSquare,
    );
    _inFlight[cacheKey] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlight[cacheKey], future)) {
        _inFlight.remove(cacheKey);
      }
    }
  }

  Future<String?> _prepareImpl(
    String cacheKey,
    MediaArtwork artwork, {
    required bool normalizeSquare,
  }) async {
    final rawBytes = artwork.bytes;
    if (rawBytes != null) {
      return _prepareBytes(
        cacheKey,
        rawBytes,
        mimeType: artwork.mimeType,
        normalizeSquare: normalizeSquare,
        precomputedHash: _digestForArtworkBytes(artwork, rawBytes),
      );
    }

    final rawUri = artwork.uri?.trim() ?? '';
    if (rawUri.isEmpty) return null;

    if (rawUri.toLowerCase().startsWith('data:')) {
      try {
        final parsed = UriData.parse(rawUri);
        final decodedBytes = parsed.contentAsBytes();
        if (decodedBytes.isEmpty) return null;
        return await _prepareBytes(
          cacheKey,
          decodedBytes,
          mimeType: artwork.mimeType ?? parsed.mimeType,
          normalizeSquare: normalizeSquare,
        );
      } catch (e) {
        MediaSessionLogger.debug(
          'Malformed data URI artwork ignored on Linux: $e',
          tag: 'mpris-art',
        );
        return null;
      }
    }

    return _prepareFromUri(cacheKey, rawUri, normalizeSquare: normalizeSquare);
  }

  Future<String?> _prepareFromUri(
    String cacheKey,
    String rawUri, {
    required bool normalizeSquare,
  }) async {
    final resolvedUri = resolveLocalOrRemoteUri(rawUri);
    if (resolvedUri == null) {
      MediaSessionLogger.debug(
        'Unsupported Linux MPRIS artwork URI scheme: "$rawUri"',
        tag: 'mpris-art',
      );
      return null;
    }

    final resolvedStr = resolvedUri.toString();
    if (resolvedUri.scheme != 'file' || !normalizeSquare) {
      _recordMemoryCache(cacheKey, resolvedStr);
      return resolvedStr;
    }

    final String localPath;
    try {
      localPath = resolvedUri.toFilePath();
    } catch (_) {
      _recordMemoryCache(cacheKey, resolvedStr);
      return resolvedStr;
    }

    final file = File(localPath);
    if (!await file.exists()) {
      _recordMemoryCache(cacheKey, resolvedStr);
      return resolvedStr;
    }

    final FileStat stat;
    try {
      stat = await file.stat();
    } catch (_) {
      _recordMemoryCache(cacheKey, resolvedStr);
      return resolvedStr;
    }
    if (stat.size <= 0) {
      _recordMemoryCache(cacheKey, resolvedStr);
      return resolvedStr;
    }

    final cacheDir = _resolveCacheDir();
    final cacheId = fnv64HexFromString(
      '$localPath|${stat.size}|${stat.modified.millisecondsSinceEpoch}',
    );
    final targetPath =
        '${cacheDir.path}${Platform.pathSeparator}${cacheId}_sq$maxSquareSize.png';
    final targetFile = File(targetPath);

    try {
      if (await targetFile.exists() && await targetFile.length() > 0) {
        final targetUri = Uri.file(targetPath).toString();
        _recordMemoryCache(cacheKey, targetUri);
        return targetUri;
      }
    } catch (_) {}

    final Uint8List sourceBytes;
    try {
      sourceBytes = await file.readAsBytes();
    } catch (e) {
      MediaSessionLogger.debug(
        'Failed reading artwork file "$localPath": $e',
        tag: 'mpris-art',
      );
      _recordMemoryCache(cacheKey, resolvedStr);
      return resolvedStr;
    }
    if (sourceBytes.isEmpty) {
      _recordMemoryCache(cacheKey, resolvedStr);
      return resolvedStr;
    }

    final normalizedPng = await _normalizeBytesToSquarePng(
      sourceBytes,
      forceEncodeIfSquare: false,
    );
    if (normalizedPng == null) {
      _recordMemoryCache(cacheKey, resolvedStr);
      return resolvedStr;
    }

    final written = await _writeCacheFileAtomic(
      cacheDir,
      targetPath,
      normalizedPng,
    );
    final resultUri = written ? Uri.file(targetPath).toString() : resolvedStr;
    _recordMemoryCache(cacheKey, resultUri);
    return resultUri;
  }

  Future<String?> _prepareBytes(
    String cacheKey,
    Uint8List bytes, {
    required String? mimeType,
    required bool normalizeSquare,
    String? precomputedHash,
  }) async {
    if (bytes.isEmpty) return null;

    final cacheDir = _resolveCacheDir();
    final hash = precomputedHash ?? fnv64HexFromBytes(bytes);

    if (normalizeSquare) {
      final targetPath =
          '${cacheDir.path}${Platform.pathSeparator}live_${hash}_sq$maxSquareSize.png';
      final targetFile = File(targetPath);
      try {
        if (await targetFile.exists() && await targetFile.length() > 0) {
          final targetUri = Uri.file(targetPath).toString();
          _recordMemoryCache(cacheKey, targetUri);
          return targetUri;
        }
      } catch (_) {}

      final normalizedPng = await _normalizeBytesToSquarePng(
        bytes,
        forceEncodeIfSquare: true,
      );
      if (normalizedPng != null) {
        final written = await _writeCacheFileAtomic(
          cacheDir,
          targetPath,
          normalizedPng,
        );
        if (written) {
          final targetUri = Uri.file(targetPath).toString();
          _recordMemoryCache(cacheKey, targetUri);
          return targetUri;
        }
      }
    }

    final ext = _inferExtension(bytes, mimeType: mimeType);
    final rawPath =
        '${cacheDir.path}${Platform.pathSeparator}live_${hash}_raw$ext';
    final rawFile = File(rawPath);
    try {
      if (await rawFile.exists() && await rawFile.length() > 0) {
        final rawFileUri = Uri.file(rawPath).toString();
        _recordMemoryCache(cacheKey, rawFileUri);
        return rawFileUri;
      }
    } catch (_) {}

    final writtenRaw = await _writeCacheFileAtomic(cacheDir, rawPath, bytes);
    if (!writtenRaw) return null;

    final rawFileUri = Uri.file(rawPath).toString();
    _recordMemoryCache(cacheKey, rawFileUri);
    return rawFileUri;
  }

  static String _inferExtension(Uint8List bytes, {String? mimeType}) {
    final normalizedMime = mimeType?.trim().toLowerCase();
    if (normalizedMime != null) {
      if (normalizedMime.contains('jpeg') || normalizedMime.contains('jpg')) {
        return '.jpg';
      }
      if (normalizedMime.contains('webp')) return '.webp';
      if (normalizedMime.contains('gif')) return '.gif';
      if (normalizedMime.contains('png')) return '.png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xff &&
        bytes[1] == 0xd8 &&
        bytes[2] == 0xff) {
      return '.jpg';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return '.webp';
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38) {
      return '.gif';
    }
    return '.png';
  }

  void _recordMemoryCache(String key, String uri) {
    _resolvedCache.remove(key);
    _resolvedCache[key] = uri;
    while (_resolvedCache.length > _maxMemoryEntries) {
      _resolvedCache.remove(_resolvedCache.keys.first);
    }
  }

  static Directory _resolveCacheDir() {
    final override = cacheDirectoryOverride;
    if (override != null) return override;
    return Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}media_session_mpris_art',
    );
  }

  static Future<bool> _writeCacheFileAtomic(
    Directory cacheDir,
    String targetPath,
    Uint8List bytes,
  ) async {
    try {
      if (!await cacheDir.exists()) {
        await cacheDir.create(recursive: true);
      }
      final rand = math.Random().nextInt(1 << 30);
      final tempFile = File('$targetPath.$pid.$rand.tmp');
      try {
        await tempFile.writeAsBytes(bytes, flush: false);
        await tempFile.rename(targetPath);
      } catch (_) {
        try {
          if (await tempFile.exists()) {
            await tempFile.delete();
          }
        } catch (_) {}
        final targetFile = File(targetPath);
        if (!await targetFile.exists() || await targetFile.length() <= 0) {
          await targetFile.writeAsBytes(bytes, flush: false);
        }
      }
      await _pruneDiskCache(cacheDir, targetPath);
      return true;
    } catch (e) {
      MediaSessionLogger.debug(
        'Failed writing cached MPRIS artwork "$targetPath": $e',
        tag: 'mpris-art',
      );
      return false;
    }
  }

  static bool _isCachedImageFile(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif');
  }

  static Future<void> _pruneDiskCache(
    Directory cacheDir,
    String keepPath,
  ) async {
    try {
      final cachedFiles = <({File file, DateTime modified})>[];
      await for (final entity in cacheDir.list(
        recursive: false,
        followLinks: false,
      )) {
        if (entity is File && _isCachedImageFile(entity.path)) {
          final st = await entity.stat();
          cachedFiles.add((file: entity, modified: st.modified));
        }
      }
      if (cachedFiles.length <= _maxDiskEntries) return;
      cachedFiles.sort((a, b) => a.modified.compareTo(b.modified));
      var toDelete = cachedFiles.length - _maxDiskEntries;
      for (final entry in cachedFiles) {
        if (toDelete <= 0) break;
        if (entry.file.path == keepPath) continue;
        try {
          await entry.file.delete();
          toDelete--;
        } catch (_) {}
      }
    } catch (_) {}
  }

  static Future<Uint8List?> _normalizeBytesToSquarePng(
    Uint8List sourceBytes, {
    required bool forceEncodeIfSquare,
  }) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(sourceBytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final srcW = descriptor.width;
      final srcH = descriptor.height;
      if (srcW <= 0 || srcH <= 0) return null;

      final minSide = math.min(srcW, srcH);
      final maxSide = math.max(srcW, srcH);
      final isAlreadySquare = maxSide <= minSide * _squareAspectTolerance;
      if (isAlreadySquare && !forceEncodeIfSquare) {
        return null;
      }

      // Constrain only the shorter axis when downscaling so aspect ratio is
      // strictly preserved prior to center-cropping.
      final targetSize = math.min(minSide, maxSquareSize);
      if (minSide > targetSize) {
        if (srcW >= srcH) {
          codec = await descriptor.instantiateCodec(targetHeight: targetSize);
        } else {
          codec = await descriptor.instantiateCodec(targetWidth: targetSize);
        }
      } else {
        codec = await descriptor.instantiateCodec();
      }

      final frame = await codec.getNextFrame();
      image = frame.image;
      final decW = image.width;
      final decH = image.height;
      if (decW <= 0 || decH <= 0) return null;

      final byteData = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (byteData == null) return null;

      final cropSide = math.min(decW, decH);
      final srcRgba = byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );
      if (decW * decH >= _isolateEncodePixelThreshold) {
        return await _encodeCroppedSquarePngOffIsolate(
          srcRgba,
          decW,
          decH,
          cropSide,
        );
      }
      return _cropAndEncodeSquarePng(srcRgba, decW, decH, cropSide);
    } catch (e) {
      MediaSessionLogger.debug(
        'Failed normalizing MPRIS artwork bytes: $e',
        tag: 'mpris-art',
      );
      return null;
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  static Future<Uint8List> _encodeCroppedSquarePngOffIsolate(
    Uint8List srcRgba,
    int decW,
    int decH,
    int cropSide,
  ) {
    return Isolate.run(
      () => _cropAndEncodeSquarePng(srcRgba, decW, decH, cropSide),
    );
  }

  static Uint8List _cropAndEncodeSquarePng(
    Uint8List srcRgba,
    int decW,
    int decH,
    int cropSide,
  ) {
    final croppedRgba = cropCenterSquareRgba(
      srcRgba,
      srcWidth: decW,
      srcHeight: decH,
    );
    return encodeRgbaToPng(croppedRgba, cropSide, cropSide);
  }

  /// Extracts a centered `side x side` square from unassociated RGBA pixels of
  /// dimensions [srcWidth] by [srcHeight], where `side = min(srcWidth, srcHeight)`.
  @visibleForTesting
  static Uint8List cropCenterSquareRgba(
    Uint8List srcRgba, {
    required int srcWidth,
    required int srcHeight,
  }) {
    final side = math.min(srcWidth, srcHeight);
    if (srcWidth == side && srcHeight == side) {
      return srcRgba;
    }
    final offsetX = (srcWidth - side) ~/ 2;
    final offsetY = (srcHeight - side) ~/ 2;
    final dst = Uint8List(side * side * 4);
    final srcRowBytes = srcWidth * 4;
    final dstRowBytes = side * 4;
    for (var y = 0; y < side; y++) {
      final srcStart = (offsetY + y) * srcRowBytes + offsetX * 4;
      final dstStart = y * dstRowBytes;
      dst.setRange(dstStart, dstStart + dstRowBytes, srcRgba, srcStart);
    }
    return dst;
  }

  static const List<int> _pngSignature = <int>[
    137,
    80,
    78,
    71,
    13,
    10,
    26,
    10,
  ];
  static const List<int> _ihdrType = <int>[73, 72, 68, 82];
  static const List<int> _idatType = <int>[73, 68, 65, 84];
  static const List<int> _iendType = <int>[73, 69, 78, 68];

  static final Uint32List _crcTable = _buildCrcTable();

  static Uint32List _buildCrcTable() {
    final table = Uint32List(256);
    for (var n = 0; n < 256; n++) {
      var c = n;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
      }
      table[n] = c;
    }
    return table;
  }

  static int _crc32(List<int> typeBytes, Uint8List data) {
    var c = 0xffffffff;
    for (final b in typeBytes) {
      c = _crcTable[(c ^ b) & 0xff] ^ (c >>> 8);
    }
    for (var i = 0; i < data.length; i++) {
      c = _crcTable[(c ^ data[i]) & 0xff] ^ (c >>> 8);
    }
    return (c ^ 0xffffffff) & 0xffffffff;
  }

  static void _appendChunk(
    BytesBuilder builder,
    List<int> typeBytes,
    Uint8List data,
  ) {
    final header = ByteData(8);
    header.setUint32(0, data.length, Endian.big);
    builder.add(header.buffer.asUint8List(0, 4));
    builder.add(typeBytes);
    builder.add(data);
    final crcBytes = ByteData(4);
    crcBytes.setUint32(0, _crc32(typeBytes, data), Endian.big);
    builder.add(crcBytes.buffer.asUint8List());
  }

  /// Encodes unassociated 8-bit [rgba] pixel data of size [width] by [height]
  /// into an RFC 2083 RGBA PNG byte buffer.
  @visibleForTesting
  static Uint8List encodeRgbaToPng(Uint8List rgba, int width, int height) {
    final rowBytes = width * 4;
    final rawScanlines = Uint8List(height * (1 + rowBytes));
    for (var y = 0; y < height; y++) {
      final dstOffset = y * (1 + rowBytes);
      rawScanlines[dstOffset] = 0;
      rawScanlines.setRange(
        dstOffset + 1,
        dstOffset + 1 + rowBytes,
        rgba,
        y * rowBytes,
      );
    }

    final compressed = Uint8List.fromList(
      ZLibEncoder(level: 3).convert(rawScanlines),
    );

    final ihdrData = ByteData(13)
      ..setUint32(0, width, Endian.big)
      ..setUint32(4, height, Endian.big)
      ..setUint8(8, 8)
      ..setUint8(9, 6)
      ..setUint8(10, 0)
      ..setUint8(11, 0)
      ..setUint8(12, 0);

    final out = BytesBuilder(copy: false);
    out.add(_pngSignature);
    _appendChunk(out, _ihdrType, ihdrData.buffer.asUint8List());
    _appendChunk(out, _idatType, compressed);
    _appendChunk(out, _iendType, Uint8List(0));
    return out.toBytes();
  }
}
