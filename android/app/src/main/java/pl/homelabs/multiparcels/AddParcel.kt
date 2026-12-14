package pl.homelabs.multiparcels

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.delay

private val manualCarriers = listOf("inpost", "dpd", "dhl", "orlen", "gls", "pocztex", "ups", "fedex", "other")

@Composable
fun AddParcelDialog(vm: ParcelViewModel, onClose: () -> Unit) {
    var direction by rememberSaveable { mutableStateOf(vm.snapshot.optJSONObject("prefs")?.optString("direction") ?: "incoming") }
    var number by rememberSaveable { mutableStateOf("") }
    var name by rememberSaveable { mutableStateOf("") }
    var picked by rememberSaveable { mutableStateOf<String?>(null) }
    var profile by rememberSaveable { mutableStateOf("") }
    var sharedMessage by remember { mutableStateOf<String?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var candidates by remember { mutableStateOf(emptyList<String>()) }
    val carrier = picked ?: candidates.firstOrNull()
    val profiles = vm.snapshot.objects("profiles").filter { it.optBoolean("canUse", true) }
    val cleaned = number.filterNot { it.isWhitespace() || it in TRACKING_DASHES }
    val valid = validTrackingNumber(cleaned)
    LaunchedEffect(number) {
        error = null
        candidates = emptyList()
        if (cleaned.length < 4) return@LaunchedEffect
        val input = number
        delay(120)
        vm.send("detect", "number" to input) { result ->
            if (input == number) candidates = result.strings("candidates").filter { it in manualCarriers }
        }
    }
    fun submit() {
        if (vm.busy || !valid || carrier == null) return
        vm.send("addParcel", "carrier" to carrier, "number" to cleaned, "direction" to direction,
            "name" to name.trim(), "profileID" to profile.takeIf { it.isNotBlank() }, failed = { error = it }) { result ->
            onClose()
            vm.tab = 0
            result.optString("resultID").takeIf { it.isNotEmpty() }?.let {
                vm.selected = it
                vm.send("refreshParcel", "id" to it)
            }
        }
    }
    ParcelDialog(onClose) {
        val focus = LocalFocusManager.current
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            Row(Modifier.fillMaxWidth().heightIn(min = 60.dp).padding(horizontal = 8.dp),
                verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = onClose) { Icon(Icons.Default.Close, t("Anuluj", "Cancel")) }
                Text(t("Dodaj paczkę", "Add parcel"), Modifier.weight(1f).semantics { heading() },
                    style = MaterialTheme.typography.titleLarge)
                TextButton(onClick = ::submit, enabled = !vm.busy && valid && carrier != null,
                    modifier = Modifier.testTag("confirmAdd")) { Text(t("Dodaj", "Add")) }
            }
            DirectionTabs(direction) { direction = it }
            Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                error?.let { Text(it, Modifier.semantics { liveRegion = LiveRegionMode.Polite }, color = MaterialTheme.colorScheme.error) }
                OutlinedTextField(
                    value = number, onValueChange = { input ->
                        if (input.contains("mymultiparcels://share?d=", ignoreCase = true)) {
                            if (input.length <= 32768) {
                                focus.clearFocus()
                                sharedMessage = input
                            } else error = t("Udostępniona paczka jest za duża, żeby ją wczytać.", "Shared parcel too large.")
                        } else if (input.length <= 100) {
                            error = null
                            candidates = emptyList()
                            number = input
                        }
                    },
                    label = { Text(t("Numer przesyłki", "Tracking number")) },
                    trailingIcon = {
                        ScanLabelButton(
                            haptics = vm.settings.optBoolean("hapticsEnabled", true),
                            onError = { error = it },
                            onNumber = { scanned ->
                                error = null
                                if (number != scanned) {
                                    candidates = emptyList()
                                    number = scanned
                                }
                            }
                        )
                    },
                    textStyle = MaterialTheme.typography.bodyLarge.copy(fontFamily = FontFamily.Monospace),
                    modifier = Modifier.fillMaxWidth().testTag("trackingNumber"), singleLine = true,
                    isError = cleaned.isNotBlank() && !valid && cleaned.length >= 6,
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Characters,
                        autoCorrectEnabled = false, imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }),
                    supportingText = {
                        Text(if (cleaned.isNotBlank() && !valid && cleaned.length >= 6)
                            t("Podaj od 6 do 40 liter lub cyfr", "Enter 6 to 40 letters or digits")
                        else t("Wpisz numer — spróbuję rozpoznać przewoźnika.", "Enter a number to identify the carrier."))
                    }
                )
                Text(t("Przewoźnik", "Carrier"), Modifier.semantics { heading() }, style = MaterialTheme.typography.titleSmall)
                CarrierTiles(carrier, candidates) {
                    focus.clearFocus()
                    error = null
                    picked = it
                }
                if (carrier == "gls" || carrier == "other") Text(
                    t("Dla tej paczki nie ma dostępnego źródła statusu. Sprawdzisz ją na stronie przewoźnika.",
                        "There is no automatic tracking for this parcel. Check the carrier’s website."),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                OutlinedTextField(name, { name = it.take(160) }, Modifier.fillMaxWidth(), singleLine = true,
                    label = { Text(t("Nazwa, np. „Buty dla Ani” (opcjonalnie)", "Name, e.g. “Running shoes” (optional)")) },
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences, imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }))
                if (profiles.isNotEmpty()) ChipOptions(t("Numer telefonu", "Phone number"),
                    mapOf("" to t("Bez przypisania", "Unassigned")) + profiles.associate {
                        it.optString("id") to it.optString("displayName")
                    }, listOf(profile)) { profile = it }
                Button(onClick = ::submit, enabled = !vm.busy && valid && carrier != null, modifier = Modifier.fillMaxWidth()) {
                    Text(t("Dodaj paczkę", "Add parcel"))
                }
            }
        }
    }
    sharedMessage?.let { payload ->
        IncomingShare(vm, payload) { sharedMessage = null }
    }
}

@Composable
internal fun ParcelDialog(onClose: () -> Unit, content: @Composable () -> Unit) {
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        BoxWithConstraints(Modifier.fillMaxSize().safeDrawingPadding(), contentAlignment = Alignment.Center) {
            val large = maxWidth >= 600.dp && maxHeight >= 520.dp
            Surface(
                modifier = if (large) Modifier.width(560.dp).heightIn(max = maxHeight - 40.dp) else Modifier.fillMaxSize(),
                shape = if (large) RoundedCornerShape(24.dp) else RectangleShape,
                color = MaterialTheme.colorScheme.surface,
                content = content
            )
        }
    }
}

@Composable
internal fun CarrierTiles(carrier: String?, suggested: List<String>, onPick: (String) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val scale = LocalDensity.current.fontScale
    BoxWithConstraints(Modifier.fillMaxWidth().selectableGroup()) {
        val cols = if (scale >= 1.45f) 1 else ((maxWidth.value + 8) / (76 * scale.coerceAtLeast(1f) + 8))
            .toInt().coerceIn(1, 4)
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            manualCarriers.chunked(cols).forEach { row ->
                Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    row.forEach { id ->
                        val chosen = id == carrier
                        Surface(selected = chosen, onClick = { onPick(id) }, shape = RoundedCornerShape(14.dp),
                            color = if (chosen) colors.primaryContainer else colors.surfaceContainer,
                            contentColor = if (chosen) colors.onPrimaryContainer else colors.onSurface,
                            modifier = Modifier.weight(1f).fillMaxHeight().semantics { role = Role.RadioButton }
                                .testTag("carrier-$id"),
                            border = BorderStroke(if (chosen) 2.dp else 1.dp, if (chosen) colors.primary else colors.outlineVariant)) {
                            Box(Modifier.fillMaxWidth().heightIn(min = if (cols == 1) 60.dp else 82.dp)) {
                                if (cols == 1) {
                                    Row(Modifier.align(Alignment.CenterStart).padding(start = 16.dp, end = 38.dp,
                                        top = 10.dp, bottom = 10.dp), verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                                        CarrierIcon(id, 32.dp)
                                        Text(carrierName(id), style = MaterialTheme.typography.titleSmall)
                                    }
                                } else {
                                    Column(Modifier.align(Alignment.Center).padding(horizontal = 3.dp, vertical = 10.dp),
                                        horizontalAlignment = Alignment.CenterHorizontally,
                                        verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                        CarrierIcon(id, 30.dp)
                                        Text(carrierName(id), textAlign = TextAlign.Center,
                                            style = MaterialTheme.typography.labelSmall)
                                    }
                                }
                                val alignment = if (cols == 1) Alignment.CenterEnd else Alignment.TopEnd
                                if (chosen) Icon(Icons.Default.CheckCircle, null, tint = colors.primary,
                                    modifier = Modifier.align(alignment).padding(6.dp).size(16.dp))
                                else if (id in suggested) Box(Modifier.align(alignment).padding(10.dp)
                                    .size(7.dp).background(colors.primary, CircleShape))
                            }
                        }
                    }
                    repeat(cols - row.size) { Spacer(Modifier.weight(1f)) }
                }
            }
        }
    }
}
