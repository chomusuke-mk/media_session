package dev.chomusuke.media_session

import io.flutter.embedding.engine.plugins.FlutterPlugin

/** Android entrypoint plugin for `media_session`. */
class MediaSessionPlugin : FlutterPlugin {
    /**
     * Attaches the plugin to a Flutter engine.
     *
     * @param binding Engine plugin binding providing application context and binary messenger.
     */
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        // Phase 4: wire Pigeon host/flutter APIs, Media3 MediaSessionService, and AudioFocus.
    }

    /**
     * Detaches the plugin from the Flutter engine and releases channel bindings.
     *
     * @param binding Engine plugin binding that is being detached.
     */
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        // Phase 4: detach channel handlers cleanly.
    }
}
