package dev.chomusuke.media_session

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.util.Base64
import android.util.LruCache
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import kotlin.math.max

/**
 * Bounded artwork loader and bitmap scaler producing notification-safe PNG
 * thumbnails on Android background IO threads.
 */
internal object ArtworkLoader {
    private const val TAG = "Artwork"
    private const val MAX_REMOTE_BYTES = 10 * 1024 * 1024
    private const val CONNECT_TIMEOUT_MS = 5000
    private const val READ_TIMEOUT_MS = 5000

    private val cache = object : LruCache<String, ByteArray>(8) {}

    /**
     * Computes the largest power-of-two subsampling factor supported by
     * `BitmapFactory.Options.inSampleSize` while keeping decoded dimensions at
     * or above [maxSizePx] when larger.
     *
     * @param srcWidth Source image width in pixels.
     * @param srcHeight Source image height in pixels.
     * @param maxSizePx Maximum desired output dimension on the longest axis.
     * @return Positive power-of-two sample factor (`>= 1`).
     */
    fun computeInSampleSize(srcWidth: Int, srcHeight: Int, maxSizePx: Int): Int {
        if (srcWidth <= 0 || srcHeight <= 0 || maxSizePx <= 0) return 1
        var inSampleSize = 1
        val halfHeight = srcHeight / 2
        val halfWidth = srcWidth / 2
        while (halfHeight / inSampleSize >= maxSizePx &&
            halfWidth / inSampleSize >= maxSizePx
        ) {
            inSampleSize *= 2
        }
        return inSampleSize
    }

    /** Evicts all cached scaled artwork byte arrays from RAM. */
    fun clearMemoryCache() {
        synchronized(cache) {
            cache.evictAll()
        }
    }

    /**
     * Loads and scales artwork from [artworkBytes] or [artworkUri] so its
     * longest dimension does not exceed [maxSizePx].
     *
     * Must be invoked from a background thread (such as `Dispatchers.IO`).
     *
     * @param context Android application context used for `ContentResolver`.
     * @param artworkUri Optional URI or local filesystem path.
     * @param artworkBytes Optional encoded artwork byte array.
     * @param maxSizePx Maximum allowed pixel dimension on width or height.
     * @return Bounded encoded PNG byte array, or `null` when unavailable.
     */
    fun loadScaledArtworkBytes(
        context: Context,
        artworkUri: String?,
        artworkBytes: ByteArray?,
        maxSizePx: Int,
    ): ByteArray? {
        val cleanUri = artworkUri?.trim()?.takeIf { it.isNotEmpty() }
        val cacheKey = when {
            artworkBytes != null && artworkBytes.isNotEmpty() ->
                "bytes:${artworkBytes.contentHashCode()}:${artworkBytes.size}@$maxSizePx"
            cleanUri != null -> "uri:$cleanUri@$maxSizePx"
            else -> return null
        }

        synchronized(cache) {
            cache.get(cacheKey)?.let { return it }
        }

        val rawBytes = artworkBytes?.takeIf { it.isNotEmpty() }
            ?: cleanUri?.let { readBytesFromUri(context, it) }
            ?: return null

        val encoded = downscaleToPng(rawBytes, maxSizePx) ?: return null
        synchronized(cache) {
            cache.put(cacheKey, encoded)
        }
        return encoded
    }

    private fun readBytesFromUri(context: Context, uriString: String): ByteArray? {
        val lower = uriString.lowercase()
        return try {
            when {
                lower.startsWith("data:") -> decodeDataUri(uriString)
                lower.startsWith("http://") || lower.startsWith("https://") ->
                    readRemoteBytes(uriString)
                lower.startsWith("content://") ||
                    lower.startsWith("android.resource://") ->
                    context.contentResolver.openInputStream(Uri.parse(uriString))
                        ?.use { readBoundedStream(it) }
                lower.startsWith("file://") -> {
                    val path = Uri.parse(uriString).path ?: return null
                    FileInputStream(File(path)).use { readBoundedStream(it) }
                }
                else -> {
                    val file = File(uriString)
                    if (!file.exists()) return null
                    FileInputStream(file).use { readBoundedStream(it) }
                }
            }
        } catch (e: Exception) {
            NativeMediaLogger.debug(TAG) {
                "Failed loading artwork URI \"$uriString\": ${e.message}"
            }
            null
        }
    }

    private fun decodeDataUri(uriString: String): ByteArray? {
        val commaIndex = uriString.indexOf(',')
        if (commaIndex <= 0 || commaIndex >= uriString.length - 1) return null
        val header = uriString.substring(0, commaIndex).lowercase()
        val payload = uriString.substring(commaIndex + 1)
        return if (header.contains(";base64")) {
            Base64.decode(payload, Base64.DEFAULT)
        } else {
            Uri.decode(payload).toByteArray(Charsets.UTF_8)
        }
    }

    private fun readRemoteBytes(urlString: String): ByteArray? {
        val connection = (URL(urlString).openConnection() as? HttpURLConnection)
            ?: return null
        return try {
            connection.connectTimeout = CONNECT_TIMEOUT_MS
            connection.readTimeout = READ_TIMEOUT_MS
            connection.instanceFollowRedirects = true
            connection.connect()
            if (connection.responseCode !in 200..299) return null
            connection.inputStream.use { readBoundedStream(it) }
        } finally {
            connection.disconnect()
        }
    }

    private fun readBoundedStream(input: InputStream): ByteArray? {
        val buffer = ByteArrayOutputStream()
        val chunk = ByteArray(8192)
        var total = 0
        while (true) {
            val read = input.read(chunk)
            if (read == -1) break
            total += read
            if (total > MAX_REMOTE_BYTES) {
                NativeMediaLogger.warn(TAG) {
                    "Artwork stream exceeded $MAX_REMOTE_BYTES bytes; aborted"
                }
                return null
            }
            buffer.write(chunk, 0, read)
        }
        return buffer.toByteArray()
    }

    private fun downscaleToPng(rawBytes: ByteArray, maxSizePx: Int): ByteArray? {
        val boundsOptions = BitmapFactory.Options().apply {
            inJustDecodeBounds = true
        }
        BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, boundsOptions)
        val srcW = boundsOptions.outWidth
        val srcH = boundsOptions.outHeight
        if (srcW <= 0 || srcH <= 0) {
            return if (rawBytes.size <= 1_048_576) rawBytes else null
        }

        val decodeOptions = BitmapFactory.Options().apply {
            inSampleSize = computeInSampleSize(srcW, srcH, maxSizePx)
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        var decoded: Bitmap? = null
        var scaled: Bitmap? = null
        return try {
            decoded = BitmapFactory.decodeByteArray(
                rawBytes,
                0,
                rawBytes.size,
                decodeOptions,
            ) ?: return null

            val curW = decoded.width
            val curH = decoded.height
            val longest = max(curW, curH)
            val targetBitmap = if (maxSizePx > 0 && longest > maxSizePx) {
                val ratio = maxSizePx.toDouble() / longest.toDouble()
                val dstW = max(1, (curW * ratio).toInt())
                val dstH = max(1, (curH * ratio).toInt())
                scaled = Bitmap.createScaledBitmap(decoded, dstW, dstH, true)
                scaled
            } else {
                decoded
            }

            val out = ByteArrayOutputStream()
            if (!targetBitmap.compress(Bitmap.CompressFormat.PNG, 100, out)) {
                return null
            }
            out.toByteArray()
        } finally {
            if (scaled != null && scaled !== decoded && !scaled.isRecycled) {
                scaled.recycle()
            }
            if (decoded != null && !decoded.isRecycled) {
                decoded.recycle()
            }
        }
    }
}
