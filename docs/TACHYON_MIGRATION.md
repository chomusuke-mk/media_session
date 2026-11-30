# Migrating Tachyon to `media_session`

This guide maps **Tachyon**'s current multi-package OS media integration (`audio_service`, `audio_session`, `smtc_windows`, `dbus`, manual bridges, and custom R8/ProGuard rules) onto the unified `media_session` plugin.

---

## 1. Dependencies to Remove vs Add (`tachyon/pubspec.yaml`)

Remove these legacy dependencies once migration is applied:

```yaml
# Remove:
audio_service: ^0.18.19
smtc_windows: ^1.1.0
# Keep `dbus` only if still used directly elsewhere in your app
# (e.g., Tachyon's Linux StatusNotifier system tray); remove if unused.
```

Add `media_session`:

```yaml
dependencies:
  media_session:
    path: ../media_session
```

---

## 2. Files Replaced Inside `/mnt/Proyectos/tachyon`

| Legacy File / Symbol | Replacement in `media_session` |
|---|---|
| `lib/core/playback/tachyon_audio_handler.dart` (`TachyonAudioHandler`, `BaseAudioHandler`, `AudioService.init`) | Thin coordinator holding `MediaSession<AudioPlayable>` (`MediaItem<AudioPlayable>` preserves Tachyon's domain object in `.data` without `extras` maps or `MediaItem` field copying) |
| `lib/core/playback/bridges/linux_mpris_bridge*.dart` & `linux_mpris_artwork_io.dart` | Handled internally by `MediaSessionLinux` (pure-Dart MPRIS2, burst coalescing, dynamic `Position`, and automatic 1:1 square artwork cropping) |
| `lib/core/playback/bridges/windows_smtc_bridge*.dart` (and loopback `HttpServer` thumbnail serving) | Handled internally by Windows C++/WinRT SMTC (`StorageFile` / `InMemoryRandomAccessStream` / `CreateFromUri`) |
| `android/app/proguard-rules.pro` (`com.ryanheise.audioservice.**`, `com.ryanheise.audio_session.**`, `androidx.media.**`, `android.support.v4.media.**`, `NotificationCompat`) | Delete those manual rules — `media_session` ships `android/consumer-rules.pro` via `consumerProguardFiles` inside its AAR |

---

## 3. Android Manifest & Activity Notes

* Update `MainActivity` to extend `MediaSessionFlutterActivity` (from `dev.chomusuke.media_session.MediaSessionFlutterActivity`) so background `miniaudio_player` playback survives swiping Tachyon out of Recents, wired into `onTaskRemoved` if the app stops when paused.
* Remove legacy `com.ryanheise.audioservice.AudioService` and `MediaButtonReceiver` declarations from `tachyon/android/app/src/main/AndroidManifest.xml`; `media_session` declares `MediaSessionPlaybackService` and `FOREGROUND_SERVICE_MEDIA_PLAYBACK` automatically via manifest merging.

---

## 4. Mapping `TachyonAudioHandler` -> `MediaSession<AudioPlayable>`

```dart
final session = MediaSession<AudioPlayable>();

final delegate = MediaSessionDelegate<AudioPlayable>.callbacks(
  onPlay: (_) => playbackController.play(),
  onPause: (_) => playbackController.pause(),
  onStop: (_) => playbackController.stop(),
  onSkipToNext: (_) => playbackController.next(),
  onSkipToPrevious: (_) => playbackController.previous(),
  onSeek: (position, _) => playbackController.seek(position),
  onToggleLike: (item) async {
    final track = item?.data;
    if (track != null) {
      await playbackController.toggleFavorite(track);
    }
  },
  onSetRepeatMode: playbackController.setRepeatModeFromSystem,
  onSetShuffle: playbackController.setShuffleFromSystem,
  onSetSpeed: playbackController.setSpeed,
  onInterruption: (event) async {
    if (event.type == MediaInterruptionType.duck) {
      await playbackController.setDuckGain(event.begin ? 0.25 : 1.0);
    } else if (event.begin) {
      await playbackController.pause();
    }
  },
  onBecomingNoisy: playbackController.pause,
  onTaskRemoved: () async {
    if (!playbackController.isPlaying) {
      await session.dispose();
    }
  },
);

await session.initialize(
  delegate: delegate,
  config: const MediaSessionConfig(
    androidNotificationChannelId: 'dev.chomusuke.tachyon.playback',
    androidNotificationChannelName: 'Tachyon Playback',
    androidNotificationIcon: 'drawable/ic_notification',
    linuxMprisBusName: 'org.mpris.MediaPlayer2.tachyon',
    linuxDesktopEntry: 'tachyon',
    maxNotificationActions: 5,
  ),
);
```

### Artwork Mapping Without HTTP Servers

Pass Tachyon's cover source directly into `MediaArtwork`:

```dart
MediaArtwork? resolveTachyonArtwork(AudioPlayable track) {
  if (track.embeddedArtBytes != null && track.embeddedArtBytes!.isNotEmpty) {
    return MediaArtwork(track.embeddedArtBytes!);
  }
  if (track.coverPath != null && track.coverPath!.isNotEmpty) {
    return MediaArtwork(track.coverPath!);
  }
  return null;
}
```

### Eliminating Position-Update Timers

`TachyonAudioHandler` previously throttled `2s` timers for `AudioService` + SMTC. With `media_session`:
* Call `session.updatePlaybackState(...)` only on state transitions (`playing`, `processingState`, repeat, shuffle, speed, `isLiked`, track switch) and explicit seeks (`isSeek: true`).
* Every OS backend extrapolates smooth progress locally from `(position, positionUpdatedAt, speed)`.
