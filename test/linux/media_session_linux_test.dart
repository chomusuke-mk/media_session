@TestOn('linux')
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_session/media_session.dart';
import 'package:media_session/src/linux/mpris_artwork_normalizer_io.dart';
import 'package:media_session/src/linux/mpris_dbus_object_io.dart';

Uint8List _testPng({required int width, required int height}) {
  final rgba = Uint8List(width * height * 4);
  for (var i = 0; i < rgba.length; i += 4) {
    rgba[i] = 40;
    rgba[i + 1] = 160;
    rgba[i + 2] = 220;
    rgba[i + 3] = 255;
  }
  return MprisArtworkNormalizer.encodeRgbaToPng(rgba, width, height);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MprisPathSanitizer', () {
    test('sanitizes arbitrary track IDs without losing uniqueness', () {
      final pathA = MprisPathSanitizer.trackObjectPath('a-b');
      final pathB = MprisPathSanitizer.trackObjectPath('a/b');
      final pathPunct = MprisPathSanitizer.trackObjectPath('---');
      final pathUnicode = MprisPathSanitizer.trackObjectPath('Canción 🎵 #1');

      expect(pathA.value, startsWith('/org/mpris/MediaPlayer2/Track/t_'));
      expect(pathA, isNot(equals(pathB)));
      expect(pathPunct.value, startsWith('/org/mpris/MediaPlayer2/Track/t_item_'));
      expect(
        RegExp(r'^/org/mpris/MediaPlayer2/Track/[A-Za-z0-9_]+$')
            .hasMatch(pathUnicode.value),
        isTrue,
      );
    });

    test('normalizes configured bus names and desktop entries safely', () {
      expect(
        MprisPathSanitizer.busName('tachyon'),
        'org.mpris.MediaPlayer2.tachyon',
      );
      expect(
        MprisPathSanitizer.busName('123player'),
        'org.mpris.MediaPlayer2.a_123player',
      );
      expect(
        MprisPathSanitizer.busName('org.mpris.MediaPlayer2.dev.chomusuke.app'),
        'org.mpris.MediaPlayer2.dev.chomusuke.app',
      );
      expect(
        MprisPathSanitizer.normalizeDesktopEntry(' tachyon.desktop '),
        'tachyon',
      );
      expect(MprisPathSanitizer.identity('tachyon.desktop'), 'tachyon');
    });
  });

  group('MediaSessionLinux & MprisDbusObject offline unit tests', () {
    late Directory tempDir;
    late DateTime clockNow;
    late MediaSessionLinux linux;
    late List<String> events;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('mpris_unit_');
      MprisArtworkNormalizer.cacheDirectoryOverride = tempDir;
      clockNow = DateTime.utc(2026, 11, 29, 18, 0, 0);
      events = <String>[];

      linux = MediaSessionLinux(
        clientFactory: () => throw const SocketException('Offline unit test'),
        clock: () => clockNow,
        metadataDebounce: const Duration(milliseconds: 20),
        stateCoalesce: const Duration(milliseconds: 5),
      );

      await linux.initialize(
        config: const MediaSessionConfig(
          linuxMprisBusName: 'offline_unit',
          linuxDesktopEntry: 'tachyon.desktop',
        ),
        callbacks: MediaSessionPlatformCallbacks(
          onAction: (action) => events.add('action:${action.name}'),
          onSeek: (pos) => events.add('seek:${pos.inMilliseconds}'),
          onSetRepeatMode: (mode) => events.add('repeat:${mode.name}'),
          onSetShuffle: (enabled) => events.add('shuffle:$enabled'),
          onSetSpeed: (speed) => events.add('speed:$speed'),
          onInterruption: (_) {},
          onBecomingNoisy: () {},
          onShowUiRequested: () => events.add('raise'),
          onTaskRemoved: () {},
        ),
      );
    });

    tearDown(() async {
      await linux.dispose();
      MprisArtworkNormalizer.cacheDirectoryOverride = null;
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('computes dynamic Position, Capabilities, and omits mpris:length when live',
        () async {
      await linux.updateItem(
        MediaItem<Object?>(
          id: 'song-1',
          title: 'Night Walk',
          subtitle: 'Synth',
          duration: const Duration(seconds: 180),
          artwork: MediaArtwork(_testPng(width: 200, height: 100)),
        ),
      );
      await linux.updatePlaybackState(
        MediaPlaybackState(
          playing: true,
          processingState: MediaProcessingState.ready,
          position: const Duration(seconds: 20),
          positionUpdatedAt: clockNow,
          speed: 2.0,
          canGoNext: true,
          enabledActions: const <MediaAction>{
            MediaAction.play,
            MediaAction.pause,
            MediaAction.seek,
            MediaAction.skipToNext,
          },
        ),
      );
      await linux.flushPendingSignalsForTest();

      final obj = linux.debugMprisObject!;
      final metaResp = await obj.getProperty(
        MprisDbusObject.playerInterface,
        'Metadata',
      ) as DBusMethodSuccessResponse;
      final meta = metaResp.returnValues.single.asVariant().asStringVariantDict();
      expect(meta['xesam:title']?.asString(), 'Night Walk');
      expect(meta['xesam:artist']?.asStringArray().toList(), <String>['Synth']);
      expect(meta['mpris:length']?.asInt64(), 180000000);
      expect(meta['mpris:artUrl']?.asString(), startsWith('file://'));

      clockNow = clockNow.add(const Duration(seconds: 15));
      final posResp = await obj.getProperty(
        MprisDbusObject.playerInterface,
        'Position',
      ) as DBusMethodSuccessResponse;
      // 20s + (15s * 2.0) = 50s.
      expect(posResp.returnValues.single.asVariant().asInt64(), 50000000);

      // Pause freezes dynamic Position immediately.
      await linux.updatePlaybackState(
        MediaPlaybackState(
          playing: false,
          processingState: MediaProcessingState.ready,
          position: const Duration(seconds: 50),
          positionUpdatedAt: clockNow,
          isLive: true,
        ),
      );
      await linux.flushPendingSignalsForTest();
      clockNow = clockNow.add(const Duration(seconds: 30));

      final pausedPosResp = await obj.getProperty(
        MprisDbusObject.playerInterface,
        'Position',
      ) as DBusMethodSuccessResponse;
      expect(
        pausedPosResp.returnValues.single.asVariant().asInt64(),
        50000000,
      );

      final liveMetaResp = await obj.getProperty(
        MprisDbusObject.playerInterface,
        'Metadata',
      ) as DBusMethodSuccessResponse;
      final liveMeta =
          liveMetaResp.returnValues.single.asVariant().asStringVariantDict();
      expect(liveMeta.containsKey('mpris:length'), isFalse);
    });

    test('coalesces rapid item skips and separates Seeked events cleanly',
        () async {
      for (var i = 0; i < 50; i++) {
        await linux.updateItem(
          MediaItem<Object?>(
            id: 'burst-$i',
            title: 'Track $i',
            duration: const Duration(seconds: 90),
          ),
        );
      }
      await linux.updatePlaybackState(
        MediaPlaybackState(
          playing: true,
          processingState: MediaProcessingState.ready,
          position: const Duration(seconds: 5),
          positionUpdatedAt: clockNow,
        ),
      );
      await linux.flushPendingSignalsForTest();

      expect(linux.debugEmittedSignalCount, 1);

      await linux.updatePlaybackState(
        MediaPlaybackState(
          playing: true,
          processingState: MediaProcessingState.ready,
          position: const Duration(seconds: 40),
          positionUpdatedAt: clockNow,
        ),
        isSeek: true,
      );
      await linux.flushPendingSignalsForTest();
      expect(linux.debugEmittedSeekedCount, 1);
    });

    test('routes D-Bus methods and guards SetPosition against stale track IDs',
        () async {
      await linux.updateItem(
        MediaItem<Object?>(
          id: 'active-track',
          title: 'Active',
          duration: const Duration(seconds: 100),
        ),
      );
      await linux.updatePlaybackState(
        MediaPlaybackState(
          playing: true,
          processingState: MediaProcessingState.ready,
          position: const Duration(seconds: 30),
          positionUpdatedAt: clockNow,
        ),
      );
      await linux.flushPendingSignalsForTest();

      final obj = linux.debugMprisObject!;
      await obj.handleMethodCall(
        DBusMethodCall(
          sender: ':1.0',
          interface: MprisDbusObject.rootInterface,
          name: 'Raise',
          values: const <DBusValue>[],
        ),
      );
      await obj.handleMethodCall(
        DBusMethodCall(
          sender: ':1.0',
          interface: MprisDbusObject.playerInterface,
          name: 'PlayPause',
          values: const <DBusValue>[],
        ),
      );
      await obj.handleMethodCall(
        DBusMethodCall(
          sender: ':1.0',
          interface: MprisDbusObject.playerInterface,
          name: 'Seek',
          values: const <DBusValue>[DBusInt64(10000000)],
        ),
      );
      // Stale track ID must be ignored silently.
      await obj.handleMethodCall(
        DBusMethodCall(
          sender: ':1.0',
          interface: MprisDbusObject.playerInterface,
          name: 'SetPosition',
          values: <DBusValue>[
            MprisPathSanitizer.trackObjectPath('stale-track'),
            const DBusInt64(5000000),
          ],
        ),
      );
      // Active track ID triggers optimistic seek clamped to duration.
      await obj.handleMethodCall(
        DBusMethodCall(
          sender: ':1.0',
          interface: MprisDbusObject.playerInterface,
          name: 'SetPosition',
          values: <DBusValue>[
            MprisPathSanitizer.trackObjectPath('active-track'),
            const DBusInt64(250000000),
          ],
        ),
      );
      await obj.setProperty(
        MprisDbusObject.playerInterface,
        'LoopStatus',
        const DBusString('Playlist'),
      );
      await obj.setProperty(
        MprisDbusObject.playerInterface,
        'Shuffle',
        const DBusBoolean(true),
      );
      await obj.setProperty(
        MprisDbusObject.playerInterface,
        'Rate',
        const DBusDouble(1.75),
      );

      expect(events, <String>[
        'raise',
        'action:pause',
        'seek:40000',
        'seek:100000',
        'repeat:all',
        'shuffle:true',
        'speed:1.75',
      ]);
      expect(linux.positionMicros, 100000000);
    });
  });

  test(
    'live Linux session D-Bus IPC round-trip and clean shutdown',
    skip: !Platform.isLinux ||
            Platform.environment['DBUS_SESSION_BUS_ADDRESS'] == null
        ? 'Requires an active Linux session D-Bus daemon'
        : false,
    () async {
      final tempDir = await Directory.systemTemp.createTemp('mpris_live_');
      MprisArtworkNormalizer.cacheDirectoryOverride = tempDir;

      final liveLinux = MediaSessionLinux(
        metadataDebounce: const Duration(milliseconds: 10),
        stateCoalesce: const Duration(milliseconds: 5),
      );
      final received = <String>[];
      final seekCompleter = Completer<Duration>();
      final observerClient = DBusClient.session();

      try {
        final uniqueSuffix = 'media_session_test_$pid';
        await liveLinux.initialize(
          config: MediaSessionConfig(
            linuxMprisBusName: uniqueSuffix,
            linuxDesktopEntry: 'media_session_example',
          ),
          callbacks: MediaSessionPlatformCallbacks(
            onAction: (action) => received.add('action:${action.name}'),
            onSeek: (pos) {
              received.add('seek:${pos.inMilliseconds}');
              if (!seekCompleter.isCompleted) {
                seekCompleter.complete(pos);
              }
            },
            onSetRepeatMode: (_) {},
            onSetShuffle: (_) {},
            onSetSpeed: (_) {},
            onInterruption: (_) {},
            onBecomingNoisy: () {},
            onShowUiRequested: () => received.add('raise'),
            onTaskRemoved: () {},
          ),
        );

        final busName = liveLinux.debugRegisteredBusName;
        expect(busName, 'org.mpris.MediaPlayer2.$uniqueSuffix');

        await liveLinux.updateItem(
          MediaItem<Object?>(
            id: 'live-track-1',
            title: 'D-Bus Live Track',
            subtitle: 'MediaSession',
            duration: const Duration(seconds: 95),
            artwork: MediaArtwork(_testPng(width: 120, height: 60)),
          ),
        );
        await liveLinux.updatePlaybackState(
          const MediaPlaybackState(
            playing: true,
            processingState: MediaProcessingState.ready,
            position: Duration(seconds: 12),
            enabledActions: <MediaAction>{
              MediaAction.pause,
              MediaAction.seek,
            },
          ),
        );
        await liveLinux.flushPendingSignalsForTest();

        final remote = DBusRemoteObject(
          observerClient,
          name: busName!,
          path: DBusObjectPath('/org/mpris/MediaPlayer2'),
        );

        final identityVal = await remote.getProperty(
          MprisDbusObject.rootInterface,
          'Identity',
        );
        expect(identityVal.asString(), 'media_session_example');

        final statusVal = await remote.getProperty(
          MprisDbusObject.playerInterface,
          'PlaybackStatus',
        );
        expect(statusVal.asString(), 'Playing');

        final metadataVal = (await remote.getProperty(
          MprisDbusObject.playerInterface,
          'Metadata',
        ))
            .asStringVariantDict();
        expect(metadataVal['xesam:title']?.asString(), 'D-Bus Live Track');
        expect(
          metadataVal['mpris:artUrl']?.asString(),
          startsWith('file://'),
        );

        final trackPath = metadataVal['mpris:trackid']! as DBusObjectPath;
        await remote.callMethod(
          MprisDbusObject.playerInterface,
          'Pause',
          const <DBusValue>[],
        );
        await remote.callMethod(
          MprisDbusObject.playerInterface,
          'SetPosition',
          <DBusValue>[trackPath, const DBusInt64(45000000)],
        );

        final seekPos =
            await seekCompleter.future.timeout(const Duration(seconds: 5));
        expect(seekPos, const Duration(seconds: 45));
        expect(received, contains('action:pause'));

        final updatedPos = await remote.getProperty(
          MprisDbusObject.playerInterface,
          'Position',
        );
        expect(updatedPos.asInt64(), greaterThanOrEqualTo(45000000));
      } finally {
        await liveLinux.dispose();
        await observerClient.close();
        MprisArtworkNormalizer.cacheDirectoryOverride = null;
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    },
  );
}
