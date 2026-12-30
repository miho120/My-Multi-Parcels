package pl.homelabs.multiparcels

import org.junit.Assert.*
import org.junit.Test
import java.text.Normalizer

class BackupCipherTest {
    private val password = "Żółty rower i las 🌲"
    private val payload = """{"version":2}""".encodeToByteArray()

    @Test fun appleAndAndroidUseTheSameFormat() {
        val files = listOf(
            "\"MPB1.AQABAgMEBQYHCAkKCwwNDg8AAQIDBAUGBwgJCgtkDx3pJCtzaOMrV8+cuU15Nkr/VV0gWzuWuadvGA==\"" to password,
            "\"MPB1.AgABAgMEBQYHCAkKCwwNDg8AAQIDBAUGBwgJCgtcH7RyWNwR8ok29pFg9m7bsekRJilS1fmrvt3Z9g==\"" to "0123456789ABCDEF".repeat(4)
        )
        for ((file, input) in files) assertArrayEquals(payload, BackupCipher.open(file, input))
    }

    @Test fun rejectsTamperingAndWeakInput() {
        assertFalse(BackupCipher.validPassword("123456"))
        assertFalse(BackupCipher.validPassword("0".repeat(20)))
        val cipher = BackupCipher.create(BackupCipher.Mode.PASSWORD, password)
        val file = cipher.seal(payload)
        assertNotEquals(file, BackupCipher.fromLocalKey(cipher.localKey()).seal(payload))
        assertArrayEquals(payload, BackupCipher.open(file, Normalizer.normalize(password, Normalizer.Form.NFD)))
        listOf(file.dropLast(1), file.replace("MPB1", "MPB2"), file.replaceRange(40, 41, if (file[40] == 'A') "B" else "A"))
            .forEach { damaged -> assertThrows(Exception::class.java) { BackupCipher.open(damaged, password) } }
        assertThrows(Exception::class.java) { BackupCipher.open(file, password + "x") }
        val recovery = BackupCipher.recoveryKey()
        val document = BackupCipher.create(BackupCipher.Mode.RECOVERY, recovery).seal(payload)
        assertEquals(BackupCipher.Mode.RECOVERY, BackupCipher.mode(document))
        assertArrayEquals(payload, BackupCipher.open(document, recovery.lowercase().chunked(8).joinToString("-")))
        assertFalse(document.contains(recovery))
    }
}
