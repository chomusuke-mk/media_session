package dev.chomusuke.media_session

import android.content.Context
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor

/**
 * Optional base [FlutterActivity] retaining a shared [FlutterEngine] inside
 * [FlutterEngineCache] so background audio continues running smoothly even when
 * the user swipes the Activity away from Android Recents.
 *
 * Applications that wish to survive task swipe-away simply extend
 * [MediaSessionFlutterActivity] instead of `FlutterActivity`.
 */
open class MediaSessionFlutterActivity : FlutterActivity() {
    companion object {
        /** Identifier of the shared cached [FlutterEngine]. */
        const val SHARED_ENGINE_ID = "dev.chomusuke.media_session.shared_engine"
    }

    /**
     * Supplies or lazily warms the cached [FlutterEngine] bound to
     * [SHARED_ENGINE_ID].
     *
     * @param context Hosting Android context.
     * @return Pre-warmed shared [FlutterEngine].
     */
    override fun provideFlutterEngine(context: Context): FlutterEngine {
        val cache = FlutterEngineCache.getInstance()
        return cache.get(SHARED_ENGINE_ID) ?: FlutterEngine(context.applicationContext).also { engine ->
            engine.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint.createDefault(),
            )
            cache.put(SHARED_ENGINE_ID, engine)
        }
    }

    /**
     * Keeps the cached [FlutterEngine] alive after the Activity finishes so the
     * Dart audio pipeline remains active while [MediaSessionPlaybackService] runs.
     *
     * @return Always `false` to preserve the engine across task swipe-away.
     */
    override fun shouldDestroyEngineWithHost(): Boolean = false

    /**
     * Routes subsequent launches from notification clicks to [MediaSessionRegistry].
     *
     * @param intent Incoming launch [Intent].
     */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.getBooleanExtra(MediaSessionRegistry.EXTRA_FROM_MEDIA_NOTIFICATION, false)) {
            intent.removeExtra(MediaSessionRegistry.EXTRA_FROM_MEDIA_NOTIFICATION)
            MediaSessionRegistry.dispatchShowUiRequested()
        }
    }
}
