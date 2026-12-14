package pl.homelabs.multiparcels

import com.google.zxing.BarcodeFormat
import com.google.zxing.DecodeHintType
import com.google.zxing.MultiFormatWriter
import com.google.zxing.RGBLuminanceSource
import org.junit.Assert.*
import org.junit.Test

class LabelScannerTest {
    @Test fun recognizesOneDimensionalLabelsWithoutACamera() {
        val samples = mapOf(
            BarcodeFormat.CODE_128 to "001234567890123456789012",
            BarcodeFormat.CODE_39 to "A0000123B",
            BarcodeFormat.CODE_93 to "0000777888999D",
            BarcodeFormat.ITF to "00001234567890",
            BarcodeFormat.EAN_8 to "96385074",
            BarcodeFormat.EAN_13 to "4006381333931"
        )
        for ((format, number) in samples) assertEquals(format.name, number, read(format, number))
        assertNull(read(BarcodeFormat.QR_CODE, "00001234567890"))
    }

    @Test fun preservesLeadingZerosAndNormalizesSeparators() {
        assertEquals("0000777888999D", scannedTrackingNumber("00 00-777–888‑999d"))
        assertEquals("1Z0000", scannedTrackingNumber(" 1z0000 "))
        assertEquals("0".repeat(40), scannedTrackingNumber("0".repeat(40)))
    }

    @Test fun rejectsLinksControlCharactersAndUnusableLabels() {
        for (invalid in listOf(
            "", "12345", "PARCEL", "0".repeat(41), " ".repeat(155) + "123456",
            "abc123\n456", "000\t123", "ŁÓDŹ123", "１２３４５６", "000/1234",
            "https://example.com/123456", "mymultiparcels://share?d=abc1234"
        )) assertNull(invalid, scannedTrackingNumber(invalid))
    }

    private fun read(format: BarcodeFormat, payload: String): String? {
        val matrix = MultiFormatWriter().encode(payload, format, 800, 120)
        val pixels = IntArray(matrix.width * matrix.height) { i ->
            if (matrix[i % matrix.width, i / matrix.width]) 0 else 0xffffff
        }
        val decoder = labelDecoderFactory().createDecoder(emptyMap<DecodeHintType, Any>())
        val image = RGBLuminanceSource(matrix.width, matrix.height, pixels)
        return decoder.decode(image)?.text?.let(::scannedTrackingNumber)
    }
}
