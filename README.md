# media_session

A modern, minimal-dependency Flutter plugin for OS media controls, lock-screen / tray notifications, background playback lifecycle, smooth hardware-free progress scrubbing, and audio focus across **Android**, **iOS**, **macOS**, **Windows**, **Linux**, and **Web**.

## Why `media_session`?

* **No rigid metadata schema (`MediaItem<T>`)**: Keep your own domain object (`AudioTrack`, `Episode`, `AudioPlayable`, `VideoItem`) in Dart via `MediaItem<T>.data` while sending only what OS controls actually display (`id`, `title`, `subtitle`, `duration`, `MediaArtwork`).
* **Unified artwork (`MediaArtwork`)**: Accepts a `Uri`, `String` (file path, `file://`, `http(s)://`, `data:`, `content://`, `asset://`, `package:`), `Uint8List`, or `List<int>` under a single class.
* **No local HTTP server on Windows**: Thumbnails on Windows load natively in C++/WinRT through `RandomAccessStreamReference` (`StorageFile`, `InMemoryRandomAccessStream`, or `Uri`).
* **Automatic capability filtering & ordered buttons**: `MediaSessionDelegate.callbacks(...)` infers `implementedActions` from the callbacks you actually supply, while `MediaSessionConfig.notificationActions` and `maxNotificationActions` rank and arrange primary + overflow slots without showing dead buttons.
* **Smooth OS progress bars & live streams**: Timestamp-anchored state (`position`, `positionUpdatedAt`, `speed`, `isLive`) lets every native backend extrapolate elapsed time locally and pause/clamp cleanly with zero high-frequency platform-channel polling.
* **Zero-config Android ProGuard/R8**: Bundles `android/consumer-rules.pro` automatically via `consumerProguardFiles`.
* **Strict minimal dependencies**: Pure Dart `package:dbus` on Linux, `package:web` (`dart:js_interop`) on Web, Jetpack Media3 on Android, Apple `MediaPlayer`/`AVFoundation`/`OSLog` on Darwin, and C++/WinRT SMTC on Windows. No `rxdart`, `http`, `crypto`, `path`, or `flutter_cache_manager`.

## Platform Support Matrix

| Platform | Native Stack | Artwork Support | Lock/Tray Progress & Seek | Like / Shuffle / Repeat | Audio Focus / Noisy |
|---|---|---|---|---|---|
| **Android** | Kotlin + Jetpack Media3 (`MediaSessionService`) | URI, file, `content://`, `asset://`, bytes (512 px bounded) | `SimpleBasePlayer` `PositionSupplier` + seekbar | Custom `CommandButton` (heart, shuffle, repeat, 5 slots + overflow) & native SystemUI Output Switcher | `AudioFocusRequest` + `AUDIO_BECOMING_NOISY` |
| **iOS** | Swift (`MPNowPlayingInfoCenter` + `MPRemoteCommandCenter`) | URL, file, `data:`, assets, bytes (`CGImageSource` 512 px) | Re-extrapolated elapsed time (`playbackRate = 0.0` paused) + scrubber | `likeCommand`, `changeRepeatModeCommand`, `changeShuffleModeCommand` | `AVAudioSession` interruptions, ducking & route changes |
| **macOS** | Swift (`MPNowPlayingInfoCenter` + `MPRemoteCommandCenter`) | URL, file, `data:`, assets, bytes (`CGImageSource` 512 px) | `.playbackState` + extrapolated elapsed time + scrubber | `likeCommand`, repeat, shuffle, skip intervals | Config policy parity |
| **Windows** | C++/WinRT (`MediaPlayer` + `SystemMediaTransportControls`) | Direct `StorageFile`, `InMemoryRandomAccessStream` (bytes/`data:`), `Uri` | `TimelineProperties` + `PlaybackPositionChangeRequested` | Next, Previous, Play, Pause, Stop, RW/FF, Repeat, Shuffle | Desktop pass-through |
| **Linux** | Pure Dart (`package:dbus`) MPRIS2 | `http(s)://` + CPU 1:1 center-crop PNG cache (FNV-1a) | Dynamic `Position` D-Bus property, `Seek`, `SetPosition`, `Seeked` | Play, Pause, Stop, Next, Previous, Repeat, Shuffle, Rate | Desktop pass-through |
| **Web** | Pure Dart (`package:web`, `dart:js_interop`) | `http(s)://`, `data:`, normalized assets, `Blob` URLs with cleanup | `setPositionState` (W3C `TypeError`-guarded) | Next, Previous, Stop, `seekto`, `seekforward`, `seekbackward` | Browser-managed |

## Quick Start

```dart
import 'package:media_session/media_session.dart';
import 'package:miniaudio_player/miniaudio_player.dart';

class Track {
  const Track(this.id, this.title, this.artist, this.duration, this.artwork);
  final String id;
  final String title;
  final String artist;
  final Duration duration;
  final MediaArtwork artwork;
}

Future<void> startSession(
  MiniaudioPlayer<Track> player,
  MediaSession<Track> session,
) async {
  final delegate = MediaSessionDelegate<Track>.callbacks(
    onPlay: (_) => player.action.play(),
    onPause: (_) => player.action.pause(),
    onStop: (_) => player.action.stop(),
    onSeek: (pos, _) => player.action.seek(pos),
    onSkipToNext: (_) => player.action.next(),
    onSkipToPrevious: (_) => player.action.previous(),
    onToggleLike: (item) async {
      // Toggle favorite on item?.data and push updated MediaPlaybackState(isLiked: ...).
    },
    onInterruption: (event) async {
      if (event.type == MediaInterruptionType.duck) {
        await player.action.setVolume(event.begin ? 0.25 : 1.0);
      } else if (event.begin) {
        await player.action.pause();
      }
    },
    onBecomingNoisy: () => player.action.pause(),
  );

  await session.initialize(
    delegate: delegate,
    config: const MediaSessionConfig(
      androidNotificationChannelId: 'dev.example.app.playback',
      androidNotificationChannelName: 'Playback Controls',
      linuxDesktopEntry: 'my_app',
      maxNotificationActions: 5,
      logLevel: MediaSessionLogLevel.info,
    ),
  );
}
```

## Notification Actions & Smart Slot Selection

Configure `MediaSessionConfig.notificationActions` with your preferred display order and cap visible primary slots using `maxNotificationActions` (default `5` for Android 13+ SystemUI cards):

* Any action disabled in `MediaPlaybackState.enabledActions` or absent from `MediaSessionDelegate.implementedActions` is removed automatically.
* If more actions remain than `maxNotificationActions`, `MediaNotificationActionResolver` retains the highest-priority controls (`play`/`pause` -> `skip` -> `toggleLike` -> `shuffle`/`repeat` -> `stop`, promoting `seekForward`/`seekBackward` automatically when queue skips are unavailable) while preserving your chosen left-to-right display order.
* Excess buttons move into `ResolvedNotificationActions.overflow` (mapped to `CommandButton.SLOT_OVERFLOW` on Android Auto and Wear OS).
* On Android 11+, SystemUI renders the **Output Switcher** chip automatically for any active `MediaSessionService`, so local speaker, wired, and Bluetooth switching requires no custom device-picker code.

## Multi-Level Diagnostics Logger

Configure severity (`none`, `error`, `warning`, `info`, `debug`, `verbose`) across Dart and all native backends (Kotlin, Swift, C++/WinRT):

```dart
MediaSession.onLog = (level, message) {
  debugPrint('[${level.name}] $message');
};
await MediaSession.setLogLevel(MediaSessionLogLevel.debug);
```

Disabled levels short-circuit lazy closures before allocating strings or crossing Pigeon.

## Platform Setup Notes

* **Android**: Extend `MediaSessionFlutterActivity` (optional, from `dev.chomusuke.media_session.MediaSessionFlutterActivity`) on your `MainActivity` so audio survives swiping the app task out of Recents via `FlutterEngineCache`. Media playback notifications are allowed by default without runtime permission prompts on Android 13+. `android/consumer-rules.pro` is bundled automatically.
* **iOS**: Add `<key>UIBackgroundModes</key><array><string>audio</string></array>` in `ios/Runner/Info.plist`.
* **macOS**: Include `com.apple.security.network.client` in your entitlements if loading remote HTTP(S) cover images.
* **Linux**: Pass `linuxDesktopEntry` matching your `.desktop` file basename so GNOME/KDE shells associate your app icon. Non-square artwork is center-cropped to 1:1 PNG automatically (`linuxNormalizeArtworkSquare: true`).
* **Windows / Web**: Zero extra setup required.
