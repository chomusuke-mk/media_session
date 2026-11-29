package dev.chomusuke.media_session

import android.util.Log

/**
 * Threshold-gated native Android logger writing to Logcat and optionally
 * forwarding diagnostic lines to Dart over [MediaSessionFlutterApi].
 */
internal object NativeMediaLogger {
    private const val LOG_TAG_PREFIX = "MediaSession"

    /** Current minimum verbosity threshold synchronized with Dart. */
    @Volatile
    var level: WireLogLevel = WireLogLevel.DEBUG

    /** Optional sink forwarding filtered logs back to the Dart layer. */
    @Volatile
    var dartForwarder: ((WireLogLevel, String, String) -> Unit)? = null

    /**
     * Returns whether messages at [severity] should be evaluated and emitted.
     *
     * @param severity Log verbosity of the candidate message.
     * @return `true` when [severity] meets or exceeds the active [level].
     */
    fun isEnabled(severity: WireLogLevel): Boolean =
        severity != WireLogLevel.NONE && level.raw >= severity.raw

    /**
     * Emits an error log under [tag] when enabled by the active [level].
     *
     * @param tag Logical Android subsystem tag.
     * @param message Lazy message supplier invoked only when logging is enabled.
     */
    fun error(tag: String, message: () -> String) =
        emit(WireLogLevel.ERROR, tag, message)

    /**
     * Emits a warning log under [tag] when enabled by the active [level].
     *
     * @param tag Logical Android subsystem tag.
     * @param message Lazy message supplier invoked only when logging is enabled.
     */
    fun warn(tag: String, message: () -> String) =
        emit(WireLogLevel.WARNING, tag, message)

    /**
     * Emits an informational log under [tag] when enabled by the active [level].
     *
     * @param tag Logical Android subsystem tag.
     * @param message Lazy message supplier invoked only when logging is enabled.
     */
    fun info(tag: String, message: () -> String) =
        emit(WireLogLevel.INFO, tag, message)

    /**
     * Emits a debug log under [tag] when enabled by the active [level].
     *
     * @param tag Logical Android subsystem tag.
     * @param message Lazy message supplier invoked only when logging is enabled.
     */
    fun debug(tag: String, message: () -> String) =
        emit(WireLogLevel.DEBUG, tag, message)

    /**
     * Emits a verbose log under [tag] when enabled by the active [level].
     *
     * @param tag Logical Android subsystem tag.
     * @param message Lazy message supplier invoked only when logging is enabled.
     */
    fun verbose(tag: String, message: () -> String) =
        emit(WireLogLevel.VERBOSE, tag, message)

    private fun emit(severity: WireLogLevel, tag: String, message: () -> String) {
        if (!isEnabled(severity)) return
        val text = message()
        val fullTag = "$LOG_TAG_PREFIX/$tag"
        try {
            when (severity) {
                WireLogLevel.ERROR -> Log.e(fullTag, text)
                WireLogLevel.WARNING -> Log.w(fullTag, text)
                WireLogLevel.INFO -> Log.i(fullTag, text)
                WireLogLevel.DEBUG -> Log.d(fullTag, text)
                WireLogLevel.VERBOSE -> Log.v(fullTag, text)
                WireLogLevel.NONE -> Unit
            }
        } catch (_: RuntimeException) {
            // Ignored when running under pure JVM unit tests without Robolectric.
        }
        dartForwarder?.invoke(severity, tag, text)
    }
}
