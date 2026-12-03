#include "windows_smtc_logic.h"

#include <algorithm>
#include <chrono>
#include <cmath>

namespace media_session {
namespace {

bool ContainsAction(
    const std::vector<SmtcAction>& actions,
    SmtcAction target) {
  return std::find(actions.begin(), actions.end(), target) != actions.end();
}

}  // namespace

bool SmtcCapabilities::operator==(const SmtcCapabilities& other) const {
  return play == other.play && pause == other.pause && stop == other.stop &&
         next == other.next && previous == other.previous &&
         fast_forward == other.fast_forward && rewind == other.rewind &&
         seek == other.seek && repeat == other.repeat &&
         shuffle == other.shuffle && playback_rate == other.playback_rate;
}

bool SmtcTimelineSnapshot::operator==(const SmtcTimelineSnapshot& other) const {
  return valid == other.valid && start_ms == other.start_ms &&
         end_ms == other.end_ms && position_ms == other.position_ms &&
         min_seek_ms == other.min_seek_ms && max_seek_ms == other.max_seek_ms;
}

int64_t CurrentEpochMs() {
  const auto now = std::chrono::system_clock::now().time_since_epoch();
  return std::chrono::duration_cast<std::chrono::milliseconds>(now).count();
}

bool IsEffectivelyLive(
    const SmtcStateInput& state,
    std::optional<int64_t> duration_ms) {
  return state.is_live || !duration_ms.has_value() || *duration_ms <= 0;
}

int64_t ExtrapolatePositionMs(
    const SmtcStateInput& state,
    std::optional<int64_t> duration_ms,
    int64_t now_ms) {
  int64_t projected = (std::max)(int64_t{0}, state.position_ms);
  if (state.playing && state.processing_state == SmtcProcessingState::kReady &&
      state.speed > 0.0 && state.update_time_ms > 0 &&
      now_ms > state.update_time_ms) {
    const double delta_ms =
        static_cast<double>(now_ms - state.update_time_ms) * state.speed;
    projected += static_cast<int64_t>(std::llround(delta_ms));
  }
  if (projected < 0) {
    projected = 0;
  }
  if (!IsEffectivelyLive(state, duration_ms) && duration_ms.has_value() &&
      *duration_ms > 0 && projected > *duration_ms) {
    projected = *duration_ms;
  }
  return projected;
}

SmtcPlaybackStatus MapPlaybackStatus(const SmtcStateInput& state) {
  switch (state.processing_state) {
    case SmtcProcessingState::kIdle:
      return SmtcPlaybackStatus::kClosed;
    case SmtcProcessingState::kCompleted:
    case SmtcProcessingState::kError:
      return SmtcPlaybackStatus::kStopped;
    case SmtcProcessingState::kLoading:
    case SmtcProcessingState::kBuffering:
      return SmtcPlaybackStatus::kChanging;
    case SmtcProcessingState::kReady:
      return state.playing ? SmtcPlaybackStatus::kPlaying
                           : SmtcPlaybackStatus::kPaused;
  }
  return SmtcPlaybackStatus::kClosed;
}

bool ResolveSmtcEnabled(const SmtcStateInput& state, bool has_item) {
  if (state.playing) {
    return true;
  }
  return has_item && state.processing_state != SmtcProcessingState::kIdle &&
         state.processing_state != SmtcProcessingState::kError;
}

double ResolveSmtcPlaybackRate(const SmtcStateInput& state) {
  if (std::isfinite(state.speed) && state.speed > 0.0) {
    return state.speed;
  }
  return 1.0;
}

SmtcCapabilities ResolveCapabilities(
    const SmtcStateInput& state,
    std::optional<int64_t> duration_ms) {
  const bool live = IsEffectivelyLive(state, duration_ms);
  SmtcCapabilities caps;

  if (state.enabled_actions.empty()) {
    caps.play = true;
    caps.pause = true;
    caps.stop = true;
    caps.next = state.can_go_next;
    caps.previous = state.can_go_previous;
    caps.fast_forward =
        ContainsAction(state.primary_notification_actions,
                       SmtcAction::kSeekForward) ||
        ContainsAction(state.overflow_notification_actions,
                       SmtcAction::kSeekForward);
    caps.rewind =
        ContainsAction(state.primary_notification_actions,
                       SmtcAction::kSeekBackward) ||
        ContainsAction(state.overflow_notification_actions,
                       SmtcAction::kSeekBackward);
    caps.seek = !live;
    caps.repeat = true;
    caps.shuffle = true;
    caps.playback_rate = true;
    return caps;
  }

  caps.play = ContainsAction(state.enabled_actions, SmtcAction::kPlay);
  caps.pause = ContainsAction(state.enabled_actions, SmtcAction::kPause);
  caps.stop = ContainsAction(state.enabled_actions, SmtcAction::kStop);
  caps.next = state.can_go_next &&
              ContainsAction(state.enabled_actions, SmtcAction::kSkipToNext);
  caps.previous =
      state.can_go_previous &&
      ContainsAction(state.enabled_actions, SmtcAction::kSkipToPrevious);
  caps.fast_forward =
      !live && ContainsAction(state.enabled_actions, SmtcAction::kSeekForward);
  caps.rewind =
      !live && ContainsAction(state.enabled_actions, SmtcAction::kSeekBackward);
  caps.seek = !live && ContainsAction(state.enabled_actions, SmtcAction::kSeek);
  caps.repeat =
      ContainsAction(state.enabled_actions, SmtcAction::kSetRepeatMode);
  caps.shuffle = ContainsAction(state.enabled_actions, SmtcAction::kSetShuffle);
  caps.playback_rate =
      ContainsAction(state.enabled_actions, SmtcAction::kSetSpeed);
  return caps;
}

SmtcTimelineSnapshot BuildTimelineSnapshot(
    const SmtcStateInput& state,
    std::optional<int64_t> duration_ms,
    int64_t now_ms) {
  if (IsEffectivelyLive(state, duration_ms) || !duration_ms.has_value() ||
      *duration_ms <= 0) {
    return {};
  }

  const SmtcCapabilities caps = ResolveCapabilities(state, duration_ms);
  const int64_t end_ms = *duration_ms;
  const int64_t position_ms = ExtrapolatePositionMs(state, duration_ms, now_ms);

  SmtcTimelineSnapshot snapshot;
  snapshot.valid = true;
  snapshot.start_ms = 0;
  snapshot.end_ms = end_ms;
  snapshot.position_ms = position_ms;
  if (caps.seek) {
    snapshot.min_seek_ms = 0;
    snapshot.max_seek_ms = end_ms;
  } else {
    snapshot.min_seek_ms = position_ms;
    snapshot.max_seek_ms = position_ms;
  }
  return snapshot;
}

int64_t ClampSeekPositionMs(
    int64_t requested_ms,
    std::optional<int64_t> duration_ms) {
  int64_t clamped = (std::max)(int64_t{0}, requested_ms);
  if (duration_ms.has_value() && *duration_ms > 0 && clamped > *duration_ms) {
    clamped = *duration_ms;
  }
  return clamped;
}

}  // namespace media_session
