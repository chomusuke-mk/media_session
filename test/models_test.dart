import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_session/media_session.dart';

void main() {
  group('MediaArtwork', () {
    test('accepts Uri, String, Uint8List, and List<int>', () {
      final fromUri = MediaArtwork(Uri.parse('https://example.com/cover.jpg'));
      final fromPath = MediaArtwork('/music/cover.png');
      final fromBytes = MediaArtwork(
        Uint8List.fromList(<int>[1, 2, 3, 4]),
        mimeType: ' image/png ',
      );
      final fromIntList = MediaArtwork(<int>[5, 6, 7]);

      expect(fromUri.uri, 'https://example.com/cover.jpg');
      expect(fromUri.isNetwork, isTrue);
      expect(fromUri.isMemory, isFalse);

      expect(fromPath.uri, '/music/cover.png');
      expect(fromPath.isFile, isTrue);

      expect(fromBytes.isMemory, isTrue);
      expect(fromBytes.bytes, Uint8List.fromList(<int>[1, 2, 3, 4]));
      expect(fromBytes.mimeType, 'image/png');

      expect(fromIntList.isMemory, isTrue);
      expect(fromIntList.bytes, Uint8List.fromList(<int>[5, 6, 7]));
    });

    test('defensively copies raw byte buffers and locks them on native platforms', () {
      final raw = Uint8List.fromList(<int>[10, 20, 30]);
      final artwork = MediaArtwork(raw);
      raw[0] = 99;

      expect(artwork.bytes, Uint8List.fromList(<int>[10, 20, 30]));
      expect(identical(artwork.bytes, artwork.bytes), isTrue);
      if (!kIsWeb) {
        expect(() => artwork.bytes![0] = 42, throwsUnsupportedError);
      }
    });

    test('classifies data, content, and asset URIs accurately', () {
      final dataUri = MediaArtwork('data:image/png;base64,AAAA');
      final blobUri = MediaArtwork('blob:https://app.example/123');
      final contentUri = MediaArtwork('content://media/external/audio/1');
      final resUri = MediaArtwork('android.resource://app/drawable/art');
      final assetUri = MediaArtwork('asset://assets/cover.png');
      final pkgUri = MediaArtwork('package:demo/art.webp');

      expect(dataUri.isDataUri, isTrue);
      expect(blobUri.isDataUri, isTrue);
      expect(contentUri.isContentUri, isTrue);
      expect(resUri.isContentUri, isTrue);
      expect(assetUri.isAsset, isTrue);
      expect(pkgUri.isAsset, isTrue);
      expect(dataUri.isFile, isFalse);
      expect(contentUri.isFile, isFalse);
      expect(assetUri.isFile, isFalse);
    });

    test('rejects invalid or empty sources with ArgumentError', () {
      expect(() => MediaArtwork('   '), throwsArgumentError);
      expect(() => MediaArtwork(Uri()), throwsArgumentError);
      expect(() => MediaArtwork(Uint8List(0)), throwsArgumentError);
      expect(() => MediaArtwork(<int>[]), throwsArgumentError);
      expect(() => MediaArtwork(123), throwsArgumentError);
    });

    test('supports structural equality, hashCode, and concise toString', () {
      final a = MediaArtwork(Uint8List.fromList(<int>[1, 2, 3]), mimeType: 'image/png');
      final b = MediaArtwork(<int>[1, 2, 3], mimeType: 'image/png');
      final c = MediaArtwork(<int>[1, 2, 4], mimeType: 'image/png');

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
      expect(a.toString(), 'MediaArtwork(bytes: 3, mimeType: image/png)');
    });
  });

  group('MediaItem', () {
    test('preserves generic caller data by reference and validates fields', () {
      final payload = _DomainTrack(trackNumber: 7, genre: 'Synthwave');
      final item = MediaItem<_DomainTrack>(
        id: ' track-7 ',
        title: 'Midnight Drive',
        subtitle: 'Vector',
        duration: const Duration(minutes: 4, seconds: 12),
        artwork: MediaArtwork('https://example.com/art.png'),
        data: payload,
      );

      expect(item.id, 'track-7');
      expect(identical(item.data, payload), isTrue);

      expect(
        () => MediaItem<String>(id: '  ', title: 'Invalid'),
        throwsArgumentError,
      );
      expect(
        () => MediaItem<String>(
          id: '1',
          title: 'Invalid',
          duration: const Duration(seconds: -1),
        ),
        throwsArgumentError,
      );
    });

    test('copyWith clears nullable fields explicitly and checks OS payload', () {
      final trackA = _DomainTrack(trackNumber: 1, genre: 'Pop');
      final trackB = _DomainTrack(trackNumber: 2, genre: 'Rock');
      final first = MediaItem<_DomainTrack>(
        id: 'id-1',
        title: 'Title',
        subtitle: 'Artist',
        duration: const Duration(seconds: 90),
        artwork: MediaArtwork('/tmp/a.png'),
        data: trackA,
      );
      final sameOsPayload = first.copyWith(data: trackB);
      final cleared = first.copyWith(
        subtitle: null,
        duration: null,
        artwork: null,
        data: null,
      );

      expect(first.hasSamePlatformPayload(sameOsPayload), isTrue);
      expect(first, isNot(equals(sameOsPayload)));
      expect(first.hasSamePlatformPayload(cleared), isFalse);
      expect(cleared.subtitle, isNull);
      expect(cleared.duration, isNull);
      expect(cleared.artwork, isNull);
      expect(cleared.data, isNull);
    });
  });

  group('MediaPlaybackState', () {
    test('extrapolates elapsed time smoothly across speed and pause states', () {
      final anchor = DateTime.utc(2026, 11, 29, 12, 0, 0);
      final duration = const Duration(seconds: 100);

      final playingNormal = MediaPlaybackState(
        playing: true,
        processingState: MediaProcessingState.ready,
        position: const Duration(seconds: 10),
        positionUpdatedAt: anchor,
        speed: 1.0,
      );
      expect(
        playingNormal.extrapolatePosition(
          at: anchor.add(const Duration(seconds: 5)),
          duration: duration,
        ),
        const Duration(seconds: 15),
      );

      final playingDouble = playingNormal.copyWith(speed: 2.0);
      expect(
        playingDouble.extrapolatePosition(
          at: anchor.add(const Duration(seconds: 10)),
          duration: duration,
        ),
        const Duration(seconds: 30),
      );

      expect(
        playingDouble.extrapolatePosition(
          at: anchor.add(const Duration(seconds: 200)),
          duration: duration,
        ),
        duration,
      );

      final liveStream = playingDouble.copyWith(isLive: true);
      expect(
        liveStream.extrapolatePosition(
          at: anchor.add(const Duration(seconds: 80)),
          duration: duration,
        ),
        const Duration(seconds: 170),
      );

      final paused = playingNormal.copyWith(playing: false);
      expect(
        paused.extrapolatePosition(
          at: anchor.add(const Duration(seconds: 25)),
          duration: duration,
        ),
        const Duration(seconds: 10),
      );

      expect(
        playingNormal.extrapolatePosition(
          at: anchor.subtract(const Duration(seconds: 3)),
          duration: duration,
        ),
        const Duration(seconds: 10),
      );
    });

    test('supports order-independent enabledActions equality and null clearing', () {
      final now = DateTime.utc(2026, 11, 29, 12, 0, 0);
      final a = MediaPlaybackState(
        playing: true,
        processingState: MediaProcessingState.ready,
        position: const Duration(seconds: 5),
        positionUpdatedAt: now,
        bufferedPosition: const Duration(seconds: 20),
        enabledActions: const <MediaAction>{
          MediaAction.play,
          MediaAction.pause,
        },
      );
      final b = MediaPlaybackState(
        playing: true,
        processingState: MediaProcessingState.ready,
        position: const Duration(seconds: 5),
        positionUpdatedAt: now,
        bufferedPosition: const Duration(seconds: 20),
        isLiked: false,
        enabledActions: const <MediaAction>{
          MediaAction.pause,
          MediaAction.play,
        },
      );
      final liked = a.copyWith(isLiked: true);
      final cleared = a.copyWith(
        positionUpdatedAt: null,
        bufferedPosition: null,
      );

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(liked.isLiked, isTrue);
      expect(liked, isNot(equals(a)));
      expect(cleared.positionUpdatedAt, isNull);
      expect(cleared.bufferedPosition, isNull);
    });
  });

  group('AudioFocusConfig, MediaInterruptionEvent & MediaSessionConfig', () {
    test('preserve defaults and support value equality / copyWith', () {
      const focusA = AudioFocusConfig();
      final focusB = focusA.copyWith(
        category: AudioFocusCategory.speech,
        duckBehavior: AudioFocusDuckBehavior.pauseWhenDucked,
      );
      const event = MediaInterruptionEvent(
        type: MediaInterruptionType.duck,
        begin: true,
      );
      const configA = MediaSessionConfig();
      final configB = configA.copyWith(
        androidNotificationIcon: 'drawable/ic_media',
        linuxDesktopEntry: 'tachyon',
        webNormalizeArtworkSquare: true,
        notificationActions: const <MediaAction>[
          MediaAction.toggleLike,
          MediaAction.play,
        ],
        maxNotificationActions: 4,
        logLevel: MediaSessionLogLevel.verbose,
      );
      final cleared = configB.copyWith(
        androidNotificationIcon: null,
        linuxDesktopEntry: null,
        webNormalizeArtworkSquare: null,
        notificationActions: null,
        maxNotificationActions: 5,
        logLevel: null,
      );

      expect(focusA, isNot(equals(focusB)));
      expect(
        event,
        equals(const MediaInterruptionEvent(
          type: MediaInterruptionType.duck,
          begin: true,
        )),
      );
      expect(configA.webNormalizeArtworkSquare, isNull);
      expect(configB.androidNotificationIcon, 'drawable/ic_media');
      expect(configB.linuxDesktopEntry, 'tachyon');
      expect(configB.webNormalizeArtworkSquare, isTrue);
      expect(
        configB.notificationActions,
        const <MediaAction>[MediaAction.toggleLike, MediaAction.play],
      );
      expect(configB.maxNotificationActions, 4);
      expect(configB.logLevel, MediaSessionLogLevel.verbose);
      expect(cleared.webNormalizeArtworkSquare, isNull);
      expect(cleared, equals(configA));
    });
  });
}

final class _DomainTrack {
  _DomainTrack({required this.trackNumber, required this.genre});

  final int trackNumber;
  final String genre;
}
