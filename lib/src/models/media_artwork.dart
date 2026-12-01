import 'package:flutter/foundation.dart';

/// Immutable artwork descriptor accepted by [MediaItem] across all platforms.
///
/// A single unified constructor [MediaArtwork.new] accepts any of:
/// - a [Uri] (`file://`, `http://`, `https://`, `data:`, `blob:`, `content://`,
///   or `android.resource://`),
/// - a [String] (local file path, URI string, or Flutter asset/package URI),
/// - raw encoded image bytes as [Uint8List] or `List<int>`.
@immutable
class MediaArtwork {
  /// Creates a [MediaArtwork] from a unified [source] (`Uri`, `String`,
  /// `Uint8List`, or `List<int>`) with an optional normalized [mimeType].
  ///
  /// Throws an [ArgumentError] if [source] is an unsupported type, a blank URI
  /// or string, or an empty byte list.
  factory MediaArtwork(Object source, {String? mimeType}) {
    final normalizedMimeType = _normalizeOptionalString(mimeType);
    if (source is Uri) {
      final raw = source.toString().trim();
      if (raw.isEmpty) {
        throw ArgumentError.value(
          source,
          'source',
          'MediaArtwork Uri must not be empty.',
        );
      }
      return MediaArtwork._(
        uri: raw,
        mimeType: normalizedMimeType,
      );
    }
    if (source is String) {
      final raw = source.trim();
      if (raw.isEmpty) {
        throw ArgumentError.value(
          source,
          'source',
          'MediaArtwork String source must not be empty.',
        );
      }
      return MediaArtwork._(
        uri: raw,
        mimeType: normalizedMimeType,
      );
    }
    if (source is List<int>) {
      if (source.isEmpty) {
        throw ArgumentError.value(
          source,
          'source',
          'MediaArtwork byte list must not be empty.',
        );
      }
      final copied = Uint8List.fromList(source);
      return MediaArtwork._(
        // Avoid UnmodifiableUint8ListView on Web so bytes remain a native
        // JS Uint8Array compatible with dart:js_interop and Image.memory.
        bytes: kIsWeb ? copied : copied.asUnmodifiableView(),
        bytesSampledHash: _hashBytesSampled(copied),
        mimeType: normalizedMimeType,
      );
    }
    throw ArgumentError.value(
      source,
      'source',
      'Unsupported MediaArtwork source type ${source.runtimeType}. '
          'Expected Uri, String, Uint8List, or List<int>.',
    );
  }

  const MediaArtwork._({
    this.uri,
    Uint8List? bytes,
    int? bytesSampledHash,
    this.mimeType,
  })  : _bytes = bytes,
        _bytesSampledHash = bytesSampledHash;

  /// URI or local file path pointing to the artwork, or `null` when backed by
  /// in-memory [bytes].
  final String? uri;

  final Uint8List? _bytes;
  final int? _bytesSampledHash;

  /// Defensively copied encoded artwork bytes (for example PNG, JPEG, or WebP),
  /// or `null` when backed by [uri].
  ///
  /// Wrapped in an unmodifiable view on native platforms, and stored as a
  /// freshly copied JS-backed [Uint8List] on Web so callers such as
  /// `Image.memory` and `dart:js_interop` receive a native typed array.
  Uint8List? get bytes => _bytes;

  /// Optional MIME type hint for encoded artwork bytes or ambiguous URIs
  /// (for example `'image/png'` or `'image/jpeg'`).
  final String? mimeType;

  /// Whether this artwork is backed by raw in-memory [bytes].
  bool get isMemory => _bytes != null;

  String get _lowerUri => (uri ?? '').toLowerCase();

  /// Whether this artwork points to a remote `http://` or `https://` resource.
  bool get isNetwork =>
      _lowerUri.startsWith('http://') || _lowerUri.startsWith('https://');

  /// Whether this artwork uses an inline `data:` or browser `blob:` URI.
  bool get isDataUri =>
      _lowerUri.startsWith('data:') || _lowerUri.startsWith('blob:');

  /// Whether this artwork uses an Android `content://` or `android.resource://`
  /// URI.
  bool get isContentUri =>
      _lowerUri.startsWith('content://') ||
      _lowerUri.startsWith('android.resource://');

  /// Whether this artwork targets a bundled Flutter asset (`asset://` or
  /// `package:`).
  bool get isAsset =>
      _lowerUri.startsWith('asset://') || _lowerUri.startsWith('package:');

  /// Whether this artwork points directly to a local file path or `file://` URI.
  bool get isFile =>
      !isMemory &&
      uri != null &&
      uri!.isNotEmpty &&
      !isNetwork &&
      !isDataUri &&
      !isContentUri &&
      !isAsset;

  static String? _normalizeOptionalString(String? value) {
    final trimmed = value?.trim();
    return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
  }

  static int _hashBytesSampled(Uint8List bytes) {
    var hash = bytes.length;
    final step = bytes.length > 32 ? bytes.length ~/ 16 : 1;
    for (var i = 0; i < bytes.length; i += step) {
      hash = Object.hash(hash, bytes[i]);
    }
    return Object.hash(hash, bytes[bytes.length - 1]);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! MediaArtwork ||
        other.uri != uri ||
        other.mimeType != mimeType) {
      return false;
    }
    final a = _bytes;
    final b = other._bytes;
    if (identical(a, b)) return true;
    if (a == null || b == null) return false;
    if (a.length != b.length || other._bytesSampledHash != _bytesSampledHash) {
      return false;
    }
    return listEquals(b, a);
  }

  @override
  int get hashCode => Object.hash(
        uri,
        mimeType,
        _bytesSampledHash,
      );

  @override
  String toString() {
    final mimeNote = mimeType != null ? ', mimeType: $mimeType' : '';
    if (_bytes != null) {
      return 'MediaArtwork(bytes: ${_bytes.length}$mimeNote)';
    }
    return 'MediaArtwork(uri: $uri$mimeNote)';
  }
}
