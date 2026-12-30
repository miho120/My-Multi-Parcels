package pl.homelabs.multiparcels

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.security.KeyStore
import java.util.UUID
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.xmlpull.v1.XmlPullParser

@RunWith(AndroidJUnit4::class)
class EncryptedBackupTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    @Test fun onlyCiphertextCanTravelByCloudOrDeviceTransfer() {
        for (resource in listOf(R.xml.backup, R.xml.extraction)) {
            val scopes = mutableListOf<String>()
            var scope = ""
            context.resources.getXml(resource).use { xml ->
                while (xml.next() != XmlPullParser.END_DOCUMENT) {
                    if (xml.eventType != XmlPullParser.START_TAG) continue
                    when (xml.name) {
                        "full-backup-content", "cloud-backup", "device-transfer" -> scope = xml.name
                        "include" -> {
                            assertEquals("file", xml.getAttributeValue(null, "domain"))
                            assertEquals("encrypted-accounts.v1", xml.getAttributeValue(null, "path"))
                            scopes.add(scope)
                        }
                    }
                }
            }
            val expected = if (resource == R.xml.backup) listOf("full-backup-content")
                else listOf("cloud-backup", "device-transfer")
            assertEquals(expected, scopes)
        }
    }

    @Test fun platformProviderAndKeystoreRestoreAnAppleCompatibleDocument() {
        val password = "Żółty rower i las 🌲"
        val payload = """{"version":2}""".encodeToByteArray()
        val fixture = "\"MPB1.AQABAgMEBQYHCAkKCwwNDg8AAQIDBAUGBwgJCgtkDx3pJCtzaOMrV8+cuU15Nkr/VV0gWzuWuadvGA==\""
        assertArrayEquals(payload, BackupCipher.open(fixture, password))

        val alias = "test-backup-" + UUID.randomUUID()
        val file = File(context.noBackupFilesDir, alias)
        try {
            val recovery = BackupCipher.recoveryKey()
            val prf = ByteArray(32) { it.toByte() }
            val key = BackupCipher.create(BackupCipher.Mode.RECOVERY, recovery).addingPasskey(byteArrayOf(7), prf)
            PrivateState(file, alias).save(key.localKey())
            assertFalse(file.readText().contains(key.localKey()))
            val saved = requireNotNull(PrivateState(file, alias).read())
            val document = BackupCipher.fromLocalKey(saved).seal(payload)
            assertArrayEquals(payload, BackupCipher.open(document, prf))
            assertArrayEquals(payload, BackupCipher.open(document, recovery))
        } finally {
            android.util.AtomicFile(file).delete()
            KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.deleteEntry(alias)
        }
    }
}
