import 'package:meta/meta.dart';

/// Semantic audio category used to select OS audio focus and session policies.
enum AudioFocusCategory {
  /// Standard long-form music or media playback requesting exclusive focus.
  music,

  /// Spoken audio such as podcasts, audiobooks, or voice messages.
  speech,

  /// Non-intrusive ambient audio that mixes with other applications.
  ambient,
}

/// Strategy applied when another application temporarily lowers audio gain
/// (audio ducking) or mixes alongside playback.
enum AudioFocusDuckBehavior {
  /// Attenuate output volume while ducked and restore it once focus resumes.
  duckOthers,

  /// Pause playback cleanly instead of continuing at reduced volume.
  pauseWhenDucked,

  /// Ignore transient ducking requests from the operating system.
  ignore,
}

/// Audio focus and interruption configuration passed to OS audio managers
/// (Android `AudioManager` and iOS `AVAudioSession`).
@immutable
class AudioFocusConfig {
  /// Creates an [AudioFocusConfig] describing OS audio focus and route policy.
  const AudioFocusConfig({
    this.category = AudioFocusCategory.music,
    this.duckBehavior = AudioFocusDuckBehavior.duckOthers,
    this.autoPauseOnBecomingNoisy = true,
    this.pauseOthersOnPlay = true,
  });

  /// Audio usage/category mapped to Android usage attributes and iOS session
  /// category options.
  final AudioFocusCategory category;

  /// Behavior requested when transient ducking interruptions occur.
  final AudioFocusDuckBehavior duckBehavior;

  /// Whether wired headset or Bluetooth audio disconnection automatically emits
  /// an interruption/becoming-noisy notification.
  final bool autoPauseOnBecomingNoisy;

  /// Whether requesting focus should ask competing media apps to pause.
  final bool pauseOthersOnPlay;

  /// Returns a copy of this [AudioFocusConfig] with updated fields.
  AudioFocusConfig copyWith({
    AudioFocusCategory? category,
    AudioFocusDuckBehavior? duckBehavior,
    bool? autoPauseOnBecomingNoisy,
    bool? pauseOthersOnPlay,
  }) {
    return AudioFocusConfig(
      category: category ?? this.category,
      duckBehavior: duckBehavior ?? this.duckBehavior,
      autoPauseOnBecomingNoisy:
          autoPauseOnBecomingNoisy ?? this.autoPauseOnBecomingNoisy,
      pauseOthersOnPlay: pauseOthersOnPlay ?? this.pauseOthersOnPlay,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AudioFocusConfig &&
        other.category == category &&
        other.duckBehavior == duckBehavior &&
        other.autoPauseOnBecomingNoisy == autoPauseOnBecomingNoisy &&
        other.pauseOthersOnPlay == pauseOthersOnPlay;
  }

  @override
  int get hashCode => Object.hash(
        category,
        duckBehavior,
        autoPauseOnBecomingNoisy,
        pauseOthersOnPlay,
      );

  @override
  String toString() =>
      'AudioFocusConfig(category: $category, duckBehavior: $duckBehavior, '
      'autoPauseOnBecomingNoisy: $autoPauseOnBecomingNoisy, '
      'pauseOthersOnPlay: $pauseOthersOnPlay)';
}

/// Classification of an OS audio-focus interruption event.
enum MediaInterruptionType {
  /// Short-lived interruption (such as a phone call or navigation prompt).
  pauseTransient,

  /// Permanent loss of audio focus (such as another music app starting).
  pausePermanent,

  /// Temporary gain-reduction interruption during mixed alerts.
  duck,

  /// Unclassified platform interruption type.
  unknown,
}

/// Event emitted when Android or iOS alters the application's audio focus.
@immutable
class MediaInterruptionEvent {
  /// Creates a [MediaInterruptionEvent] with the interruption [type] and
  /// whether the interruption is starting ([begin] = `true`) or ending
  /// ([begin] = `false`).
  const MediaInterruptionEvent({
    required this.type,
    required this.begin,
  });

  /// Reason or severity associated with this interruption transition.
  final MediaInterruptionType type;

  /// `true` when focus loss or ducking starts; `false` when normal playback or
  /// volume can be restored.
  final bool begin;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MediaInterruptionEvent &&
        other.type == type &&
        other.begin == begin;
  }

  @override
  int get hashCode => Object.hash(type, begin);

  @override
  String toString() => 'MediaInterruptionEvent(type: $type, begin: $begin)';
}
