package dev.chomusuke.media_session

import android.os.Bundle
import androidx.annotation.OptIn
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.CommandButton
import androidx.media3.session.SessionCommand

/**
 * Builds ordered Jetpack Media3 [CommandButton] preferences from resolved
 * notification action lists and handles dynamic icon toggles (favorite heart,
 * shuffle, and repeat mode).
 */
@OptIn(UnstableApi::class)
internal object Media3CommandButtonFactory {
    /** Custom Media3 session action toggling like/favorite status. */
    const val ACTION_TOGGLE_LIKE = "dev.chomusuke.media_session.TOGGLE_LIKE"

    /** Custom Media3 session action toggling shuffle mode. */
    const val ACTION_TOGGLE_SHUFFLE = "dev.chomusuke.media_session.TOGGLE_SHUFFLE"

    /** Custom Media3 session action cycling repeat mode (`off -> all -> one`). */
    const val ACTION_CYCLE_REPEAT = "dev.chomusuke.media_session.CYCLE_REPEAT"

    /**
     * Pure specification of a resolved notification button slot, icon, and label
     * used for testable slot-layout verification.
     *
     * @property action Target [WireMediaAction].
     * @property slot Semantic `CommandButton.SLOT_*` constant.
     * @property icon Media3 `CommandButton.ICON_*` constant.
     * @property displayName User-facing accessibility label.
     */
    data class ButtonSlotSpec(
        val action: WireMediaAction,
        val slot: Int,
        val icon: Int,
        val displayName: String,
    )

    /**
     * Cycles repeat mode in order `OFF -> ALL -> ONE -> OFF`.
     *
     * @param current Active [WireRepeatMode].
     * @return Next [WireRepeatMode] in the cycle.
     */
    fun cycleRepeatMode(current: WireRepeatMode): WireRepeatMode {
        return when (current) {
            WireRepeatMode.OFF -> WireRepeatMode.ALL
            WireRepeatMode.ALL -> WireRepeatMode.ONE
            WireRepeatMode.ONE -> WireRepeatMode.OFF
        }
    }

    /**
     * Plans semantic Media3 button slots and icons from [state]'s ordered
     * primary and overflow notification action lists.
     *
     * Actions occurring before `PLAY`/`PAUSE` target `SLOT_BACK` and
     * `SLOT_BACK_SECONDARY`; actions occurring after `PLAY`/`PAUSE` target
     * `SLOT_FORWARD` and `SLOT_FORWARD_SECONDARY`; overflowing buttons receive
     * `SLOT_OVERFLOW`.
     *
     * @param state Active [WirePlaybackState] received from Dart.
     * @return Ordered list of [ButtonSlotSpec] entries excluding the central
     *   play/pause button managed directly by Media3.
     */
    fun planButtonSpecs(state: WirePlaybackState): List<ButtonSlotSpec> {
        val primary = state.primaryNotificationActions
        val overflow = state.overflowNotificationActions

        val toggleIndex = primary.indexOfFirst {
            it == WireMediaAction.PLAY || it == WireMediaAction.PAUSE
        }

        val rawLeft: List<WireMediaAction>
        val rawRight: List<WireMediaAction>
        if (toggleIndex >= 0) {
            rawLeft = primary.subList(0, toggleIndex).filter(::isButtonAction)
            rawRight = primary.subList(toggleIndex + 1, primary.size).filter(::isButtonAction)
        } else {
            val allPrimary = primary.filter(::isButtonAction)
            rawLeft = allPrimary.take(2)
            rawRight = allPrimary.drop(2)
        }

        val slotAssignment = mutableMapOf<WireMediaAction, Int>()
        val usedSlots = mutableSetOf<Int>()
        val extraPrimary = mutableListOf<WireMediaAction>()

        if (rawLeft.isNotEmpty()) {
            slotAssignment[rawLeft.last()] = CommandButton.SLOT_BACK
            usedSlots.add(CommandButton.SLOT_BACK)
            if (rawLeft.size >= 2) {
                slotAssignment[rawLeft[rawLeft.size - 2]] = CommandButton.SLOT_BACK_SECONDARY
                usedSlots.add(CommandButton.SLOT_BACK_SECONDARY)
            }
            for (i in 0 until (rawLeft.size - 2).coerceAtLeast(0)) {
                extraPrimary.add(rawLeft[i])
            }
        }

        if (rawRight.isNotEmpty()) {
            slotAssignment[rawRight.first()] = CommandButton.SLOT_FORWARD
            usedSlots.add(CommandButton.SLOT_FORWARD)
            if (rawRight.size >= 2) {
                slotAssignment[rawRight[1]] = CommandButton.SLOT_FORWARD_SECONDARY
                usedSlots.add(CommandButton.SLOT_FORWARD_SECONDARY)
            }
            for (i in 2 until rawRight.size) {
                extraPrimary.add(rawRight[i])
            }
        }

        val fallbackSlotPool = listOf(
            CommandButton.SLOT_BACK_SECONDARY,
            CommandButton.SLOT_FORWARD_SECONDARY,
            CommandButton.SLOT_BACK,
            CommandButton.SLOT_FORWARD,
        )
        for (extra in extraPrimary) {
            val freeSlot = fallbackSlotPool.firstOrNull { it !in usedSlots }
            if (freeSlot != null) {
                slotAssignment[extra] = freeSlot
                usedSlots.add(freeSlot)
            } else {
                slotAssignment[extra] = CommandButton.SLOT_OVERFLOW
            }
        }

        val specs = mutableListOf<ButtonSlotSpec>()
        for (action in primary) {
            if (!isButtonAction(action)) continue
            val slot = slotAssignment[action] ?: CommandButton.SLOT_OVERFLOW
            specs.add(specFor(action, slot, state))
        }
        for (action in overflow) {
            if (!isButtonAction(action)) continue
            specs.add(specFor(action, CommandButton.SLOT_OVERFLOW, state))
        }
        return specs
    }

    /**
     * Converts [state] into Jetpack Media3 [CommandButton] preferences for
     * `MediaSession.setMediaButtonPreferences(...)`.
     *
     * @param state Active [WirePlaybackState] received from Dart.
     * @return Immutable list of configured Media3 [CommandButton] objects.
     */
    fun buildCommandButtons(state: WirePlaybackState): List<CommandButton> {
        return planButtonSpecs(state).map { spec ->
            val builder = CommandButton.Builder(spec.icon)
                .setDisplayName(spec.displayName)
                .setSlots(spec.slot)

            when (spec.action) {
                WireMediaAction.SKIP_TO_PREVIOUS ->
                    builder.setPlayerCommand(Player.COMMAND_SEEK_TO_PREVIOUS)
                WireMediaAction.SKIP_TO_NEXT ->
                    builder.setPlayerCommand(Player.COMMAND_SEEK_TO_NEXT)
                WireMediaAction.SEEK_BACKWARD ->
                    builder.setPlayerCommand(Player.COMMAND_SEEK_BACK)
                WireMediaAction.SEEK_FORWARD ->
                    builder.setPlayerCommand(Player.COMMAND_SEEK_FORWARD)
                WireMediaAction.STOP ->
                    builder.setPlayerCommand(Player.COMMAND_STOP)
                WireMediaAction.TOGGLE_LIKE ->
                    builder.setSessionCommand(SessionCommand(ACTION_TOGGLE_LIKE, Bundle.EMPTY))
                WireMediaAction.SET_SHUFFLE ->
                    builder.setSessionCommand(SessionCommand(ACTION_TOGGLE_SHUFFLE, Bundle.EMPTY))
                WireMediaAction.SET_REPEAT_MODE ->
                    builder.setSessionCommand(SessionCommand(ACTION_CYCLE_REPEAT, Bundle.EMPTY))
                WireMediaAction.PLAY,
                WireMediaAction.PAUSE,
                WireMediaAction.SEEK,
                WireMediaAction.SET_SPEED -> Unit
            }

            builder.build()
        }
    }

    private fun isButtonAction(action: WireMediaAction): Boolean {
        return when (action) {
            WireMediaAction.PLAY,
            WireMediaAction.PAUSE,
            WireMediaAction.SEEK,
            WireMediaAction.SET_SPEED -> false
            WireMediaAction.SKIP_TO_PREVIOUS,
            WireMediaAction.SKIP_TO_NEXT,
            WireMediaAction.SEEK_BACKWARD,
            WireMediaAction.SEEK_FORWARD,
            WireMediaAction.STOP,
            WireMediaAction.TOGGLE_LIKE,
            WireMediaAction.SET_SHUFFLE,
            WireMediaAction.SET_REPEAT_MODE -> true
        }
    }

    private fun specFor(
        action: WireMediaAction,
        slot: Int,
        state: WirePlaybackState,
    ): ButtonSlotSpec {
        return when (action) {
            WireMediaAction.TOGGLE_LIKE -> ButtonSlotSpec(
                action = action,
                slot = slot,
                icon = if (state.isLiked) {
                    CommandButton.ICON_HEART_FILLED
                } else {
                    CommandButton.ICON_HEART_UNFILLED
                },
                displayName = if (state.isLiked) "Unlike" else "Like",
            )
            WireMediaAction.SKIP_TO_PREVIOUS -> ButtonSlotSpec(
                action = action,
                slot = slot,
                icon = CommandButton.ICON_PREVIOUS,
                displayName = "Previous",
            )
            WireMediaAction.SKIP_TO_NEXT -> ButtonSlotSpec(
                action = action,
                slot = slot,
                icon = CommandButton.ICON_NEXT,
                displayName = "Next",
            )
            WireMediaAction.SEEK_BACKWARD -> ButtonSlotSpec(
                action = action,
                slot = slot,
                icon = CommandButton.ICON_SKIP_BACK,
                displayName = "Rewind",
            )
            WireMediaAction.SEEK_FORWARD -> ButtonSlotSpec(
                action = action,
                slot = slot,
                icon = CommandButton.ICON_SKIP_FORWARD,
                displayName = "Fast forward",
            )
            WireMediaAction.SET_SHUFFLE -> ButtonSlotSpec(
                action = action,
                slot = slot,
                icon = if (state.shuffleEnabled) {
                    CommandButton.ICON_SHUFFLE_ON
                } else {
                    CommandButton.ICON_SHUFFLE_OFF
                },
                displayName = if (state.shuffleEnabled) "Shuffle on" else "Shuffle off",
            )
            WireMediaAction.SET_REPEAT_MODE -> ButtonSlotSpec(
                action = action,
                slot = slot,
                icon = when (state.repeatMode) {
                    WireRepeatMode.OFF -> CommandButton.ICON_REPEAT_OFF
                    WireRepeatMode.ONE -> CommandButton.ICON_REPEAT_ONE
                    WireRepeatMode.ALL -> CommandButton.ICON_REPEAT_ALL
                },
                displayName = when (state.repeatMode) {
                    WireRepeatMode.OFF -> "Repeat off"
                    WireRepeatMode.ONE -> "Repeat one"
                    WireRepeatMode.ALL -> "Repeat all"
                },
            )
            WireMediaAction.STOP -> ButtonSlotSpec(
                action = action,
                slot = slot,
                icon = CommandButton.ICON_STOP,
                displayName = "Stop",
            )
            WireMediaAction.PLAY,
            WireMediaAction.PAUSE,
            WireMediaAction.SEEK,
            WireMediaAction.SET_SPEED -> ButtonSlotSpec(
                action = action,
                slot = CommandButton.SLOT_OVERFLOW,
                icon = CommandButton.ICON_UNDEFINED,
                displayName = "",
            )
        }
    }
}
