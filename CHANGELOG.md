# Changelog

## 0.0.1

* **Core API (`lib/`)**:
  * Introduced generic `MediaItem<T>` + unified `MediaArtwork` (`Uri`, `String`, `Uint8List`, `List<int>`), `MediaPlaybackState` (with `positionUpdatedAt` extrapolation, `isLive`, `isLiked`), `AudioFocusConfig`, `MediaInterruptionEvent`, and `MediaSession<T>`.
  * Added `MediaSessionDelegate<T>` and `MediaSessionDelegate.callbacks(...)` automatic capability filtering (`implementedActions`).
  * Added configurable `MediaSessionConfig.notificationActions`, `maxNotificationActions`, and `MediaNotificationActionResolver` smart priority slot selection (`primary` + `overflow`).
  * Added multi-level `MediaSessionLogger` (`none`..`verbose`) synchronized to native hosts via Pigeon.
* **Android**: Jetpack Media3 `MediaSessionService`, `SimpleBasePlayer` with `PositionSupplier` extrapolation and optimistic scrubbing, custom `CommandButton` heart/shuffle/repeat/transport slots, `AudioFocusCoordinator` (`AudioFocusRequest` + `AUDIO_BECOMING_NOISY`), optional `MediaSessionFlutterActivity` (`FlutterEngineCache`), bounded async `BitmapFactory` decoding, and bundled `android/consumer-rules.pro`.
* **iOS & macOS (Darwin)**: Unified Swift backend (`sharedDarwinSource: true`) over `MPNowPlayingInfoCenter`, `MPRemoteCommandCenter` (`likeCommand`, skip intervals, optimistic `changePlaybackPositionCommand`), `CGImageSource` bounded artwork loader, `OSLog`, and `#if os(iOS)` `AVAudioSession` interruption/ducking/route observers.
* **Windows**: Native C++/WinRT `MediaPlayer` + `SystemMediaTransportControls` with zero loopback HTTP server (`StorageFile`, `InMemoryRandomAccessStream`, `Uri` thumbnails), timeline scrubbing, capability filtering, top-level `HWND` UI marshaling, and GTest coverage.
* **Linux**: Pure-Dart `package:dbus` MPRIS2 backend (`org.mpris.MediaPlayer2`) with burst coalescing, dynamic extrapolated `Position` getter, `Seek`/`SetPosition`/`Seeked`, and CPU 1:1 square PNG artwork normalization with inline FNV-1a LRU cache.
* **Web**: Pure-Dart `package:web` (`dart:js_interop`) `navigator.mediaSession` backend with `Blob` URL lifecycle revocation and W3C `TypeError`-guarded `setPositionState`.
* **Example**: Interactive demo pairing `media_session` with `miniaudio_player`.
