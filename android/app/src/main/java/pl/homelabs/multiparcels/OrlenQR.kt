package pl.homelabs.multiparcels

import android.content.ContentResolver
import android.graphics.ImageDecoder
import android.net.Uri
import com.google.zxing.DecodeHintType
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.multi.qrcode.detector.MultiDetector
import com.google.zxing.qrcode.decoder.Decoder

private const val MAX_EDGE = 2048
private const val MAX_QR_BYTES = 1024

internal fun orlenDecodeSize(width: Int, height: Int): Pair<Int, Int> {
    require(width > 0 && height > 0)
    val edge = maxOf(width, height)
    if (edge <= MAX_EDGE) return width to height
    fun scaled(dimension: Int) = (dimension.toLong() * MAX_EDGE / edge).toInt().coerceAtLeast(1)
    return scaled(width) to scaled(height)
}

/** Read the one image granted by the system picker. Never retain the URI or copy the photo. */
internal fun readOrlenQR(resolver: ContentResolver, uri: Uri): String? {
    if (uri.scheme != ContentResolver.SCHEME_CONTENT) return null
    return try {
        val source = ImageDecoder.createSource(resolver, uri)
        val bitmap = ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
            require(!info.isAnimated)
            val (width, height) = orlenDecodeSize(info.size.width, info.size.height)
            decoder.setTargetSize(width, height)
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        }
        val width = bitmap.width
        val height = bitmap.height
        val pixels = try {
            require(width in 1..MAX_EDGE && height in 1..MAX_EDGE)
            IntArray(width * height).also { rgb ->
                bitmap.getPixels(rgb, 0, width, 0, 0, width, height)
                // ZXing ignores alpha. Use a white background for transparent PNG exports.
                if (bitmap.hasAlpha()) for (i in rgb.indices) if ((rgb[i] ushr 24) < 128) rgb[i] = -1
            }
        } finally {
            bitmap.recycle()
        }
        decodeOrlenQR(width, height, pixels)
    } catch (_: Exception) {
        // A revoked grant or an unreadable image must not leak the URI to logs.
        null
    }
}

internal fun decodeOrlenQR(width: Int, height: Int, pixels: IntArray): String? {
    if (width !in 1..MAX_EDGE || height !in 1..MAX_EDGE || pixels.size != width * height) return null
    return try {
        val hints = mapOf(DecodeHintType.CHARACTER_SET to "UTF-8", DecodeHintType.TRY_HARDER to true)
        val image = HybridBinarizer(RGBLuminanceSource(width, height, pixels)).blackMatrix
        // Count symbols before decoding. A duplicate or a partial multi-symbol QR is ambiguous.
        val qr = MultiDetector(image).detectMulti(hints).singleOrNull() ?: return null
        val decoded = Decoder().decode(qr.bits, hints)
        if (decoded.hasStructuredAppend()) return null
        // ZXing may silently replace invalid UTF-8 bytes. Reject them instead of changing the code.
        decoded.byteSegments?.forEach {
            if (!decoded.text.contains(it.decodeToString(throwOnInvalidSequence = true))) return null
        }
        decoded.text.takeIf { it.isNotBlank() && '\u0000' !in it && it.encodeToByteArray().size <= MAX_QR_BYTES }
    } catch (_: Exception) {
        null
    }
}
