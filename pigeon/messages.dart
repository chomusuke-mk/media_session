import 'package:pigeon/pigeon.dart';

// Pigeon schema for native platform bridges (Android, iOS, macOS, Windows).
// Regenerate bindings after editing via:
//   dart run pigeon --input pigeon/messages.dart

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'media_session',
    dartOut: 'lib/src/messages.g.dart',
    cppHeaderOut: 'windows/messages.g.h',
    cppSourceOut: 'windows/messages.g.cpp',
    cppOptions: CppOptions(namespace: 'media_session'),
    kotlinOut:
        'android/src/main/kotlin/dev/chomusuke/media_session/Messages.g.kt',
    kotlinOptions: KotlinOptions(package: 'dev.chomusuke.media_session'),
    swiftOut:
        'darwin/media_session/Sources/media_session/Messages.g.swift',
  ),
)

/// Verbosity threshold mirrored between Dart and native platform loggers.
enum WireLogLevel {
  /// Disables diagnostic logging.
  none,

  /// Logs errors only.
  error,

  /// Logs warnings and errors.
  warning,

  /// Logs lifecycle milestones, warnings, and errors.
  info,

  /// Logs detailed control flow and state transitions.
  debug,

  /// Logs high-frequency telemetry and payload diagnostics.
  verbose,
}

/// Lifecycle processing status transferred to native platform bridges.
enum WireProcessingState {
  /// No active item loaded.
  idle,

  /// Media source is preparing.
  loading,

  /// Media playback is paused while buffering data.
  buffering,

  /// Media is ready or playing.
  ready,

  /// Playback finished cleanly at the end of the item.
  completed,

  /// Playback encountered a fatal error.
  error,
}

/// Repeat mode transferred between Dart and native media controls.
enum WireRepeatMode {
  /// Repeat disabled.
  off,

  /// Repeat the current item.
  one,

  /// Repeat the entire active queue.
  all,
}

/// OS media transport action identifier.
enum WireMediaAction {
  /// Start or resume playback.
  play,

  /// Pause playback.
  pause,

  /// Stop playback and dismiss active controls.
  stop,

  /// Seek to an explicit timeline position.
  seek,

  /// Skip to the next queue item.
  skipToNext,

  /// Skip to the previous queue item.
  skipToPrevious,

  /// Jump forward by a fixed interval.
  seekForward,

  /// Jump backward by a fixed interval.
  seekBackward,

  /// Toggle favorite / like state on the active item.
  toggleLike,

  /// Change playback speed multiplier.
  setSpeed,

  /// Change queue repeat mode.
  setRepeatMode,

  /// Toggle queue shuffle mode.
  setShuffle,
}

/// Audio focus category mapped onto native OS audio policies.
enum WireAudioFocusCategory {
  /// Long-form music or media playback.
  music,

  /// Spoken word such as podcasts or audiobooks.
  speech,

  /// Ambient audio mixing alongside other playback apps.
  ambient,
}

/// Behavior applied when the OS requests audio ducking.
enum WireAudioFocusDuckBehavior {
  /// Reduce output gain temporarily while ducked.
  duckOthers,

  /// Pause playback while ducked.
  pauseWhenDucked,

  /// Ignore transient ducking requests.
  ignore,
}

/// OS audio interruption category sent from native platforms to Dart.
enum WireInterruptionType {
  /// Temporary interruption such as a call or turn-by-turn alert.
  pauseTransient,

  /// Permanent focus loss such as another media player taking over.
  pausePermanent,

  /// Transient volume ducking event.
  duck,

  /// Unclassified platform interruption.
  unknown,
}

/// Native audio focus and route policy configuration.
class WireAudioFocusConfig {
  /// Creates a [WireAudioFocusConfig].
  WireAudioFocusConfig({
    required this.category,
    required this.duckBehavior,
    required this.autoPauseOnBecomingNoisy,
    required this.pauseOthersOnPlay,
  });

  /// Semantic audio usage category.
  final WireAudioFocusCategory category;

  /// Behavior when ducked by another application.
  final WireAudioFocusDuckBehavior duckBehavior;

  /// Whether output route disconnection automatically triggers a noisy signal.
  final bool autoPauseOnBecomingNoisy;

  /// Whether requesting focus pauses competing audio apps.
  final bool pauseOthersOnPlay;
}

/// Initialization parameters sent to Android, Darwin, and Windows backends.
class WireSessionConfig {
  /// Creates a [WireSessionConfig].
  WireSessionConfig({
    required this.androidNotificationChannelId,
    required this.androidNotificationChannelName,
    this.androidNotificationIcon,
    required this.androidStopForegroundOnPause,
    required this.androidAutoResizeArtworkPx,
    required this.audioFocus,
    required this.logLevel,
  });

  /// Android notification channel identifier.
  final String androidNotificationChannelId;

  /// Android notification channel display name.
  final String androidNotificationChannelName;

  /// Optional Android drawable icon resource name.
  final String? androidNotificationIcon;

  /// Whether Android demotes the foreground notification while paused.
  final bool androidStopForegroundOnPause;

  /// Maximum width/height in pixels for decoded Android artwork thumbnails.
  final int androidAutoResizeArtworkPx;

  /// Audio focus configuration.
  final WireAudioFocusConfig audioFocus;

  /// Initial native log verbosity threshold.
  final WireLogLevel logLevel;
}

/// Minimal OS presentation payload transferred across the Pigeon bridge.
class WireMediaItem {
  /// Creates a [WireMediaItem].
  WireMediaItem({
    required this.id,
    required this.title,
    this.subtitle,
    this.durationMs,
    this.artworkUri,
    this.artworkBytes,
    this.artworkMimeType,
  });

  /// Stable media item identifier.
  final String id;

  /// Primary OS notification title.
  final String title;

  /// Optional secondary display line mapped to the OS subtitle/artist slot.
  final String? subtitle;

  /// Optional duration in milliseconds (`null` for live/unknown duration).
  final int? durationMs;

  /// Optional artwork URI or local file path.
  final String? artworkUri;

  /// Optional raw encoded artwork image bytes.
  final Uint8List? artworkBytes;

  /// Optional MIME type hint associated with the artwork payload.
  final String? artworkMimeType;
}

/// Snapshot of transport state and anchor timing sent to native OS controls.
class WirePlaybackState {
  /// Creates a [WirePlaybackState].
  WirePlaybackState({
    required this.playing,
    required this.processingState,
    required this.positionMs,
    this.bufferedPositionMs,
    required this.speed,
    required this.updateTimeMs,
    required this.isLive,
    required this.isSeek,
    required this.isLiked,
    required this.repeatMode,
    required this.shuffleEnabled,
    required this.enabledActions,
    required this.primaryNotificationActions,
    required this.overflowNotificationActions,
    required this.canGoNext,
    required this.canGoPrevious,
  });

  /// Whether playback is actively advancing.
  final bool playing;

  /// Current playback pipeline readiness status.
  final WireProcessingState processingState;

  /// Position in milliseconds at [updateTimeMs].
  final int positionMs;

  /// Optional buffered position in milliseconds.
  final int? bufferedPositionMs;

  /// Playback rate multiplier (`1.0` normal).
  final double speed;

  /// UTC epoch timestamp in milliseconds anchoring [positionMs].
  final int updateTimeMs;

  /// Whether the active stream is live or unbounded.
  final bool isLive;

  /// Whether this update reflects an explicit timeline seek or discontinuity.
  final bool isSeek;

  /// Whether the current item is marked as liked/favorited.
  final bool isLiked;

  /// Current repeat mode.
  final WireRepeatMode repeatMode;

  /// Current shuffle toggle state.
  final bool shuffleEnabled;

  /// Enabled [WireMediaAction] flags shown in OS controls.
  final List<WireMediaAction> enabledActions;

  /// Ordered [WireMediaAction] buttons selected for primary notification slots.
  final List<WireMediaAction> primaryNotificationActions;

  /// Additional [WireMediaAction] buttons exposed in overflow/companion slots.
  final List<WireMediaAction> overflowNotificationActions;

  /// Whether skipping to a next item is available.
  final bool canGoNext;

  /// Whether skipping to a previous item is available.
  final bool canGoPrevious;
}

/// Audio-focus interruption event sent from Android or iOS to Dart.
class WireInterruptionEvent {
  /// Creates a [WireInterruptionEvent].
  WireInterruptionEvent({
    required this.type,
    required this.begin,
  });

  /// Interruption classification.
  final WireInterruptionType type;

  /// `true` when focus loss/ducking begins; `false` when focus resumes.
  final bool begin;
}

/// Host platform API implemented natively by Android, iOS/macOS, and Windows.
@HostApi()
abstract class MediaSessionHostApi {
  /// Initializes native session services and audio focus handlers from [config].
  void initialize(WireSessionConfig config);

  /// Updates the native logger verbosity threshold to [level].
  void setLogLevel(WireLogLevel level);

  /// Updates the active [item] displayed in OS media controls, or clears it
  /// when `null`.
  void updateItem(WireMediaItem? item);

  /// Updates the active playback [state] and timeline anchor in OS controls.
  void updatePlaybackState(WirePlaybackState state);

  /// Requests OS audio focus and returns whether focus was granted.
  bool requestAudioFocus();

  /// Abandons OS audio focus previously held by the session.
  void abandonAudioFocus();

  /// Releases native session resources, notifications, and command listeners.
  void disposeSession();
}

/// Flutter callback API invoked by Android, iOS/macOS, and Windows hosts.
@FlutterApi()
abstract class MediaSessionFlutterApi {
  /// Dispatches an OS transport [action] request to Dart.
  void onAction(WireMediaAction action);

  /// Dispatches an interactive OS scrub target in milliseconds ([positionMs]).
  void onSeek(int positionMs);

  /// Dispatches an OS repeat-mode toggle request to [mode].
  void onSetRepeatMode(WireRepeatMode mode);

  /// Dispatches an OS shuffle toggle request to [enabled].
  void onSetShuffle(bool enabled);

  /// Dispatches an OS playback rate change request to [speed].
  void onSetSpeed(double speed);

  /// Dispatches an OS audio-focus interruption [event] to Dart.
  void onInterruption(WireInterruptionEvent event);

  /// Notifies Dart when audio output becomes noisy (headset/Bluetooth unplug).
  void onBecomingNoisy();

  /// Notifies Dart when the user taps the system media notification/control.
  void onShowUiRequested();

  /// Notifies Dart when the Android task is swiped away from Recents.
  void onTaskRemoved();

  /// Forwards a threshold-filtered native diagnostic log [message] with [tag]
  /// and severity [level] to Dart.
  void onLog(WireLogLevel level, String tag, String message);
}
