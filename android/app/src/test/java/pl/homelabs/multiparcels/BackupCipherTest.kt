package pl.homelabs.multiparcels

import org.junit.Assert.*
import org.junit.Test
import java.text.Normalizer

class BackupCipherTest {
    @Test fun managerCheckRequiresTheFullGeneratedKeyAndMatchingEntry() {
        val entry = BackupManagerEntry()
        val key = "AB23".repeat(16)
        assertTrue(entry.name.startsWith("Multi Parcels Backup "))
        assertNotEquals(entry.name, BackupManagerEntry().name)
        assertFalse(entry.matches(entry.name, "", ""))
        assertFalse(entry.matches(entry.name, "1234", "1234"))
        assertFalse(entry.matches(entry.name, key.dropLast(1), key))
        assertFalse(entry.matches(entry.name, key + "A", key))
        assertFalse(entry.matches(entry.name, "A".repeat(64), key))
        assertFalse(entry.matches(entry.name, "Z".repeat(64), "Z".repeat(64)))
        assertFalse(entry.matches(BackupManagerEntry().name, key, key))
        assertTrue(entry.matches(entry.name, key, key))
        assertFalse(BackupManagerEntry.isBackup("some other account", key))
        assertFalse(BackupManagerEntry.isBackup(entry.name, "not a key"))
        assertTrue(BackupManagerEntry.isBackup("Multi Parcels Backup A09FA1BACDEF", key))
    }

    @Test fun registrationIsNotProofOfBackupEncryption() {
        val id = byteArrayOf(5, 6)
        val unsupported = BackupPasskeyRegistration.created(id, false)
        assertTrue(unsupported.needsAlternative)
        assertNull(unsupported.verificationId)
        val unknown = BackupPasskeyRegistration.created(id, null)
        assertTrue(unknown.needsAlternative)
        assertArrayEquals(id, unknown.verificationId)
        val ready = BackupPasskeyRegistration.created(id, true)
        assertFalse(ready.needsAlternative)
        assertArrayEquals(id, ready.verificationId)
        assertThrows(IllegalArgumentException::class.java) { BackupPasskeyRegistration.created(byteArrayOf(), true) }
        for (invalid in listOf(null, ByteArray(31), ByteArray(33))) {
            assertThrows(MissingBackupPrf::class.java) { BackupPasskeyRegistration.requireOutput(invalid) }
        }
        val output = ByteArray(32) { it.toByte() }
        assertArrayEquals(output, BackupPasskeyRegistration.requireOutput(output))
    }

    private val password = "Żółty rower i las 🌲"
    private val payload = """{"version":2}""".encodeToByteArray()

    @Test fun appleAndAndroidUseTheSameFormat() {
        val files = listOf(
            "\"MPB1.AQABAgMEBQYHCAkKCwwNDg8AAQIDBAUGBwgJCgtkDx3pJCtzaOMrV8+cuU15Nkr/VV0gWzuWuadvGA==\"" to password,
            "\"MPB1.AgABAgMEBQYHCAkKCwwNDg8AAQIDBAUGBwgJCgtcH7RyWNwR8ok29pFg9m7bsekRJilS1fmrvt3Z9g==\"" to "0123456789ABCDEF".repeat(4)
        )
        for ((file, input) in files) assertArrayEquals(payload, BackupCipher.open(file, input))
    }

    @Test fun passkeyAndOfflineRecoveryOpenTheSamePayload() {
        val file = "\"MPB1.AwABAgMEBQYHCAkKCwwNDg8ABHRlc3QAAQIDBAUGBwgJCgvRn2YBxvIaeVKmLGkvodJdceGHQOsOksPdywOoHrzMb46GW5aNn+o3u4r7qtclQWcBAgMEBQYHCAkKCwy4OBav8T6A+gmNrW0jt9UhNyHw6SE88dmmN5S4NQ==\""
        val (id, salt) = BackupCipher.passkeyRequest(file)
        val prf = ByteArray(32) { it.toByte() }
        val recovery = "0123456789ABCDEF".repeat(4)
        assertArrayEquals("test".encodeToByteArray(), id)
        assertArrayEquals(payload, BackupCipher.open(file, prf))
        assertArrayEquals(payload, BackupCipher.open(file, recovery))
        assertThrows(Exception::class.java) { BackupCipher.open(file, ByteArray(32)) }
        val key = BackupCipher.create(BackupCipher.Mode.RECOVERY, recovery, ByteArray(16) { it.toByte() })
        assertArrayEquals(salt, key.prfSalt)
        val protected = key.addingPasskey(id, prf)
        val next = BackupCipher.fromLocalKey(protected.localKey()).seal(payload)
        assertArrayEquals(payload, BackupCipher.open(next, recovery))
        assertArrayEquals(payload, BackupCipher.open(next, prf))
        assertThrows(Exception::class.java) { key.addingPasskey(id, ByteArray(0)) }
        assertThrows(Exception::class.java) { key.addingPasskey(ByteArray(1024), prf) }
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
