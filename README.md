<p align="center">
  <img src="https://raw.githubusercontent.com/chomusuke-mk/media_session/main/pictures/banner.svg" alt="media_session banner" width="100%" />
</p>

# <img src="https://raw.githubusercontent.com/chomusuke-mk/media_session/main/pictures/icons/icon.svg" alt="media_session icon" width="40" height="40" align="center" /> media_session

[![pub package](https://img.shields.io/pub/v/media_session.svg?logo=dart&color=blue)](https://pub.dev/packages/media_session)
[![Demo](https://img.shields.io/badge/demo-online-blueviolet?logo=googlechrome&logoColor=white)](https://media_session.chomusuke.dev/)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](https://github.com/chomusuke-mk/media_session/blob/main/LICENSE)
[![Platform](https://img.shields.io/badge/platform-android%20|%20ios%20|%20macos%20|%20windows%20|%20linux%20|%20web-blue.svg)](https://pub.dev/packages/media_session)
[![Backends](https://img.shields.io/badge/Backends-Media3%20%7C%20NowPlaying%20%7C%20SMTC%20%7C%20MPRIS2%20%7C%20Web-0175C2.svg)](#2-architecture--design)
[![Donate (Buy me a coffee)](https://img.shields.io/badge/Donate-Buy%20me%20a%20coffee-orange?logo=buymeacoffee&logoColor=white)](https://www.buymeacoffee.com/chomusuke)
[![Donate (Ko-fi)](https://img.shields.io/badge/Donate-Ko--fi-yellow?logo=kofi&logoColor=white)](https://ko-fi.com/chomusuke_dev)

A **modern, minimal-dependency cross-platform Flutter plugin** for OS media controls, lock-screen and system-tray notifications, background playback lifecycle, smooth hardware-free timeline scrubbing, and audio focus across **Android**, **iOS**, **macOS**, **Windows**, **Linux**, and **Web**.

Engineered to integrate cleanly with your existing audio or video player without imposing a rigid metadata model (`MediaItem<T>`), spawning local HTTP servers for Windows artwork, or flooding platform channels with per-frame progress updates.

---

## 📸 Native OS Media Controls

| Platform & Native Stack                                                                                                                                                                                                                                                  |                                                                                                                                                                   OS Media Card                                                                                                                                                                    |
| :----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------: |
| **Android (Compact)**<br/>Kotlin + Jetpack Media3 (`MediaSessionService` + `SimpleBasePlayer`)<br/>_Compact notification card with cover artwork, app icon badge, SystemUI Output Switcher, and 5 resolved action slots (Shuffle, Heart/Like, Play/Pause, Next, Repeat)_ |                           <img src="https://raw.githubusercontent.com/chomusuke-mk/media_session/main/pictures/screenshots/android_screenshot.webp" alt="media_session Android Media3 compact media notification showing cover art, app badge, SystemUI Output Switcher, and five transport/custom slots" width="420" />                           |
| **Android (Expanded)**<br/>Kotlin + Jetpack Media3 (`PositionSupplier` + custom `CommandButton` states)<br/>_Expanded notification card with live timeline scrubber, toggled Heart/Like state, 5 transport/custom buttons, SystemUI Output Switcher, and volume slider_  | <img src="https://raw.githubusercontent.com/chomusuke-mk/media_session/main/pictures/screenshots/android_screenshot_expanded.webp" alt="media_session Android Media3 expanded media notification showing interactive timeline scrubber, filled heart/like toggle, five action buttons, SystemUI Output Switcher, and volume slider" width="420" /> |
| **Windows**<br/>C++/WinRT `MediaPlayer` + `SystemMediaTransportControls`<br/>_Direct `StorageFile`, `InMemoryRandomAccessStream` & `Uri` thumbnails — zero loopback HTTP server_                                                                                         |                                                                              <img src="https://raw.githubusercontent.com/chomusuke-mk/media_session/main/pictures/screenshots/windows_screenshot.webp" alt="media_session Windows SMTC media controls" width="420" />                                                                              |
| **Linux**<br/>Pure-Dart MPRIS2 (`org.mpris.MediaPlayer2`) over `package:dbus`<br/>_Burst-coalesced D-Bus signals, live `Position` extrapolation & 1:1 square PNG artwork cache_                                                                                          |                                                                             <img src="https://raw.githubusercontent.com/chomusuke-mk/media_session/main/pictures/screenshots/linux_screenshot.webp" alt="media_session Linux MPRIS2 media notification" width="420" />                                                                             |
| **Web**<br/>Pure-Dart W3C `navigator.mediaSession` via `package:web` (`dart:js_interop`)<br/>_Automatic `Blob` URL lifecycle revocation, COOP/COEP artwork fallback & `TypeError`-guarded scrubbing_                                                                     |                                                                          <img src="https://raw.githubusercontent.com/chomusuke-mk/media_session/main/pictures/screenshots/web_screenshot.webp" alt="media_session Web navigator.mediaSession notification" width="420" />                                                                          |

<p align="center">
  🎮 <strong>Live Demo:</strong> <a href="https://media_session.chomusuke.dev/"><strong>https://media_session.chomusuke.dev/</strong></a>
</p>

_The bundled [**example app**](https://github.com/chomusuke-mk/media_session/tree/main/example) pairs `media_session` with [**`miniaudio_player`**](https://pub.dev/packages/miniaudio_player) using generic `MediaItem<ExampleTrack>` models, configurable notification slot budgets, heart/like state, live radio streams, audio-focus ducking, and synchronized multi-level diagnostics._

> 🎵 **Ecosystem & Companion Audio Engine:** Pair `media_session` with [**`miniaudio_player`**](https://pub.dev/packages/miniaudio_player) for an ultra-low-resource Rust + WASM audio engine and DSP suite, and see [**Tachyon**](https://github.com/chomusuke-mk/tachyon) for a production cross-platform music player leveraging this stack.

---

## 📑 Table of Contents

- [media\_session](#-media_session)
  - [📸 Native OS Media Controls](#-native-os-media-controls)
  - [📑 Table of Contents](#-table-of-contents)
  - [1. Features at a Glance](#1-features-at-a-glance)
  - [2. Architecture \& Design](#2-architecture--design)
    - [2.1 Cross-Platform Control \& State Flow](#21-cross-platform-control--state-flow)
    - [2.2 Core API Building Blocks](#22-core-api-building-blocks)
  - [3. Platform Support Matrix](#3-platform-support-matrix)
  - [4. Getting Started](#4-getting-started)
    - [Installation](#installation)
    - [Platform Setup](#platform-setup)
  - [5. Feature Guide \& Code Examples](#5-feature-guide--code-examples)
    - [5.1 Quick Start \& Pairing with `miniaudio_player`](#51-quick-start--pairing-with-miniaudio_player)
    - [5.2 Domain-Preserving `MediaItem<T>` \& Unified `MediaArtwork`](#52-domain-preserving-mediaitemt--unified-mediaartwork)
    - [5.3 Notification Actions, Priority Slots \& Overflow](#53-notification-actions-priority-slots--overflow)
    - [5.4 Smooth Progress Extrapolation, Seeking \& Drift Deduplication](#54-smooth-progress-extrapolation-seeking--drift-deduplication)
    - [5.5 Audio Focus, Interruptions \& App Lifecycle](#55-audio-focus-interruptions--app-lifecycle)
    - [5.6 Multi-Level Diagnostics Logging](#56-multi-level-diagnostics-logging)
  - [6. Ecosystem: `miniaudio_player` \& Tachyon](#6-ecosystem-miniaudio_player--tachyon)
  - [7. Contributing, License \& Underlying Platform Stacks](#7-contributing-license--underlying-platform-stacks)

---

## 1. Features at a Glance

- 🧬 **Domain-Preserving Generic Model (`MediaItem<T>`)**: Keep your own Dart track, episode, or playable model in `MediaItem<T>.data` by reference while sending only OS-visible fields (`id`, `title`, `subtitle`, `duration`, `MediaArtwork`) across the bridge—with automatic deduplication when platform fields stay unchanged.
- 🖼️ **Unified Artwork Pipeline (`MediaArtwork`)**: Accepts a `Uri`, `String` (local path, `file://`, `http(s)://`, `data:`, `blob:`, `content://`, `android.resource://`, `asset://`, `package:`), `Uint8List`, or `List<int>` under a single constructor—with bounded 512 px decoding on Android/Darwin, automatic 1:1 square PNG normalization on Linux (and Linux browsers), and direct WinRT streams on Windows with **zero local HTTP server**.
- 🎛️ **Automatic Capability Filtering & Smart Notification Slots**: `MediaSessionDelegate.callbacks(...)` infers `implementedActions` from the callbacks you actually supply, while `MediaSessionConfig.notificationActions`, `maxNotificationActions`, and `MediaNotificationActionResolver` rank primary and overflow slots without ever showing dead buttons.
- ⏱️ **Zero-Polling Smooth Progress & Live Streams**: Timestamp-anchored playback state (`position`, `positionUpdatedAt`, `speed`, `isLive`) lets every OS extrapolate elapsed time locally while a built-in **500 ms drift guard** suppresses redundant channel traffic unless a seek or significant drift occurs.
- 🔊 **Audio Focus, Route Changes & Background Survival**: Built-in `AudioFocusConfig` (`music`, `speech`, `ambient`; `duckOthers`, `pauseWhenDucked`, `ignore`), `onInterruption`, `onBecomingNoisy`, `onShowUiRequested`, `onTaskRemoved`, Android SystemUI Output Switcher support, and optional `MediaSessionFlutterActivity` (`FlutterEngineCache`) to survive task swipe-away from Recents.
- 📋 **Synchronized Multi-Level Diagnostics**: Unified `MediaSessionLogLevel` (`none`, `error`, `warning`, `info`, `debug`, `verbose`) shared across Dart and native Kotlin, Swift, and C++/WinRT backends with `MediaSession.onLog` custom sink forwarding.
- 🪶 **Minimal Dependencies & Zero-Config ProGuard/R8**: Built purely on `dbus` (Linux), `web` (Web), `plugin_platform_interface`, `meta`, and native OS SDKs (no `rxdart`, `http`, `crypto`, `path`, or `flutter_cache_manager`), plus bundled `android/consumer-rules.pro`.

---

## 2. Architecture & Design

### 2.1 Cross-Platform Control & State Flow

```text
┌────────────────────────────────────────────────────────────────────────────────────────┐
│                              Dart App / MediaSession<T>                                │
│  • Preserves caller domain object MediaItem<T>.data strictly in Dart memory            │
│  • Deduplicates unchanged item payloads & timeline drift < 500 ms                      │
│  • Resolves primary + overflow buttons via MediaNotificationActionResolver             │
└──────────────────────────┬─────────────────────────────────────▲───────────────────────┘
                           │ Pigeon HostApi / Pure-Dart          │ Transport, Seek, Focus
                           ▼                                     │ & Lifecycle Callbacks
┌────────────────────────────────────────────────────────────────┴───────────────────────┐
│                            Native OS Media Control Backends                            │
│  ├─► Android : Jetpack Media3 MediaSessionService + SimpleBasePlayer + AudioFocus      │
│  ├─► Darwin  : Shared Swift MPNowPlayingInfoCenter + MPRemoteCommandCenter + AVAudio   │
│  ├─► Windows : C++/WinRT MediaPlayer + SMTC (RandomAccessStreamReference thumbnails)   │
│  ├─► Linux   : Pure-Dart package:dbus MPRIS2 (coalesced signals + FNV-1a square PNG)   │
│  └─► Web     : Pure-Dart package:web navigator.mediaSession (Blob URLs + guard)        │
└────────────────────────────────────────────────────────────────────────────────────────┘
```

### 2.2 Core API Building Blocks

| Component                             | Role                         | Key Highlights                                                                                                                                                       |
| :------------------------------------ | :--------------------------- | :------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **`MediaSession<T>`**                 | Main session controller      | `initialize`, `updateItem`, `updatePlaybackState`, `updatePosition`, `extrapolatedPosition`, `requestAudioFocus`, `abandonAudioFocus`, `dispose`.                    |
| **`MediaItem<T>`**                    | OS presentation descriptor   | Carries `id`, `title`, optional `subtitle`, `duration` (`null` for live), `artwork`, and Dart-only reference `data` (`T?`).                                          |
| **`MediaArtwork`**                    | Unified artwork descriptor   | Single constructor accepting `Uri`, `String`, `Uint8List`, or `List<int>` with optional `mimeType` and defensive byte copy.                                          |
| **`MediaPlaybackState`**              | Anchored transport snapshot  | Holds `playing`, `processingState`, `position`, `positionUpdatedAt`, `speed`, `isLive`, `isLiked`, `repeatMode`, `shuffleEnabled`, `enabledActions`.                 |
| **`MediaSessionDelegate<T>`**         | Inbound OS command handler   | Subclass or use `MediaSessionDelegate.callbacks(...)` for automatic `implementedActions` inference plus focus/lifecycle callbacks.                                   |
| **`MediaSessionConfig`**              | Platform & layout policy     | Android channel/artwork/Recents behavior, `notificationActions`, `maxNotificationActions`, Linux MPRIS/square crop, Web square crop, `AudioFocusConfig`, `logLevel`. |
| **`MediaNotificationActionResolver`** | Smart slot & overflow engine | Filters disabled/unimplemented actions and selects `primary` (`<= maxNotificationActions`) vs `overflow` slots in user display order.                                |

---

## 3. Platform Support Matrix

| Capability                            |                                           Android [^1]                                           |                                  iOS [^2]                                  |                                 macOS [^2]                                 |                               Windows [^3]                                |                                  Linux [^4]                                   |                                Web [^5]                                |
| :------------------------------------ | :----------------------------------------------------------------------------------------------: | :------------------------------------------------------------------------: | :------------------------------------------------------------------------: | :-----------------------------------------------------------------------: | :---------------------------------------------------------------------------: | :--------------------------------------------------------------------: |
| **Native Stack**                      |                         Kotlin + Jetpack Media3 (`MediaSessionService`)                          |         Swift (`MPNowPlayingInfoCenter` + `MPRemoteCommandCenter`)         |         Swift (`MPNowPlayingInfoCenter` + `MPRemoteCommandCenter`)         |        C++/WinRT (`MediaPlayer` + `SystemMediaTransportControls`)         |                       Pure Dart (`package:dbus`) MPRIS2                       |              Pure Dart (`package:web`, `dart:js_interop`)              |
| **Artwork Sources**                   |        URI, file, `content://`, `android.resource://`, `asset://`, bytes (512 px bounded)        |     URL, file, `data:`, assets, bytes (`CGImageSource` 512 px bounded)     |     URL, file, `data:`, assets, bytes (`CGImageSource` 512 px bounded)     | Direct `StorageFile`, `InMemoryRandomAccessStream` (bytes/`data:`), `Uri` | `http(s)://`, `file://`, paths, assets, bytes + 1:1 PNG square cache (FNV-1a) |   `http(s)://`, `data:`, normalized assets, `Blob` URLs with cleanup   |
| **Lock / Tray Progress & Seek**       |                   `SimpleBasePlayer` `PositionSupplier` + optimistic scrubber                    | Re-extrapolated elapsed time (`playbackRate = 0.0` when paused) + scrubber |          `.playbackState` + extrapolated elapsed time + scrubber           |         `TimelineProperties` + `PlaybackPositionChangeRequested`          |      Dynamic D-Bus `Position` property + `Seek`, `SetPosition`, `Seeked`      |        `setPositionState` (W3C `TypeError`-guarded) + `seekto`         |
| **Transport, Like, Shuffle & Repeat** | Play, Pause, Stop, Next, Prev, RW/FF + custom `CommandButton` (heart, shuffle, repeat, overflow) | Play, Pause, Stop, Next, Prev, RW/FF, `likeCommand`, repeat, shuffle, rate | Play, Pause, Stop, Next, Prev, RW/FF, `likeCommand`, repeat, shuffle, rate |           Play, Pause, Stop, Next, Prev, RW/FF, Repeat, Shuffle           |             Play, Pause, Stop, Next, Prev, Repeat, Shuffle, Rate              | Play, Pause, Stop, Next, Prev, `seekto`, `seekforward`, `seekbackward` |
| **Audio Focus & Route Events**        |                  `AudioFocusRequest` + `AUDIO_BECOMING_NOISY` + `onTaskRemoved`                  |          `AVAudioSession` interruptions, ducking & route changes           |                            Config policy parity                            |                           Desktop pass-through                            |                             Desktop pass-through                              |                            Browser-managed                             |
| **System Output Switcher**            |                           Native Android 11+ SystemUI Output Switcher                            |                     Native AirPlay / iOS route picker                      |                     Native macOS Control Center output                     |               Native Windows volume flyout output switcher                |                              Desktop shell mixer                              |                       Browser tab audio controls                       |

[^1]: **Android (`minSdk 24+`)**: Built on Jetpack Media3 `1.11.1` (`MediaSessionService` + `SimpleBasePlayer`). Bundles `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`, `WAKE_LOCK`, and `android/consumer-rules.pro` automatically via `consumerProguardFiles`. Notification tap-to-open and swipe-to-dismiss are supported via `onShowUiRequested` and `onTaskRemoved`.

[^2]: **iOS (`15.0+`) & macOS (`12.0+`)**: Uses a unified Swift backend (`sharedDarwinSource: true`, Swift Package Manager & CocoaPods compatible) driving `MPNowPlayingInfoCenter`, `MPRemoteCommandCenter`, bounded `CGImageSource` artwork loading, `OSLog`, and `#if os(iOS)` `AVAudioSession` interruption/ducking/route-change observers.

[^3]: **Windows**: Native C++/WinRT `MediaPlayer` + `SystemMediaTransportControls` bound to your top-level `HWND`. Local files (`StorageFile`), raw bytes/`data:` URIs (`InMemoryRandomAccessStream`), and remote URLs (`Uri`) attach directly via `RandomAccessStreamReference`—requiring **no local loopback HTTP server**.

[^4]: **Linux**: Pure-Dart MPRIS2 service (`org.mpris.MediaPlayer2`) over `package:dbus` with `60 ms` metadata debounce / `12 ms` state coalescing, real-time `Position` extrapolation, and optional 1:1 center-cropped PNG artwork caching (`linuxNormalizeArtworkSquare: true`) so GNOME/KDE shells never stretch non-square thumbnails.

[^5]: **Web**: Pure-Dart `package:web` (`dart:js_interop`) integration with `navigator.mediaSession`. Automatically resolves `data:` URIs, Flutter assets, raw bytes, and cross-origin URLs (when under `COOP`/`COEP` isolation) into managed `Blob` URLs with strict lifecycle revocation, auto-crops non-square artwork on Linux browsers (`webNormalizeArtworkSquare`), and upscales thumbnails under `128 px` so Chromium Global Media Controls displays them reliably.

---

## 4. Getting Started

### Installation

Requires **Dart `>=3.6.0`** and **Flutter `>=3.3.0`**:

```bash
flutter pub add media_session
```

### Platform Setup

- **Android**: Foreground service permissions, `<service>` declaration, and ProGuard/R8 `consumer-rules.pro` are bundled automatically, and Android 13+ media playback notifications require no runtime notification permission prompt. To let background playback survive swiping the app out of Recents via `FlutterEngineCache`, optionally extend `MediaSessionFlutterActivity` in your `MainActivity.kt`:

  ```kotlin
  import dev.chomusuke.media_session.MediaSessionFlutterActivity

  class MainActivity : MediaSessionFlutterActivity()
  ```

- **iOS**: Enable background audio playback in `ios/Runner/Info.plist`:

  ```xml
  <key>UIBackgroundModes</key>
  <array>
    <string>audio</string>
  </array>
  ```

- **macOS**: When App Sandbox is enabled and loading remote `http(s)://` artwork URLs, ensure outbound network client access is granted in your `.entitlements` files:

  ```xml
  <key>com.apple.security.network.client</key>
  <true/>
  ```

- **Linux**: Provide `linuxDesktopEntry` matching your `.desktop` file basename (and optionally `linuxMprisBusName`) so GNOME/KDE shells display your application name and icon. Leave `linuxNormalizeArtworkSquare: true` (the default) so non-square artwork is center-cropped to 1:1 PNG automatically.
- **Windows & Web**: Zero extra setup required. Under Web cross-origin isolation (`Cross-Origin-Opener-Policy: same-origin` / `Cross-Origin-Embedder-Policy: require-corp`), remote artwork URLs with CORS enabled are automatically converted into same-origin `blob:` URLs.

---

## 5. Feature Guide & Code Examples

### 5.1 Quick Start & Pairing with `miniaudio_player`

```dart
import 'package:media_session/media_session.dart';
import 'package:miniaudio_player/miniaudio_player.dart';

class Track {
  const Track({
    required this.id,
    required this.title,
    required this.artist,
    required this.duration,
    required this.artwork,
    required this.audioSource,
  });

  final String id;
  final String title;
  final String artist;
  final Duration duration;
  final MediaArtwork artwork;
  final AudioSource<Track> audioSource;
}

Future<void> setupMediaControls(
  MiniaudioPlayer<Track> player,
  MediaSession<Track> session,
) async {
  await session.initialize(
    delegate: MediaSessionDelegate<Track>.callbacks(
      onPlay: (_) => player.action.play(),
      onPause: (_) => player.action.pause(),
      onStop: (_) => player.action.stop(),
      onSeek: (position, _) => player.action.seek(position),
      onSkipToNext: (_) => player.action.next(),
      onSkipToPrevious: (_) => player.action.previous(),
      onSetShuffle: (enabled) => player.action.setShuffle(enabled),
      onSetRepeatMode: (mode) => player.action.setLoopMode(switch (mode) {
        MediaRepeatMode.off => LoopMode.off,
        MediaRepeatMode.one => LoopMode.one,
        MediaRepeatMode.all => LoopMode.all,
      }),
      onToggleLike: (item) async {
        // Toggle favorite on item?.data and push updated MediaPlaybackState(isLiked: ...).
      },
      onInterruption: (event) async {
        if (event.type == MediaInterruptionType.duck) {
          await player.action.setDucking(event.begin);
        } else if (event.begin) {
          await player.action.pause();
        }
      },
      onBecomingNoisy: () => player.action.pause(),
    ),
    config: const MediaSessionConfig(
      androidNotificationChannelId: 'dev.example.app.playback',
      androidNotificationChannelName: 'Playback Controls',
      linuxDesktopEntry: 'my_app',
      maxNotificationActions: 5,
      logLevel: MediaSessionLogLevel.info,
    ),
  );

  // Publish active item metadata & artwork
  await session.updateItem(MediaItem<Track>(
    id: activeTrack.id,
    title: activeTrack.title,
    subtitle: activeTrack.artist,
    duration: activeTrack.duration,
    artwork: activeTrack.artwork,
    data: activeTrack, // Preserved strictly in Dart memory by reference
  ));

  // Request OS audio focus and start playback
  if (await session.requestAudioFocus()) {
    await player.action.play();
  }

  // Keep OS lock-screen / tray controls synchronized with player state
  player.stream.playbackState.listen((state) {
    session.updatePlaybackState(MediaPlaybackState(
      playing: state.isPlaying,
      processingState: player.state.isBuffering
          ? MediaProcessingState.buffering
          : (state.isStopped
              ? MediaProcessingState.idle
              : MediaProcessingState.ready),
      position: player.state.position,
      positionUpdatedAt: DateTime.now(),
      speed: player.state.rate,
      canGoNext: true,
      canGoPrevious: true,
    ));
  });
}
```

---

### 5.2 Domain-Preserving `MediaItem<T>` & Unified `MediaArtwork`

Keep your own domain models (`Track`, `PodcastEpisode`, `RadioStation`) intact in `MediaItem<T>.data` while loading artwork from any source with a single `MediaArtwork` class:

```dart
// 1. Local file path or file:// URI
final fileArt = MediaArtwork('/storage/covers/aurora.png');

// 2. Remote HTTPS cover art
final remoteArt = MediaArtwork(Uri.parse('https://cdn.example.com/covers/aurora.jpg'));

// 3. Flutter asset bundle or Android content:// URI
final assetArt = MediaArtwork('asset://assets/covers/default.png');
final contentArt = MediaArtwork('content://media/external/audio/albumart/42');

// 4. Encoded in-memory bytes or inline data: URI (e.g. extracted ID3 APIC tag)
final byteArt = MediaArtwork(coverBytes, mimeType: 'image/png');
final dataUriArt = MediaArtwork('data:image/png;base64,iVBORw0KGgo...');

// Live stream item (duration omitted -> scrubber & step-seek disabled automatically)
await session.updateItem(MediaItem<RadioStation>(
  id: 'station-nightwave',
  title: 'Nightwave FM',
  subtitle: 'Live Synthwave Radio',
  duration: null,
  artwork: remoteArt,
  data: nightwaveStation,
));

await session.updatePlaybackState(MediaPlaybackState(
  playing: true,
  processingState: MediaProcessingState.ready,
  isLive: true,
  position: Duration.zero,
  positionUpdatedAt: DateTime.now(),
));
```

---

### 5.3 Notification Actions, Priority Slots & Overflow

Configure your preferred left-to-right button order via `MediaSessionConfig.notificationActions` and cap primary notification slots with `maxNotificationActions` (default `5` for Android 13–15 SystemUI cards):

```dart
const config = MediaSessionConfig(
  maxNotificationActions: 5,
  notificationActions: <MediaAction>[
    MediaAction.toggleLike,
    MediaAction.skipToPrevious,
    MediaAction.seekBackward,
    MediaAction.play,
    MediaAction.pause,
    MediaAction.seekForward,
    MediaAction.skipToNext,
    MediaAction.setShuffle,
    MediaAction.setRepeatMode,
    MediaAction.stop,
  ],
);
```

How `MediaNotificationActionResolver` resolves buttons automatically:

1. **Delegate & State Filtering**: Any action unimplemented in `MediaSessionDelegate.implementedActions` (inferred automatically by `MediaSessionDelegate.callbacks(...)`) or disabled in `MediaPlaybackState.enabledActions` (plus `skipToNext`/`skipToPrevious` when `canGoNext`/`canGoPrevious` is `false`, and seek actions when `isLive` is `true`) is excluded—so users never see dead buttons.
2. **Play/Pause Collapse**: `MediaAction.play` and `MediaAction.pause` collapse into one toggle button matching `state.playing`.
3. **Smart Priority Selection**: When more enabled buttons remain than `maxNotificationActions`, the resolver retains the highest-priority controls (`play`/`pause` → `skipToPrevious`/`skipToNext` → `toggleLike` → `setShuffle`/`setRepeatMode` → `stop`, automatically promoting `seekBackward`/`seekForward` when queue skips are unavailable) while preserving your chosen display order.
4. **Overflow Routing**: Remaining buttons move into `ResolvedNotificationActions.overflow` (exposed via `CommandButton.SLOT_OVERFLOW` on Android Auto and Wear OS).

> Need dynamic runtime control over every callback? Subclass `MediaSessionDelegate<T>` directly instead of `.callbacks(...)` (where `implementedActions` defaults to `null`, leaving action visibility governed purely by `MediaPlaybackState.enabledActions`).

---

### 5.4 Smooth Progress Extrapolation, Seeking & Drift Deduplication

To keep native lock-screen and system-tray scrubbers animating at 60 FPS with zero high-frequency timer traffic across platform channels:

- Always provide a fresh `positionUpdatedAt` timestamp alongside `position`, `playing`, and `speed` in `MediaPlaybackState`.
- Native backends extrapolate live progress locally using `(now - positionUpdatedAt) * speed` and freeze cleanly at `position` when `playing` is `false` or `speed == 0.0`.
- `MediaSession` automatically suppresses redundant `updatePlaybackState(...)` calls whenever control fields match and timeline drift stays **under `500 ms`**—emitting an explicit resync only on real drift or when `isSeek: true` is passed:

```dart
// Explicit user seek from your app's own slider UI
await session.updatePosition(
  targetPosition,
  bufferedPosition: bufferedUntil,
  isSeek: true,
);

// Query the current extrapolated position synchronously in Dart
final Duration livePos = session.extrapolatedPosition;
```

---

### 5.5 Audio Focus, Interruptions & App Lifecycle

Configure OS audio focus policies in `MediaSessionConfig.audioFocus` and react to focus changes, headphone unplugging (`AUDIO_BECOMING_NOISY` / iOS route unavailability), notification clicks, and task swipe-away:

```dart
final config = MediaSessionConfig(
  androidStopForegroundOnPause: false,
  audioFocus: const AudioFocusConfig(
    category: AudioFocusCategory.music, // music | speech | ambient
    duckBehavior: AudioFocusDuckBehavior.duckOthers, // duckOthers | pauseWhenDucked | ignore
    autoPauseOnBecomingNoisy: true,
    pauseOthersOnPlay: true,
  ),
);

final delegate = MediaSessionDelegate<Track>.callbacks(
  onPlay: (_) => player.action.play(),
  onPause: (_) => player.action.pause(),
  onStop: (_) => player.action.stop(),
  onSeek: (pos, _) => player.action.seek(pos),
  onInterruption: (MediaInterruptionEvent event) async {
    switch (event.type) {
      case MediaInterruptionType.duck:
        await player.action.setDucking(event.begin);
      case MediaInterruptionType.pauseTransient:
        if (event.begin) {
          wasPlayingBeforeInterruption = player.state.isPlaying;
          await player.action.pause();
        } else if (wasPlayingBeforeInterruption) {
          await player.action.play();
        }
      case MediaInterruptionType.pausePermanent:
        if (event.begin) await player.action.pause();
      case MediaInterruptionType.unknown:
        if (event.begin) await player.action.pause();
    }
  },
  onBecomingNoisy: () => player.action.pause(),
  onShowUiRequested: () => bringAppToForeground(),
  onTaskRemoved: () async {
    await session.abandonAudioFocus();
    await player.action.stop();
  },
);
```

When shutting down a session cleanly, call `await session.abandonAudioFocus();` and `await session.dispose();`.

---

### 5.6 Multi-Level Diagnostics Logging

Inspect state synchronization, artwork loading, MPRIS/SMTC/Media3 events, and capability resolution across Dart and native backends (`Kotlin`, `Swift`, `C++/WinRT`) with six severity levels (`none`, `error`, `warning`, `info`, `debug`, `verbose`):

```dart
// Route both Dart and native backend logs into your own logger
MediaSession.onLog = (MediaSessionLogLevel level, String message) {
  debugPrint('[media_session][${level.name}] $message');
};

// Adjust verbosity dynamically at runtime (or pass logLevel in MediaSessionConfig)
await MediaSession.setLogLevel(MediaSessionLogLevel.debug);
```

Disabled log levels short-circuit lazy checks before allocating strings or crossing platform bridges.

---

## 6. Ecosystem: `miniaudio_player` & Tachyon

`media_session` is designed from the ground up to pair seamlessly with [**`miniaudio_player`**](https://pub.dev/packages/miniaudio_player) and power production players like [**Tachyon**](https://github.com/chomusuke-mk/tachyon):

| Integration Aspect                    | How `media_session` + `miniaudio_player` Fit Together                                                                                                                                                                                                          |
| :------------------------------------ | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Shared `<T>` Domain Model**         | `MiniaudioPlayer<T>` (`AudioSource<T>.data`) and `MediaSession<T>` (`MediaItem<T>.data`) share identical generic `<T>` ownership without metadata maps or duplicate serialization.                                                                             |
| **Full 6-Platform Parity**            | Both plugins run natively across Android, iOS, macOS, Windows, Linux, and Web—including **COOP/COEP cross-origin isolated Flutter Web** builds where `miniaudio_player` runs WASM workers and `media_session` handles CORS `Blob` artwork automatically.       |
| **Decoupled Lifecycle & Audio Focus** | `miniaudio_player` isolates real-time decoding, DSP, and lock-free `setDucking(...)` envelopes on Rust threads while `media_session` manages `MediaSessionService`, `AVAudioSession`, SMTC, MPRIS2, and `navigator.mediaSession` without mutating user volume. |
| **Interactive Reference App**         | Explore the complete working pairing inside [`example/`](https://github.com/chomusuke-mk/media_session/tree/main/example) (`MiniaudioDemoEngine`, live streams, custom slot toggles, and log console).                                                         |

---

## 7. Contributing, License & Underlying Platform Stacks

Contributions are welcome! Explore the [`example/`](https://github.com/chomusuke-mk/media_session/tree/main/example) app, check the [Changelog](https://github.com/chomusuke-mk/media_session/blob/main/CHANGELOG.md), or open an issue / pull request on [GitHub](https://github.com/chomusuke-mk/media_session/issues).

`media_session` is licensed under the [**MIT License**](https://github.com/chomusuke-mk/media_session/blob/main/LICENSE) and integrates directly with official platform APIs and minimal Dart dependencies:

- **[Jetpack Media3](https://developer.android.com/media/media3)** (`media3-session` & `media3-common`): Android `MediaSessionService`, `SimpleBasePlayer`, custom `CommandButton`, and SystemUI Output Switcher.
- **[Apple MediaPlayer & AVFoundation](https://developer.apple.com/documentation/mediaplayer)**: Shared Darwin Swift backend (`MPNowPlayingInfoCenter`, `MPRemoteCommandCenter`, `AVAudioSession`, `CGImageSource`, `OSLog`).
- **[Windows C++/WinRT SMTC](https://learn.microsoft.com/uwp/api/windows.media.systemmediatransportcontrols)**: Native `MediaPlayer` + `SystemMediaTransportControls` with `RandomAccessStreamReference` cover art.
- **[`package:dbus`](https://pub.dev/packages/dbus)**: Pure-Dart MPRIS2 D-Bus server (`org.mpris.MediaPlayer2`) on Linux.
- **[`package:web`](https://pub.dev/packages/web)**: Typed `dart:js_interop` bindings for W3C `navigator.mediaSession` on Web.
- **[Pigeon](https://pub.dev/packages/pigeon)**: Type-safe platform channel codegen for Android, iOS, macOS, and Windows.
