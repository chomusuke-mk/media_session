package dev.chomusuke.media_session

import io.flutter.embedding.engine.plugins.FlutterPlugin

/** MediaSessionPlugin */
class MediaSessionPlugin :
    FlutterPlugin,
    MediaSessionPluginApi {
    override fun onAttachedToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
        MediaSessionPluginApi.setUp(flutterPluginBinding.binaryMessenger, this)
    }

    override fun getPlatformVersion(): String = "Android ${android.os.Build.VERSION.RELEASE}"

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        MediaSessionPluginApi.setUp(binding.binaryMessenger, null)
    }
}
