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

internal enum class CourierAction { Call, Sms }
internal data class CourierRequest(val id: String, val action: CourierAction = CourierAction.Call)

internal fun JSONObject.courierIntent(id: String, confirmed: String, action: CourierAction): Intent? {
    if (optBoolean("demo") || id.isBlank()) return null
    val current = objects("parcels").firstOrNull { it.optString("id") == id }?.dialNumber()
    if (current == null || current != confirmed) return null
    return when (action) {
        CourierAction.Call -> Intent(Intent.ACTION_DIAL, Uri.fromParts("tel", current, null))
        CourierAction.Sms -> Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:$current"))
    }
}

@Composable
internal fun CourierContactPrompt(vm: ParcelViewModel, request: CourierRequest, number: String, title: String) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val originalNumber = remember(request) { number }
    if (number != originalNumber) {
        LaunchedEffect(request) {
            if (vm.courierRequest == request) {
                vm.courierRequest = null
                vm.message(t("Numer kuriera jest już niedostępny.", "The courier’s number is no longer available."))
            }
        }
        return
    }
    var checking by remember(request) { mutableStateOf(false) }
    var copyOnly by remember(request, number) { mutableStateOf(false) }
    val close = { vm.courierRequest = null }
    val label = when {
        copyOnly -> t("Kopiuj", "Copy")
        request.action == CourierAction.Sms -> t("Napisz SMS do kuriera", "Text courier")
        else -> t("Zadzwoń do kuriera", "Call courier")
    }
    AlertDialog(
        onDismissRequest = close,
        title = { Text(if (copyOnly || request.action == CourierAction.Sms) t("Telefon kuriera", "Courier’s phone")
            else t("Zadzwonić do kuriera?", "Call the courier?")) },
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
                // the notification payload, and never contact a different driver silently.
                vm.send("snapshot", failed = { checking = false; vm.message(it) }) {
                    checking = false
                    if (vm.locked || vm.onboarding || vm.courierRequest != request || vm.selected != request.id ||
                        vm.tab != 0 || !lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) return@send
                    val intent = vm.app.data.value.courierIntent(request.id, number, request.action)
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
