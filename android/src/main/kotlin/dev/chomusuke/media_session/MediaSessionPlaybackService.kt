package dev.chomusuke.media_session

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Bundle
import androidx.annotation.OptIn
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.CommandButton
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import androidx.media3.session.SessionCommand
import androidx.media3.session.SessionResult
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture

/**
 * Foreground [MediaSessionService] hosting Android's Jetpack Media3
 * [MediaSession], ordered [CommandButton] preferences, custom actions (like,
 * shuffle, repeat), notification lifecycle, and lock-screen controls.
 */
@OptIn(UnstableApi::class)
class MediaSessionPlaybackService : MediaSessionService() {
    private var mediaSession: MediaSession? = null
    private var fallbackForegroundPosted = false

    internal companion object {
        private const val TAG = "PlaybackService"
        internal const val EXTRA_STARTED_FOREGROUND =
            "dev.chomusuke.media_session.STARTED_FOREGROUND"
    }

    /** Creates the notification channel, notification provider, and Media3 session. */
    override fun onCreate() {
        super.onCreate()
        val config = MediaSessionRegistry.currentConfig()
        ensureNotificationChannel(config)

        val notificationProvider = DefaultMediaNotificationProvider.Builder(this)
            .setChannelId(config.androidNotificationChannelId)
            .build()
        val iconResId = resolveNotificationIcon(config.androidNotificationIcon)
        if (iconResId != 0) {
            notificationProvider.setSmallIcon(iconResId)
        }
        setMediaNotificationProvider(notificationProvider)

        val player = MediaSessionRegistry.ensurePlayer()
        val initialButtons = Media3CommandButtonFactory.buildCommandButtons(
            MediaSessionRegistry.currentPlaybackState(),
        )
        val sessionBuilder = MediaSession.Builder(this, player)
            .setCallback(MediaSessionCallback())
            .setMediaButtonPreferences(initialButtons)
        buildSessionActivityPendingIntent()?.let { pendingIntent ->
            sessionBuilder.setSessionActivity(pendingIntent)
        }
        val session = sessionBuilder.build()
        mediaSession = session
        addSession(session)
        MediaSessionRegistry.attachService(this)
        NativeMediaLogger.info(TAG) { "MediaSessionPlaybackService created" }
    }

    /**
     * Immediately promotes a placeholder foreground notification when started via
     * `startForegroundService` fallback, then delegates to [MediaSessionService].
     *
     * @param intent Incoming start [Intent].
     * @param flags Delivery flags.
     * @param startId Unique start request identifier.
     * @return Start continuation mode defined by [MediaSessionService].
     */
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.getBooleanExtra(EXTRA_STARTED_FOREGROUND, false) == true &&
            !fallbackForegroundPosted
        ) {
            promoteFallbackForeground()
        }
        return super.onStartCommand(intent, flags, startId)
    }

    /**
     * Supplies the active [MediaSession] to external system controllers.
     *
     * @param controllerInfo Connecting controller identity metadata.
     * @return Active [MediaSession], or `null` if released.
     */
    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? {
        return mediaSession
    }

    /**
     * Handles Recents task swipe-away by notifying Dart and stopping playback
     * service when idle or paused under `androidStopForegroundOnPause`.
     *
     * @param rootIntent Original task root intent supplied by Android.
     */
    override fun onTaskRemoved(rootIntent: Intent?) {
        super.onTaskRemoved(rootIntent)
        MediaSessionRegistry.dispatchTaskRemoved()
        val activePlayer = mediaSession?.player
        val config = MediaSessionRegistry.currentConfig()
        val shouldStop = activePlayer == null ||
            (!activePlayer.playWhenReady && config.androidStopForegroundOnPause)
        if (shouldStop) {
            stopSelfSafely()
        }
    }

    /** Releases the Media3 [MediaSession] and detaches from [MediaSessionRegistry]. */
    override fun onDestroy() {
        MediaSessionRegistry.detachService(this)
        mediaSession?.run {
            if (isSessionAdded(this)) {
                removeSession(this)
            }
            release()
        }
        mediaSession = null
        fallbackForegroundPosted = false
        NativeMediaLogger.info(TAG) { "MediaSessionPlaybackService destroyed" }
        super.onDestroy()
    }

    /**
     * Pushes an updated ordered [buttons] layout to Android SystemUI,
     * Android Auto, Wear OS, and connected Media3 controllers.
     *
     * @param buttons Ordered list of [CommandButton] instances.
     */
    internal fun updateMediaButtonPreferences(buttons: List<CommandButton>) {
        val session = mediaSession ?: return
        session.setMediaButtonPreferences(buttons)
        session.mediaNotificationControllerInfo?.let { notifController ->
            session.setMediaButtonPreferences(notifController, buttons)
        }
    }

    /** Stops foreground promotion and terminates this service cleanly. */
    internal fun stopSelfSafely() {
        try {
            mediaSession?.let { session ->
                if (isSessionAdded(session)) {
                    removeSession(session)
                }
            }
            fallbackForegroundPosted = false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
            stopSelf()
        } catch (e: Exception) {
            NativeMediaLogger.debug(TAG) { "stopSelfSafely warning: ${e.message}" }
        }
    }

    internal fun ensureNotificationChannel(config: WireSessionConfig) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return
        val channel = NotificationChannel(
            config.androidNotificationChannelId,
            config.androidNotificationChannelName,
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            setShowBadge(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun promoteFallbackForeground() {
        val config = MediaSessionRegistry.currentConfig()
        ensureNotificationChannel(config)
        val iconResId = resolveNotificationIcon(config.androidNotificationIcon)
            .takeIf { it != 0 }
            ?: androidx.media3.session.R.drawable.media_session_service_notification_ic_music_note
        val builder = NotificationCompat.Builder(this, config.androidNotificationChannelId)
            .setSmallIcon(iconResId)
            .setContentTitle(config.androidNotificationChannelName)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_TRANSPORT)
        buildSessionActivityPendingIntent()?.let { builder.setContentIntent(it) }
        val foregroundType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
        } else {
            0
        }
        ServiceCompat.startForeground(
            this,
            DefaultMediaNotificationProvider.DEFAULT_NOTIFICATION_ID,
            builder.build(),
            foregroundType,
        )
        fallbackForegroundPosted = true
    }

    private fun resolveNotificationIcon(iconName: String?): Int {
        val raw = iconName?.trim()?.takeIf { it.isNotEmpty() } ?: return 0
        val parts = raw.split('/')
        val defType = if (parts.size == 2) parts[0] else "drawable"
        val resName = if (parts.size == 2) parts[1] else parts[0]
        return resources.getIdentifier(resName, defType, packageName)
    }

    private fun buildSessionActivityPendingIntent(): PendingIntent? {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
            ?: return null
        launchIntent.addFlags(
            Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP,
        )
        launchIntent.putExtra(MediaSessionRegistry.EXTRA_FROM_MEDIA_NOTIFICATION, true)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getActivity(this, 0, launchIntent, flags)
    }

    private inner class MediaSessionCallback : MediaSession.Callback {
        override fun onConnect(
            session: MediaSession,
            controller: MediaSession.ControllerInfo,
        ): MediaSession.ConnectionResult {
            val sessionCommands = MediaSession.ConnectionResult.DEFAULT_SESSION_COMMANDS
                .buildUpon()
                .add(SessionCommand(Media3CommandButtonFactory.ACTION_TOGGLE_LIKE, Bundle.EMPTY))
                .add(SessionCommand(Media3CommandButtonFactory.ACTION_TOGGLE_SHUFFLE, Bundle.EMPTY))
                .add(SessionCommand(Media3CommandButtonFactory.ACTION_CYCLE_REPEAT, Bundle.EMPTY))
                .build()
            return MediaSession.ConnectionResult.AcceptedResultBuilder(session)
                .setAvailableSessionCommands(sessionCommands)
                .setMediaButtonPreferences(session.mediaButtonPreferences)
                .build()
        }

        override fun onCustomCommand(
            session: MediaSession,
            controller: MediaSession.ControllerInfo,
            customCommand: SessionCommand,
            args: Bundle,
        ): ListenableFuture<SessionResult> {
            when (customCommand.customAction) {
                Media3CommandButtonFactory.ACTION_TOGGLE_LIKE -> {
                    MediaSessionRegistry.dispatchAction(WireMediaAction.TOGGLE_LIKE)
                }
                Media3CommandButtonFactory.ACTION_TOGGLE_SHUFFLE -> {
                    val nextShuffle = !MediaSessionRegistry.currentPlaybackState().shuffleEnabled
                    MediaSessionRegistry.dispatchSetShuffle(nextShuffle)
                }
                Media3CommandButtonFactory.ACTION_CYCLE_REPEAT -> {
                    val currentRepeat = MediaSessionRegistry.currentPlaybackState().repeatMode
                    MediaSessionRegistry.dispatchSetRepeatMode(
                        Media3CommandButtonFactory.cycleRepeatMode(currentRepeat),
                    )
                }
                else -> return super.onCustomCommand(session, controller, customCommand, args)
            }
            return Futures.immediateFuture(SessionResult(SessionResult.RESULT_SUCCESS))
        }
    }
}
