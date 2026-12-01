package dev.chomusuke.media_session

import android.app.ForegroundServiceStartNotAllowedException
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Process-wide coordinator bridging [MediaSessionPlugin] engine attachment,
 * [MediaSessionPlaybackService] lifecycle, [CallbackMedia3Player], and
 * [AudioFocusCoordinator].
 */
@OptIn(UnstableApi::class)
internal object MediaSessionRegistry {
    private const val TAG = "Registry"

    /**
     * Boolean [Intent] extra attached to the notification content `PendingIntent`
     * so opening the app notifies Dart via `onShowUiRequested`.
     */
    const val EXTRA_FROM_MEDIA_NOTIFICATION =
        "dev.chomusuke.media_session.FROM_MEDIA_NOTIFICATION"

    private val mainHandler = Handler(Looper.getMainLooper())
    private val mainScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private var appContext: Context? = null
    private var flutterApi: MediaSessionFlutterApi? = null
    private var player: CallbackMedia3Player? = null
    private var service: MediaSessionPlaybackService? = null
    private var serviceStartRequested = false
    private var focusCoordinator: AudioFocusCoordinator? = null
    private var artworkJob: Job? = null
    private var lastButtonSpecs: List<Media3CommandButtonFactory.ButtonSlotSpec>? = null

    private var config = WireSessionConfig(
        androidNotificationChannelId = "dev.chomusuke.media_session.playback",
        androidNotificationChannelName = "Media Playback",
        androidNotificationIcon = null,
        androidStopForegroundOnPause = false,
        androidAutoResizeArtworkPx = 512L,
        audioFocus = WireAudioFocusConfig(
            category = WireAudioFocusCategory.MUSIC,
            duckBehavior = WireAudioFocusDuckBehavior.DUCK_OTHERS,
            autoPauseOnBecomingNoisy = true,
            pauseOthersOnPlay = true,
        ),
        logLevel = WireLogLevel.DEBUG,
    )
    private val idlePlaybackState = WirePlaybackState(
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
    private var currentItem: WireMediaItem? = null
    private var scaledArtworkBytes: ByteArray? = null
    private var playbackState = idlePlaybackState

    /**
     * Binds the active Flutter engine's application [context] and outgoing [api]
     * callback channel.
     *
     * @param context Android context supplied by [FlutterPlugin].
     * @param api Generated Pigeon [MediaSessionFlutterApi] bound to the engine's
     *   messenger.
     */
    fun attachEngine(context: Context, api: MediaSessionFlutterApi) {
        appContext = context.applicationContext
        flutterApi = api
        NativeMediaLogger.dartForwarder = { level, tag, message ->
            mainHandler.post {
                val targetApi = flutterApi ?: return@post
                mainScope.launch {
                    try {
                        targetApi.onLog(level, tag, message)
                    } catch (_: Throwable) {
                        // Ignore channel failures during engine teardown.
                    }
                }
            }
        }
    }

    /**
     * Detaches the active Flutter engine [api] without killing an ongoing
     * background [MediaSessionPlaybackService].
     *
     * @param api Engine-specific [MediaSessionFlutterApi] instance being detached.
     */
    fun detachEngine(api: MediaSessionFlutterApi) {
        if (flutterApi === api) {
            flutterApi = null
            NativeMediaLogger.dartForwarder = null
        }
    }

    /**
     * Initializes configuration, logger threshold, audio focus coordinator, and
     * Media3 player bridge from [newConfig].
     *
     * @param newConfig Initial [WireSessionConfig] passed from Dart.
     */
    fun initialize(newConfig: WireSessionConfig) {
        config = newConfig
        NativeMediaLogger.level = newConfig.logLevel

        val ctx = appContext ?: return
        val coordinator = focusCoordinator ?: AudioFocusCoordinator(
            context = ctx,
            onInterruption = ::dispatchInterruption,
            onBecomingNoisy = ::dispatchBecomingNoisy,
        ).also { focusCoordinator = it }
        coordinator.updateConfig(newConfig.audioFocus)

        ensurePlayer().updateAudioCategory(newConfig.audioFocus.category)
        service?.ensureNotificationChannel(newConfig)
        NativeMediaLogger.info(TAG) {
            "Initialized Android Media3 registry (channel=${newConfig.androidNotificationChannelId})"
        }
    }

    /**
     * Updates native logger verbosity to [level].
     *
     * @param level New [WireLogLevel] severity cutoff.
     */
    fun setLogLevel(level: WireLogLevel) {
        NativeMediaLogger.level = level
        NativeMediaLogger.debug(TAG) { "Updated Android log level -> $level" }
    }

    /**
     * Updates active track metadata from [item] and loads bounded thumbnail
     * artwork asynchronously on `Dispatchers.IO`.
     *
     * @param item New [WireMediaItem], or `null` to clear active metadata.
     */
    fun updateItem(item: WireMediaItem?) {
        artworkJob?.cancel()
        artworkJob = null
        currentItem = item
        scaledArtworkBytes = null

        val activePlayer = ensurePlayer()
        if (item == null) {
            activePlayer.updateItem(null, null)
            return
        }

        val hasArtwork = !item.artworkUri.isNullOrBlank() ||
            (item.artworkBytes != null && item.artworkBytes.isNotEmpty())
        val ctx = appContext
        if (!hasArtwork || ctx == null) {
            activePlayer.updateItem(item, null)
            return
        }

        val maxPx = config.androidAutoResizeArtworkPx.toInt().coerceAtLeast(64)
        val cachedArtwork = ArtworkLoader.getCachedArtworkBytes(
            artworkUri = item.artworkUri,
            artworkBytes = item.artworkBytes,
            maxSizePx = maxPx,
        )
        if (cachedArtwork != null) {
            scaledArtworkBytes = cachedArtwork
            activePlayer.updateItem(item, cachedArtwork)
            return
        }

        activePlayer.updateItem(item, null)
        artworkJob = mainScope.launch {
            val scaled = withContext(Dispatchers.IO) {
                ArtworkLoader.loadScaledArtworkBytes(
                    context = ctx,
                    artworkUri = item.artworkUri,
                    artworkBytes = item.artworkBytes,
                    maxSizePx = maxPx,
                )
            }
            if (!isActive || currentItem?.id != item.id) return@launch
            scaledArtworkBytes = scaled
            player?.updateArtworkIfMatching(item.id, scaled)
        }
    }

    /**
     * Pushes playback [newState] to Media3 and starts or stops the foreground
     * [MediaSessionPlaybackService] safely on Android 8–15.
     *
     * @param newState Latest [WirePlaybackState] snapshot from Dart.
     */
    fun updatePlaybackState(newState: WirePlaybackState) {
        playbackState = newState
        val activeService = service
        if (activeService != null) {
            val nextSpecs = Media3CommandButtonFactory.planButtonSpecs(newState)
            if (nextSpecs != lastButtonSpecs) {
                lastButtonSpecs = nextSpecs
                activeService.updateMediaButtonPreferences(
                    Media3CommandButtonFactory.buildCommandButtonsFromSpecs(nextSpecs),
                )
            }
        }
        ensurePlayer().updatePlaybackState(newState)

        val shouldRunForeground = newState.playing ||
            (newState.processingState != WireProcessingState.IDLE &&
                !config.androidStopForegroundOnPause)

        if (shouldRunForeground) {
            ensureServiceStarted()
        } else if (newState.processingState == WireProcessingState.IDLE && !newState.playing) {
            service?.stopSelfSafely()
        }
    }

    /**
     * Requests exclusive or category-appropriate Android audio focus.
     *
     * @return `true` if audio focus was granted.
     */
    fun requestAudioFocus(): Boolean {
        val ctx = appContext ?: return false
        val coordinator = focusCoordinator ?: AudioFocusCoordinator(
            context = ctx,
            onInterruption = ::dispatchInterruption,
            onBecomingNoisy = ::dispatchBecomingNoisy,
        ).also { focusCoordinator = it }
        return coordinator.requestFocus()
    }

    /** Abandons previously acquired Android audio focus. */
    fun abandonAudioFocus() {
        focusCoordinator?.abandonFocus()
    }

    /** Releases native players, audio focus hooks, artwork cache, and service. */
    fun disposeSession() {
        artworkJob?.cancel()
        artworkJob = null
        focusCoordinator?.release()
        focusCoordinator = null
        ArtworkLoader.clearMemoryCache()
        lastButtonSpecs = null
        currentItem = null
        scaledArtworkBytes = null
        playbackState = idlePlaybackState
        player?.updateItem(null, null)
        player?.updatePlaybackState(idlePlaybackState)

        service?.stopSelfSafely()
        player = null
        NativeMediaLogger.info(TAG) { "Disposed Android MediaSession resources" }
    }

    /**
     * Returns the current [MediaSessionConfig]-derived session settings.
     *
     * @return Active [WireSessionConfig].
     */
    fun currentConfig(): WireSessionConfig = config

    /**
     * Returns the latest synchronized [WirePlaybackState].
     *
     * @return Active [WirePlaybackState] snapshot.
     */
    fun currentPlaybackState(): WirePlaybackState = playbackState

    /**
     * Supplies or creates the shared [CallbackMedia3Player] backing the active
     * Media3 `MediaSession`.
     *
     * @return Active [CallbackMedia3Player] synchronized with latest state.
     */
    fun ensurePlayer(): CallbackMedia3Player {
        val existing = player
        if (existing != null) return existing
        val created = CallbackMedia3Player(
            onAction = ::dispatchAction,
            onSeek = ::dispatchSeek,
            onSetRepeatMode = ::dispatchSetRepeatMode,
            onSetShuffle = ::dispatchSetShuffle,
            onSetSpeed = ::dispatchSetSpeed,
        )
        created.updateAudioCategory(config.audioFocus.category)
        created.updateItem(currentItem, scaledArtworkBytes)
        created.updatePlaybackState(playbackState)
        player = created
        return created
    }

    /**
     * Attaches the live [serviceInstance] when [MediaSessionPlaybackService] starts.
     *
     * @param serviceInstance Running [MediaSessionPlaybackService] instance.
     */
    fun attachService(serviceInstance: MediaSessionPlaybackService) {
        serviceStartRequested = false
        service = serviceInstance
        if (playbackState.processingState == WireProcessingState.IDLE && !playbackState.playing) {
            serviceInstance.stopSelfSafely()
            return
        }
        val buttonSpecs = Media3CommandButtonFactory.planButtonSpecs(playbackState)
        lastButtonSpecs = buttonSpecs
        serviceInstance.updateMediaButtonPreferences(
            Media3CommandButtonFactory.buildCommandButtonsFromSpecs(buttonSpecs),
        )
        serviceInstance.triggerNotificationUpdate()
    }

    /**
     * Detaches [serviceInstance] when [MediaSessionPlaybackService] is destroyed.
     *
     * @param serviceInstance Destroyed [MediaSessionPlaybackService] instance.
     */
    fun detachService(serviceInstance: MediaSessionPlaybackService) {
        if (service === serviceInstance) {
            service = null
            serviceStartRequested = false
            lastButtonSpecs = null
        }
    }

    /** Notifies Dart that the user tapped the notification or re-opened UI. */
    fun dispatchShowUiRequested() {
        val api = flutterApi ?: return
        mainScope.launch {
            try {
                api.onShowUiRequested()
            } catch (_: Throwable) {
            }
        }
    }

    /** Notifies Dart that the application task was swiped out of Recents. */
    fun dispatchTaskRemoved() {
        val api = flutterApi ?: return
        mainScope.launch {
            try {
                api.onTaskRemoved()
            } catch (_: Throwable) {
            }
        }
    }

    /** Dispatches a transport control action back to the Dart isolate. */
    fun dispatchAction(action: WireMediaAction) {
        val api = flutterApi ?: return
        mainScope.launch {
            try {
                api.onAction(action)
            } catch (_: Throwable) {
            }
        }
    }

    private fun dispatchSeek(positionMs: Long) {
        val api = flutterApi ?: return
        mainScope.launch {
            try {
                api.onSeek(positionMs)
            } catch (_: Throwable) {
            }
        }
    }

    /** Dispatches a repeat-mode update back to the Dart isolate. */
    fun dispatchSetRepeatMode(mode: WireRepeatMode) {
        val api = flutterApi ?: return
        mainScope.launch {
            try {
                api.onSetRepeatMode(mode)
            } catch (_: Throwable) {
            }
        }
    }

    /** Dispatches a shuffle-mode update back to the Dart isolate. */
    fun dispatchSetShuffle(enabled: Boolean) {
        val api = flutterApi ?: return
        mainScope.launch {
            try {
                api.onSetShuffle(enabled)
            } catch (_: Throwable) {
            }
        }
    }

    private fun dispatchSetSpeed(speed: Double) {
        val api = flutterApi ?: return
        mainScope.launch {
            try {
                api.onSetSpeed(speed)
            } catch (_: Throwable) {
            }
        }
    }

    private fun dispatchInterruption(event: WireInterruptionEvent) {
        val api = flutterApi ?: return
        mainScope.launch {
            try {
                api.onInterruption(event)
            } catch (_: Throwable) {
            }
        }
    }

    private fun dispatchBecomingNoisy() {
        val api = flutterApi ?: return
        mainScope.launch {
            try {
                api.onBecomingNoisy()
            } catch (_: Throwable) {
            }
        }
    }

    private fun ensureServiceStarted() {
        if (service != null || serviceStartRequested) return
        val ctx = appContext ?: return
        val intent = Intent(ctx, MediaSessionPlaybackService::class.java)
        serviceStartRequested = true
        try {
            ctx.startService(intent)
        } catch (bgError: IllegalStateException) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                try {
                    intent.putExtra(MediaSessionPlaybackService.EXTRA_STARTED_FOREGROUND, true)
                    ctx.startForegroundService(intent)
                } catch (fgError: IllegalStateException) {
                    serviceStartRequested = false
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                        fgError is ForegroundServiceStartNotAllowedException
                    ) {
                        NativeMediaLogger.error(TAG) {
                            "ForegroundService start blocked by OS background restriction: ${fgError.message}"
                        }
                    } else {
                        NativeMediaLogger.error(TAG) {
                            "Failed starting MediaSessionPlaybackService: ${fgError.message}"
                        }
                    }
                }
            } else {
                serviceStartRequested = false
                NativeMediaLogger.error(TAG) {
                    "Failed starting MediaSessionPlaybackService: ${bgError.message}"
                }
            }
        }
    }
}
