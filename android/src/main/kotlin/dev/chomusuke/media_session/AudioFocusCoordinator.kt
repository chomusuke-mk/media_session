package dev.chomusuke.media_session

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper

/**
 * Manages OS Android audio focus acquisition, interruption dispatch, ducking
 * policy, and `ACTION_AUDIO_BECOMING_NOISY` headset/Bluetooth route monitoring.
 *
 * @property context Android application context.
 * @property onInterruption Callback receiving mapped [WireInterruptionEvent] updates.
 * @property onBecomingNoisy Callback invoked when output routes become noisy.
 */
internal class AudioFocusCoordinator(
    context: Context,
    private val onInterruption: (WireInterruptionEvent) -> Unit,
    private val onBecomingNoisy: () -> Unit,
) {
    private val appContext = context.applicationContext
    private val audioManager =
        appContext.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val mainHandler = Handler(Looper.getMainLooper())

    private var config = WireAudioFocusConfig(
        category = WireAudioFocusCategory.MUSIC,
        duckBehavior = WireAudioFocusDuckBehavior.DUCK_OTHERS,
        autoPauseOnBecomingNoisy = true,
        pauseOthersOnPlay = true,
    )
    private var focusRequest: AudioFocusRequest? = null
    private var hasFocus = false
    private var wasDucked = false
    private var wasTransientLoss = false
    private var noisyReceiverRegistered = false

    companion object {
        private const val TAG = "AudioFocus"

        /**
         * Translates an Android [AudioManager] focus change constant into a
         * platform-agnostic [WireInterruptionEvent].
         *
         * @param focusChange Android `AudioManager.AUDIOFOCUS_*` code.
         * @param duckBehavior Configured reaction when transient ducking arrives.
         * @param wasDucked Whether the session was previously ducked.
         * @param wasTransientLoss Whether the session was paused transiently.
         * @return Mapped [WireInterruptionEvent], or `null` when no notification
         *   should be forwarded to Dart.
         */
        fun mapFocusChange(
            focusChange: Int,
            duckBehavior: WireAudioFocusDuckBehavior,
            wasDucked: Boolean,
            wasTransientLoss: Boolean,
        ): WireInterruptionEvent? {
            return when (focusChange) {
                AudioManager.AUDIOFOCUS_LOSS -> WireInterruptionEvent(
                    type = WireInterruptionType.PAUSE_PERMANENT,
                    begin = true,
                )
                AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> WireInterruptionEvent(
                    type = WireInterruptionType.PAUSE_TRANSIENT,
                    begin = true,
                )
                AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> when (duckBehavior) {
                    WireAudioFocusDuckBehavior.DUCK_OTHERS -> WireInterruptionEvent(
                        type = WireInterruptionType.DUCK,
                        begin = true,
                    )
                    WireAudioFocusDuckBehavior.PAUSE_WHEN_DUCKED -> WireInterruptionEvent(
                        type = WireInterruptionType.PAUSE_TRANSIENT,
                        begin = true,
                    )
                    WireAudioFocusDuckBehavior.IGNORE -> null
                }
                AudioManager.AUDIOFOCUS_GAIN -> when {
                    wasDucked -> WireInterruptionEvent(
                        type = WireInterruptionType.DUCK,
                        begin = false,
                    )
                    wasTransientLoss -> WireInterruptionEvent(
                        type = WireInterruptionType.PAUSE_TRANSIENT,
                        begin = false,
                    )
                    else -> null
                }
                else -> null
            }
        }
    }

    private val focusChangeListener = AudioManager.OnAudioFocusChangeListener { focusChange ->
        val event = mapFocusChange(
            focusChange = focusChange,
            duckBehavior = config.duckBehavior,
            wasDucked = wasDucked,
            wasTransientLoss = wasTransientLoss,
        )
        when (focusChange) {
            AudioManager.AUDIOFOCUS_LOSS -> {
                hasFocus = false
                wasDucked = false
                wasTransientLoss = false
                unregisterNoisyReceiver()
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                wasTransientLoss = true
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> {
                when (config.duckBehavior) {
                    WireAudioFocusDuckBehavior.DUCK_OTHERS -> wasDucked = true
                    WireAudioFocusDuckBehavior.PAUSE_WHEN_DUCKED -> wasTransientLoss = true
                    WireAudioFocusDuckBehavior.IGNORE -> Unit
                }
            }
            AudioManager.AUDIOFOCUS_GAIN -> {
                hasFocus = true
                wasDucked = false
                wasTransientLoss = false
            }
        }
        if (event != null) {
            NativeMediaLogger.debug(TAG) {
                "Focus change $focusChange -> ${event.type} (begin=${event.begin})"
            }
            mainHandler.post { onInterruption(event) }
        }
    }

    private val becomingNoisyReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) {
                NativeMediaLogger.info(TAG) { "Received ACTION_AUDIO_BECOMING_NOISY" }
                mainHandler.post { onBecomingNoisy() }
            }
        }
    }

    /**
     * Updates audio focus policy using [newConfig].
     *
     * @param newConfig Updated [WireAudioFocusConfig] received from Dart.
     */
    fun updateConfig(newConfig: WireAudioFocusConfig) {
        config = newConfig
        if (!newConfig.autoPauseOnBecomingNoisy) {
            unregisterNoisyReceiver()
        } else if (hasFocus) {
            registerNoisyReceiver()
        }
    }

    /**
     * Requests OS audio focus according to the active configuration.
     *
     * @return `true` when focus was granted or exclusive focus was intentionally
     *   skipped for non-exclusive ambient playback.
     */
    fun requestFocus(): Boolean {
        if (config.category == WireAudioFocusCategory.AMBIENT &&
            !config.pauseOthersOnPlay
        ) {
            hasFocus = true
            if (config.autoPauseOnBecomingNoisy) {
                registerNoisyReceiver()
            }
            return true
        }

        val gainType = if (config.pauseOthersOnPlay) {
            AudioManager.AUDIOFOCUS_GAIN
        } else {
            AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK
        }

        val attributes = buildAudioAttributes(config.category)
        val result = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val request = AudioFocusRequest.Builder(gainType)
                .setAudioAttributes(attributes)
                .setAcceptsDelayedFocusGain(true)
                .setWillPauseWhenDucked(
                    config.duckBehavior == WireAudioFocusDuckBehavior.PAUSE_WHEN_DUCKED,
                )
                .setOnAudioFocusChangeListener(focusChangeListener, mainHandler)
                .build()
            focusRequest = request
            audioManager.requestAudioFocus(request)
        } else {
            @Suppress("DEPRECATION")
            audioManager.requestAudioFocus(
                focusChangeListener,
                AudioManager.STREAM_MUSIC,
                gainType,
            )
        }

        val granted = result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        if (granted) {
            hasFocus = true
            wasDucked = false
            wasTransientLoss = false
            if (config.autoPauseOnBecomingNoisy) {
                registerNoisyReceiver()
            }
        }
        NativeMediaLogger.info(TAG) {
            "requestAudioFocus(gain=$gainType) -> granted=$granted (code=$result)"
        }
        return granted
    }

    /** Releases any held audio focus request and unregisters route listeners. */
    fun abandonFocus() {
        unregisterNoisyReceiver()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            focusRequest?.let { req ->
                audioManager.abandonAudioFocusRequest(req)
            }
            focusRequest = null
        } else if (hasFocus) {
            @Suppress("DEPRECATION")
            audioManager.abandonAudioFocus(focusChangeListener)
        }
        hasFocus = false
        wasDucked = false
        wasTransientLoss = false
        NativeMediaLogger.debug(TAG) { "Abandoned Android audio focus" }
    }

    /** Releases all audio focus resources held by this coordinator. */
    fun release() {
        abandonFocus()
    }

    private fun buildAudioAttributes(category: WireAudioFocusCategory): AudioAttributes {
        val contentType = when (category) {
            WireAudioFocusCategory.MUSIC -> AudioAttributes.CONTENT_TYPE_MUSIC
            WireAudioFocusCategory.SPEECH -> AudioAttributes.CONTENT_TYPE_SPEECH
            WireAudioFocusCategory.AMBIENT -> AudioAttributes.CONTENT_TYPE_SONIFICATION
        }
        return AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(contentType)
            .build()
    }

    private fun registerNoisyReceiver() {
        if (noisyReceiverRegistered) return
        val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            appContext.registerReceiver(
                becomingNoisyReceiver,
                filter,
                Context.RECEIVER_NOT_EXPORTED,
            )
        } else {
            appContext.registerReceiver(becomingNoisyReceiver, filter)
        }
        noisyReceiverRegistered = true
    }

    private fun unregisterNoisyReceiver() {
        if (!noisyReceiverRegistered) return
        try {
            appContext.unregisterReceiver(becomingNoisyReceiver)
        } catch (_: IllegalArgumentException) {
            // Receiver was already unregistered by the system.
        } finally {
            noisyReceiverRegistered = false
        }
    }
}
