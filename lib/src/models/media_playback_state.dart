import 'package:flutter/foundation.dart';

const Object _unset = Object();

/// Lifecycle processing status of the active playback pipeline.
enum MediaProcessingState {
  /// No active media item is loaded.
  idle,

  /// Media source metadata or stream is loading prior to readiness.
  loading,

  /// Playback paused temporarily while buffering additional media data.
  buffering,

  /// Media is ready to play or actively playing.
  ready,

  /// Playback reached the end of the current item.
  completed,

  /// Playback failed with a non-recoverable error.
  error,
}

/// Repeat mode exposed in OS media controls.
enum MediaRepeatMode {
  /// Repeat mode disabled.
  off,

  /// Repeat the current item indefinitely.
  one,

  /// Repeat the active queue continuously.
  all,
}

/// Transport control actions advertised by OS media surfaces.
enum MediaAction {
  /// Start or resume playback.
  play,

  /// Pause playback.
  pause,

  /// Stop playback and release foreground session controls.
  stop,

  /// Scrub directly to an arbitrary timeline position.
  seek,

  /// Skip forward to the next queue item.
  skipToNext,

  /// Skip backward to the previous queue item.
  skipToPrevious,

  /// Jump forward by a short fixed interval.
  seekForward,

  /// Jump backward by a short fixed interval.
  seekBackward,

  /// Toggle favorite / like state on the active media item.
  toggleLike,

  /// Adjust playback rate multiplier.
  setSpeed,

  /// Cycle or assign [MediaRepeatMode].
  setRepeatMode,

  /// Toggle queue shuffle order.
  setShuffle,
}

/// Immutable snapshot of transport state, anchor timing, and enabled OS actions.
///
/// To animate native OS progress bars smoothly without per-frame channel traffic,
/// [position] is anchored at [positionUpdatedAt] alongside [playing] and [speed],
/// allowing native backends and [extrapolatePosition] to compute live progress
/// locally.
@immutable
class MediaPlaybackState {
  /// Creates an immutable [MediaPlaybackState].
  const MediaPlaybackState({
    this.playing = false,
    this.processingState = MediaProcessingState.idle,
    this.position = Duration.zero,
    this.positionUpdatedAt,
    this.bufferedPosition,
    this.speed = 1.0,
    this.isLive = false,
    this.isLiked = false,
    this.repeatMode = MediaRepeatMode.off,
    this.shuffleEnabled = false,
    this.enabledActions = const <MediaAction>{},
    this.canGoNext = false,
    this.canGoPrevious = false,
  });

  /// Whether media audio/video is actively advancing.
  final bool playing;

  /// Current buffering or readiness phase of the playback engine.
  final MediaProcessingState processingState;

  /// Playback position sampled at [positionUpdatedAt].
  final Duration position;

  /// Timestamp anchor corresponding to [position] for timeline extrapolation.
  final DateTime? positionUpdatedAt;

  /// Optional furthest buffered media position known by the player.
  final Duration? bufferedPosition;

  /// Playback rate multiplier (`1.0` for normal speed).
  final double speed;

  /// Whether the active item represents a live or unbounded stream.
  final bool isLive;

  /// Whether the active item is marked as liked/favorited by the user.
  final bool isLiked;

  /// Active queue repeat mode advertised to OS controls.
  final MediaRepeatMode repeatMode;

  /// Active queue shuffle toggle advertised to OS controls.
  final bool shuffleEnabled;

  /// Set of [MediaAction] controls enabled in OS media widgets.
  final Set<MediaAction> enabledActions;

  /// Whether skipping to a next item is currently available.
  final bool canGoNext;

  /// Whether skipping to a previous item is currently available.
  final bool canGoPrevious;

  /// Computes the extrapolated playback position at [at] (defaults to
  /// `DateTime.now()`), bounded to `[Duration.zero, duration]` when [duration]
  /// is known and [isLive] is `false`.
  Duration extrapolatePosition({DateTime? at, Duration? duration}) {
    if (!playing || speed <= 0.0 || positionUpdatedAt == null) {
      return _clampDuration(position, duration);
    }
    final targetUtc = (at ?? DateTime.now()).toUtc();
    final anchorUtc = positionUpdatedAt!.toUtc();
    final elapsedUs = targetUtc.difference(anchorUtc).inMicroseconds;
    if (elapsedUs <= 0) {
      return _clampDuration(position, duration);
    }
    final deltaUs = (elapsedUs * speed).round();
    final projected = Duration(microseconds: position.inMicroseconds + deltaUs);
    return _clampDuration(projected, duration);
  }

  Duration _clampDuration(Duration value, Duration? duration) {
    if (value < Duration.zero) return Duration.zero;
    if (!isLive &&
        duration != null &&
        !duration.isNegative &&
        value > duration) {
      return duration;
    }
    return value;
  }

  /// Returns whether all non-position control fields match [other].
  bool hasSameControlFields(MediaPlaybackState other) {
    return playing == other.playing &&
        processingState == other.processingState &&
        bufferedPosition == other.bufferedPosition &&
        speed == other.speed &&
        isLive == other.isLive &&
        isLiked == other.isLiked &&
        repeatMode == other.repeatMode &&
        shuffleEnabled == other.shuffleEnabled &&
        canGoNext == other.canGoNext &&
        canGoPrevious == other.canGoPrevious &&
        setEquals(enabledActions, other.enabledActions);
  }

  /// Returns a copy of this [MediaPlaybackState] with the specified fields
  /// replaced.
  ///
  /// Passing `null` explicitly for [positionUpdatedAt] or [bufferedPosition]
  /// clears those optional fields on the returned copy.
  MediaPlaybackState copyWith({
    bool? playing,
    MediaProcessingState? processingState,
    Duration? position,
    Object? positionUpdatedAt = _unset,
    Object? bufferedPosition = _unset,
    double? speed,
    bool? isLive,
    bool? isLiked,
    MediaRepeatMode? repeatMode,
    bool? shuffleEnabled,
    Set<MediaAction>? enabledActions,
    bool? canGoNext,
    bool? canGoPrevious,
  }) {
    return MediaPlaybackState(
      playing: playing ?? this.playing,
      processingState: processingState ?? this.processingState,
      position: position ?? this.position,
      positionUpdatedAt: identical(positionUpdatedAt, _unset)
          ? this.positionUpdatedAt
          : positionUpdatedAt as DateTime?,
      bufferedPosition: identical(bufferedPosition, _unset)
          ? this.bufferedPosition
          : bufferedPosition as Duration?,
      speed: speed ?? this.speed,
      isLive: isLive ?? this.isLive,
      isLiked: isLiked ?? this.isLiked,
      repeatMode: repeatMode ?? this.repeatMode,
      shuffleEnabled: shuffleEnabled ?? this.shuffleEnabled,
      enabledActions: enabledActions ?? this.enabledActions,
      canGoNext: canGoNext ?? this.canGoNext,
      canGoPrevious: canGoPrevious ?? this.canGoPrevious,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MediaPlaybackState &&
        other.position == position &&
        other.positionUpdatedAt == positionUpdatedAt &&
        hasSameControlFields(other);
  }

  @override
  int get hashCode => Object.hash(
        playing,
        processingState,
        position,
        positionUpdatedAt,
        bufferedPosition,
        speed,
        isLive,
        isLiked,
        repeatMode,
        shuffleEnabled,
        Object.hashAllUnordered(enabledActions),
        canGoNext,
        canGoPrevious,
      );

  @override
  String toString() =>
      'MediaPlaybackState(playing: $playing, processingState: $processingState, '
      'position: $position, speed: $speed, isLive: $isLive, isLiked: $isLiked, '
      'repeatMode: $repeatMode, shuffle: $shuffleEnabled, '
      'actions: ${enabledActions.length})';
}
