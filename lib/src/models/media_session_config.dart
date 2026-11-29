import 'package:meta/meta.dart';

import '../logging/media_session_log_level.dart';
import 'audio_focus.dart';

const Object _unset = Object();

/// Initialization configuration applied when setting up a [MediaSession].
@immutable
class MediaSessionConfig {
  /// Creates a [MediaSessionConfig] with sensible cross-platform defaults.
  const MediaSessionConfig({
    this.androidNotificationChannelId = 'dev.chomusuke.media_session.playback',
    this.androidNotificationChannelName = 'Media Playback',
    this.androidNotificationIcon,
    this.androidStopForegroundOnPause = false,
    this.androidAutoResizeArtworkPx = 512,
    this.linuxMprisBusName,
    this.linuxDesktopEntry,
    this.linuxNormalizeArtworkSquare = true,
    this.audioFocus = const AudioFocusConfig(),
    this.logLevel,
  }) : assert(
          androidAutoResizeArtworkPx > 0,
          'androidAutoResizeArtworkPx must be strictly positive',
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

  /// Optional custom D-Bus service name suffix on Linux (defaults to
  /// `'org.mpris.MediaPlayer2.<app>'` derived by the backend).
  final String? linuxMprisBusName;

  /// Optional desktop entry basename advertised via MPRIS2 `DesktopEntry`
  /// (for example `'tachyon'`, matching `tachyon.desktop`).
  final String? linuxDesktopEntry;

  /// Whether non-square artwork on Linux is center-cropped 1:1 to a square PNG
  /// so desktop shells such as GNOME do not stretch thumbnails.
  final bool linuxNormalizeArtworkSquare;

  /// Audio focus and route-change behavior configuration.
  final AudioFocusConfig audioFocus;

  /// Optional startup override for [MediaSessionLogger.level].
  final MediaSessionLogLevel? logLevel;

  /// Returns a copy of this [MediaSessionConfig] with updated fields.
  ///
  /// Passing `null` explicitly for [androidNotificationIcon],
  /// [linuxMprisBusName], [linuxDesktopEntry], or [logLevel] clears those
  /// optional overrides.
  MediaSessionConfig copyWith({
    String? androidNotificationChannelId,
    String? androidNotificationChannelName,
    Object? androidNotificationIcon = _unset,
    bool? androidStopForegroundOnPause,
    int? androidAutoResizeArtworkPx,
    Object? linuxMprisBusName = _unset,
    Object? linuxDesktopEntry = _unset,
    bool? linuxNormalizeArtworkSquare,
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
      linuxMprisBusName: identical(linuxMprisBusName, _unset)
          ? this.linuxMprisBusName
          : linuxMprisBusName as String?,
      linuxDesktopEntry: identical(linuxDesktopEntry, _unset)
          ? this.linuxDesktopEntry
          : linuxDesktopEntry as String?,
      linuxNormalizeArtworkSquare:
          linuxNormalizeArtworkSquare ?? this.linuxNormalizeArtworkSquare,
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
        other.linuxMprisBusName == linuxMprisBusName &&
        other.linuxDesktopEntry == linuxDesktopEntry &&
        other.linuxNormalizeArtworkSquare == linuxNormalizeArtworkSquare &&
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
        linuxMprisBusName,
        linuxDesktopEntry,
        linuxNormalizeArtworkSquare,
        audioFocus,
        logLevel,
      );

  @override
  String toString() =>
      'MediaSessionConfig(channelId: $androidNotificationChannelId, '
      'desktopEntry: $linuxDesktopEntry, '
      'normalizeLinuxArtwork: $linuxNormalizeArtworkSquare, '
      'logLevel: $logLevel)';
}
