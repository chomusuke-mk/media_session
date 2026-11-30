import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:media_session/media_session.dart';

/// Caller-owned domain model attached directly as `<T>` to
/// `MediaItem<ExampleTrack>` and `MiniaudioPlayer`'s `AudioSource<ExampleTrack>`
/// without losing domain fields or duplicating metadata maps.
class ExampleTrack {
  /// Creates an [ExampleTrack].
  const ExampleTrack({
    required this.id,
    required this.title,
    required this.artist,
    required this.genre,
    required this.bpm,
    required this.artworkKindLabel,
    required this.isLiveStream,
    required this.accentColorValue,
    required this.duration,
    required this.artwork,
    required this.wavBytes,
  });

  /// Unique track identifier mirrored onto `MediaItem.id`.
  final String id;

  /// Track display title mirrored onto `MediaItem.title`.
  final String title;

  /// Artist / stream subtitle mirrored onto `MediaItem.subtitle`.
  final String artist;

  /// Caller-only genre label preserved strictly in Dart memory.
  final String genre;

  /// Caller-only tempo annotation preserved strictly in Dart memory.
  final int bpm;

  /// Human-readable description of the artwork representation showcased.
  final String artworkKindLabel;

  /// Whether this demo item behaves as an unbounded live radio stream.
  final bool isLiveStream;

  /// ARGB accent color rendered in the example UI.
  final int accentColorValue;

  /// Synthesized audio track duration.
  final Duration duration;

  /// Cover image supplied as `Uint8List`, `data:` URI, or remote URL.
  final MediaArtwork artwork;

  /// In-memory 16-bit PCM WAV bytes fed to `MiniaudioPlayer`.
  final Uint8List wavBytes;

  /// Converts this domain model into a minimal OS-facing [MediaItem].
  MediaItem<ExampleTrack> toMediaItem() {
    return MediaItem<ExampleTrack>(
      id: id,
      title: title,
      subtitle: artist,
      duration: isLiveStream ? null : duration,
      artwork: artwork,
      data: this,
    );
  }
}

/// Generates three distinct playable demo tracks demonstrating raw `Uint8List`
/// square artwork, a 16:9 `data:` URI artwork (for 1:1 Linux crop & direct WinRT
/// stream tests), and a remote URL live-stream item.
List<ExampleTrack> buildDemoTracks() {
  final auroraCoverBytes = buildDemoPngBytes(
    width: 128,
    height: 128,
    topColor: const (36, 98, 224),
    bottomColor: const (18, 214, 178),
    emblemColor: const (248, 250, 255),
  );

  final widescreenCoverBytes = buildDemoPngBytes(
    width: 192,
    height: 108,
    topColor: const (216, 74, 114),
    bottomColor: const (244, 158, 66),
    emblemColor: const (255, 248, 240),
  );
  final widescreenDataUri =
      'data:image/png;base64,${base64Encode(widescreenCoverBytes)}';

  return <ExampleTrack>[
    ExampleTrack(
      id: 'track-aurora',
      title: 'Aurora Arpeggio',
      artist: 'Media Session Ensemble',
      genre: 'Ambient Synth',
      bpm: 112,
      artworkKindLabel: '1:1 Uint8List bytes',
      isLiveStream: false,
      accentColorValue: 0xFF2462E0,
      duration: const Duration(seconds: 18),
      artwork: MediaArtwork(auroraCoverBytes, mimeType: 'image/png'),
      wavBytes: buildSynthTrackWav(
        duration: const Duration(seconds: 18),
        notesHz: const <double>[261.63, 329.63, 392.00, 493.88, 392.00, 329.63],
      ),
    ),
    ExampleTrack(
      id: 'track-horizon',
      title: 'Widescreen Horizon (16:9)',
      artist: 'Tachyon Acoustics',
      genre: 'Electronic',
      bpm: 124,
      artworkKindLabel: '16:9 data: URI',
      isLiveStream: false,
      accentColorValue: 0xFFD84A72,
      duration: const Duration(seconds: 22),
      artwork: MediaArtwork(widescreenDataUri),
      wavBytes: buildSynthTrackWav(
        duration: const Duration(seconds: 22),
        notesHz: const <double>[220.00, 261.63, 329.63, 440.00, 392.00, 293.66],
      ),
    ),
    ExampleTrack(
      id: 'track-live-radio',
      title: 'Deep Focus Live Stream',
      artist: '24/7 Synth Radio',
      genre: 'Live Radio',
      bpm: 96,
      artworkKindLabel: 'HTTPS URL + Live Stream',
      isLiveStream: true,
      accentColorValue: 0xFF1F9D88,
      duration: const Duration(seconds: 20),
      artwork: MediaArtwork(
        Uri.parse(
          'https://images.unsplash.com/photo-1511671782779-c97d3d27a1d4?auto=format&fit=crop&w=400&h=400&q=80',
        ),
        mimeType: 'image/jpeg',
      ),
      wavBytes: buildSynthTrackWav(
        duration: const Duration(seconds: 20),
        notesHz: const <double>[196.00, 246.94, 293.66, 392.00, 293.66, 246.94],
      ),
    ),
  ];
}

/// Builds a pure-Dart 16-bit PCM mono WAV buffer playing a smooth multi-note
/// harmonic arpeggio for offline playback inside `MiniaudioPlayer`.
Uint8List buildSynthTrackWav({
  required Duration duration,
  required List<double> notesHz,
  int sampleRate = 22050,
}) {
  final sampleCount = (duration.inMilliseconds * sampleRate) ~/ 1000;
  final dataBytes = sampleCount * 2;
  final buffer = ByteData(44 + dataBytes);

  void writeAscii(int offset, String text) {
    for (var i = 0; i < text.length; i++) {
      buffer.setUint8(offset + i, text.codeUnitAt(i));
    }
  }

  writeAscii(0, 'RIFF');
  buffer.setUint32(4, 36 + dataBytes, Endian.little);
  writeAscii(8, 'WAVE');
  writeAscii(12, 'fmt ');
  buffer.setUint32(16, 16, Endian.little);
  buffer.setUint16(20, 1, Endian.little); // PCM
  buffer.setUint16(22, 1, Endian.little); // Mono
  buffer.setUint32(24, sampleRate, Endian.little);
  buffer.setUint32(28, sampleRate * 2, Endian.little);
  buffer.setUint16(32, 2, Endian.little);
  buffer.setUint16(34, 16, Endian.little);
  writeAscii(36, 'data');
  buffer.setUint32(40, dataBytes, Endian.little);

  const noteStepSec = 0.45;
  final totalSec = sampleCount / sampleRate;
  for (var i = 0; i < sampleCount; i++) {
    final t = i / sampleRate;
    final noteIdx = (t / noteStepSec).floor() % notesHz.length;
    final noteLocalT = t - (t / noteStepSec).floor() * noteStepSec;
    final freq = notesHz[noteIdx];

    final attack = (noteLocalT / 0.03).clamp(0.0, 1.0);
    final decay = math.exp(-noteLocalT * 3.2);
    final edgeFade =
        (t < 0.05 ? t / 0.05 : (totalSec - t < 0.05 ? (totalSec - t) / 0.05 : 1.0))
            .clamp(0.0, 1.0);

    final fundamental = math.sin(2.0 * math.pi * freq * t);
    final overtone = 0.25 * math.sin(4.0 * math.pi * freq * t);
    final signal = (fundamental + overtone) * 0.28 * attack * decay * edgeFade;
    final pcm = (signal * 32767.0).round().clamp(-32768, 32767);
    buffer.setInt16(44 + i * 2, pcm, Endian.little);
  }

  return buffer.buffer.asUint8List();
}

/// Encodes a valid uncompressed RGB PNG image in pure Dart with gradient shading
/// and a centered geometric disc so artworks render cleanly across all targets
/// without `dart:io` or third-party image packages.
Uint8List buildDemoPngBytes({
  required int width,
  required int height,
  required (int, int, int) topColor,
  required (int, int, int) bottomColor,
  required (int, int, int) emblemColor,
}) {
  final raw = BytesBuilder(copy: false);
  final cx = (width - 1) / 2.0;
  final cy = (height - 1) / 2.0;
  final radius = math.min(width, height) * 0.28;

  for (var y = 0; y < height; y++) {
    raw.addByte(0); // Filter: None
    final ty = height > 1 ? y / (height - 1) : 0.0;
    for (var x = 0; x < width; x++) {
      final tx = width > 1 ? x / (width - 1) : 0.0;
      final t = ((ty * 0.7) + (tx * 0.3)).clamp(0.0, 1.0);
      var r = (topColor.$1 + (bottomColor.$1 - topColor.$1) * t).round();
      var g = (topColor.$2 + (bottomColor.$2 - topColor.$2) * t).round();
      var b = (topColor.$3 + (bottomColor.$3 - topColor.$3) * t).round();

      final dx = x - cx;
      final dy = y - cy;
      final dist = math.sqrt(dx * dx + dy * dy);
      if (dist <= radius && dist >= radius * 0.45) {
        r = emblemColor.$1;
        g = emblemColor.$2;
        b = emblemColor.$3;
      }
      raw.addByte(r.clamp(0, 255));
      raw.addByte(g.clamp(0, 255));
      raw.addByte(b.clamp(0, 255));
    }
  }

  final zlibPayload = _wrapZlibStoredBlocks(raw.takeBytes());
  final png = BytesBuilder(copy: false)
    ..add(const <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);

  final ihdr = ByteData(13)
    ..setUint32(0, width, Endian.big)
    ..setUint32(4, height, Endian.big)
    ..setUint8(8, 8) // 8-bit
    ..setUint8(9, 2) // RGB
    ..setUint8(10, 0)
    ..setUint8(11, 0)
    ..setUint8(12, 0);

  _writePngChunk(png, 'IHDR', ihdr.buffer.asUint8List());
  _writePngChunk(png, 'IDAT', zlibPayload);
  _writePngChunk(png, 'IEND', Uint8List(0));
  return png.takeBytes();
}

Uint8List _wrapZlibStoredBlocks(Uint8List raw) {
  final out = BytesBuilder(copy: false)..add(const <int>[0x78, 0x01]);
  const maxBlock = 65535;
  var offset = 0;
  while (offset < raw.length || offset == 0) {
    final remaining = raw.length - offset;
    final len = remaining > maxBlock ? maxBlock : remaining;
    final isFinal = offset + len >= raw.length;
    final nlen = (~len) & 0xFFFF;
    out
      ..addByte(isFinal ? 1 : 0)
      ..addByte(len & 0xFF)
      ..addByte((len >> 8) & 0xFF)
      ..addByte(nlen & 0xFF)
      ..addByte((nlen >> 8) & 0xFF);
    if (len > 0) {
      out.add(Uint8List.sublistView(raw, offset, offset + len));
    }
    offset += len;
    if (isFinal) break;
  }

  const modAdler = 65521;
  var s1 = 1;
  var s2 = 0;
  for (final byte in raw) {
    s1 = (s1 + byte) % modAdler;
    s2 = (s2 + s1) % modAdler;
  }
  final adler = ((s2 << 16) | s1) & 0xFFFFFFFF;
  out
    ..addByte((adler >> 24) & 0xFF)
    ..addByte((adler >> 16) & 0xFF)
    ..addByte((adler >> 8) & 0xFF)
    ..addByte(adler & 0xFF);
  return out.takeBytes();
}

void _writePngChunk(BytesBuilder out, String type, Uint8List data) {
  final lenBytes = ByteData(4)..setUint32(0, data.length, Endian.big);
  final typeBytes = ascii.encode(type);
  out
    ..add(lenBytes.buffer.asUint8List())
    ..add(typeBytes)
    ..add(data);

  final crcInput = Uint8List(4 + data.length)
    ..setRange(0, 4, typeBytes)
    ..setRange(4, 4 + data.length, data);
  final crc = _crc32(crcInput);
  final crcBytes = ByteData(4)..setUint32(0, crc, Endian.big);
  out.add(crcBytes.buffer.asUint8List());
}

int _crc32(Uint8List bytes) {
  var crc = 0xFFFFFFFF;
  for (final byte in bytes) {
    crc ^= byte;
    for (var bit = 0; bit < 8; bit++) {
      if ((crc & 1) != 0) {
        crc = (crc >> 1) ^ 0xEDB88320;
      } else {
        crc >>= 1;
      }
    }
  }
  return crc ^ 0xFFFFFFFF;
}
