package pl.homelabs.multiparcels

import android.app.Activity
import androidx.credentials.CreatePasswordRequest
import androidx.credentials.CredentialManager
import androidx.credentials.GetCredentialRequest
import androidx.credentials.GetPasswordOption
import androidx.credentials.PasswordCredential

/** Explicit opt-in for standalone recovery keys. Never issue a passkey request here. */
internal interface BackupPasswordManager {
    suspend fun save(name: String, key: String)
    suspend fun pick(name: String?): PasswordCredential
}

internal class SystemBackupPasswordManager(private val activity: Activity) : BackupPasswordManager {
    private val manager = CredentialManager.create(activity)

    override suspend fun save(name: String, key: String) {
        manager.createCredential(activity, CreatePasswordRequest(id = name, password = key))
    }

    override suspend fun pick(name: String?): PasswordCredential {
        val option = GetPasswordOption(
            allowedUserIds = if (name != null) setOf(name) else emptySet(),
            isAutoSelectAllowed = false
        )
        return manager.getCredential(activity, GetCredentialRequest(listOf(option))).credential as PasswordCredential
    }
}
