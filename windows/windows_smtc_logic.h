#ifndef FLUTTER_PLUGIN_MEDIA_SESSION_WINDOWS_SMTC_LOGIC_H_
#define FLUTTER_PLUGIN_MEDIA_SESSION_WINDOWS_SMTC_LOGIC_H_

#include <cstdint>
#include <optional>
#include <vector>

namespace media_session {

/// Portable transport action mirror aligned with Pigeon `WireMediaAction`.
enum class SmtcAction {
  kPlay = 0,
  kPause = 1,
  kStop = 2,
  kSeek = 3,
  kSkipToNext = 4,
  kSkipToPrevious = 5,
  kSeekForward = 6,
  kSeekBackward = 7,
  kToggleLike = 8,
  kSetSpeed = 9,
  kSetRepeatMode = 10,
  kSetShuffle = 11,
};

/// Portable lifecycle processing status aligned with Pigeon
/// `WireProcessingState`.
enum class SmtcProcessingState {
  kIdle = 0,
  kLoading = 1,
  kBuffering = 2,
  kReady = 3,
  kCompleted = 4,
  kError = 5,
};

/// Portable repeat mode aligned with Pigeon `WireRepeatMode`.
enum class SmtcRepeatMode {
  kOff = 0,
  kOne = 1,
  kAll = 2,
};

/// Portable Windows SMTC playback status equivalent to
/// `Windows::Media::MediaPlaybackStatus`.
enum class SmtcPlaybackStatus {
  kClosed,
  kChanging,
  kStopped,
  kPlaying,
  kPaused,
};

/// Resolved SMTC capability flags computed from `SmtcStateInput`.
struct SmtcCapabilities {
  /// Enables SMTC Play button.
  bool play = false;
  /// Enables SMTC Pause button.
  bool pause = false;
  /// Enables SMTC Stop button.
  bool stop = false;
  /// Enables SMTC Next button.
  bool next = false;
  /// Enables SMTC Previous button.
  bool previous = false;
  /// Enables SMTC FastForward button.
  bool fast_forward = false;
  /// Enables SMTC Rewind button.
  bool rewind = false;
  /// Enables interactive SMTC timeline scrubbing.
  bool seek = false;
  /// Enables SMTC repeat toggle button.
  bool repeat = false;
  /// Enables SMTC shuffle toggle button.
  bool shuffle = false;
  /// Enables SMTC playback rate adjustment.
  bool playback_rate = false;

  bool operator==(const SmtcCapabilities& other) const;
};

/// Resolved SMTC timeline bounds in milliseconds.
struct SmtcTimelineSnapshot {
  /// Whether `SystemMediaTransportControlsTimelineProperties` is meaningful.
  bool valid = false;
  /// Timeline start in milliseconds (`0`).
  int64_t start_ms = 0;
  /// Timeline end in milliseconds (media duration).
  int64_t end_ms = 0;
  /// Extrapolated playback position in milliseconds.
  int64_t position_ms = 0;
  /// Minimum seekable boundary in milliseconds.
  int64_t min_seek_ms = 0;
  /// Maximum seekable boundary in milliseconds.
  int64_t max_seek_ms = 0;

  bool operator==(const SmtcTimelineSnapshot& other) const;
};

/// Platform-independent snapshot extracted from `WirePlaybackState`.
struct SmtcStateInput {
  bool playing = false;
  SmtcProcessingState processing_state = SmtcProcessingState::kIdle;
  int64_t position_ms = 0;
  double speed = 1.0;
  int64_t update_time_ms = 0;
  bool is_live = false;
  SmtcRepeatMode repeat_mode = SmtcRepeatMode::kOff;
  bool shuffle_enabled = false;
  std::vector<SmtcAction> enabled_actions;
  std::vector<SmtcAction> primary_notification_actions;
  std::vector<SmtcAction> overflow_notification_actions;
  bool can_go_next = false;
  bool can_go_previous = false;
};

/// Returns the current UTC wall-clock timestamp in milliseconds.
int64_t CurrentEpochMs();

/// Returns whether playback represents an unbounded or live stream.
bool IsEffectivelyLive(
    const SmtcStateInput& state,
    std::optional<int64_t> duration_ms);

/// Extrapolates elapsed playback time in milliseconds at `now_ms`, advancing
/// only when `playing == true && processing_state == kReady && speed > 0` and
/// clamping bounded items to `[0, duration_ms]`.
int64_t ExtrapolatePositionMs(
    const SmtcStateInput& state,
    std::optional<int64_t> duration_ms,
    int64_t now_ms);

/// Maps `state` to SMTC's `MediaPlaybackStatus` tier.
SmtcPlaybackStatus MapPlaybackStatus(const SmtcStateInput& state);

/// Returns whether Windows SMTC should currently advertise an active session.
///
/// Remains `false` before playback starts, when idle/error, or when no item is
/// loaded while paused, allowing Windows to dismiss inactive SMTC cards.
///
/// @param state Latest `SmtcStateInput` snapshot.
/// @param has_item Whether an active `MediaItem` is currently bound.
/// @return `true` when `smtc.IsEnabled` should be enabled.
bool ResolveSmtcEnabled(const SmtcStateInput& state, bool has_item);

/// Resolves a strictly positive playback rate suitable for
/// `SystemMediaTransportControls.PlaybackRate`.
///
/// Passing `0.0` can throw `E_INVALIDARG` on older Windows 10 builds; paused
/// and stopped states freeze the timeline via `PlaybackStatus` instead.
///
/// @param state Latest `SmtcStateInput` snapshot.
/// @return Strictly positive finite playback multiplier (`1.0` fallback).
double ResolveSmtcPlaybackRate(const SmtcStateInput& state);

/// Resolves SMTC capability flags strictly from filtered `enabled_actions`,
/// queue capabilities, notification slot preferences, and live seekability.
SmtcCapabilities ResolveCapabilities(
    const SmtcStateInput& state,
    std::optional<int64_t> duration_ms);

/// Computes SMTC timeline bounds and current position at `now_ms`.
SmtcTimelineSnapshot BuildTimelineSnapshot(
    const SmtcStateInput& state,
    std::optional<int64_t> duration_ms,
    int64_t now_ms);

/// Clamps an OS seek target in milliseconds to `[0, duration_ms]` when bounded.
int64_t ClampSeekPositionMs(
    int64_t requested_ms,
    std::optional<int64_t> duration_ms);

}  // namespace media_session

#endif  // FLUTTER_PLUGIN_MEDIA_SESSION_WINDOWS_SMTC_LOGIC_H_
