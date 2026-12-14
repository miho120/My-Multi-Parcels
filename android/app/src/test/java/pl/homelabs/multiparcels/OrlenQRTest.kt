package pl.homelabs.multiparcels

import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.MultiFormatWriter
import org.junit.Assert.*
import org.junit.Test

class OrlenQRTest {
    private fun read(text: String, copies: Int = 1, format: BarcodeFormat = BarcodeFormat.QR_CODE): String? {
        val matrix = MultiFormatWriter().encode(text, format, 600, 600, mapOf(EncodeHintType.CHARACTER_SET to "UTF-8"))
        val width = matrix.width * copies
        val pixels = IntArray(width * matrix.height) { i ->
            if (matrix[i % matrix.width, i / width]) 0xff000000.toInt() else 0xffffffff.toInt()
        }
        return decodeOrlenQR(width, matrix.height, pixels)
    }

    @Test fun preservesTheExactTextAndCapsBytesWithoutTruncation() {
        for (text in listOf("000013440021", "  0000x | Łódź • 🔒  ", "Ł".repeat(512))) {
            assertEquals(text, read(text))
        }
        assertNull(read("Ł".repeat(513)))
        assertNull(read("   "))
        assertNull(read("123\u0000456"))
    }

    @Test fun rejectsAmbiguousImagesAndOtherBarcodes() {
        assertNull(read("0034100120021", copies = 2))
        assertNull(read("0034100120021", format = BarcodeFormat.CODE_128))
        assertNull(decodeOrlenQR(600, 600, IntArray(600 * 600)))
        assertNull(decodeOrlenQR(2049, 1, IntArray(2049)))
    }

    @Test fun scalesBeforeReadingPixelsWithoutStretching() {
        assertEquals(1024 to 2048, orlenDecodeSize(2048, 4096))
        assertEquals(2048 to 1024, orlenDecodeSize(8192, 4096))
        assertEquals(640 to 480, orlenDecodeSize(640, 480))
    }
}
