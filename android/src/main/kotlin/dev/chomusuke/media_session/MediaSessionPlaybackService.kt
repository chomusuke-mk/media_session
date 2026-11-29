package dev.chomusuke.media_session

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService

/**
 * Foreground [MediaSessionService] hosting Android's Jetpack Media3
 * [MediaSession], notification lifecycle, lock-screen controls, and headset/Auto
 * media browser connections.
 */
@OptIn(UnstableApi::class)
class MediaSessionPlaybackService : MediaSessionService() {
    private var mediaSession: MediaSession? = null

    private companion object {
        const val TAG = "PlaybackService"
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
        val sessionBuilder = MediaSession.Builder(this, player)
        buildSessionActivityPendingIntent()?.let { pendingIntent ->
            sessionBuilder.setSessionActivity(pendingIntent)
        }
        mediaSession = sessionBuilder.build()
        MediaSessionRegistry.attachService(this)
        NativeMediaLogger.info(TAG) { "MediaSessionPlaybackService created" }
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
            release()
        }
        mediaSession = null
        NativeMediaLogger.info(TAG) { "MediaSessionPlaybackService destroyed" }
        super.onDestroy()
    }

    /** Stops foreground promotion and terminates this service cleanly. */
    internal fun stopSelfSafely() {
        try {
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

    private fun ensureNotificationChannel(config: WireSessionConfig) {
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
}
