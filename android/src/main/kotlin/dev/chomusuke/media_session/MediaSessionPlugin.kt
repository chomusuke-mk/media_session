package dev.chomusuke.media_session

import android.content.Intent
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.PluginRegistry

/**
 * Android entrypoint plugin for `media_session`, implementing [MediaSessionHostApi],
 * [FlutterPlugin], and [ActivityAware].
 */
class MediaSessionPlugin :
    FlutterPlugin,
    ActivityAware,
    PluginRegistry.NewIntentListener,
    MediaSessionHostApi {

    private var flutterApi: MediaSessionFlutterApi? = null
    private var activityBinding: ActivityPluginBinding? = null

    /**
     * Attaches the plugin to a Flutter engine and binds Pigeon channels.
     *
     * @param binding Engine plugin binding providing application context and
     *   binary messenger.
     */
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val outgoingApi = MediaSessionFlutterApi(binding.binaryMessenger)
        flutterApi = outgoingApi
        MediaSessionRegistry.attachEngine(binding.applicationContext, outgoingApi)
        MediaSessionHostApi.setUp(binding.binaryMessenger, this)
    }

    /**
     * Detaches the plugin from the Flutter engine and releases channel bindings.
     *
     * @param binding Engine plugin binding that is being detached.
     */
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        MediaSessionHostApi.setUp(binding.binaryMessenger, null)
        flutterApi?.let { MediaSessionRegistry.detachEngine(it) }
        flutterApi = null
    }

    /**
     * Binds activity intent listeners when an Android Activity becomes available.
     *
     * @param binding Activity binding supplying the host Activity and intent hooks.
     */
    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activityBinding = binding
        binding.addOnNewIntentListener(this)
        inspectIntentForNotificationClick(binding.activity.intent)
    }

    /** Detaches activity intent listeners during configuration changes. */
    override fun onDetachedFromActivityForConfigChanges() {
        activityBinding?.removeOnNewIntentListener(this)
        activityBinding = null
    }

    /**
     * Rebinds activity intent listeners after a configuration change.
     *
     * @param binding Recreated Activity plugin binding.
     */
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }

    /** Detaches activity intent listeners when the hosting Activity is destroyed. */
    override fun onDetachedFromActivity() {
        activityBinding?.removeOnNewIntentListener(this)
        activityBinding = null
    }

    /**
     * Inspects new Activity [intent] deliveries for media notification taps.
     *
     * @param intent Incoming [Intent] delivered to the active Activity.
     * @return `false` so other plugins continue inspecting the intent.
     */
    override fun onNewIntent(intent: Intent): Boolean {
        inspectIntentForNotificationClick(intent)
        return false
    }

    override fun initialize(config: WireSessionConfig) {
        MediaSessionRegistry.initialize(config)
    }

    override fun setLogLevel(level: WireLogLevel) {
        MediaSessionRegistry.setLogLevel(level)
    }

    override fun updateItem(item: WireMediaItem?) {
        MediaSessionRegistry.updateItem(item)
    }

    override fun updatePlaybackState(state: WirePlaybackState) {
        MediaSessionRegistry.updatePlaybackState(state)
    }

    override fun requestAudioFocus(): Boolean {
        return MediaSessionRegistry.requestAudioFocus()
    }

    override fun abandonAudioFocus() {
        MediaSessionRegistry.abandonAudioFocus()
    }

    override fun disposeSession() {
        MediaSessionRegistry.disposeSession()
    }

    private fun inspectIntentForNotificationClick(intent: Intent?) {
        if (intent == null) return
        if (intent.getBooleanExtra(MediaSessionRegistry.EXTRA_FROM_MEDIA_NOTIFICATION, false)) {
            intent.removeExtra(MediaSessionRegistry.EXTRA_FROM_MEDIA_NOTIFICATION)
            MediaSessionRegistry.dispatchShowUiRequested()
        }
    }
}
