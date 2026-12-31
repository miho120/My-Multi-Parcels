package pl.homelabs.multiparcels

import java.util.UUID

/** Public, per-setup login name, unrelated to the recovery key. */
internal class BackupManagerEntry {
    val name = "Multi Parcels Backup " + UUID.randomUUID().toString().takeLast(12).uppercase()

    fun matches(id: String, value: String, expected: String): Boolean =
        name == id && isBackup(id, value) && value == expected

    companion object {
        private val account = Regex("Multi Parcels Backup [A-F0-9]{12}")
        private val key = Regex("[A-F0-9]{64}")
        fun isBackup(id: String, value: String) = account.matches(id) && key.matches(value)
    }
}
