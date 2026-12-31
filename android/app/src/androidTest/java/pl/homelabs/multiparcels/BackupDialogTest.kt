package pl.homelabs.multiparcels

import android.os.Build
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class BackupDialogTest {
    @get:Rule val ui = createComposeRule()

    @Test fun passkeyComesFirstAndSavingRequiresAnExplicitConfirmation() {
        val prompt = BackupPrompt(BackupCipher.Mode.PASSKEY)
        val testKey = BackupCipher.create(BackupCipher.Mode.RECOVERY, prompt.generated)
            .addingPasskey(byteArrayOf(7), ByteArray(32) { it.toByte() })
        val calls = mutableListOf<Boolean>()
        ui.setContent {
            MaterialTheme {
                BackupUnlockDialog(prompt, replacing = false, onDismiss = {}) { _, passkey ->
                    calls.add(passkey)
                    if (passkey) prompt.prepared = testKey
                }
            }
        }
        ui.onNodeWithTag("recoveryShow").assertDoesNotExist()
        ui.onNodeWithTag("backupSecret").assertDoesNotExist()
        ui.onNodeWithTag("backupSubmit").assertIsEnabled().performScrollTo().performClick()
        ui.onNodeWithTag("backupSubmit").assertIsNotEnabled()
        ui.onNodeWithTag("backupSecret").assertDoesNotExist()
        ui.onNodeWithTag("recoveryConfirmation").assertIsNotEnabled()
        val copy = ui.onNodeWithTag("recoveryCopy")
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            copy.assertDoesNotExist()
        } else {
            copy.assertIsEnabled()
        }
        ui.onNodeWithTag("recoveryShow").performScrollTo().performClick()
        ui.onNodeWithTag("recoveryConfirmation").assertIsEnabled().performScrollTo().performClick()
        ui.runOnIdle { assertEquals(listOf(true), calls) }
        ui.onNodeWithTag("backupSubmit").assertIsEnabled().performScrollTo().performClick()
        ui.runOnIdle { assertEquals(listOf(true, false), calls) }
    }

    @Test fun missingPrfKeepsSetupPendingAndOffersExplicitRecovery() {
        val prompt = BackupPrompt(BackupCipher.Mode.PASSKEY)
        val id = byteArrayOf(3, 5)
        var verifications = 0
        ui.setContent {
            MaterialTheme {
                BackupUnlockDialog(prompt, replacing = true, onDismiss = {}) { _, passkey ->
                    assertTrue(passkey)
                    if (prompt.registration == null) {
                        prompt.registration = BackupPasskeyRegistration.created(id, null)
                    } else {
                        assertArrayEquals(id, prompt.registration?.verificationId)
                        verifications++
                        throw MissingBackupPrf()
                    }
                }
            }
        }
        ui.onNodeWithTag("backupSubmit").performScrollTo().performClick()
        ui.onNodeWithTag("backupPrfNotice").assertExists()
        ui.onNodeWithTag("recoveryShow").assertDoesNotExist()
        ui.onNodeWithTag("backupSubmit").performScrollTo().performClick()
        ui.runOnIdle {
            assertEquals(1, verifications)
            assertNull(prompt.registration?.verificationId)
            assertNull(prompt.prepared)
        }
        ui.onNodeWithTag("backupAlternative").performScrollTo().performClick()
        ui.onNodeWithTag("recoveryShow").assertExists()
        ui.onNodeWithTag("backupSubmit").assertIsNotEnabled()
        ui.onNodeWithTag("recoveryConfirmation").assertIsNotEnabled()
    }

    @Test fun restoreDoesNotShowAnEmptyKeyFieldAlongsidePasskey() {
        val prompt = BackupPrompt(BackupCipher.Mode.PASSKEY, "fixture")
        ui.setContent {
            MaterialTheme {
                BackupUnlockDialog(prompt, replacing = false, onDismiss = {}) { _, _ -> fail() }
            }
        }
        ui.onNodeWithTag("backupSecret").assertDoesNotExist()
        ui.onNodeWithTag("backupSubmit").assertIsEnabled()
        ui.onNodeWithTag("backupAlternative").performScrollTo().performClick()
        ui.onNodeWithTag("backupSecret").assertExists()
        ui.onNodeWithTag("backupSubmit").assertIsNotEnabled()
        ui.onNodeWithTag("backupAlternative").performScrollTo().performClick()
        ui.onNodeWithTag("backupSecret").assertDoesNotExist()
        ui.onNodeWithTag("backupSubmit").assertIsEnabled()
    }
}
