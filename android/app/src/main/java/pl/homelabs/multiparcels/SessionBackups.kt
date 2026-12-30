package pl.homelabs.multiparcels

import android.util.AtomicFile
import kotlinx.coroutines.flow.MutableStateFlow
import org.json.JSONObject
import java.io.File

/**
 * Only this encrypted document is eligible for Auto Backup. The writer key
 * stays in noBackupFilesDir, wrapped by Android Keystore. All writes are
 * serialized with state mutations by ParcelApplication.gate.
 */
internal class SessionBackups(private val app: ParcelApplication) {
    private val keyFile = File(app.noBackupFilesDir, "backup-writer.v1")
    private val wrapped = PrivateState(keyFile, "parcel-backups-v1")
    private val file = AtomicFile(File(app.filesDir, "encrypted-accounts.v1"))
    private val marker = "backup.writer"
    val mode = MutableStateFlow(app.prefs.getString(marker, null))
    val failed = MutableStateFlow(false)
    val available = MutableStateFlow(file.baseFile.exists())

    fun read(): String {
        require(file.baseFile.length() in 1L..BackupCipher.MAX_BYTES.toLong())
        return file.readFully().decodeToString(throwOnInvalidSequence = true).also { BackupCipher.mode(it) }
    }

    private fun current(): BackupCipher {
        val key = BackupCipher.fromLocalKey(checkNotNull(wrapped.read()))
        check(key.mode.name == mode.value)
        return key
    }

    private fun write(text: String) {
        val output = file.startWrite()
        try {
            output.write(text.encodeToByteArray())
            file.finishWrite(output)
        } catch (e: Exception) {
            file.failWrite(output)
            throw e
        }
        check(read() == text)
        available.value = true
        failed.value = false
    }

    fun enable(key: BackupCipher) {
        val document = encrypt(key)
        val old = wrapped.read()
        val previous = mode.value
        try {
            wrapped.save(key.localKey())
            check(wrapped.read() == key.localKey())
            check(app.prefs.edit().putString(marker, key.mode.name).commit())
            mode.value = key.mode.name
            write(document)
        } catch (e: Exception) {
            if (old == null) AtomicFile(keyFile).delete() else wrapped.save(old)
            app.prefs.edit().putString(marker, previous).apply()
            mode.value = previous
            throw e
        }
    }

    fun disable() {
        file.delete()
        check(!file.baseFile.exists())
        AtomicFile(keyFile).delete()
        app.prefs.edit().remove(marker).apply()
        mode.value = null
        available.value = false
        failed.value = false
    }

    fun update() {
        if (mode.value == null) return
        try { write(export()) } catch (_: Exception) { failed.value = true }
    }

    fun export(): String = encrypt(current())

    private fun encrypt(key: BackupCipher): String {
        // This special bridge operation returns only an in-memory payload.
        // Never publish it through the view model or Android work data.
        val result = NativeBridge.request("""{"op":"exportForEncryption"}""".encodeToByteArray())
        val plain = try { JSONObject(result.decodeToString()).getString("config").encodeToByteArray() }
            finally { result.fill(0) }
        return try { key.seal(plain) } finally { plain.fill(0) }
    }
}
