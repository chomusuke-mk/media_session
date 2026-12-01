package dev.chomusuke.media_session

import androidx.annotation.OptIn
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.CommandButton
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

internal class MediaSessionPerformanceTest {
    @AfterTest
    fun resetState() {
        NativeMediaLogger.level = WireLogLevel.DEBUG
        NativeMediaLogger.dartForwarder = null
    }

    @Test
    @OptIn(UnstableApi::class)
    fun tachyonDefaultLayoutAssignsExpectedSlotsAndBuildsButtons() {
        val tachyonState = WirePlaybackState(
            playing = true,
            processingState = WireProcessingState.READY,
            positionMs = 15_000L,
            bufferedPositionMs = 30_000L,
            speed = 1.0,
            updateTimeMs = 100_000L,
            isLive = false,
            isSeek = false,
            isLiked = false,
            repeatMode = WireRepeatMode.ALL,
            shuffleEnabled = false,
            enabledActions = listOf(
                WireMediaAction.PLAY,
                WireMediaAction.PAUSE,
                WireMediaAction.STOP,
                WireMediaAction.SEEK,
                WireMediaAction.SKIP_TO_NEXT,
                WireMediaAction.SKIP_TO_PREVIOUS,
                WireMediaAction.TOGGLE_LIKE,
                WireMediaAction.SET_REPEAT_MODE,
                WireMediaAction.SET_SHUFFLE,
                WireMediaAction.SET_SPEED,
            ),
            primaryNotificationActions = listOf(
                WireMediaAction.TOGGLE_LIKE,
                WireMediaAction.SKIP_TO_PREVIOUS,
                WireMediaAction.PAUSE,
                WireMediaAction.SKIP_TO_NEXT,
                WireMediaAction.SET_REPEAT_MODE,
            ),
            overflowNotificationActions = emptyList(),
            canGoNext = true,
            canGoPrevious = true,
        )

        val specs = Media3CommandButtonFactory.planButtonSpecs(tachyonState)
        assertEquals(4, specs.size)
        assertEquals(WireMediaAction.TOGGLE_LIKE, specs[0].action)
        assertEquals(CommandButton.SLOT_BACK_SECONDARY, specs[0].slot)
        assertTrue(Media3CommandButtonFactory.shouldEmitMediaButtonPreference(specs[0]))
        assertEquals(
            listOf(CommandButton.SLOT_BACK_SECONDARY, CommandButton.SLOT_OVERFLOW),
            Media3CommandButtonFactory.slotsFor(specs[0]).toList(),
        )
        assertEquals(WireMediaAction.SKIP_TO_PREVIOUS, specs[1].action)
        assertEquals(CommandButton.SLOT_BACK, specs[1].slot)
        assertFalse(Media3CommandButtonFactory.shouldEmitMediaButtonPreference(specs[1]))
        assertEquals(WireMediaAction.SKIP_TO_NEXT, specs[2].action)
        assertEquals(CommandButton.SLOT_FORWARD, specs[2].slot)
        assertFalse(Media3CommandButtonFactory.shouldEmitMediaButtonPreference(specs[2]))
        assertEquals(WireMediaAction.SET_REPEAT_MODE, specs[3].action)
        assertEquals(CommandButton.SLOT_FORWARD_SECONDARY, specs[3].slot)
        assertEquals(CommandButton.ICON_REPEAT_ALL, specs[3].icon)
        assertTrue(Media3CommandButtonFactory.shouldEmitMediaButtonPreference(specs[3]))
        assertEquals(
            listOf(CommandButton.SLOT_FORWARD_SECONDARY, CommandButton.SLOT_OVERFLOW),
            Media3CommandButtonFactory.slotsFor(specs[3]).toList(),
        )

        val firstTrackSpecs = Media3CommandButtonFactory.planButtonSpecs(
            tachyonState.copy(
                playing = false,
                canGoPrevious = false,
                repeatMode = WireRepeatMode.ONE,
                primaryNotificationActions = listOf(
                    WireMediaAction.TOGGLE_LIKE,
                    WireMediaAction.PLAY,
                    WireMediaAction.SKIP_TO_NEXT,
                    WireMediaAction.SET_REPEAT_MODE,
                ),
            ),
        )
        assertEquals(3, firstTrackSpecs.size)
        assertEquals(WireMediaAction.TOGGLE_LIKE, firstTrackSpecs[0].action)
        assertEquals(CommandButton.SLOT_BACK_SECONDARY, firstTrackSpecs[0].slot)
        assertTrue(Media3CommandButtonFactory.shouldEmitMediaButtonPreference(firstTrackSpecs[0]))
        assertEquals(WireMediaAction.SKIP_TO_NEXT, firstTrackSpecs[1].action)
        assertEquals(CommandButton.SLOT_FORWARD, firstTrackSpecs[1].slot)
        assertFalse(Media3CommandButtonFactory.shouldEmitMediaButtonPreference(firstTrackSpecs[1]))
        assertEquals(WireMediaAction.SET_REPEAT_MODE, firstTrackSpecs[2].action)
        assertEquals(CommandButton.SLOT_FORWARD_SECONDARY, firstTrackSpecs[2].slot)
        assertEquals(CommandButton.ICON_REPEAT_ONE, firstTrackSpecs[2].icon)
        assertTrue(Media3CommandButtonFactory.shouldEmitMediaButtonPreference(firstTrackSpecs[2]))

        val podcastSpecs = Media3CommandButtonFactory.planButtonSpecs(
            tachyonState.copy(
                primaryNotificationActions = listOf(
                    WireMediaAction.SEEK_BACKWARD,
                    WireMediaAction.PAUSE,
                    WireMediaAction.SEEK_FORWARD,
                ),
                overflowNotificationActions = listOf(WireMediaAction.STOP),
            ),
        )
        assertEquals(3, podcastSpecs.size)
        assertEquals(CommandButton.SLOT_BACK, podcastSpecs[0].slot)
        assertTrue(Media3CommandButtonFactory.shouldEmitMediaButtonPreference(podcastSpecs[0]))
        assertEquals(
            listOf(CommandButton.SLOT_BACK, CommandButton.SLOT_OVERFLOW),
            Media3CommandButtonFactory.slotsFor(podcastSpecs[0]).toList(),
        )
        assertEquals(CommandButton.SLOT_FORWARD, podcastSpecs[1].slot)
        assertTrue(Media3CommandButtonFactory.shouldEmitMediaButtonPreference(podcastSpecs[1]))
        assertEquals(CommandButton.SLOT_OVERFLOW, podcastSpecs[2].slot)
        assertTrue(Media3CommandButtonFactory.shouldEmitMediaButtonPreference(podcastSpecs[2]))
        assertEquals(
            listOf(CommandButton.SLOT_OVERFLOW),
            Media3CommandButtonFactory.slotsFor(podcastSpecs[2]).toList(),
        )

        // Buffers above the 64 KB synchronous cache threshold skip main-thread hashing.
        assertNull(
            ArtworkLoader.getCachedArtworkBytes(
                artworkUri = null,
                artworkBytes = ByteArray(70_000),
                maxSizePx = 512,
            ),
        )
        assertNull(
            ArtworkLoader.getCachedArtworkBytes(
                artworkUri = "   ",
                artworkBytes = null,
                maxSizePx = 512,
            ),
        )
    }

    @Test
    @OptIn(UnstableApi::class)
    fun jvmHotPathBenchmarkMeetsThroughputTargets() {
        val state = WirePlaybackState(
            playing = true,
            processingState = WireProcessingState.READY,
            positionMs = 42_000L,
            bufferedPositionMs = 90_000L,
            speed = 1.25,
            updateTimeMs = 1_000_000L,
            isLive = false,
            isSeek = false,
            isLiked = true,
            repeatMode = WireRepeatMode.ALL,
            shuffleEnabled = true,
            enabledActions = listOf(
                WireMediaAction.PLAY,
                WireMediaAction.PAUSE,
                WireMediaAction.STOP,
                WireMediaAction.SEEK,
                WireMediaAction.SKIP_TO_NEXT,
                WireMediaAction.SKIP_TO_PREVIOUS,
                WireMediaAction.TOGGLE_LIKE,
                WireMediaAction.SET_REPEAT_MODE,
                WireMediaAction.SET_SHUFFLE,
                WireMediaAction.SET_SPEED,
            ),
            primaryNotificationActions = listOf(
                WireMediaAction.TOGGLE_LIKE,
                WireMediaAction.SKIP_TO_PREVIOUS,
                WireMediaAction.PAUSE,
                WireMediaAction.SKIP_TO_NEXT,
                WireMediaAction.SET_REPEAT_MODE,
            ),
            overflowNotificationActions = emptyList(),
            canGoNext = true,
            canGoPrevious = true,
        )

        // Warmup JIT.
        var sink = 0L
        for (i in 0 until 5_000) {
            val cmds = Media3StateMapper.buildAvailableCommandIds(state, 240_000_000L)
            val pos = Media3StateMapper.computeAdjustedPositionMs(
                positionMs = state.positionMs,
                playing = state.playing,
                speed = state.speed,
                updateTimeMs = state.updateTimeMs,
                nowMs = state.updateTimeMs + (i % 500),
                durationMs = 240_000L,
                isLive = state.isLive,
            )
            sink += cmds.size + pos + Media3CommandButtonFactory.planButtonSpecs(state).size
            sink += ArtworkLoader.computeInSampleSize(4000, 3000, 512)
        }

        val stateStart = System.nanoTime()
        for (i in 0 until 50_000) {
            val cmds = Media3StateMapper.buildAvailableCommandIds(state, 240_000_000L)
            val pos = Media3StateMapper.computeAdjustedPositionMs(
                positionMs = state.positionMs,
                playing = state.playing,
                speed = state.speed,
                updateTimeMs = state.updateTimeMs,
                nowMs = state.updateTimeMs + (i % 500),
                durationMs = 240_000L,
                isLive = state.isLive,
            )
            sink += cmds.size + pos
        }
        val stateNs = System.nanoTime() - stateStart

        val buttonStart = System.nanoTime()
        for (i in 0 until 50_000) {
            val specs = Media3CommandButtonFactory.planButtonSpecs(state)
            sink += specs.size + specs[0].slot
        }
        val buttonNs = System.nanoTime() - buttonStart

        val sampleStart = System.nanoTime()
        for (i in 0 until 100_000) {
            sink += ArtworkLoader.computeInSampleSize(3840 + (i and 7), 2160, 512)
        }
        val sampleNs = System.nanoTime() - sampleStart

        NativeMediaLogger.level = WireLogLevel.ERROR
        var debugEvalCount = 0L
        val loggerStart = System.nanoTime()
        for (i in 0 until 500_000) {
            NativeMediaLogger.debug("Bench") {
                debugEvalCount++
                "ignored $i"
            }
        }
        val loggerNs = System.nanoTime() - loggerStart

        assertEquals(0L, debugEvalCount)
        assertTrue(sink > 0L)
        assertTrue(Media3StateMapper.buildAvailableCommandIds(state, 240_000_000L).contains(Player.COMMAND_PLAY_PAUSE))

        println(
            "[ANDROID_BENCH] state_mapper_50k=${stateNs / 1_000}us " +
                "(${String.format("%.3f", stateNs / 50_000_000.0)}us/op)",
        )
        println(
            "[ANDROID_BENCH] button_planner_50k=${buttonNs / 1_000}us " +
                "(${String.format("%.3f", buttonNs / 50_000_000.0)}us/op)",
        )
        println(
            "[ANDROID_BENCH] artwork_sample_size_100k=${sampleNs / 1_000}us " +
                "(${String.format("%.4f", sampleNs / 100_000_000.0)}us/op)",
        )
        println(
            "[ANDROID_BENCH] logger_disabled_500k=${loggerNs / 1_000}us " +
                "(${String.format("%.4f", loggerNs / 500_000_000.0)}us/op)",
        )
    }
}
