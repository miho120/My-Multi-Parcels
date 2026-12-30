package pl.homelabs.multiparcels

import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.SecureFlagPolicy
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal class BackupPrompt(val mode: BackupCipher.Mode, val file: String? = null)

private fun BackupCipher.Mode.label() = when (this) {
    BackupCipher.Mode.PASSWORD -> t("Hasło", "Password")
    BackupCipher.Mode.RECOVERY -> t("Klucz odzyskiwania", "Recovery key")
    BackupCipher.Mode.PASSKEY -> "Passkey"
}

private fun backupNotice() = t("Kopia systemowa i eksport obejmą sesje i klucze API. Zapis zastąpi poprzednią kopię.",
    "System backup and export will include sessions and API keys. Saving replaces the previous backup.")

private fun ParcelViewModel.offerSystemBackup() {
    val vm = this
    viewModelScope.launch {
        try {
            val text = withContext(Dispatchers.IO) { app.backups.read() }
            if (!vm.demo && vm.backupPrompt == null) vm.backupPrompt = BackupPrompt(BackupCipher.mode(text), text)
        } catch (cancelled: CancellationException) { throw cancelled }
        catch (_: Exception) { vm.message(t("Nie można odczytać pliku.", "Could not read the file.")) }
    }
}

@Composable
internal fun BackupSettings(vm: ParcelViewModel) {
    val activity = LocalActivity.current as? MainActivity
    val backups = vm.app.backups
    val mode by backups.mode.collectAsState()
    val available by backups.available.collectAsState()
    val failed by backups.failed.collectAsState()
    val scope = rememberCoroutineScope()
    var picking by remember { mutableStateOf(false) }
    var disabling by remember { mutableStateOf(false) }
    val title = t("Szyfrowana kopia kont", "Encrypted account backup")
    val disable = t("Wyłącz i usuń kopię", "Turn off and delete backup")
    Entry(title, BackupCipher.Mode.entries.find { it.name == mode }?.label() ?: t("Wyłączone", "Off")) { picking = true }
    Text(if (mode == null) t("Eksport bez szyfrowania zawiera tylko konfigurację.", "Unencrypted exports only contain settings.")
        else backupNotice(), Modifier.padding(horizontal = 16.dp), style = MaterialTheme.typography.bodyMedium)
    if (failed) Text(t("Nie udało się zaktualizować kopii. Wyeksportuj plik.", "Backup update failed. Export a file."),
        Modifier.padding(16.dp), color = MaterialTheme.colorScheme.error)
    if (available) Entry(t("Przywróć", "Restore") + " · Android") { vm.offerSystemBackup() }
    if (picking) AlertDialog(
        onDismissRequest = { picking = false },
        title = { Text(title) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                for (choice in BackupCipher.Mode.entries) {
                    TextButton(onClick = {
                        picking = false
                        activity?.verifyBackup { vm.backupPrompt = BackupPrompt(choice) }
                    }) { Text(choice.label()) }
                }
                if (mode != null || available) TextButton(onClick = { picking = false; disabling = true }) {
                    Text(disable, color = MaterialTheme.colorScheme.error)
                }
            }
        },
        confirmButton = { TextButton({ picking = false }) { Text(t("Anuluj", "Cancel")) } }
    )
    if (disabling) AlertDialog(
        onDismissRequest = { disabling = false },
        title = { Text(disable) },
        confirmButton = {
            TextButton(onClick = {
                disabling = false
                scope.launch {
                    try { vm.app.configureBackup(null) }
                    catch (cancelled: CancellationException) { throw cancelled }
                    catch (_: Exception) { vm.message(t("Błąd zapisu", "Save failed")) }
                }
            }) { Text(disable, color = MaterialTheme.colorScheme.error) }
        },
        dismissButton = { TextButton({ disabling = false }) { Text(t("Anuluj", "Cancel")) } }
    )
}

@Composable
internal fun BackupDialogs(vm: ParcelViewModel) {
    if (vm.locked || vm.demo || !vm.snapshot.has("settings")) return
    LaunchedEffect(vm.onboarding) {
        if (vm.onboarding && !vm.offeredBackup && vm.app.backups.available.value && vm.app.backups.mode.value == null) {
            vm.offeredBackup = true
            vm.offerSystemBackup()
        }
    }
    val prompt = vm.backupPrompt ?: return
    key(prompt) { BackupUnlockDialog(vm, prompt) }
}

@Composable
private fun BackupUnlockDialog(vm: ParcelViewModel, prompt: BackupPrompt) {
    val activity = LocalActivity.current as? MainActivity ?: return
    val scope = rememberCoroutineScope()
    val file = prompt.file
    val password = prompt.mode == BackupCipher.Mode.PASSWORD
    val passkey = prompt.mode == BackupCipher.Mode.PASSKEY
    // Intentionally not rememberSaveable. Do not send secrets to the saved-state bundle.
    val generated = remember { if (file == null && !password) BackupCipher.recoveryKey() else "" }
    var input by remember { mutableStateOf("") }
    var repeated by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    val valid = when {
        file != null -> input.isNotEmpty()
        password -> BackupCipher.validPassword(input) && input == repeated
        else -> input.filterNot { it.isWhitespace() || it == '-' }.uppercase() == generated
    }

    fun submit(usePasskey: Boolean) {
        if (busy) return
        busy = true
        error = null
        scope.launch {
            try {
                if (file != null) {
                    val bytes = if (usePasskey) BackupPasskey(activity).unlock(file)
                        else withContext(Dispatchers.Default) { BackupCipher.open(file, input) }
                    try {
                        val response = vm.app.execute("restoreDecrypted", "config" to bytes.decodeToString(throwOnInvalidSequence = true),
                            guard = { !vm.locked && !vm.demo })
                        check(!response.has("error") && !response.optBoolean("demo"))
                    } finally { bytes.fill(0) }
                    if (vm.onboarding) vm.finishOnboarding() else vm.send("refresh", "reason" to "appOpened")
                    vm.message(t("Odtworzono kopię. Wygasłe sesje wymagają logowania.", "Backup restored. Sign in again for expired sessions."))
                } else {
                    val key = withContext(Dispatchers.Default) {
                        BackupCipher.create(if (passkey) BackupCipher.Mode.RECOVERY else prompt.mode, input)
                    }
                    val cipher = if (passkey) BackupPasskey(activity).attach(key) else key
                    check(!vm.locked && !vm.demo)
                    vm.app.configureBackup(cipher)
                    vm.message(t("Zapisano", "Saved"))
                }
                input = ""
                repeated = ""
                vm.backupPrompt = null
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) {
                error = if (usePasskey || (file == null && passkey))
                    t("Passkey jest niedostępny. Użyj klucza odzyskiwania.", "Passkey unavailable. Use the recovery key.")
                else t("Nie można odblokować kopii. Sprawdź hasło lub klucz i plik.", "Cannot unlock the backup. Check your password or key and the file.")
            } finally { busy = false }
        }
    }

    AlertDialog(
        properties = DialogProperties(securePolicy = SecureFlagPolicy.SecureOn),
        onDismissRequest = { if (!busy) vm.backupPrompt = null },
        title = { Text(if (file == null) prompt.mode.label() else t("Odtworzyć zaszyfrowaną kopię?", "Restore encrypted backup?")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (file == null) {
                    Text(backupNotice())
                    if (password) Text(t("Minimum 15 znaków, w tym 5 różnych.", "At least 15 characters, including 5 different ones."))
                    else {
                        Text(t("Zapisz klucz poza telefonem i wpisz go ponownie. Bez niego możesz utracić dostęp do kopii.",
                            "Save this key outside your phone and enter it again. Without it you may lose access to the backup."))
                        SelectionContainer { Text(generated, fontFamily = FontFamily.Monospace) }
                    }
                } else if (passkey) {
                    Button(onClick = { submit(true) }, enabled = !busy) { Text("Passkey") }
                }
                OutlinedTextField(input, { if (it.length <= 1024) input = it }, singleLine = true, enabled = !busy,
                    label = { Text(if (password) BackupCipher.Mode.PASSWORD.label() else BackupCipher.Mode.RECOVERY.label()) },
                    visualTransformation = PasswordVisualTransformation(),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password))
                if (password && file == null) OutlinedTextField(repeated, { if (it.length <= 1024) repeated = it },
                    singleLine = true, enabled = !busy, label = { Text(t("Powtórz hasło", "Repeat password")) },
                    visualTransformation = PasswordVisualTransformation(),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password))
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
            }
        },
        confirmButton = {
            TextButton(onClick = { submit(false) }, enabled = valid && !busy) {
                Text(if (file == null) t("Zapisz", "Save") else t("Przywróć", "Restore"))
            }
        },
        dismissButton = { TextButton({ vm.backupPrompt = null }, enabled = !busy) { Text(t("Anuluj", "Cancel")) } }
    )
}
