package dev.chomusuke.media_session

import android.net.Uri
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.SimpleBasePlayer
import androidx.media3.common.util.UnstableApi
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture

/**
 * Jetpack Media3 [SimpleBasePlayer] adapter projecting Dart playback state onto
 * Android system notifications, lock screen scrubbers, and Bluetooth controllers
 * while forwarding user commands back to Dart.
 *
 * @property onAction Callback dispatched when play, pause, stop, skip, or jump
 *   actions arrive from Android Media3.
 * @property onSeek Callback dispatched when the user drags the notification or
 *   lock screen scrubber to a target position in milliseconds.
 * @property onSetRepeatMode Callback dispatched when Media3 changes repeat mode.
 * @property onSetShuffle Callback dispatched when Media3 toggles shuffle mode.
 * @property onSetSpeed Callback dispatched when Media3 changes playback speed.
 */
@OptIn(UnstableApi::class)
internal class CallbackMedia3Player(
    private val onAction: (WireMediaAction) -> Unit,
    private val onSeek: (Long) -> Unit,
    private val onSetRepeatMode: (WireRepeatMode) -> Unit,
    private val onSetShuffle: (Boolean) -> Unit,
    private val onSetSpeed: (Double) -> Unit,
) : SimpleBasePlayer(Looper.getMainLooper()) {

    private companion object {
        const val TAG = "Media3Player"
    }

    private var currentItem: WireMediaItem? = null
    private var artworkBytes: ByteArray? = null
    private var audioCategory: WireAudioFocusCategory = WireAudioFocusCategory.MUSIC
    private var playbackState = WirePlaybackState(
        playing = false,
        processingState = WireProcessingState.IDLE,
        positionMs = 0L,
        bufferedPositionMs = null,
        speed = 1.0,
        updateTimeMs = 0L,
        isLive = false,
        isSeek = false,
        isLiked = false,
        repeatMode = WireRepeatMode.OFF,
        shuffleEnabled = false,
        enabledActions = emptyList(),
        primaryNotificationActions = emptyList(),
        overflowNotificationActions = emptyList(),
        canGoNext = false,
        canGoPrevious = false,
    )

    /**
     * Replaces the active [item] metadata and optional scaled [scaledArtworkBytes]
     * and refreshes Media3 session state.
     *
     * @param item New [WireMediaItem] metadata, or `null` to clear the playlist.
     * @param scaledArtworkBytes Bounded encoded thumbnail bytes loaded asynchronously.
     */
    fun updateItem(item: WireMediaItem?, scaledArtworkBytes: ByteArray?) {
        currentItem = item
        artworkBytes = scaledArtworkBytes
        invalidateState()
    }

    /**
     * Replaces only the resolved [scaledArtworkBytes] when asynchronous decoding
     * finishes for [expectedItemId].
     *
     * @param expectedItemId Item ID that initiated artwork decoding.
     * @param scaledArtworkBytes Decoded PNG thumbnail bytes.
     */
    fun updateArtworkIfMatching(expectedItemId: String, scaledArtworkBytes: ByteArray?) {
        if (currentItem?.id != expectedItemId) return
        artworkBytes = scaledArtworkBytes
        invalidateState()
    }

    /**
     * Applies updated playback state [newState] and refreshes Media3 progress
     * suppliers and available notification commands.
     *
     * @param newState Latest [WirePlaybackState] received from Dart.
     */
    fun updatePlaybackState(newState: WirePlaybackState) {
        playbackState = newState
        invalidateState()
    }

    /**
     * Updates the semantic [category] exposed via Media3 `AudioAttributes`.
     *
     * @param category Active [WireAudioFocusCategory].
     */
    fun updateAudioCategory(category: WireAudioFocusCategory) {
        if (audioCategory != category) {
            audioCategory = category
            invalidateState()
        }
    }

    override fun getState(): State {
        val item = currentItem
        val state = playbackState
        val durationUs = Media3StateMapper.computeDurationUs(
            durationMs = item?.durationMs,
            isLive = state.isLive,
        )
        val commandsBuilder = Player.Commands.Builder()
        for (commandId in Media3StateMapper.buildAvailableCommandIds(state, durationUs)) {
            commandsBuilder.add(commandId)
        }

        val speedFloat = if (state.speed.isFinite() && state.speed > 0.0) {
            state.speed.toFloat()
        } else {
            1.0f
        }
        val adjustedPosMs = Media3StateMapper.computeAdjustedPositionMs(
            positionMs = state.positionMs,
            playing = state.playing,
            speed = state.speed,
            updateTimeMs = state.updateTimeMs,
            nowMs = System.currentTimeMillis(),
            durationMs = item?.durationMs,
            isLive = state.isLive,
        )
        val positionSupplier =
            if (state.playing && state.processingState == WireProcessingState.READY && speedFloat > 0f) {
                PositionSupplier.getExtrapolating(adjustedPosMs, speedFloat)
            } else {
                PositionSupplier.getConstant(adjustedPosMs)
            }
        val bufferedMs = state.bufferedPositionMs?.coerceAtLeast(adjustedPosMs)
            ?: adjustedPosMs

        val builder = State.Builder()
            .setAvailableCommands(commandsBuilder.build())
            .setAudioAttributes(buildMedia3AudioAttributes())
            .setPlayWhenReady(state.playing, Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST)
            .setPlaybackState(Media3StateMapper.mapPlaybackState(state.processingState))
            .setRepeatMode(Media3StateMapper.mapRepeatMode(state.repeatMode))
            .setShuffleModeEnabled(state.shuffleEnabled)
            .setPlaybackParameters(PlaybackParameters(speedFloat))
            .setContentPositionMs(positionSupplier)
            .setContentBufferedPositionMs(PositionSupplier.getConstant(bufferedMs))

        if (item != null) {
            val metadata = buildMedia3Metadata(item, artworkBytes)
            val mediaItem = MediaItem.Builder()
                .setMediaId(item.id)
                .setMediaMetadata(metadata)
                .build()
            val itemData = MediaItemData.Builder(item.id)
                .setMediaItem(mediaItem)
                .setMediaMetadata(metadata)
                .setDurationUs(durationUs)
                .setIsSeekable(durationUs != C.TIME_UNSET && !state.isLive)
                .setIsDynamic(state.isLive || durationUs == C.TIME_UNSET)
                .build()
            builder.setPlaylist(listOf(itemData))
            builder.setCurrentMediaItemIndex(0)
        } else {
            builder.setPlaylist(emptyList())
        }

        return builder.build()
    }

    override fun handleSetPlayWhenReady(playWhenReady: Boolean): ListenableFuture<*> {
        onAction(if (playWhenReady) WireMediaAction.PLAY else WireMediaAction.PAUSE)
        return Futures.immediateVoidFuture()
    }

    override fun handleStop(): ListenableFuture<*> {
        onAction(WireMediaAction.STOP)
        return Futures.immediateVoidFuture()
    }

    override fun handleSeek(
        mediaItemIndex: Int,
        positionMs: Long,
        @Player.Command seekCommand: Int,
    ): ListenableFuture<*> {
        when (seekCommand) {
            Player.COMMAND_SEEK_TO_NEXT,
            Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM -> {
                onAction(WireMediaAction.SKIP_TO_NEXT)
            }
            Player.COMMAND_SEEK_TO_PREVIOUS,
            Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM -> {
                onAction(WireMediaAction.SKIP_TO_PREVIOUS)
            }
            Player.COMMAND_SEEK_FORWARD -> {
                onAction(WireMediaAction.SEEK_FORWARD)
            }
            Player.COMMAND_SEEK_BACK -> {
                onAction(WireMediaAction.SEEK_BACKWARD)
            }
            else -> {
                val rawTarget = if (positionMs == C.TIME_UNSET || positionMs < 0L) 0L else positionMs
                val durationMs = currentItem?.durationMs
                val clamped = if (!playbackState.isLive && durationMs != null && durationMs > 0L) {
                    rawTarget.coerceAtMost(durationMs)
                } else {
                    rawTarget
                }
                // Optimistically lock local scrubber anchor before notifying Dart so
                // the Android notification thumb does not briefly snap back.
                playbackState = playbackState.copy(
                    positionMs = clamped,
                    updateTimeMs = System.currentTimeMillis(),
                )
                invalidateState()
                NativeMediaLogger.debug(TAG) { "Optimistic Media3 seek -> ${clamped}ms" }
                onSeek(clamped)
            }
        }
        return Futures.immediateVoidFuture()
    }

    override fun handleSetRepeatMode(@Player.RepeatMode repeatMode: Int): ListenableFuture<*> {
        onSetRepeatMode(Media3StateMapper.unmapRepeatMode(repeatMode))
        return Futures.immediateVoidFuture()
    }

    override fun handleSetShuffleModeEnabled(shuffleModeEnabled: Boolean): ListenableFuture<*> {
        onSetShuffle(shuffleModeEnabled)
        return Futures.immediateVoidFuture()
    }

    override fun handleSetPlaybackParameters(
        playbackParameters: PlaybackParameters,
    ): ListenableFuture<*> {
        onSetSpeed(playbackParameters.speed.toDouble())
        return Futures.immediateVoidFuture()
    }

    private fun buildMedia3AudioAttributes(): AudioAttributes {
        val contentType = when (audioCategory) {
            WireAudioFocusCategory.MUSIC -> C.AUDIO_CONTENT_TYPE_MUSIC
            WireAudioFocusCategory.SPEECH -> C.AUDIO_CONTENT_TYPE_SPEECH
            WireAudioFocusCategory.AMBIENT -> C.AUDIO_CONTENT_TYPE_SONIFICATION
        }
        return AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(contentType)
            .build()
    }

    private fun buildMedia3Metadata(
        item: WireMediaItem,
        scaledArtworkBytes: ByteArray?,
    ): MediaMetadata {
        val builder = MediaMetadata.Builder()
            .setTitle(item.title)
        val subtitle = item.subtitle?.trim()?.takeIf { it.isNotEmpty() }
        if (subtitle != null) {
            builder.setArtist(subtitle)
            builder.setSubtitle(subtitle)
        }
        if (scaledArtworkBytes != null && scaledArtworkBytes.isNotEmpty()) {
            builder.setArtworkData(scaledArtworkBytes, MediaMetadata.PICTURE_TYPE_FRONT_COVER)
        } else {
            val rawUri = item.artworkUri?.trim()?.takeIf { it.isNotEmpty() }
            if (rawUri != null) {
                val lower = rawUri.lowercase()
                if (lower.startsWith("http://") ||
                    lower.startsWith("https://") ||
                    lower.startsWith("content://") ||
                    lower.startsWith("android.resource://") ||
                    lower.startsWith("file://")
                ) {
                    builder.setArtworkUri(Uri.parse(rawUri))
                }
            }
        }
        return builder.build()
    }
}
