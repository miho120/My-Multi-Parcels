package pl.homelabs.multiparcels

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect

private val credentials = mapOf(
    "DHL" to mapOf("dhlAPIKey" to "DHL API key"),
    "UPS" to mapOf("upsClientID" to "UPS Client ID", "upsClientSecret" to "UPS Client Secret"),
    "FedEx" to mapOf("fedexClientID" to "FedEx API Key", "fedexClientSecret" to "FedEx Secret Key")
)

@Composable
internal fun ApiKeysDialog(vm: ParcelViewModel, close: () -> Unit) {
    // The bridge only exposes configured flags. Never persist drafts in a saved state bundle.
    val fields = remember { mutableStateMapOf<String, String>() }
    val configured = vm.snapshot.optJSONObject("configuredKeys")
    val incomplete = credentials.filter { (carrier, entries) ->
        configured?.optBoolean(carrier.lowercase()) != true &&
            entries.keys.any { it in fields } && entries.keys.any { it !in fields }
    }
    var revealed by remember { mutableStateOf<String?>(null) }
    var clearing by remember { mutableStateOf<String?>(null) }
    var discarding by remember { mutableStateOf(false) }
    var saving by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    LifecycleResumeEffect(Unit) { onPauseOrDispose { revealed = null } }
    fun dismiss() {
        if (saving) return
        revealed = null
        if (fields.isEmpty()) close() else discarding = true
    }
    fun save(changes: Map<String, String>) {
        revealed = null
        saving = true
        vm.send("apiKeys", *changes.toList().toTypedArray(), failed = { saving = false; error = it }) {
            fields.clear()
            close()
            vm.message(t("Zapisano", "Saved"))
        }
    }

    AccountDialog(t("Śledzenie po numerze", "Track by number"), ::dismiss) {
        val focus = LocalFocusManager.current
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Text(t("Paczki DHL, UPS i FedEx dodane po numerze są sprawdzane bez kluczy: aplikacja czyta status z publicznej strony przewoźnika, gdy jest otwarta. Klucze to zapas — z nimi paczki są sprawdzane także w tle i wtedy, gdy strona przewoźnika nie odpowie.",
                "DHL, UPS and FedEx parcels added by number are checked without keys: the app reads the status from the carrier’s public website while it’s open. Keys are a backup: with them, parcels are also checked in the background and when the carrier’s website doesn’t respond."),
                style = MaterialTheme.typography.bodyMedium)
            Text(t("Pokazuj klucze tylko wtedy, gdy nikt inny nie widzi ekranu.", "Only reveal keys when no one else can see your screen."),
                style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            credentials.forEach { (carrier, entries) ->
                val stored = configured?.optBoolean(carrier.lowercase()) == true
                entries.forEach { (id, label) ->
                    val value = fields[id].orEmpty()
                    val visible = revealed == id
                    OutlinedTextField(value, { input ->
                        error = null
                        // Erasing a draft cancels the edit. Deleting saved credentials requires confirmation.
                        if (input.isBlank()) {
                            fields.remove(id)
                            revealed = null
                        } else fields[id] = input.trim()
                    }, Modifier.fillMaxWidth().testTag("key-$id").onFocusChanged {
                        if (!it.isFocused && revealed == id) revealed = null
                    }, enabled = !saving, singleLine = true,
                        isError = carrier in incomplete && value.isEmpty(),
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false,
                            imeAction = if (id == "fedexClientSecret") ImeAction.Done else ImeAction.Next),
                        keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }),
                        label = { Text(label) }, placeholder = { if (stored) Text("••••••") },
                        visualTransformation = if (visible) VisualTransformation.None else PasswordVisualTransformation(),
                        trailingIcon = {
                            val action = if (visible) t("Ukryj", "Hide") else t("Pokaż", "Show")
                            IconButton(enabled = !saving && value.isNotEmpty(), onClick = {
                                revealed = if (visible) null else id
                            }, modifier = Modifier.testTag("reveal-$id")) {
                                Icon(if (visible) Icons.Default.VisibilityOff else Icons.Default.Visibility, "$action · $label")
                            }
                        })
                }
                if (carrier in incomplete) AccountError(t("Wypełnij oba pola.", "Fill in both fields."))
                if (stored) TextButton(onClick = { revealed = null; clearing = carrier },
                    enabled = !saving && fields.isEmpty()) { Text(t("Wyczyść", "Clear") + " · " + carrier) }
            }
            error?.let { AccountError(it) }
            Button(onClick = { focus.clearFocus(); save(fields) }, enabled = !saving && fields.isNotEmpty() && incomplete.isEmpty(),
                modifier = Modifier.fillMaxWidth().testTag("saveKeys")) { Text(t("Zapisz", "Save")) }
        }
        if (discarding) AccountRemovalDialog(t("Odrzucić niezapisane zmiany?", "Discard unsaved changes?"),
            t("Klucze API", "API keys"), t("Odrzuć zmiany", "Discard changes"), { discarding = false }, close)
        clearing?.let { carrier ->
            AccountRemovalDialog(t("Wyczyść", "Clear"), t("Klucze API", "API keys") + " · " + carrier,
                t("Wyczyść", "Clear"), { clearing = null }) {
                save(credentials.getValue(carrier).mapValues { "" })
            }
        }
    }
}
