package dev.chomusuke.media_session

import android.media.AudioManager
import androidx.media3.common.C
import androidx.media3.common.Player
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

internal class MediaSessionPluginTest {
    @AfterTest
    fun resetLogger() {
        NativeMediaLogger.level = WireLogLevel.DEBUG
        NativeMediaLogger.dartForwarder = null
    }

    @Test
    fun pluginInstantiatesCleanly() {
        val plugin = MediaSessionPlugin()
        assertNotNull(plugin)
    }

    @Test
    fun nativeLoggerFiltersByThresholdAndSkipsDisabledMessageLambdas() {
        val captured = mutableListOf<Triple<WireLogLevel, String, String>>()
        NativeMediaLogger.level = WireLogLevel.WARNING
        NativeMediaLogger.dartForwarder = { level, tag, message ->
            captured.add(Triple(level, tag, message))
        }

        var debugEvaluated = false
        NativeMediaLogger.debug("Media3") {
            debugEvaluated = true
            "should not evaluate"
        }
        NativeMediaLogger.error("Media3") { "fatal failure" }
        NativeMediaLogger.warn("Focus") { "ducked" }

        assertFalse(debugEvaluated)
        assertEquals(
            listOf(
                Triple(WireLogLevel.ERROR, "Media3", "fatal failure"),
                Triple(WireLogLevel.WARNING, "Focus", "ducked"),
            ),
            captured,
        )

        NativeMediaLogger.level = WireLogLevel.NONE
        NativeMediaLogger.error("Media3") { "suppressed" }
        assertEquals(2, captured.size)
    }

    @Test
    fun artworkLoaderComputesBoundedPowerOfTwoSampleSizes() {
        assertEquals(4, ArtworkLoader.computeInSampleSize(4000, 3000, 512))
        assertEquals(1, ArtworkLoader.computeInSampleSize(512, 512, 512))
        assertEquals(1, ArtworkLoader.computeInSampleSize(200, 200, 512))
        assertEquals(1, ArtworkLoader.computeInSampleSize(0, 500, 512))
        assertEquals(1, ArtworkLoader.computeInSampleSize(500, 500, 0))
    }

    @Test
    fun audioFocusMapperCoversPermanentTransientDuckAndRegainEvents() {
        assertEquals(
            WireInterruptionEvent(WireInterruptionType.PAUSE_PERMANENT, true),
            AudioFocusCoordinator.mapFocusChange(
                focusChange = AudioManager.AUDIOFOCUS_LOSS,
                duckBehavior = WireAudioFocusDuckBehavior.DUCK_OTHERS,
                wasDucked = false,
                wasTransientLoss = false,
            ),
        )
        assertEquals(
            WireInterruptionEvent(WireInterruptionType.PAUSE_TRANSIENT, true),
            AudioFocusCoordinator.mapFocusChange(
                focusChange = AudioManager.AUDIOFOCUS_LOSS_TRANSIENT,
                duckBehavior = WireAudioFocusDuckBehavior.DUCK_OTHERS,
                wasDucked = false,
                wasTransientLoss = false,
            ),
        )
        assertEquals(
            WireInterruptionEvent(WireInterruptionType.DUCK, true),
            AudioFocusCoordinator.mapFocusChange(
                focusChange = AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK,
                duckBehavior = WireAudioFocusDuckBehavior.DUCK_OTHERS,
                wasDucked = false,
                wasTransientLoss = false,
            ),
        )
        assertEquals(
            WireInterruptionEvent(WireInterruptionType.PAUSE_TRANSIENT, true),
            AudioFocusCoordinator.mapFocusChange(
                focusChange = AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK,
                duckBehavior = WireAudioFocusDuckBehavior.PAUSE_WHEN_DUCKED,
                wasDucked = false,
                wasTransientLoss = false,
            ),
        )
        assertNull(
            AudioFocusCoordinator.mapFocusChange(
                focusChange = AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK,
                duckBehavior = WireAudioFocusDuckBehavior.IGNORE,
                wasDucked = false,
                wasTransientLoss = false,
            ),
        )
        assertEquals(
            WireInterruptionEvent(WireInterruptionType.DUCK, false),
            AudioFocusCoordinator.mapFocusChange(
                focusChange = AudioManager.AUDIOFOCUS_GAIN,
                duckBehavior = WireAudioFocusDuckBehavior.DUCK_OTHERS,
                wasDucked = true,
                wasTransientLoss = false,
            ),
        )
        assertEquals(
            WireInterruptionEvent(WireInterruptionType.PAUSE_TRANSIENT, false),
            AudioFocusCoordinator.mapFocusChange(
                focusChange = AudioManager.AUDIOFOCUS_GAIN,
                duckBehavior = WireAudioFocusDuckBehavior.DUCK_OTHERS,
                wasDucked = false,
                wasTransientLoss = true,
            ),
        )
    }

    @Test
    fun media3StateMapperTranslatesStatesRepeatLiveDurationsAndPositionLatency() {
        assertEquals(Player.STATE_IDLE, Media3StateMapper.mapPlaybackState(WireProcessingState.IDLE))
        assertEquals(
            Player.STATE_BUFFERING,
            Media3StateMapper.mapPlaybackState(WireProcessingState.LOADING),
        )
        assertEquals(
            Player.STATE_BUFFERING,
            Media3StateMapper.mapPlaybackState(WireProcessingState.BUFFERING),
        )
        assertEquals(Player.STATE_READY, Media3StateMapper.mapPlaybackState(WireProcessingState.READY))
        assertEquals(
            Player.STATE_ENDED,
            Media3StateMapper.mapPlaybackState(WireProcessingState.COMPLETED),
        )

        for (mode in WireRepeatMode.entries) {
            assertEquals(
                mode,
                Media3StateMapper.unmapRepeatMode(Media3StateMapper.mapRepeatMode(mode)),
            )
        }

        assertEquals(120_000_000L, Media3StateMapper.computeDurationUs(120_000L, isLive = false))
        assertEquals(C.TIME_UNSET, Media3StateMapper.computeDurationUs(120_000L, isLive = true))
        assertEquals(C.TIME_UNSET, Media3StateMapper.computeDurationUs(null, isLive = false))

        assertEquals(
            11_500L,
            Media3StateMapper.computeAdjustedPositionMs(
                positionMs = 10_000L,
                playing = true,
                speed = 1.5,
                updateTimeMs = 100_000L,
                nowMs = 101_000L,
                durationMs = 60_000L,
                isLive = false,
            ),
        )
        assertEquals(
            60_000L,
            Media3StateMapper.computeAdjustedPositionMs(
                positionMs = 59_500L,
                playing = true,
                speed = 1.0,
                updateTimeMs = 100_000L,
                nowMs = 101_000L,
                durationMs = 60_000L,
                isLive = false,
            ),
        )
        assertEquals(
            10_000L,
            Media3StateMapper.computeAdjustedPositionMs(
                positionMs = 10_000L,
                playing = false,
                speed = 1.5,
                updateTimeMs = 100_000L,
                nowMs = 101_000L,
                durationMs = 60_000L,
                isLive = false,
            ),
        )
    }

    @Test
    fun media3StateMapperBuildsExpectedCommandSets() {
        val state = WirePlaybackState(
            playing = true,
            processingState = WireProcessingState.READY,
            positionMs = 1000L,
            bufferedPositionMs = 2000L,
            speed = 1.0,
            updateTimeMs = 1000L,
            isLive = false,
            isSeek = false,
            repeatMode = WireRepeatMode.OFF,
            shuffleEnabled = false,
            enabledActions = listOf(
                WireMediaAction.PAUSE,
                WireMediaAction.STOP,
                WireMediaAction.SEEK,
                WireMediaAction.SKIP_TO_NEXT,
                WireMediaAction.SKIP_TO_PREVIOUS,
                WireMediaAction.SEEK_FORWARD,
                WireMediaAction.SEEK_BACKWARD,
                WireMediaAction.SET_SPEED,
                WireMediaAction.SET_REPEAT_MODE,
                WireMediaAction.SET_SHUFFLE,
            ),
            canGoNext = true,
            canGoPrevious = true,
        )

        val boundedCommands = Media3StateMapper.buildAvailableCommandIds(
            state = state,
            durationUs = 120_000_000L,
        )
        assertTrue(Player.COMMAND_PLAY_PAUSE in boundedCommands)
        assertTrue(Player.COMMAND_STOP in boundedCommands)
        assertTrue(Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM in boundedCommands)
        assertTrue(Player.COMMAND_SEEK_TO_NEXT in boundedCommands)
        assertTrue(Player.COMMAND_SEEK_TO_PREVIOUS in boundedCommands)
        assertTrue(Player.COMMAND_SEEK_FORWARD in boundedCommands)
        assertTrue(Player.COMMAND_SEEK_BACK in boundedCommands)
        assertTrue(Player.COMMAND_SET_SPEED_AND_PITCH in boundedCommands)
        assertTrue(Player.COMMAND_SET_REPEAT_MODE in boundedCommands)
        assertTrue(Player.COMMAND_SET_SHUFFLE_MODE in boundedCommands)

        val liveCommands = Media3StateMapper.buildAvailableCommandIds(
            state = state.copy(isLive = true),
            durationUs = C.TIME_UNSET,
        )
        assertFalse(Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM in liveCommands)
    }
}
