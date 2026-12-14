package pl.homelabs.multiparcels

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import org.json.JSONObject

// Only the shared engine supplies this field. Reject dial codes, pauses, and URI parameters.
private val canonical = Regex("""\+48[2-9][0-9]{8}""")

internal fun JSONObject.dialNumber(): String? = optString("courierDialNumber").takeIf {
    !optBoolean("isPickupPending") && canonical.matches(it) && !it.startsWith("+4870") && it.drop(3).toSet().size > 1
}

internal fun JSONObject.courierDialIntent(id: String, confirmed: String): Intent? {
    if (optBoolean("demo") || id.isBlank()) return null
    val current = objects("parcels").firstOrNull { it.optString("id") == id }?.dialNumber()
    if (current == null || current != confirmed) return null
    return Intent(Intent.ACTION_DIAL, Uri.fromParts("tel", current, null))
}

@Composable
internal fun CourierCallPrompt(vm: ParcelViewModel, id: String, number: String, title: String) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var checking by remember { mutableStateOf(false) }
    var copyOnly by remember(number) { mutableStateOf(false) }
    val close = { vm.courierRequestID = null }
    val label = if (copyOnly) t("Kopiuj", "Copy") else t("Zadzwoń do kuriera", "Call courier")
    AlertDialog(
        onDismissRequest = close,
        title = { Text(if (copyOnly) t("Telefon kuriera", "Courier’s phone") else t("Zadzwonić do kuriera?", "Call the courier?")) },
        text = {
            Column {
                Text(title, maxLines = 2)
                Text(number, Modifier.clearAndSetSemantics { contentDescription = spokenDigits(number) })
            }
        },
        confirmButton = {
            TextButton(modifier = Modifier.testTag("confirmCourier"), enabled = !checking, onClick = {
                checking = true
                // Re-evaluate the date and delivery state after any queued refresh. Never use
                // the notification payload, and never dial a new driver's number silently.
                vm.send("snapshot", failed = { checking = false; vm.message(it) }) {
                    checking = false
                    if (vm.locked || vm.onboarding || vm.courierRequestID != id || vm.selected != id ||
                        vm.tab != 0 || !lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) return@send
                    val intent = vm.app.data.value.courierDialIntent(id, number)
                    when {
                        intent == null -> {
                            close()
                            vm.message(t("Numer kuriera jest już niedostępny.", "The courier’s number is no longer available."))
                        }
                        copyOnly -> { copyParcelValue(context, number); close() }
                        runCatching { context.startActivity(intent) }.isSuccess -> close()
                        else -> copyOnly = true
                    }
                }
            }) { Text(label) }
        },
        dismissButton = { TextButton(onClick = close) { Text(t("Anuluj", "Cancel")) } }
    )
}
