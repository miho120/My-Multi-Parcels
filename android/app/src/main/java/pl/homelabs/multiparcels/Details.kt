@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class,
    androidx.compose.foundation.layout.ExperimentalLayoutApi::class)

package pl.homelabs.multiparcels

import android.Manifest
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.automirrored.filled.Undo
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.core.location.LocationCompat
import androidx.core.net.toUri
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.google.android.gms.location.CurrentLocationRequest
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import com.google.android.gms.tasks.CancellationTokenSource
import org.json.JSONObject

@Composable
internal fun ParcelDetails(vm: ParcelViewModel, parcel: JSONObject, close: () -> Unit) {
    val pending = parcel.optBoolean("isPickupPending")
    var actions by rememberSaveable { mutableStateOf(false) }
    var sharing by rememberSaveable(pending) { mutableStateOf(false) }
    var fullCode by rememberSaveable(pending) { mutableStateOf(false) }
    var locker by rememberSaveable(pending) { mutableStateOf(false) }
    val id = parcel.optString("id")
    val carrier = parcel.optString("carrier")
    val qr = parcel.optString("qr")
    val barcode = parcel.optString("barcode")
    val code = parcel.optString("code")
    val header = parcel.optString("codeLabel")
    val events = parcel.objects("timeline")
    val route = parcel.objects("route")
    ResolveRoutePlaces(vm, parcel)
    val color = MaterialTheme.colorScheme
    val manual = parcel.optBoolean("manual")
    LaunchedEffect(vm.snapshot.optString("activeLockerID")) {
        if (vm.snapshot.optString("activeLockerID") == id) locker = true
    }
    val context = LocalContext.current
    val page = parcel.optString("url")
    val courier = if (vm.demo || pending) null else parcel.dialNumber()
    val request = vm.courierRequest
    if (request?.id == id) {
        if (courier != null) CourierContactPrompt(vm, request, courier, parcel.optString("title"))
        else LaunchedEffect(request) {
            vm.courierRequest = null
            vm.message(t("Numer kuriera jest już niedostępny.", "The courier’s number is no longer available."))
        }
    }
    Column(Modifier.widthIn(max = 680.dp).fillMaxSize()) {
        Row(Modifier.fillMaxWidth().heightIn(min = 60.dp).padding(horizontal = 6.dp),
            verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = close) { Icon(Icons.AutoMirrored.Filled.ArrowBack, t("Wróć do listy", "Back to list")) }
            Text(t("Szczegóły", "Details"), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
            if (!pending) IconButton(onClick = { sharing = true }, modifier = Modifier.testTag("shareParcel")) {
                Icon(Icons.Default.Share, t("Udostępnij paczkę", "Share parcel"))
            }
            IconButton(onClick = { if (manual) vm.send("refreshParcel", "id" to id) else vm.send("refresh") }, enabled = !vm.busy) {
                Icon(Icons.Default.Refresh, t("Odśwież", "Refresh"))
            }
            IconButton(onClick = { actions = true }) { Icon(Icons.Default.MoreVert, t("Więcej", "More")) }
        }
        LazyColumn(Modifier.fillMaxWidth(), contentPadding = PaddingValues(start = 18.dp, end = 18.dp, bottom = 40.dp)) {
            item("info") { DetailHeading(vm, parcel) }
            if (courier != null) item("courier") {
                CourierContactRow(courier) { action -> vm.courierRequest = CourierRequest(id, action) }
            }
            if (pending) item("pickupPending") { ParcelMarkAction(vm, parcel, ParcelMark.Collection) }
            if (!pending) item("summary") {
                val hasPickupCard = code.isNotBlank() || qr.isNotBlank() || barcode.isNotBlank() || parcel.has("point") || parcel.has("address") ||
                    parcel.has("lat") || parcel.optBoolean("orlenLocker") || parcel.hasPocztexSMSAction ||
                    parcel.has("deadlineText") || parcel.has("estimatedPickupText") || parcel.has("compartmentLabel")
                if (hasPickupCard) {
                    PickupCard(parcel, vm, onExpand = { fullCode = true }, onOpen = { locker = true })
                } else parcel.optString("summary").takeIf { it.isNotBlank() }?.let {
                    Surface(color = color.surfaceContainer, shape = RoundedCornerShape(18.dp), modifier = Modifier.fillMaxWidth()) {
                        Row(Modifier.padding(18.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
                            verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Default.Schedule, null, tint = color.primary)
                            Text(it, style = MaterialTheme.typography.titleMedium)
                        }
                    }
                }
                // Door deliveries can have neither a pickup code nor a pickup point.
                if (!hasPickupCard) ParcelMarkAction(vm, parcel, ParcelMark.Collection)
                if (parcel.optBoolean("needsCarrierSite")) {
                    Text(t("Bez automatycznego śledzenia", "No automatic tracking"), Modifier.padding(top = 16.dp),
                        style = MaterialTheme.typography.titleSmall)
                    if (page.isNotBlank()) OutlinedButton(onClick = { openPage(context, page, vm) }) {
                        Text(t("Otwórz stronę przewoźnika", "Open carrier’s website"))
                    }
                }
            }
            if (route.isNotEmpty() && vm.settings.optBoolean("showMap", true)) item("route") {
                key(id) { RouteCard(route, vm.demo) { url -> openPage(context, url, vm) } }
            }
            if (events.isNotEmpty()) item("history") { SectionTitle(t("Historia", "History")) }
            itemsIndexed(events) { index, event ->
                TimelineEvent(event, index == 0, index == events.lastIndex)
            }
            item("facts") { SectionTitle(t("Szczegóły", "Details")) }
            itemsIndexed(parcel.objects("facts")) { index, fact ->
                if (index > 0) HorizontalDivider(color = color.outlineVariant)
                val label = fact.optString("label")
                val value = fact.optString("value")
                Row(Modifier.fillMaxWidth().heightIn(min = 52.dp)
                    .clickable(onClickLabel = t("Kopiuj", "Copy") + " " + label) { copyParcelValue(context, value) }
                    .padding(vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(label, style = MaterialTheme.typography.labelMedium, color = color.onSurfaceVariant)
                        Text(value, style = MaterialTheme.typography.bodyMedium)
                    }
                    Icon(Icons.Default.ContentCopy, null, Modifier.size(16.dp), tint = color.onSurfaceVariant)
                }
            }
            item("settings") {
                SectionTitle(t("Powiadomienia", "Notifications"))
                ChipOptions(t("Paczka", "Parcel"), mapOf("inherit" to t("Jak dla numeru", "As for number"),
                    "on" to t("Włączone", "On"), "off" to t("Wyłączone", "Off")),
                    listOf(parcel.optString("notifications", "inherit"))) {
                    vm.send("parcelNotifications", "id" to id, "notifications" to it)
                }
                val profiles = vm.snapshot.objects("profiles").filter { it.optBoolean("canUse", true) }
                if (manual && profiles.isNotEmpty()) {
                    Spacer(Modifier.height(12.dp))
                    ChipOptions(t("Numer telefonu", "Phone number"), mapOf("" to t("Bez przypisania", "Unassigned")) +
                        profiles.associate { it.optString("id") to it.optString("displayName") },
                        listOf(parcel.optString("profileID"))) {
                        vm.send("assign", "id" to id, "profileID" to it.takeIf { profile -> profile.isNotBlank() })
                    }
                }
                if (page.isNotBlank()) TextButton(onClick = { openPage(context, page, vm) }) {
                    Text(t("Śledzenie na stronie przewoźnika", "Track on carrier’s website"))
                }
                OutlinedButton(onClick = { actions = true }, modifier = Modifier.fillMaxWidth()) {
                    Text(t("Więcej", "More"))
                }
            }
        }
    }
    if (actions) ParcelActions(vm, parcel) { actions = false }
    if (pending) return
    if (sharing) ShareParcel(vm, parcel) { sharing = false }
    if (fullCode && (qr.isNotBlank() || code.isNotBlank() || barcode.isNotBlank())) {
        CodeScreen(qr, code, header, carrier, vm.boostBrightness, barcode) { fullCode = false }
    }
    if (locker) LockerDialog(vm, parcel) { locker = false }
}

@Composable
private fun SectionTitle(title: String) {
    Text(title, Modifier.padding(top = 24.dp, bottom = 12.dp).semantics { heading() },
        style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
}

@Composable
internal fun CourierContactRow(number: String, onAction: (CourierAction) -> Unit) {
    val smsLabel = t("Napisz SMS do kuriera", "Text courier")
    val sms: @Composable () -> Unit = {
        TextButton(onClick = { onAction(CourierAction.Sms) },
            modifier = Modifier.heightIn(min = 48.dp).testTag("smsCourier")) {
            Icon(Icons.Default.Sms, null, Modifier.size(18.dp))
            Spacer(Modifier.width(6.dp))
            Text("SMS", Modifier.clearAndSetSemantics { contentDescription = smsLabel })
        }
    }
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        if (maxWidth < 300.dp || LocalDensity.current.fontScale > 1.3f) {
            Column {
                CourierCallRow(number, Modifier.fillMaxWidth()) { onAction(CourierAction.Call) }
                sms()
            }
        } else {
            Row(verticalAlignment = Alignment.CenterVertically) {
                CourierCallRow(number, Modifier.weight(1f)) { onAction(CourierAction.Call) }
                sms()
            }
        }
    }
}

@Composable
private fun CourierCallRow(number: String, modifier: Modifier, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val digits = number.removePrefix("+48").chunked(3).joinToString(" ")
    Row(modifier.clip(RoundedCornerShape(12.dp))
        .clickable(role = Role.Button, onClick = onClick).testTag("callCourier")
        .heightIn(min = 48.dp).padding(horizontal = 12.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(Icons.Default.Phone, null, Modifier.size(18.dp), tint = colors.primary)
        FlowRow(Modifier.weight(1f), horizontalArrangement = Arrangement.SpaceBetween,
            verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(t("Zadzwoń do kuriera", "Call courier"), Modifier.padding(end = 12.dp),
                style = MaterialTheme.typography.labelLarge, color = colors.primary)
            Text(digits, Modifier.clearAndSetSemantics { contentDescription = spokenDigits(number) },
                style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
        }
    }
}

@Composable
private fun DetailHeading(vm: ParcelViewModel, parcel: JSONObject) {
    val context = LocalContext.current
    val number = parcel.optString("number")
    val carrier = parcel.optString("carrier")
    val color = MaterialTheme.colorScheme
    Row(Modifier.fillMaxWidth().padding(top = 10.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        CarrierIcon(carrier, 52.dp)
        Column(Modifier.weight(1f)) {
            Text(carrierName(carrier), style = MaterialTheme.typography.labelLarge, color = color.onSurfaceVariant)
            Text(parcel.optString("title"), Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineSmall,
                fontWeight = FontWeight.SemiBold)
        }
    }
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
        .clickable(onClickLabel = t("Kopiuj numer przesyłki", "Copy tracking number")) { copyParcelValue(context, number) },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(number.chunked(4).joinToString(" "), Modifier.weight(1f, fill = false)
            .clearAndSetSemantics { contentDescription = spokenDigits(number) },
            style = MaterialTheme.typography.bodyMedium, fontFamily = FontFamily.Monospace)
        Icon(Icons.Default.ContentCopy, null, Modifier.size(16.dp))
    }
    FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            StatusGlyph(parcel)
            Text(parcel.optString("statusText"), Modifier.testTag("detailStatus").semantics { liveRegion = LiveRegionMode.Polite },
                style = MaterialTheme.typography.titleSmall)
        }
        ParcelTags(parcel)
    }
    ParcelMarkAction(vm, parcel, ParcelMark.Problem)
    if (parcel.optBoolean("isPickupPending")) {
        Spacer(Modifier.height(14.dp))
        return
    }
    val stage = parcel.optInt("stage")
    Row(Modifier.fillMaxWidth().padding(top = 14.dp, bottom = 18.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        repeat(4) {
            Box(Modifier.weight(1f).height(5.dp)
                .background(if (it <= stage) color.primary else color.surfaceContainerHighest, CircleShape))
        }
    }
}

private enum class ParcelMark(val op: String, val argument: String, val field: String, val allowed: String) {
    Collection("pickedUp", "pickedUp", "isPickupPending", "canMarkPickedUp"),
    Problem("problemResolved", "resolved", "isProblemResolved", "canResolveProblem")
}

@Composable
private fun ParcelMarkAction(
    vm: ParcelViewModel, parcel: JSONObject, mark: ParcelMark, closeMenu: (() -> Unit)? = null,
    cardFooter: Boolean = false,
    haptics: HapticFeedback = LocalHapticFeedback.current
) {
    val undo = parcel.optBoolean(mark.field)
    if (!undo && !parcel.optBoolean(mark.allowed)) return
    val id = parcel.getString("id")
    if (mark == ParcelMark.Collection && vm.snapshot.optString("activeLockerID") == id) return
    val label = when (mark) {
        ParcelMark.Collection -> if (undo) t("Cofnij oznaczenie", "Undo collection") else t("Oznacz jako odebraną", "Mark as collected")
        ParcelMark.Problem -> if (undo) t("Cofnij rozwiązanie", "Undo resolution") else t("Problem rozwiązany", "Issue resolved")
    }
    val icon = if (undo) Icons.AutoMirrored.Filled.Undo else Icons.Default.CheckCircleOutline
    val change: () -> Unit = {
        vm.send(mark.op, "id" to id, mark.argument to !undo) { result ->
            val updated = result.objects("parcels").firstOrNull { it.optString("id") == id }
            if (updated != null && updated.optBoolean(mark.field) != undo) {
                if (vm.settings.optBoolean("hapticsEnabled", true)) haptics.performHapticFeedback(
                    if (Build.VERSION.SDK_INT >= 30) HapticFeedbackType.Confirm else HapticFeedbackType.LongPress
                )
                if (closeMenu != null && !undo) vm.message(updated.getString("statusText"))
            }
        }
        closeMenu?.invoke()
    }
    if (closeMenu != null) {
        ParcelAction(icon, label, enabled = !vm.busy, onClick = change)
        return
    }
    val button: @Composable () -> Unit = {
        TextButton(onClick = change, enabled = !vm.busy, modifier = Modifier.heightIn(min = 48.dp)) {
            Icon(icon, null, Modifier.size(18.dp))
            Spacer(Modifier.width(6.dp))
            Text(label)
        }
    }
    if (mark == ParcelMark.Collection && undo) {
        Surface(color = MaterialTheme.colorScheme.surfaceContainer, shape = RoundedCornerShape(18.dp)) {
            Column(Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 4.dp)) {
                Text(t("Czekamy na potwierdzenie odbioru od przewoźnika. Możesz cofnąć oznaczenie.",
                    "Waiting for the carrier to confirm collection. You can undo this mark."))
                button()
            }
        }
    } else if (cardFooter) {
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            button()
        }
    } else button()
}

private val JSONObject.hasPocztexSMSAction: Boolean
    get() = optBoolean("canImportPocztexSMS") || optBoolean("hasImportedPocztexSMS")

// Read plain text only on a deliberate paste. Never resolve a clipboard URI or keep the SMS in UI state.
private fun Context.pastedMessage(): String? = try {
    val clip = getSystemService(ClipboardManager::class.java)?.primaryClip
    clip?.takeIf { it.itemCount == 1 }?.getItemAt(0)?.text?.toString()
} catch (_: SecurityException) {
    null
}

@Composable
internal fun PocztexSMSAction(
    imported: Boolean, enabled: Boolean, readMessage: () -> String?,
    onPaste: (String) -> Unit, onError: (String) -> Unit, onRemove: () -> Unit
) {
    if (imported) {
        TextButton(onClick = onRemove, enabled = enabled, modifier = Modifier.testTag("pocztexRemoveSMS")) {
            Icon(Icons.Default.DeleteOutline, null, Modifier.size(18.dp))
            Spacer(Modifier.width(6.dp))
            Text(t("Usuń dane z SMS-a", "Remove SMS details"))
        }
    } else {
        FilledTonalButton(onClick = {
            val text = readMessage()
            if (text.isNullOrBlank()) {
                onError(t("Wklej cały SMS z kodem odbioru tej paczki.", "Paste the full SMS with the pickup code for this parcel."))
            } else onPaste(text)
        }, enabled = enabled, modifier = Modifier.fillMaxWidth().testTag("pocztexPasteSMS")) {
            Icon(Icons.Default.ContentPaste, null, Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Text(t("Wklej SMS z Pocztexu", "Paste Pocztex SMS"))
        }
    }
}

@Composable
internal fun PickupTime(parcel: JSONObject) {
    val time = parcel.optString("deadlineText").ifBlank {
        parcel.optString("estimatedPickupText").ifBlank { parcel.optString("timeText") }
    }
    if (time.isBlank()) return
    val colors = MaterialTheme.colorScheme
    val label = when {
        !parcel.has("deadlineText") -> parcel.optString("estimatedPickupLabel")
        parcel.optString("direction") == "outgoing" -> t("Odbiorca ma czas do", "Collect by")
        else -> t("Odbierz do", "Collect by")
    }
    Column(Modifier.fillMaxWidth()) {
        if (label.isNotBlank()) Text(label, style = MaterialTheme.typography.labelLarge, color = colors.onSurfaceVariant)
        Text(time, style = MaterialTheme.typography.titleMedium,
            color = if (parcel.optBoolean("urgent")) colors.error else colors.onSurface)
        Countdown(parcel)
    }
}

@Composable
private fun PickupCard(parcel: JSONObject, vm: ParcelViewModel, onExpand: () -> Unit, onOpen: () -> Unit) {
    val code = parcel.optString("code")
    val payload = parcel.optString("qr")
    val barcode = parcel.optString("barcode")
    val context = LocalContext.current
    val colors = MaterialTheme.colorScheme
    val point = parcel.optString("point")
    val address = parcel.optString("address")
    val footer = parcel.optBoolean("canMarkPickedUp") && vm.snapshot.optString("activeLockerID") != parcel.optString("id")
    Surface(Modifier.fillMaxWidth(), color = colors.surfaceContainer, shape = RoundedCornerShape(22.dp)) {
        Column(Modifier.fillMaxWidth().padding(start = 18.dp, end = 18.dp, top = 18.dp, bottom = if (footer) 4.dp else 18.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)) {
            parcel.optString("compartmentLabel").takeIf { it.isNotBlank() }?.let { CompartmentLabel(it) }
            if (code.isNotBlank() || payload.isNotBlank() || barcode.isNotBlank()) {
                BoxWithConstraints(Modifier.fillMaxWidth()) {
                    val scale = LocalDensity.current.fontScale
                    val large = code.isBlank() || maxWidth < (groupedCode(code).length * 20 * scale + 126).dp || scale > 1.16f
                    val digits: @Composable (Modifier) -> Unit = { mod ->
                        Column(mod) {
                            Text(parcel.optString("codeLabel"), color = colors.onSurfaceVariant, style = MaterialTheme.typography.labelLarge)
                            if (code.isNotBlank()) {
                                Text(groupedCode(code), Modifier.clearAndSetSemantics { contentDescription = spokenDigits(code) },
                                    style = MaterialTheme.typography.headlineLarge, fontFamily = FontFamily.Monospace,
                                    fontWeight = FontWeight.Bold)
                                TextButton(onClick = { copyParcelValue(context, code) }) {
                                    Icon(Icons.Default.ContentCopy, null, Modifier.size(18.dp))
                                    Spacer(Modifier.width(6.dp))
                                    Text(t("Kopiuj kod", "Copy code"))
                                }
                            }
                        }
                    }
                    val qr: @Composable () -> Unit = {
                        if (payload.isNotBlank()) ParcelQR(payload, Modifier.size(if (large) 144.dp else 110.dp)
                            .clip(RoundedCornerShape(12.dp))
                            .clickable(onClickLabel = t("Pokaż kod QR na pełnym ekranie", "Show QR code full screen"), onClick = onExpand))
                    }
                    if (large) Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
                        digits(Modifier)
                        qr()
                    } else Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        digits(Modifier.weight(1f))
                        qr()
                    }
                }
                if (barcode.isNotBlank()) {
                    ParcelBarcode(barcode, Modifier.align(Alignment.CenterHorizontally)
                        .widthIn(max = 260.dp).fillMaxWidth().aspectRatio(3.2f)
                        .clip(RoundedCornerShape(10.dp))
                        .clickable(onClickLabel = t("Pokaż kod", "Show code"), onClick = onExpand))
                }
                OutlinedButton(onClick = onExpand, modifier = Modifier.fillMaxWidth().testTag("pickupCode")) {
                    Icon(if (payload.isNotBlank()) Icons.Default.QrCode else Icons.Default.Fullscreen, null, Modifier.size(20.dp))
                    Spacer(Modifier.width(8.dp))
                    Text(t("Pokaż kod", "Show code"))
                }
            }
            if (parcel.optBoolean("orlenLocker")) OrlenQRAction(vm, parcel)
            if (parcel.hasPocztexSMSAction) {
                val id = parcel.getString("id")
                PocztexSMSAction(
                    imported = parcel.optBoolean("hasImportedPocztexSMS"), enabled = !vm.busy,
                    readMessage = { context.pastedMessage() },
                    onPaste = { vm.send("pocztexPickupSMS", "id" to id, "message" to it) },
                    onError = vm::message,
                    onRemove = { vm.send("pocztexPickupSMS", "id" to id, "remove" to true) }
                )
            }
            PickupTime(parcel)
            if (point.isNotBlank() || address.isNotBlank() || parcel.has("lat")) {
                HorizontalDivider(color = colors.outlineVariant)
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Icon(Icons.Default.Place, null, tint = colors.primary)
                    Column {
                        Text(point.ifBlank { t("Punkt odbioru", "Pickup point") }, style = MaterialTheme.typography.titleMedium)
                        if (address.isNotBlank()) Text(address, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                        if (parcel.has("hint")) Text(parcel.optString("hint"), style = MaterialTheme.typography.bodySmall)
                    }
                }
                FilledTonalButton(onClick = { navigate(context, parcel, vm) }, modifier = Modifier.fillMaxWidth()) {
                    Icon(Icons.Default.Directions, null, Modifier.size(18.dp))
                    Spacer(Modifier.width(8.dp))
                    Text(t("Nawiguj", "Directions"))
                }
            }
            if (parcel.optBoolean("canOpen")) Button(onClick = onOpen, enabled = !vm.busy, modifier = Modifier.fillMaxWidth()) {
                Icon(Icons.Default.LockOpen, null, Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text(t("Otwórz skrytkę", "Open compartment"))
            }
            if (parcel.optBoolean("orlenLocker")) OrlenPickup()
            if (footer) ParcelMarkAction(vm, parcel, ParcelMark.Collection, cardFooter = true)
        }
    }
}

@Composable
internal fun TimelineEvent(event: JSONObject, latest: Boolean, last: Boolean) {
    val colors = MaterialTheme.colorScheme
    val original = event.optString("original")
    val stamp = listOf("day", "time", "place").map { event.optString(it) }.filter { it.isNotBlank() }
    var expanded by rememberSaveable(original, stamp) { mutableStateOf(false) }
    val action = if (original.isBlank()) Modifier else Modifier.testTag("historyOriginal")
        .clickable(role = Role.Button, onClickLabel =
            if (expanded) t("Ukryj oryginał", "Hide original") else t("Pokaż oryginał", "Show original")
        ) { expanded = !expanded }.heightIn(min = 48.dp)
    Row(Modifier.fillMaxWidth().then(action).height(IntrinsicSize.Min).semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        val color = if (latest) colors.primary else colors.outline
        Box(Modifier.width(16.dp).fillMaxHeight().padding(top = 4.dp), contentAlignment = Alignment.TopCenter) {
            if (!last) Box(Modifier.width(2.dp).fillMaxHeight().background(colors.outlineVariant))
            Box(Modifier.size(12.dp).background(color, CircleShape))
        }
        Column(Modifier.weight(1f).padding(bottom = if (last) 0.dp else 18.dp)) {
            if (stamp.isNotEmpty()) Text(stamp.joinToString(" · "), style = MaterialTheme.typography.labelMedium,
                color = if (latest) colors.primary else colors.onSurfaceVariant)
            Text(event.optString("title"), style = if (latest) MaterialTheme.typography.titleSmall else MaterialTheme.typography.bodyMedium)
            val description = when (event.optString("summary")) {
                "received" -> t("Przesyłka dotarła do odbiorcy.", "The parcel reached the recipient.")
                "temporaryLocker" -> t("Sprawdź w powiadomieniu InPost, w którym automacie jest paczka.",
                    "Check your InPost notification for the parcel locker location.")
                "withCourier" -> t("Kurier ma już paczkę i jedzie do miejsca doręczenia.",
                    "The courier has your parcel and is on the way to the delivery address.")
                else -> event.optString("detail")
            }
            if (description.isNotBlank()) Text(description, style = MaterialTheme.typography.bodySmall,
                color = colors.onSurfaceVariant)
            if (expanded && original.isNotBlank()) Text(original, Modifier.padding(top = 8.dp),
                style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
        }
        if (original.isNotBlank()) Icon(
            if (expanded) Icons.Default.ExpandLess else Icons.Default.ExpandMore, null,
            Modifier.padding(top = 8.dp), tint = colors.onSurfaceVariant
        )
    }
}

private fun openPage(context: Context, url: String, vm: ParcelViewModel) {
    val uri = url.toUri()
    if (uri.scheme != "https" || uri.host.isNullOrBlank()) return
    runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, uri)) }
        .onFailure { vm.message(t("Nie można otworzyć strony.", "Can’t open this page.")) }
}

private fun navigate(context: Context, point: JSONObject, vm: ParcelViewModel) {
    val coords = if (point.has("lat") && point.has("lon")) {
        point.optDouble("lat").toString() + "," + point.optDouble("lon")
    } else null
    val place = coords ?: Uri.encode(point.optString("address").ifBlank { point.optString("point") })
    if (place.isBlank()) return
    val chosen = vm.navPackage
    val link = when (chosen) {
        "com.google.android.apps.maps" -> "google.navigation:q=$place"
        "com.waze" -> "waze://?" + (if (coords != null) "ll=$place" else "q=$place") + "&navigate=yes"
        else -> "geo:0,0?q=$place"
    }
    val intent = Intent(Intent.ACTION_VIEW, link.toUri())
    if (!chosen.isNullOrBlank()) intent.setPackage(chosen)
    fun chooseMap() {
        val geo = Intent(Intent.ACTION_VIEW, "geo:0,0?q=$place".toUri())
        context.startActivity(Intent.createChooser(geo, t("Nawiguj w aplikacji", "Navigate with")))
    }
    if (chosen.isNullOrBlank()) chooseMap()
    else runCatching { context.startActivity(intent) }.onFailure { chooseMap() }
}

@Composable
internal fun ParcelActions(vm: ParcelViewModel, parcel: JSONObject, close: () -> Unit) {
    val id = parcel.optString("id")
    val title = parcel.optString("title")
    val pending = parcel.optBoolean("isPickupPending")
    var edit by rememberSaveable(id, pending) { mutableStateOf("menu") }
    var name by rememberSaveable(id) { mutableStateOf(title) }
    val context = LocalContext.current
    // The host view still exists when confirmation arrives after the sheet has closed.
    val haptics = LocalHapticFeedback.current
    when (edit) {
        "share" -> if (!pending) ShareParcel(vm, parcel, close) else LaunchedEffect(id) { close() }
        "rename" -> AlertDialog(
            onDismissRequest = close,
            title = { Text(t("Zmień nazwę", "Rename")) },
            text = {
                OutlinedTextField(name, { name = it.take(160) }, singleLine = true,
                    label = { Text(t("Nazwa", "Name")) },
                    trailingIcon = {
                        if (name.isNotBlank()) IconButton(onClick = { name = "" }) {
                            Icon(Icons.Default.Clear, t("Wyczyść", "Clear"))
                        }
                    })
            },
            confirmButton = {
                TextButton(onClick = { vm.send("rename", "id" to id, "name" to name.trim()); close() }) {
                    Text(t("Zapisz", "Save"))
                }
            },
            dismissButton = { TextButton(onClick = close) { Text(t("Anuluj", "Cancel")) } }
        )
        "remove" -> AlertDialog(
            onDismissRequest = close,
            title = { Text(t("Usunąć paczkę z listy?", "Remove parcel from the list?")) },
            text = { Text(title + "\n" + parcel.optString("number")) },
            confirmButton = {
                TextButton(enabled = !vm.busy, onClick = {
                    vm.send("removeParcel", "id" to id) {
                        if (vm.selected == id) vm.selected = null
                        close()
                    }
                }) { Text(t("Usuń paczkę", "Remove parcel"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = close) { Text(t("Anuluj", "Cancel")) } }
        )
        else -> ModalBottomSheet(onDismissRequest = close, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
            val hidden = parcel.optBoolean("hidden")
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 8.dp, vertical = 12.dp)) {
                Text(title, Modifier.padding(horizontal = 16.dp, vertical = 8.dp).semantics { heading() },
                    style = MaterialTheme.typography.titleLarge)
                ParcelMarkAction(vm, parcel, ParcelMark.Collection, close, haptics = haptics)
                ParcelMarkAction(vm, parcel, ParcelMark.Problem, close, haptics = haptics)
                if (!pending) ParcelAction(Icons.Default.Share, t("Udostępnij paczkę", "Share parcel")) { edit = "share" }
                ParcelAction(Icons.Default.Edit, t("Zmień nazwę", "Rename")) { edit = "rename" }
                ParcelAction(if (hidden) Icons.Default.Visibility else Icons.Default.VisibilityOff,
                    if (hidden) t("Pokaż na liście", "Show in list") else t("Ukryj paczkę", "Hide parcel")) {
                    vm.send("hide", "id" to id, "hidden" to !hidden)
                    close()
                }
                ParcelAction(Icons.Default.ContentCopy, t("Kopiuj numer przesyłki", "Copy tracking number")) {
                    copyParcelValue(context, parcel.optString("number"))
                    close()
                }
                if (!pending && parcel.has("code")) ParcelAction(Icons.Default.Key,
                    if (parcel.optString("direction") == "outgoing") t("Kopiuj kod nadania", "Copy drop-off code")
                    else t("Kopiuj kod odbioru", "Copy pickup code")) {
                    copyParcelValue(context, parcel.optString("code"))
                    close()
                }
                if (!pending) ParcelAction(Icons.Default.Tag, t("Wyślij sam numer przesyłki", "Share just the tracking number")) {
                    shareParcelText(context, parcel.optString("number"))
                    close()
                }
                if (parcel.has("url")) ParcelAction(Icons.AutoMirrored.Filled.OpenInNew, t("Strona przewoźnika", "Carrier website")) {
                    openPage(context, parcel.optString("url"), vm)
                    close()
                }
                if (parcel.optBoolean("manual")) ParcelAction(Icons.Default.Delete, t("Usuń paczkę", "Remove parcel"),
                    MaterialTheme.colorScheme.error) { edit = "remove" }
            }
        }
    }
}

@Composable
private fun ParcelAction(
    icon: ImageVector, label: String, color: Color = MaterialTheme.colorScheme.onSurface,
    enabled: Boolean = true, onClick: () -> Unit
) {
    val tint = if (enabled) color else color.copy(alpha = 0.38f)
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).clickable(enabled = enabled, role = Role.Button, onClick = onClick)
        .padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Icon(icon, null, tint = tint)
        Text(label, color = tint)
    }
}

/**
 * The confirmation belongs to a single foreground attempt. Never automatically repeat
 * an opening request, including after a permission result or configuration change.
 */
@Composable
private fun LockerDialog(vm: ParcelViewModel, parcel: JSONObject, close: () -> Unit) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val id = parcel.optString("id")
    var phase by rememberSaveable(id) { mutableStateOf("ready") }
    var canReopen by rememberSaveable(id) { mutableStateOf(false) }
    var claimFormURL by rememberSaveable(id) { mutableStateOf("") }
    var note by rememberSaveable(id) { mutableStateOf("") }
    var denied by remember { mutableStateOf(false) }
    var locating by remember { mutableStateOf(false) }
    val token = remember(id) { CancellationTokenSource() }
    DisposableEffect(token) { onDispose { token.cancel() } }
    val fine = Manifest.permission.ACCESS_FINE_LOCATION
    val coarse = Manifest.permission.ACCESS_COARSE_LOCATION
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        denied = it[fine] != true
        note = if (denied) t("Aplikacja nie ma dostępu do lokalizacji, więc nie może sprawdzić, czy stoisz przy automacie.",
            "Allow precise location to confirm that you are at the locker.") else ""
    }
    val pending = vm.snapshot.optString("activeLockerID") == id
    val needsClose = pending || phase in setOf("open", "notClosed", "checkingClosed")
    val busy = locating || vm.busy || phase == "checkingClosed"
    val finished = phase == "finished"
    fun update(result: JSONObject) {
        val locker = result.optJSONObject("locker") ?: return
        phase = locker.optString("phase")
        canReopen = locker.optBoolean("canReopen")
        claimFormURL = locker.optString("claimFormURL")
        note = listOf("position", "name", "message").map { locker.optString(it) }
            .filter { it.isNotBlank() }.joinToString("\n")
    }
    LaunchedEffect(pending, phase) {
        if (!pending) return@LaunchedEffect
        while (true) {
            kotlinx.coroutines.delay(2_000)
            if (!vm.busy && !vm.locked && !locating && owner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) {
                vm.send("lockerStatus", "id" to id, failed = { phase = "notClosed"; note = it }, done = ::update)
            }
        }
    }
    fun openConfirmed(reopen: Boolean = false) {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            permission.launch(arrayOf(coarse, fine))
            return
        }
        if (vm.locked || vm.demo || vm.busy || !parcel.optBoolean("canOpen") || locating) return
        denied = false
        locating = true
        note = ""
        val request = CurrentLocationRequest.Builder().setPriority(Priority.PRIORITY_HIGH_ACCURACY)
            .setMaxUpdateAgeMillis(0).setDurationMillis(15_000).build()
        val invalid = t("Nie udało się potwierdzić pozycji przy automacie. Użyj kodu odbioru lub spróbuj ponownie.",
            "We couldn’t verify your location at the locker. Use the pickup code or try again.")
        try {
            LocationServices.getFusedLocationProviderClient(context).getCurrentLocation(request, token.token)
                .addOnCompleteListener { task ->
                    locating = false
                    val fix = if (task.isSuccessful) task.result else null
                    if (fix == null || token.token.isCancellationRequested ||
                        !owner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED) || vm.locked || vm.selected != id ||
                        LocationCompat.isMock(fix) || !fix.hasAccuracy() ||
                        SystemClock.elapsedRealtimeNanos() - fix.elapsedRealtimeNanos !in 0L..15_000_000_000L) {
                        note = invalid
                    } else {
                        // ParcelKit also verifies fix accuracy, age and distance to this specific locker.
                        vm.send(if (reopen) "reopenLocker" else "openLocker", "id" to id, "confirmed" to true, "lat" to fix.latitude,
                            "lon" to fix.longitude, "accuracy" to fix.accuracy.toDouble(), "date" to fix.time,
                            failed = { note = it }, done = ::update)
                    }
                }
        } catch (_: SecurityException) {
            locating = false
            note = invalid
        }
    }
    AlertDialog(
        onDismissRequest = { if (!busy && !needsClose) close() },
        title = { Text(when {
            finished -> t("Skrytka zamknięta", "Compartment closed")
            needsClose -> t("Skrytka otwarta", "Compartment open")
            else -> t("Otwórz skrytkę zdalnie", "Open compartment remotely")
        }) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()).semantics { liveRegion = LiveRegionMode.Polite },
                verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(listOf("point", "address").map { parcel.optString(it) }.filter { it.isNotBlank() }.joinToString(", "),
                    fontWeight = FontWeight.SemiBold)
                if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
                when {
                    locating -> Text(t("Ustalam Twoją pozycję…", "Checking your location…"))
                    finished -> Text(t("Gotowe — paczka odebrana, skrytka zamknięta.", "Done. Parcel collected and compartment closed."))
                    needsClose -> Text(t("Wyjmij paczkę, zamknij drzwiczki i potwierdź zamknięcie.",
                        "Take your parcel, close the door and confirm it is closed."))
                    else -> {
                        Text(t("Skrytka otworzy się od razu. Upewnij się, że stoisz przy tym automacie.",
                            "The door will open right away. Make sure you are at this locker."))
                        Text(t("Przycisk działa do %s od automatu. Aplikacja wysyła przewoźnikowi numer paczki i Twoją rzeczywistą pozycję — tym samym, nieoficjalnym połączeniem, z którego korzysta jego aplikacja. Gdyby coś poszło nie tak, wpisz kod odbioru na ekranie automatu.",
                            "You must be within %s of this locker. When you confirm, the app sends your tracking number and precise location to the carrier. If it fails, enter the pickup code on the locker.").format("100 m"))
                    }
                }
                if (note.isNotBlank()) Text(note)
                if (needsClose && canReopen && pending) {
                    OutlinedButton(onClick = { openConfirmed(reopen = true) }, enabled = !busy) {
                        Text(t("Otwórz ponownie", "Open again"))
                    }
                }
                if (denied) TextButton(onClick = {
                    context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, "package:${context.packageName}".toUri()))
                }) { Text(t("Otwórz ustawienia systemu", "Open system settings")) }
                if (finished && claimFormURL.isNotBlank()) {
                    key(id) {
                        ClaimFormLink(carrierName(parcel.optString("carrier"))) {
                            runCatching { openUri(context, claimFormURL) }.getOrDefault(false)
                        }
                    }
                }
            }
        },
        confirmButton = {
            TextButton(enabled = !busy, onClick = {
                when {
                    finished -> close()
                    needsClose -> vm.send("closeLocker", "id" to id, failed = { phase = "notClosed"; note = it }, done = ::update)
                    else -> openConfirmed()
                }
            }) { Text(when {
                finished -> t("Zamknij", "Close")
                needsClose -> t("Potwierdź zamknięcie", "Confirm closure")
                else -> t("Otwórz skrytkę", "Open compartment")
            }) }
        },
        dismissButton = {
            if (!finished && (!needsClose || phase == "notClosed"))
                TextButton(enabled = !busy, onClick = {
                    if (pending) vm.send("leaveLocker", "id" to id) { close() } else close()
                }) { Text(t("Anuluj", "Cancel")) }
        }
    )
}

@Composable
internal fun ClaimFormLink(carrier: String, openForm: () -> Boolean) {
    var confirming by remember(carrier) { mutableStateOf(false) }
    var openFailed by remember(carrier) { mutableStateOf(false) }
    val title = t("Zgłoś reklamację", "File a claim")
    TextButton(onClick = { confirming = true }, modifier = Modifier.heightIn(min = 48.dp)) {
        Icon(Icons.AutoMirrored.Filled.OpenInNew, null, Modifier.size(16.dp))
        Spacer(Modifier.width(6.dp))
        Text(title, style = MaterialTheme.typography.labelMedium)
    }
    if (openFailed) Text(t("Nie można otworzyć strony.", "Can’t open this page."),
        color = MaterialTheme.colorScheme.error)
    if (confirming) AlertDialog(
        onDismissRequest = { confirming = false },
        title = { Text(title) },
        text = {
            Text(carrier + "\n" + t(
                "Formularz reklamacji wypełnisz i wyślesz na stronie przewoźnika. Aplikacja nie przekaże danych paczki.",
                "You can complete and submit the claim on the carrier’s website. The app won’t share any parcel details."
            ), Modifier.verticalScroll(rememberScrollState()))
        },
        confirmButton = {
            TextButton(onClick = {
                confirming = false
                openFailed = !openForm()
            }) { Text(t("Otwórz stronę przewoźnika", "Open carrier’s website")) }
        },
        dismissButton = {
            TextButton(onClick = { confirming = false }) { Text(t("Anuluj", "Cancel")) }
        }
    )
}
