# Plugin Architecture (`media_session` v1.0.0)

This document describes the internal architecture of `media_session` **v1.0.0**: a minimal-dependency cross-platform Flutter plugin decoupling application audio/video players from OS media controls across **Android** (Kotlin + Jetpack Media3), **iOS & macOS** (Shared Darwin Swift), **Windows** (C++/WinRT SMTC), **Linux** (pure-Dart MPRIS2 via `package:dbus`), and **Web** (pure-Dart W3C `navigator.mediaSession` via `package:web`).

---

## 1. Design Principles

1. **Domain-preserving generic Dart facade:** `MediaItem<T>` keeps the caller's domain model (`MediaItem<T>.data`) strictly in Dart memory by reference. Only OS-renderable metadata (`id`, `title`, `subtitle`, `duration`, `artwork`) crosses the platform boundary, and `MediaItem.hasSamePlatformPayload` deduplicates identical metadata updates when only `data` changes.
2. **Zero-polling anchored timeline extrapolation:** Instead of pumping timer frames across platform channels, Dart publishes `(position, positionUpdatedAt, speed, playing)` snapshots. Each backend extrapolates elapsed time natively while `MediaSession` enforces a **500 ms drift guard** (`_driftResyncThresholdMs`) that suppresses redundant channel traffic and automatically promotes real timeline drift (`>= 500 ms`) to explicit resyncs (`isSeek = true`).
3. **Zero dead OS buttons:** `MediaSessionDelegate.callbacks(...)` infers `implementedActions` from the callbacks actually supplied, while `MediaSession` intersects delegate capabilities, `MediaPlaybackState.enabledActions`, `canGoNext`/`canGoPrevious`, and `isLive` seekability before `MediaNotificationActionResolver` fills `primary` (up to `maxNotificationActions`, default `5`) and `overflow` slots.
4. **Direct native artwork pipelines (no local HTTP servers):** Artwork URIs, paths, Flutter assets, inline `data:` URIs, `content://`/`android.resource://` URIs, and encoded byte buffers resolve directly inside each platform's native media subsystem (WinRT `StorageFile`/`InMemoryRandomAccessStream`/`Uri`, Android bounded `BitmapFactory`, Darwin `CGImageSource`, Linux CPU 1:1 PNG normalizer, Web Canvas/Blob normalization) with asynchronous generation/cancellation guards.
5. **Minimal runtime dependencies & unified diagnostics:** Runtime dependencies remain restricted to `dbus` (Linux), `web` (Web), `meta`, and `plugin_platform_interface`. Diagnostic severity (`MediaSessionLogLevel.none`..`verbose`) synchronizes from Dart to every native logger and flows back into Dart via `MediaSession.onLog`.

---

## 2. End-to-End Topology

```raw
+------------------------------------------------------------------------------------+
|                           Dart App / MediaSession<T>                               |
|                                                                                    |
|  MediaItem<T>.data stays in Dart RAM        MediaPlaybackState + positionUpdatedAt |
|  hasSamePlatformPayload() deduplication     500 ms _driftResyncThresholdMs guard   |
|  MediaSessionDelegate.callbacks() inference MediaNotificationActionResolver slots  |
|  MediaSessionLogger (level + onLog sink)    AudioFocusConfig & lifecycle callbacks |
+------------------------------------------+-----------------------------------------+
                                           |
                                           v
+------------------------------------------------------------------------------------+
|                 MediaSessionPlatform (media_session_platform_interface)             |
|                     PlatformInterface token + MediaSessionPlatformCallbacks        |
+---------------+----------------------------------+---------------------------------+
                |                                  |                                 |
      Default (Mobile & Win)                 Linux (dartPluginClass)            Web (pluginClass)
                v                                  v                                 v
+-------------------------------+  +------------------------------+  +-------------------------------+
|     MediaSessionPigeon        |  |      MediaSessionLinux       |  |        MediaSessionWeb        |
| (pigeon/messages.dart wire)   |  |  Pure Dart over package:dbus |  |   Pure Dart over package:web  |
| MediaSessionHostApi (7 calls) |  |  MprisDbusObject (MPRIS2)    |  |   WebMediaSessionController   |
| MediaSessionFlutterApi (10)   |  |  Burst-coalesced Properties  |  |   Blob lifecycle + COOP/COEP  |
+---+---+---+-------------------+  |  MprisArtworkNormalizer      |  |   1:1 square & >=128px crop  |
    |   |   |                      |  (1:1 PNG + FNV-1a LRU cache)|  |   TypeError-guarded position  |
    |   |   |                      +------------------------------+  +-------------------------------+
    |   |   +--------------------------------------------+
    |   +------------------------+                       |
    v                            v                       v
+------------------------+  +------------------------+  +----------------------------------+
| Android (Kotlin)       |  | iOS & macOS (Swift)    |  | Windows (C++20 / WinRT)          |
| MediaSessionRegistry   |  | DarwinMediaSessionCtrl |  | WindowsSmtcController            |
| Jetpack Media3 Service |  | MPNowPlayingInfoCenter |  | MediaPlayer + SMTC Interop HWND  |
| CallbackMedia3Player   |  | MPRemoteCommandCenter  |  | WindowsUiTaskQueue (HWND_MESSAGE)|
| Media3CommandButtonFact|  | DarwinArtworkLoader    |  | Direct StorageFile / Stream / Uri|
| AudioFocusCoordinator  |  | DarwinAudioFocusMgr    |  | WindowsMediaLogger               |
+------------------------+  +------------------------+  +----------------------------------+
```

---

## 3. Repository & Module Map

```raw
media_session/
├── lib/
│   ├── media_session.dart                  # Generic MediaSession<T>, drift guard, owner tracking
│   ├── media_session_platform_interface.dart # PlatformInterface + MediaSessionPlatformCallbacks
│   ├── media_session_pigeon.dart           # Pigeon transport adapter (Android, Darwin, Windows)
│   ├── media_session_web.dart              # Web plugin entrypoint & _BrowserMediaSessionBridge
│   └── src/
│       ├── messages.g.dart                 # Generated Pigeon Dart client/host codecs
│       ├── pigeon_mapper.dart              # Pure Dart <-> Pigeon wire DTO mappers
│       ├── logging/
│       │   ├── media_session_log_level.dart # Severity enum (none..verbose)
│       │   └── media_session_logger.dart   # Threshold filter + custom onLog / debugPrint sink
│       ├── models/
│       │   ├── audio_focus.dart            # AudioFocusConfig, category, ducking, interruption events
│       │   ├── media_artwork.dart          # Unified Uri/path/asset/content/data/bytes descriptor
│       │   ├── media_item.dart             # Immutable MediaItem<T> + hasSamePlatformPayload()
│       │   ├── media_notification_action_resolver.dart # Smart slot/priority/overflow solver
│       │   ├── media_playback_state.dart   # Anchored state, actions, extrapolatePosition()
│       │   ├── media_session_config.dart   # Channel, slot cap, Linux/Web square crop, log config
│       │   └── media_session_delegate.dart # Subclass contract & .callbacks() inference
│       ├── linux/
│       │   ├── media_session_linux_io.dart # MPRIS2 session coordinator & coalescing lane
│       │   ├── media_session_linux_stub.dart # Conditional stub for JS/Web targets
│       │   ├── mpris_artwork_normalizer_io.dart # 1:1 <=256 px PNG cropper + FNV-1a LRU cache
│       │   └── mpris_dbus_object_io.dart   # org.mpris.MediaPlayer2 / Player D-Bus object
│       └── web/
│           └── web_media_session_controller.dart # Testable Web state machine + Blob guard
├── pigeon/
│   └── messages.dart                       # Canonical Pigeon schema generating Dart/Kt/Swift/C++
├── android/
│   ├── consumer-rules.pro                  # Bundled R8/ProGuard keep rules for Media3 & Pigeon
│   └── src/
│       ├── main/kotlin/dev/chomusuke/media_session/
│       │   ├── MediaSessionPlugin.kt       # FlutterPlugin + ActivityAware + NewIntentListener
│       │   ├── MediaSessionRegistry.kt     # Process-wide engine/service/player coordinator
│       │   ├── MediaSessionPlaybackService.kt # Foreground Media3 MediaSessionService
│       │   ├── CallbackMedia3Player.kt     # SimpleBasePlayer + PositionSupplier + seek anchor
│       │   ├── Media3CommandButtonFactory.kt # Slot assignment & custom SessionCommands
│       │   ├── Media3StateMapper.kt        # Pure wire-to-Media3 command/state/position mapper
│       │   ├── ArtworkLoader.kt            # Bounded IO BitmapFactory scaler + 8-entry LRU cache
│       │   ├── AudioFocusCoordinator.kt    # AudioFocusRequest + AUDIO_BECOMING_NOISY receiver
│       │   ├── MediaSessionFlutterActivity.kt # Optional FlutterEngineCache host surviving Recents
│       │   ├── NativeMediaLogger.kt        # Logcat + Dart log forwarding
│       │   └── Messages.g.kt               # Generated Pigeon Kotlin bindings
│       └── test/kotlin/dev/chomusuke/media_session/ # JUnit plugin & benchmark tests
├── darwin/
│   ├── media_session.podspec               # CocoaPods shared Darwin manifest
│   └── media_session/
│       ├── Package.swift                   # SwiftPM shared Darwin manifest
│       └── Sources/media_session/
│           ├── MediaSessionPlugin.swift    # FlutterPlugin entry + asset bundle URL resolver
│           ├── DarwinMediaSessionController.swift # HostApi handler + task generation guard
│           ├── DarwinNowPlayingMapper.swift # MPNowPlayingInfoCenter + capability computation
│           ├── DarwinArtworkLoader.swift   # CGImageSource 512 px scaler + 8-item NSCache
│           ├── DarwinAudioFocusManager.swift # iOS AVAudioSession observers & macOS policy parity
│           ├── DarwinMediaLogger.swift     # OSLog + MainActor Dart log forwarder
│           └── Messages.g.swift            # Generated Pigeon Swift bindings
├── windows/
│   ├── CMakeLists.txt                      # C++20 MSVC /W4 /WX build + optional GTest target
│   ├── media_session_plugin.{h,cpp}        # Registrar hook, assets dir, top-level HWND resolver
│   ├── windows_smtc_controller.{h,cpp}     # WinRT MediaPlayer + SMTC + DisplayUpdater
│   ├── windows_smtc_logic.{h,cpp}          # Pure state/capability/timeline computation logic
│   ├── windows_artwork_uri.{h,cpp}         # URI/path/data:/bytes classifier + FNV-1a key helper
│   ├── windows_ui_task_queue.{h,cpp}       # HWND_MESSAGE UI-thread dispatcher
│   ├── windows_media_logger.{h,cpp}        # Threshold-filtered Win32/Dart logger
│   ├── messages.g.{h,cpp}                  # Generated Pigeon C++ bindings
│   └── test/media_session_plugin_test.cpp  # Windows GTest suite
├── example/                                # Interactive demo (paired with miniaudio_player)
├── test/                                   # Dart VM, Linux, Web, Pigeon & benchmark suites
└── docs/
    └── ARCHITECTURE.md                     # This document
```

---

## 4. Dart Core Layer, State Normalization & Action Resolution

### 4.1 Controller Lifecycle & Ownership (`lib/media_session.dart`)

- **Strict lifecycle state checks:** `initialize()`, `updateItem()`, `updatePlaybackState()`, `updatePosition()`, `requestAudioFocus()`, and `abandonAudioFocus()` guard via `_requireActive()` so calls before initialization or after `dispose()` throw explicit `StateError` exceptions, and negative pixel/slot/position or non-finite/negative speeds raise `ArgumentError`.
- **Single active owner (`_activeOwner`):** Creating a new `MediaSession<T>` and calling `initialize(...)` reassigns `_activeOwner = this`. Calling `dispose()` on a superseded session clears only its local references without tearing down the newer active platform session (`if (!ownsPlatform) return;`).
- **Domain reference isolation (`MediaItem<T>`):** `updateItem(item)` stores `item` locally and short-circuits identical platform updates via `item.hasSamePlatformPayload(previous)`. Callers can swap rich Dart `data` objects without marshaling anything across Pigeon, D-Bus, or Web JS interop.
- **Fault-isolated delegate dispatch:** `_handleSeek(rawPosition)` clamps incoming seek targets synchronously, optimistically updates `_playbackState` with the fresh UTC clock anchor so repeated `extrapolatedPosition` reads never jump backward, and forwards callbacks through `_dispatchDelegate` (`Future<void>.sync(...).catchError(...)`) so delegate exceptions log via `MediaSessionLogger` instead of crashing native callbacks.

### 4.2 Timeline Anchoring & 500 ms Drift Deduplication

Every `MediaPlaybackState` carries a `position`, an explicit UTC timestamp `positionUpdatedAt`, `speed`, and `playing`. Calling `MediaSession.extrapolatedPosition` computes:

1. If `playing && processingState == MediaProcessingState.ready && speed > 0.0` (and `updateTimeMs > 0`), project `position + (now - positionUpdatedAt) * speed`.
2. Otherwise hold cleanly at `position` (freezing progress bars immediately on pause, buffer stall, loading, completion, or error).
3. Clamp bounded items to `[0, item.duration]`; treat items with `state.isLive || item.duration == null` as unbounded live streams (`seek`, `seekForward`, and `seekBackward` are stripped automatically).

Inside `updatePlaybackState(state, {bool isSeek = false})`:

- When `_hasDispatchedState` is `true`, `isSeek` is `false`, and `_playbackState.hasSameControlFields(normalizedState)` holds, `MediaSession` computes `driftMs = |projected - normalizedState.position|`.
- If `driftMs < 500` (`_driftResyncThresholdMs = 500`), the new local snapshot is retained in `_playbackState`, **no platform call is emitted**, and a verbose log is recorded.
- If `driftMs >= 500`, `emitAsSeek` is automatically promoted to `true` so native timeline scrubbers and OS clocks resynchronize smoothly.

### 4.3 Capability Filtering & `MediaNotificationActionResolver`

Before invoking `MediaSessionPlatform.updatePlaybackState`, `MediaSession` computes the effective enabled set and then delegates slot layout to `MediaNotificationActionResolver.resolve(...)` (`lib/src/models/media_notification_action_resolver.dart`):

1. **Strip non-button transport commands:** `MediaAction.seek` and `MediaAction.setSpeed` control scrubbers and rate menus rather than button slots.
2. **Collapse Play/Pause into one toggle slot:** Any combination of `MediaAction.play` and `MediaAction.pause` collapses into a single entry resolving to `pause` when `state.playing == true` and `play` otherwise.
3. **Intersectional availability filtering:** Remaining actions in `configuredOrder` (default `MediaSessionConfig.defaultNotificationActionOrder`) must be:
   - present in `delegate.implementedActions` when non-null,
   - enabled in `state.enabledActions` (when non-empty),
   - allowed by queue bounds (`canGoNext` for `skipToNext`, `canGoPrevious` for `skipToPrevious`), and
   - compatible with live mode (step seeks stripped when `isLive == true`).
4. **Priority ranking under slot budget:** If candidate buttons fit within `maxNotificationActions` (default `5`), all enter `primary` in user order. Otherwise, candidates are scored, the top `maxSlots` are selected, and both `primary` and `overflow` are re-sorted by their original user display index:

| Action(s)                       | Priority Score | Notes                                                                  |
| :------------------------------ | :------------: | :--------------------------------------------------------------------- |
| `play` / `pause`                |     `100`      | Always retained first as the primary toggle button                     |
| `skipToPrevious` / `skipToNext` |      `80`      | Queue navigation buttons                                               |
| `seekBackward` / `seekForward`  |  `80` / `30`   | Promoted to `80` when neither skip action is available; `30` otherwise |
| `toggleLike`                    |      `60`      | Heart/favorite toggle prioritized before queue-mode switches           |
| `setShuffle` / `setRepeatMode`  |      `45`      | Playback mode toggles                                                  |
| `stop`                          |      `20`      | Dismiss/stop action                                                    |

### 4.4 Synchronized Multi-Level Diagnostics (`lib/src/logging/`)

`MediaSessionLogger` (`lib/src/logging/media_session_logger.dart`) enforces a six-level threshold (`MediaSessionLogLevel`: `none`, `error`, `warning`, `info`, `debug`, `verbose`), defaulting to `debug` in debug builds and `error` in profile/release builds. Calling `MediaSession.setLogLevel(...)` updates Dart and propagates `WireLogLevel` to the active platform backend, while `MediaSession.onLog` intercepts both Dart logs and native backend logs forwarded back via `MediaSessionFlutterApi.onLog` (preventing noisy bridge calls below threshold).

---

## 5. Platform Interface & Pigeon Wire Contract

`MediaSessionPlatform` (`lib/media_session_platform_interface.dart`) extends `PlatformInterface` with token verification and defaults to `MediaSessionPigeon`. Flutter automatically selects platform implementations via [pubspec.yaml](file:///mnt/Proyectos/media_session/pubspec.yaml):

- **Android, iOS, macOS, Windows:** Route through `MediaSessionPigeon` (`lib/media_session_pigeon.dart`) and type-safe Pigeon channels generated from `pigeon/messages.dart`. `PigeonMapper` (`lib/src/pigeon_mapper.dart`) converts immutable Dart models to wire DTOs (`WireSessionConfig`, `WireAudioFocusConfig`, `WireMediaItem`, `WirePlaybackState`, `WireInterruptionEvent`) without touching caller domain objects.
- **Linux:** Registered via `dartPluginClass: MediaSessionLinux` (`lib/media_session.dart` conditionally exports `media_session_linux_io.dart`, falling back to `media_session_linux_stub.dart` when `dart.library.js_interop` is present).
- **Web:** Registered via `pluginClass: MediaSessionWeb` (`lib/media_session_web.dart`).

### Pigeon Bidirectional API (`pigeon/messages.dart`)

| Direction         | Surface                                 | Operations                                                                                                                                                                                                                                                                    |
| :---------------- | :-------------------------------------- | :---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Dart → Native** | `MediaSessionHostApi` (7 methods)       | `initialize(WireSessionConfig)`, `setLogLevel(WireLogLevel)`, `updateItem(WireMediaItem?)`, `updatePlaybackState(WirePlaybackState)`, `requestAudioFocus() -> bool`, `abandonAudioFocus()`, `disposeSession()`                                                                |
| **Native → Dart** | `MediaSessionFlutterApi` (10 callbacks) | `onAction(WireMediaAction)`, `onSeek(positionMs)`, `onSetRepeatMode(WireRepeatMode)`, `onSetShuffle(bool)`, `onSetSpeed(double)`, `onInterruption(WireInterruptionEvent)`, `onBecomingNoisy()`, `onShowUiRequested()`, `onTaskRemoved()`, `onLog(WireLogLevel, tag, message)` |

---

## 6. Platform Backend Architectures

### 6.1 Android: Jetpack Media3 (`android/`)

- **Registry & Decoupled Engine Lifecycle (`MediaSessionPlugin`, `MediaSessionRegistry`):** `MediaSessionPlugin` implements `FlutterPlugin`, `ActivityAware`, and `PluginRegistry.NewIntentListener`. Process-wide state lives in `MediaSessionRegistry`, so `onDetachedFromEngine` only detaches `flutterApi` without killing an active `MediaSessionPlaybackService`. Notification clicks deliver `EXTRA_FROM_MEDIA_NOTIFICATION`, firing `onShowUiRequested`.
- **Foreground Service & Optional Engine Survival (`MediaSessionPlaybackService`, `MediaSessionFlutterActivity`):** `MediaSessionPlaybackService` extends Jetpack Media3 `MediaSessionService`, creates notification channels (`IMPORTANCE_LOW`), binds `DefaultMediaNotificationProvider`, and promotes `FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK` synchronously on `EXTRA_STARTED_FOREGROUND` restarts (complying with Android 8–15 foreground service rules). Stopping respects `androidStopForegroundOnPause`. Apps extending `MediaSessionFlutterActivity` store a shared `FlutterEngine` under `SHARED_ENGINE_ID` inside `FlutterEngineCache` with `shouldDestroyEngineWithHost() = false` so Dart audio engines survive task swipe-away from Recents.
- **Extrapolating `SimpleBasePlayer` (`CallbackMedia3Player`, `Media3StateMapper`):** Built on Media3 `SimpleBasePlayer` (`Looper.getMainLooper()`). Exposes `PositionSupplier.getExtrapolating(adjustedPosMs, speedFloat)` while actively playing and `PositionSupplier.getConstant(adjustedPosMs)` when paused, stalled, or completed. `handleSeek` clamps targets and optimistically anchors `playbackState` immediately so the SystemUI scrubber never snaps back before Dart responds.
- **Smart Notification Slot Layout (`Media3CommandButtonFactory`):** `planButtonSpecs` partitions `primaryNotificationActions` left (`SLOT_BACK` / `SLOT_BACK_SECONDARY`) and right (`SLOT_FORWARD` / `SLOT_FORWARD_SECONDARY`) around the central play/pause toggle, routing excess actions and `overflowNotificationActions` into `SLOT_OVERFLOW` (Android Auto / Wear OS). `buildCommandButtonsFromSpecs` maps `TOGGLE_LIKE`, `SET_SHUFFLE`, and `SET_REPEAT_MODE` to `SessionCommand` buttons (`ACTION_TOGGLE_LIKE`, `ACTION_TOGGLE_SHUFFLE`, `ACTION_CYCLE_REPEAT`), intentionally omitting `SKIP_TO_PREVIOUS`/`SKIP_TO_NEXT` because `CallbackMedia3Player` already exposes native `Player.COMMAND_SEEK_TO_*` commands—avoiding Android 13 `PlaybackStateCompat` custom-action slot starvation. `MediaSessionRegistry` caches `lastButtonSpecs` and only updates `setMediaButtonPreferences` when slots/icons change.
- **Bounded IO Artwork, Audio Focus & R8 Rules (`ArtworkLoader`, `AudioFocusCoordinator`, `android/consumer-rules.pro`):** `ArtworkLoader` resolves `http(s)://`, `file://`, `content://`, `android.resource://`, `asset://`, `data:`, and raw bytes on `Dispatchers.IO`, computing power-of-two `BitmapFactory.Options.inSampleSize`, downscaling to `>= 64 px` (`androidAutoResizeArtworkPx`, default `512 px`), and caching 8 PNG payloads in an `LruCache`. In-flight `artworkJob` coroutines cancel on track changes and verify `currentItem?.id == item.id`. `AudioFocusCoordinator` manages `AudioFocusRequest`, ducking policy (`DUCK_OTHERS` vs `PAUSE_WHEN_DUCKED` vs `IGNORE`), and `AUDIO_BECOMING_NOISY`. Bundled `android/consumer-rules.pro` keeps Media3 and Pigeon classes intact under R8/ProGuard.

### 6.2 iOS & macOS: Shared Darwin Swift (`darwin/`)

- **Unified Package Manifests:** Configured via `sharedDarwinSource: true` across CocoaPods (`darwin/media_session.podspec`) and SwiftPM (`darwin/media_session/Package.swift`), compiled conditionally with `#if os(iOS)` / `#if os(macOS)` inside `darwin/media_session/Sources/media_session/`.
- **`MPNowPlayingInfoCenter` & `MPRemoteCommandCenter` (`DarwinMediaSessionController`, `DarwinNowPlayingMapper`):** Pure mapper `DarwinNowPlayingMapper` extrapolates elapsed playback time cleanly, sets `MPNowPlayingInfoPropertyPlaybackRate = 0.0` whenever paused, buffering, loading, or completed so Lock Screen / Control Center timers freeze immediately, and derives `DarwinCommandCapabilities` (`likeCommand`, `isActive`, `changePlaybackPositionCommand`, skip intervals, repeat/shuffle, playback rate). `DarwinMediaSessionController` diffs `lastCommandCapabilities`, `lastRepeatType`, and `lastShuffleType` to minimize redundant Lock Screen updates, and optimistically updates its anchor on `changePlaybackPositionCommand`.
- **Bounded `CGImageSource` Artwork Loader (`DarwinArtworkLoader`):** Checks `NSCache<NSString, MPMediaItemArtwork>` (`countLimit = 8`) keyed by FNV-1a 64-bit hashes or URIs. Decodes remote (`<= 10 MiB`), local `file://`, `data:`, Flutter bundle asset, or byte buffers off the main actor via `ImageIO`/`CGImageSource` thumbnails capped at `512 px`. Guards completion against a monotonic `artworkGeneration` counter and recomputes `MPNowPlayingInfoCenter` elapsed playback time upon async completion so slow artwork fetches never rewind progress.
- **Audio Focus & OSLog (`DarwinAudioFocusManager`, `DarwinMediaLogger`):** On iOS, activates `AVAudioSession.sharedInstance()` with `.playback` category and observes interruptions, secondary-audio silence hints (mapped by `duckBehavior`), and route disconnections (`onBecomingNoisy`). On macOS (where `AVAudioSession` is unavailable), maintains identical policy state cleanly. `DarwinMediaLogger` logs to Apple `OSLog` and forwards logs on `@MainActor` to `MediaSessionFlutterApi.onLog`.

### 6.3 Windows: C++/WinRT SMTC (`windows/`)

- **Zero-HTTP WinRT Integration (`WindowsSmtcController`, `MediaSessionPlugin`):** Uses `winrt::Windows::Media::Playback::MediaPlayer` + `SystemMediaTransportControls` (optionally binding `ISystemMediaTransportControlsInterop::GetForWindow` against the top-level non-child Win32 `HWND` resolved via `GetAncestor(..., GA_ROOT)`). Capability flags diff against `last_applied_capabilities_`, and `TimelineProperties` synchronize position/duration/seekability.
- **UI Thread Marshaling (`WindowsUiTaskQueue`):** WinRT SMTC events (`ButtonPressed`, `PlaybackPositionChangeRequested`, `AutoRepeatModeChangeRequested`, `ShuffleEnabledChangeRequested`, `PlaybackRateChangeRequested`) arrive on arbitrary WinRT apartment threads. `WindowsUiTaskQueue` creates an independent message-only `HWND_MESSAGE` window during plugin setup and posts coalesced tasks back to Flutter's Win32 UI thread before touching `BinaryMessenger`.
- **Direct WinRT Artwork Pipeline (`windows_artwork_uri.{h,cpp}`):** `ResolveArtworkSource` classifies inputs into three zero-server paths tracked by an `artwork_generation_` race guard and FNV-1a `ComputeArtworkCacheKey`:
  - `kMemoryBytes` (raw bytes or base64/percent-decoded `data:` URIs) → WinRT `InMemoryRandomAccessStream` + `DataWriter`,
  - `kLocalFile` (local paths, `file://`, bundled `data\flutter_assets` assets) → `StorageFile::GetFileFromPathAsync`,
  - `kRemoteUri` (`http(s)://`) → `RandomAccessStreamReference::CreateFromUri`.
- **Pure Logic Testability (`windows_smtc_logic.{h,cpp}`):** Extracts WinRT-independent state mapping, duration clamping, and capability derivation into pure C++ functions covered by unit tests.

### 6.4 Linux: Pure-Dart MPRIS2 (`lib/src/linux/`)

- **Pure-Dart D-Bus Service (`MediaSessionLinux`, `MprisDbusObject`):** Registers `org.mpris.MediaPlayer2` and `org.mpris.MediaPlayer2.Player` over `package:dbus` using sanitized bus names and `mpris:trackid` object paths (`MprisPathSanitizer`). Lazily exports and acquires the bus name only when `_hasActiveSession` becomes true (`playing || (item != null && !idle)`), releasing cleanly when idle or disposed.
- **Burst Coalescing, Serialized Lane & Dynamic Position:** Incoming `updateItem` and `updatePlaybackState` calls schedule coalesced emission via `_syncTimer` (`metadataDebounce = 60 ms`, `stateCoalesce = 12 ms`) into a strictly serialized `_emitLane` future queue. Property-level dirty tracking emits minimal `PropertiesChanged` payloads, coalesces `Seeked` signals, and implements `org.freedesktop.DBus.Properties.Get` / `GetAll` dynamically so D-Bus reads of `Position` compute live extrapolated microseconds without polling timers.
- **CPU 1:1 Square Artwork Cache (`MprisArtworkNormalizer`):** Prevents GNOME Shell and desktop MPRIS widgets from stretching rectangular thumbnails into square boxes (configurable via `linuxNormalizeArtworkSquare`):
  - Already-square local `file://` images within `1.02` aspect tolerance (`_squareAspectTolerance`) forward directly with zero copy or re-encoding.
  - Non-square files, inline `data:` URIs, and raw byte buffers are decoded (`dart:ui`), center-cropped `1:1` up to `maxSquareSize = 256` px, encoded to PNG inside a background `Isolate.run` when pixels exceed `128 * 128`, and stored in a two-tier LRU cache (**128** RAM entries / **32** disk entries) keyed by inline 64-bit FNV-1a digests memoized on `MediaArtwork` instances via an `Expando`.

### 6.5 Web: Pure-Dart W3C `navigator.mediaSession` (`lib/media_session_web.dart`, `lib/src/web/`)

- **Separated State Machine & Interop Bridge (`MediaSessionWeb`, `WebMediaSessionController`, `WebMediaSessionBridge`):** `MediaSessionWeb` implements `_BrowserMediaSessionBridge` using `package:web` (`dart:js_interop` + `dart:js_interop_unsafe`) behind `WebMediaSessionBridge`, keeping all controller logic in `WebMediaSessionController` testable on both Dart VM and browsers.
- **Blob Lifecycle & Cross-Origin Isolation (`COOP`/`COEP`):** `WebMediaSessionController` allocates `blob:` URLs for byte buffers or `data:`/`http(s):` images when cross-origin isolation is active (`window.crossOriginIsolated`, where direct third-party image URLs fail without `Cross-Origin-Resource-Policy`), automatically revoking replaced or disposed Blob URLs (`revokeBlobUrl`) to eliminate browser memory leaks.
- **Canvas Square Normalization & `< 128 px` Upscaling:** Controlled via `MediaSessionConfig.webNormalizeArtworkSquare` (defaulting to auto-enabled on Linux browsers where browser-to-MPRIS bridges crop/stretch thumbnails). `_BrowserMediaSessionBridge` center-crops non-square artwork `1:1` up to `_maxNormalizedSquarePx = 512`, upscales small images (`< 128 px` shorter side up to `_maxUpscaledDimensionPx = 2048`) so Chromium Global Media Controls never silently drops undersized artwork, and attaches explicit `MediaImage.sizes`.
- **W3C `TypeError`-Guarded Timeline Sync:** Clamps `position <= duration`, supplies positive finite `playbackRate`, clears position state on live or zero-duration streams (`clearPositionState()`), and wraps `setPositionState` defensively against browser `TypeError` edge cases.

---

## 7. Cross-Platform Artwork Pipeline Matrix

| Backend                                                   | Supported Sources                                                                               | Size & Aspect Rules                                                                                | Cache Strategy                                                                     | Async Execution & Race Guard                                                                |
| :-------------------------------------------------------- | :---------------------------------------------------------------------------------------------- | :------------------------------------------------------------------------------------------------- | :--------------------------------------------------------------------------------- | :------------------------------------------------------------------------------------------ |
| **Android** (`ArtworkLoader.kt`)                          | `http(s)://`, `file://`, paths, `content://`, `android.resource://`, `asset://`, `data:`, bytes | Power-of-two `inSampleSize`, downscaled to `>= 64 px` (default `512 px`), `<= 10 MiB` remote limit | `LruCache<String, ByteArray>` (`8` entries) + inline passthrough `<= 256 KiB`      | `Dispatchers.IO` coroutine; cancels prior `artworkJob` and checks `currentItem?.id`         |
| **Darwin** (`DarwinArtworkLoader.swift`)                  | `http(s)://`, `file://`, paths, assets, `data:`, bytes                                          | `CGImageSource` thumbnail bounded to `512 px`, `<= 10 MiB` remote limit                            | `NSCache<NSString, MPMediaItemArtwork>` (`countLimit = 8`), FNV-1a 64-bit byte key | Swift structured `Task` (`artworkGeneration` counter); refreshes elapsed time on completion |
| **Windows** (`windows_artwork_uri.cpp`)                   | `http(s)://`, `file://`, paths, `data\flutter_assets`, `data:`, bytes                           | Direct WinRT `StorageFile` / `InMemoryRandomAccessStream` / `Uri` (zero HTTP server)               | FNV-1a `ComputeArtworkCacheKey` skipping redundant thumbnail updates               | Async WinRT `IAsyncOperation` checked against `artwork_generation_` on UI thread            |
| **Linux** (`mpris_artwork_normalizer_io.dart`)            | `http(s)://` (passthrough), `file://`, paths, assets, `data:`, bytes                            | Zero-copy if square (`<= 1.02` ratio); else `1:1` center-crop PNG `<= 256×256` px                  | Two-tier LRU (`128` RAM / `32` disk) keyed by FNV-1a 64-bit + `Expando`            | In-flight map deduplication + `Isolate.run` PNG encode above `128×128` px                   |
| **Web** (`MediaSessionWeb` + `WebMediaSessionController`) | `http(s)://`, assets, `data:`, bytes, `blob:`                                                   | Optional `1:1` crop `<= 512 px` (auto on Linux browsers); upscales `< 128 px` (cap `2048 px`)      | Active Blob URL lifecycle tracking (`revokeBlobUrl` on change/dispose)             | Async fetch / HTML Canvas pipeline guarded by item/artwork state tokens                     |

---

## 8. Threading, Concurrency & Lifecycle Guarantees

| Platform               | Callback Threading & Marshaling                                                                                                                                                | Concurrency / Teardown Safeguards                                                                                                                                                           |
| :--------------------- | :----------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **Dart Core**          | Single-isolate `Future` calls; `_dispatchDelegate` catches sync & async delegate errors.                                                                                       | `_activeOwner` prevents stale session `.dispose()` from killing a newer session; `500 ms` drift guard prevents channel flooding.                                                            |
| **Android**            | `CallbackMedia3Player` runs on `Looper.getMainLooper()`; `ArtworkLoader` decodes on `Dispatchers.IO`.                                                                          | `MediaSessionRegistry` preserves background `MediaSessionPlaybackService` across `FlutterEngine` detach/reattach; `MediaSessionFlutterActivity` preserves engine across Recents swipe-away. |
| **Darwin (iOS/macOS)** | `MPRemoteCommandCenter` handlers and log forwarder dispatch onto `@MainActor`; `ArtworkLoader` runs in Swift `Task`.                                                           | Monotonic `artworkGeneration` discards stale decoded bitmaps cleanly; `deinit` executes defensive `disposeSession()`.                                                                       |
| **Windows**            | `WindowsSmtcController` runs WinRT async callbacks off background COM threads and posts closures through `WindowsUiTaskQueue` (`HWND_MESSAGE`) onto Flutter's Win32 UI thread. | Weak `shared_from_this()` capture + `disposed_` / `artwork_generation_` guards + explicit event-token unsubscription in `DisposeSession()`.                                                 |
| **Linux**              | Pure-Dart `package:dbus` async event loop on Dart isolate; heavy PNG encoding moves to `Isolate.run`.                                                                          | `_syncTimer` (`12 ms` / `60 ms`) coalesces rapid bursts into a sequential `_emitLane` future chain, preventing out-of-order D-Bus signals.                                                  |
| **Web**                | Pure-Dart `dart:js_interop` calls on main browser isolate.                                                                                                                     | `revokeBlobUrl` prevents leaked object URLs across rapid track switches; COOP/COEP check avoids broken remote artwork in cross-origin isolated `SharedArrayBuffer` apps.                    |

---

## 9. Verification Architecture & Test Suites

- **Core Dart & Benchmarks (`test/`):**
  - `test/media_session_test.dart`, `test/models_test.dart`, `test/notification_action_resolver_test.dart`, `test/pigeon_mapper_test.dart`, `test/media_session_pigeon_test.dart`, `test/logger_test.dart`
  - `test/benchmark/media_session_performance_test.dart` and `test/benchmark/media_session_web_performance_test.dart`
- **Linux MPRIS2 & Artwork (`test/linux/`):**
  - `test/linux/media_session_linux_test.dart` (mock D-Bus client testing coalescing, extrapolated `Position`, `Seeked`, identity/desktop entry sanitization)
  - `test/linux/mpris_artwork_normalizer_test.dart` (1:1 aspect bypass, center-cropping, PNG encoding, FNV-1a cache eviction)
- **Web Interop & Controller (`test/web/`):**
  - `test/web/web_media_session_controller_test.dart` and `test/web/media_session_web_interop_test.dart`
- **Native Platform Suites:**
  - **Android:** `android/src/test/kotlin/dev/chomusuke/media_session/MediaSessionPluginTest.kt` and `android/src/test/kotlin/dev/chomusuke/media_session/MediaSessionPerformanceTest.kt` (`kotlin.test` / JUnit 5)
  - **iOS & macOS:** `example/ios/RunnerTests/RunnerTests.swift` and `example/macos/RunnerTests/RunnerTests.swift` (`XCTest`)
  - **Windows:** `windows/test/media_session_plugin_test.cpp` (`GTest` enabled automatically by `example/windows/CMakeLists.txt`)
- **Integration & Example Tests:**
  - `example/integration_test/plugin_integration_test.dart` and `example/test/widget_test.dart`
