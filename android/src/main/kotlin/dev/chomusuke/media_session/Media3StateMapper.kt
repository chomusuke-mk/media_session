package dev.chomusuke.media_session

import androidx.media3.common.C
import androidx.media3.common.Player
import kotlin.math.min
import kotlin.math.roundToLong

/**
 * Pure, framework-independent state mapping helpers translating [WirePlaybackState]
 * and [WireMediaItem] fields into Jetpack Media3 constants and command sets.
 */
internal object Media3StateMapper {
    private const val MAX_BRIDGE_COMPENSATION_MS = 2000L

    /**
     * Maps a Dart [WireProcessingState] onto a Jetpack Media3 [Player] state.
     *
     * @param processingState Incoming processing status from Dart.
     * @return Corresponding `Player.STATE_*` integer constant.
     */
    fun mapPlaybackState(processingState: WireProcessingState): Int {
        return when (processingState) {
            WireProcessingState.IDLE -> Player.STATE_IDLE
            WireProcessingState.LOADING,
            WireProcessingState.BUFFERING -> Player.STATE_BUFFERING
            WireProcessingState.READY -> Player.STATE_READY
            WireProcessingState.COMPLETED -> Player.STATE_ENDED
            WireProcessingState.ERROR -> Player.STATE_IDLE
        }
    }

    /**
     * Maps a Dart [WireRepeatMode] onto a Jetpack Media3 repeat mode constant.
     *
     * @param mode Incoming repeat mode.
     * @return Corresponding `Player.REPEAT_MODE_*` constant.
     */
    fun mapRepeatMode(mode: WireRepeatMode): Int {
        return when (mode) {
            WireRepeatMode.OFF -> Player.REPEAT_MODE_OFF
            WireRepeatMode.ONE -> Player.REPEAT_MODE_ONE
            WireRepeatMode.ALL -> Player.REPEAT_MODE_ALL
        }
    }

    /**
     * Maps a Jetpack Media3 repeat mode constant back onto [WireRepeatMode].
     *
     * @param repeatMode Android Media3 `Player.REPEAT_MODE_*` constant.
     * @return Equivalent [WireRepeatMode].
     */
    fun unmapRepeatMode(repeatMode: Int): WireRepeatMode {
        return when (repeatMode) {
            Player.REPEAT_MODE_ONE -> WireRepeatMode.ONE
            Player.REPEAT_MODE_ALL -> WireRepeatMode.ALL
            else -> WireRepeatMode.OFF
        }
    }

    /**
     * Computes Media3 `durationUs` in microseconds, returning [C.TIME_UNSET] for
     * live or unbounded streams.
     *
     * @param durationMs Optional item duration in milliseconds.
     * @param isLive Whether playback is marked as live.
     * @return Positive duration in microseconds or [C.TIME_UNSET].
     */
    fun computeDurationUs(durationMs: Long?, isLive: Boolean): Long {
        if (isLive || durationMs == null || durationMs <= 0L) {
            return C.TIME_UNSET
        }
        return durationMs * 1000L
    }

    /**
     * Computes a bridge-latency-compensated playback position in milliseconds
     * bounded within `[0, durationMs]`.
     *
     * @param positionMs Sampled position in milliseconds at [updateTimeMs].
     * @param playing Whether playback is actively advancing.
     * @param speed Active playback speed multiplier.
     * @param updateTimeMs UTC epoch milliseconds when [positionMs] was sampled.
     * @param nowMs Current UTC epoch milliseconds.
     * @param durationMs Optional item duration in milliseconds.
     * @param isLive Whether the stream is unbounded/live.
     * @return Clamped position in milliseconds (`>= 0`).
     */
    fun computeAdjustedPositionMs(
        positionMs: Long,
        playing: Boolean,
        speed: Double,
        updateTimeMs: Long,
        nowMs: Long,
        durationMs: Long?,
        isLive: Boolean,
    ): Long {
        val base = if (positionMs < 0L) 0L else positionMs
        val delta = if (playing && speed > 0.0 && updateTimeMs > 0L && nowMs > updateTimeMs) {
            val rawDelta = min(nowMs - updateTimeMs, MAX_BRIDGE_COMPENSATION_MS)
            (rawDelta * speed).roundToLong()
        } else {
            0L
        }
        val adjusted = base + delta
        return if (!isLive && durationMs != null && durationMs > 0L && adjusted > durationMs) {
            durationMs
        } else if (adjusted < 0L) {
            0L
        } else {
            adjusted
        }
    }

    /**
     * Derives the set of Media3 `Player.COMMAND_*` integer flags enabled by
     * [state] and item [durationUs].
     *
     * @param state Active playback state snapshot from Dart.
     * @param durationUs Resolved Media3 item duration in microseconds.
     * @return Immutable set of supported `Player.COMMAND_*` constants.
     */
    fun buildAvailableCommandIds(
        state: WirePlaybackState,
        durationUs: Long,
    ): Set<Int> {
        val commands = mutableSetOf(
            Player.COMMAND_GET_CURRENT_MEDIA_ITEM,
            Player.COMMAND_GET_METADATA,
            Player.COMMAND_GET_TIMELINE,
            Player.COMMAND_GET_AUDIO_ATTRIBUTES,
        )
        val hasSeekableDuration = durationUs != C.TIME_UNSET && !state.isLive

        if (state.enabledActions.isEmpty()) {
            val configuredButtons =
                state.primaryNotificationActions + state.overflowNotificationActions
            commands.add(Player.COMMAND_PLAY_PAUSE)
            commands.add(Player.COMMAND_STOP)
            commands.add(Player.COMMAND_SET_SPEED_AND_PITCH)
            commands.add(Player.COMMAND_SET_REPEAT_MODE)
            commands.add(Player.COMMAND_SET_SHUFFLE_MODE)
            if (WireMediaAction.SEEK_FORWARD in configuredButtons) {
                commands.add(Player.COMMAND_SEEK_FORWARD)
            }
            if (WireMediaAction.SEEK_BACKWARD in configuredButtons) {
                commands.add(Player.COMMAND_SEEK_BACK)
            }
            if (hasSeekableDuration) {
                commands.add(Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM)
                commands.add(Player.COMMAND_SEEK_TO_DEFAULT_POSITION)
            }
            if (state.canGoNext) {
                commands.add(Player.COMMAND_SEEK_TO_NEXT)
                commands.add(Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM)
            }
            if (state.canGoPrevious) {
                commands.add(Player.COMMAND_SEEK_TO_PREVIOUS)
                commands.add(Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM)
            }
            return commands
        }

        for (action in state.enabledActions) {
            when (action) {
                WireMediaAction.PLAY,
                WireMediaAction.PAUSE -> commands.add(Player.COMMAND_PLAY_PAUSE)
                WireMediaAction.STOP -> commands.add(Player.COMMAND_STOP)
                WireMediaAction.SEEK -> if (hasSeekableDuration) {
                    commands.add(Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM)
                    commands.add(Player.COMMAND_SEEK_TO_DEFAULT_POSITION)
                }
                WireMediaAction.SKIP_TO_NEXT -> {
                    commands.add(Player.COMMAND_SEEK_TO_NEXT)
                    commands.add(Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM)
                }
                WireMediaAction.SKIP_TO_PREVIOUS -> {
                    commands.add(Player.COMMAND_SEEK_TO_PREVIOUS)
                    commands.add(Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM)
                }
                WireMediaAction.SEEK_FORWARD -> commands.add(Player.COMMAND_SEEK_FORWARD)
                WireMediaAction.SEEK_BACKWARD -> commands.add(Player.COMMAND_SEEK_BACK)
                WireMediaAction.TOGGLE_LIKE -> Unit
                WireMediaAction.SET_SPEED -> commands.add(Player.COMMAND_SET_SPEED_AND_PITCH)
                WireMediaAction.SET_REPEAT_MODE -> commands.add(Player.COMMAND_SET_REPEAT_MODE)
                WireMediaAction.SET_SHUFFLE -> commands.add(Player.COMMAND_SET_SHUFFLE_MODE)
            }
        }
        if (state.canGoNext) {
            commands.add(Player.COMMAND_SEEK_TO_NEXT)
            commands.add(Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM)
        }
        if (state.canGoPrevious) {
            commands.add(Player.COMMAND_SEEK_TO_PREVIOUS)
            commands.add(Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM)
        }
        return commands
    }
}
