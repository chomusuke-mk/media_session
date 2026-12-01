import 'package:flutter/foundation.dart';

import '../logging/media_session_log_level.dart';
import 'audio_focus.dart';
import 'media_playback_state.dart';

const Object _unset = Object();

/// Initialization configuration applied when setting up a [MediaSession].
@immutable
class MediaSessionConfig {
  /// Default priority-ordered notification layout when [notificationActions] is
  /// omitted (`[toggleLike, skipToPrevious, seekBackward, play/pause,
  /// seekForward, skipToNext, setShuffle, setRepeatMode, stop]`).
  static const List<MediaAction> defaultNotificationActionOrder =
      <MediaAction>[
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
  ];

  /// Creates a [MediaSessionConfig] with sensible cross-platform defaults.
  const MediaSessionConfig({
    this.androidNotificationChannelId = 'dev.chomusuke.media_session.playback',
    this.androidNotificationChannelName = 'Media Playback',
    this.androidNotificationIcon,
    this.androidStopForegroundOnPause = false,
    this.androidAutoResizeArtworkPx = 512,
    this.notificationActions,
    this.maxNotificationActions = 5,
    this.linuxMprisBusName,
    this.linuxDesktopEntry,
    this.linuxNormalizeArtworkSquare = true,
    this.webNormalizeArtworkSquare,
    this.audioFocus = const AudioFocusConfig(),
    this.logLevel,
  })  : assert(
          androidAutoResizeArtworkPx > 0,
          'androidAutoResizeArtworkPx must be strictly positive',
        ),
        assert(
          maxNotificationActions > 0,
          'maxNotificationActions must be strictly positive',
        );

  /// Android notification channel identifier for playback controls.
  final String androidNotificationChannelId;

  /// User-visible Android notification channel name shown in system settings.
  final String androidNotificationChannelName;

  /// Optional Android drawable resource name used for the small notification
  /// status icon (for example `'drawable/ic_stat_music'`).
  final String? androidNotificationIcon;

  /// Whether the Android foreground service leaves foreground status while paused.
  final bool androidStopForegroundOnPause;

  /// Maximum width/height in pixels for decoded Android notification artwork.
  final int androidAutoResizeArtworkPx;

  /// Optional user-preferred order of [MediaAction] buttons displayed in OS
  /// media notifications.
  ///
  /// When omitted, [defaultNotificationActionOrder] is used. Actions that are
  /// disabled in [MediaPlaybackState.enabledActions] or unimplemented by the
  /// active [MediaSessionDelegate] are filtered automatically, and excess
  /// actions beyond [maxNotificationActions] are trimmed by priority while
  /// preserving configured order.
  final List<MediaAction>? notificationActions;

  /// Maximum number of primary button slots reserved for OS media cards (such
  /// as Android 13–15 SystemUI's 5-slot notification limit).
  final int maxNotificationActions;

  /// Optional custom D-Bus service name suffix on Linux (defaults to
  /// `'org.mpris.MediaPlayer2.<app>'` derived by the backend).
  final String? linuxMprisBusName;

  /// Optional desktop entry basename advertised via MPRIS2 `DesktopEntry`
  /// (for example `'tachyon'`, matching `tachyon.desktop`).
  final String? linuxDesktopEntry;

  /// Whether non-square artwork on Linux is center-cropped 1:1 to a square PNG
  /// so desktop shells such as GNOME do not stretch thumbnails.
  final bool linuxNormalizeArtworkSquare;

  /// Controls whether non-square artwork on Web is center-cropped to 1:1
  /// (up to 512×512) with explicit `MediaImage.sizes`.
  ///
  /// When `null` (the default), auto-detection crops non-square artwork only on
  /// Linux browsers (where browser-to-MPRIS bridges such as GNOME Shell stretch
  /// rectangular artwork into square boxes) and preserves the original aspect
  /// ratio on Windows, macOS, Android, and iOS browsers. Set `true` to force
  /// 1:1 cropping on all browsers, or `false` to disable cropping everywhere.
  /// Undersized images (`< 128px` on the shortest side) are also upscaled to
  /// at least `128px` so Chromium's in-browser Global Media Controls accepts
  /// them.
  final bool? webNormalizeArtworkSquare;

  /// Audio focus and route-change behavior configuration.
  final AudioFocusConfig audioFocus;

  /// Optional startup override for [MediaSessionLogger.level].
  final MediaSessionLogLevel? logLevel;

  /// Returns a copy of this [MediaSessionConfig] with updated fields.
  ///
  /// Passing `null` explicitly for [androidNotificationIcon],
  /// [notificationActions], [linuxMprisBusName], [linuxDesktopEntry],
  /// [webNormalizeArtworkSquare], or [logLevel] clears those optional
  /// overrides.
  MediaSessionConfig copyWith({
    String? androidNotificationChannelId,
    String? androidNotificationChannelName,
    Object? androidNotificationIcon = _unset,
    bool? androidStopForegroundOnPause,
    int? androidAutoResizeArtworkPx,
    Object? notificationActions = _unset,
    int? maxNotificationActions,
    Object? linuxMprisBusName = _unset,
    Object? linuxDesktopEntry = _unset,
    bool? linuxNormalizeArtworkSquare,
    Object? webNormalizeArtworkSquare = _unset,
    AudioFocusConfig? audioFocus,
    Object? logLevel = _unset,
  }) {
    return MediaSessionConfig(
      androidNotificationChannelId:
          androidNotificationChannelId ?? this.androidNotificationChannelId,
      androidNotificationChannelName:
          androidNotificationChannelName ?? this.androidNotificationChannelName,
      androidNotificationIcon: identical(androidNotificationIcon, _unset)
          ? this.androidNotificationIcon
          : androidNotificationIcon as String?,
      androidStopForegroundOnPause:
          androidStopForegroundOnPause ?? this.androidStopForegroundOnPause,
      androidAutoResizeArtworkPx:
          androidAutoResizeArtworkPx ?? this.androidAutoResizeArtworkPx,
      notificationActions: identical(notificationActions, _unset)
          ? this.notificationActions
          : notificationActions as List<MediaAction>?,
      maxNotificationActions:
          maxNotificationActions ?? this.maxNotificationActions,
      linuxMprisBusName: identical(linuxMprisBusName, _unset)
          ? this.linuxMprisBusName
          : linuxMprisBusName as String?,
      linuxDesktopEntry: identical(linuxDesktopEntry, _unset)
          ? this.linuxDesktopEntry
          : linuxDesktopEntry as String?,
      linuxNormalizeArtworkSquare:
          linuxNormalizeArtworkSquare ?? this.linuxNormalizeArtworkSquare,
      webNormalizeArtworkSquare: identical(webNormalizeArtworkSquare, _unset)
          ? this.webNormalizeArtworkSquare
          : webNormalizeArtworkSquare as bool?,
      audioFocus: audioFocus ?? this.audioFocus,
      logLevel: identical(logLevel, _unset)
          ? this.logLevel
          : logLevel as MediaSessionLogLevel?,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MediaSessionConfig &&
        other.androidNotificationChannelId == androidNotificationChannelId &&
        other.androidNotificationChannelName ==
            androidNotificationChannelName &&
        other.androidNotificationIcon == androidNotificationIcon &&
        other.androidStopForegroundOnPause == androidStopForegroundOnPause &&
        other.androidAutoResizeArtworkPx == androidAutoResizeArtworkPx &&
        listEquals(other.notificationActions, notificationActions) &&
        other.maxNotificationActions == maxNotificationActions &&
        other.linuxMprisBusName == linuxMprisBusName &&
        other.linuxDesktopEntry == linuxDesktopEntry &&
        other.linuxNormalizeArtworkSquare == linuxNormalizeArtworkSquare &&
        other.webNormalizeArtworkSquare == webNormalizeArtworkSquare &&
        other.audioFocus == audioFocus &&
        other.logLevel == logLevel;
  }

  @override
  int get hashCode => Object.hash(
        androidNotificationChannelId,
        androidNotificationChannelName,
        androidNotificationIcon,
        androidStopForegroundOnPause,
        androidAutoResizeArtworkPx,
        notificationActions == null ? null : Object.hashAll(notificationActions!),
        maxNotificationActions,
        linuxMprisBusName,
        linuxDesktopEntry,
        linuxNormalizeArtworkSquare,
        webNormalizeArtworkSquare,
        audioFocus,
        logLevel,
      );

  @override
  String toString() =>
      'MediaSessionConfig(channelId: $androidNotificationChannelId, '
      'maxNotificationActions: $maxNotificationActions, '
      'desktopEntry: $linuxDesktopEntry, '
      'normalizeLinuxArtwork: $linuxNormalizeArtworkSquare, '
      'normalizeWebArtwork: $webNormalizeArtworkSquare, '
      'logLevel: $logLevel)';
}
