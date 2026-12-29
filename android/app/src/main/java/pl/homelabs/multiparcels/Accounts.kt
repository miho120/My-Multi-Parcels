package pl.homelabs.multiparcels

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.PhoneAndroid
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.SecureFlagPolicy
import androidx.core.graphics.toColorInt
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import org.json.JSONObject

private val profileColors = listOf(
    "#0A84FF", "#FF9F0A", "#30D158", "#BF5AF2", "#FF375F", "#64D2FF", "#FFD60A", "#AC8E68"
)

private fun colorName(hex: String) = when (hex) {
    "#0A84FF" -> t("Niebieski", "Blue")
    "#FF9F0A" -> t("Pomarańczowy", "Orange")
    "#30D158" -> t("Zielony", "Green")
    "#BF5AF2" -> t("Fioletowy", "Purple")
    "#FF375F" -> t("Różowy", "Pink")
    "#64D2FF" -> t("Błękitny", "Light blue")
    "#FFD60A" -> t("Żółty", "Yellow")
    else -> t("Brązowy", "Brown")
}

private fun String.markerColor(): Color = runCatching { Color(toColorInt()) }.getOrDefault(Color.Gray)

internal fun JSONObject.formattedPhone() = optString("phone").chunked(3).joinToString(" ")

@Composable
fun AccountsScreen(vm: ParcelViewModel) {
    val progress by vm.app.refreshProgress.collectAsStateWithLifecycle(initialValue = null)
    val profiles = vm.snapshot.objects("profiles")
    val accounts = vm.snapshot.objects("accounts").groupBy { it.optString("profileID") }
    val needsPro = !vm.snapshot.optBoolean("canAddProfile", profiles.isEmpty())
    val singleColumn = profiles.size <= 1 || LocalDensity.current.fontScale >= 1.4f
    var editor by rememberSaveable { mutableStateOf<String?>(null) }
    var connecting by rememberSaveable { mutableStateOf<String?>(null) }
    val add = { if (needsPro) vm.pro() else editor = "" }

    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        LazyVerticalGrid(
            columns = if (singleColumn) GridCells.Fixed(1) else GridCells.Adaptive(376.dp),
            modifier = Modifier.widthIn(max = if (singleColumn) 640.dp else 1060.dp)
                .fillMaxSize().testTag("profiles"),
            horizontalArrangement = Arrangement.spacedBy(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 36.dp)
        ) {
            item(span = { GridItemSpan(maxLineSpan) }) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(t("Konta", "Accounts"), Modifier.weight(1f).semantics { heading() },
                        style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.SemiBold)
                    if (profiles.isNotEmpty()) {
                        val label = t("Dodaj numer", "Add number") + if (needsPro) " Pro" else ""
                        FilledTonalButton(
                            onClick = add, modifier = Modifier.heightIn(min = 48.dp)
                                .testTag("addProfile").semantics { contentDescription = label },
                            contentPadding = PaddingValues(horizontal = 14.dp)
                        ) {
                            Icon(Icons.Rounded.Add, null)
                            if (needsPro) {
                                Spacer(Modifier.width(6.dp))
                                AccountProLabel()
                            }
                        }
                    }
                }
            }
            if (profiles.isEmpty()) {
                item(span = { GridItemSpan(maxLineSpan) }) {
                    Box(Modifier.fillMaxWidth().padding(top = 40.dp), contentAlignment = Alignment.Center) {
                        Column(Modifier.widthIn(max = 440.dp).padding(horizontal = 12.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(16.dp)) {
                            Icon(Icons.Rounded.PhoneAndroid, null,
                                Modifier.background(MaterialTheme.colorScheme.primaryContainer, CircleShape)
                                    .padding(18.dp).size(36.dp),
                                tint = MaterialTheme.colorScheme.onPrimaryContainer)
                            Text(t("Dodaj numer telefonu", "Add phone number"),
                                style = MaterialTheme.typography.headlineSmall, textAlign = TextAlign.Center)
                            Text(t("Każdy numer (np. prywatny i firmowy) dostaje własną nazwę i kolor. Potem logujesz się nim do przewoźników, a paczki z obu numerów trafiają na jedną listę.",
                                "Give each number a name and a colour. Connect your carrier accounts to see parcels from all your numbers in one list."),
                                color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
                            Button(onClick = add, modifier = Modifier.heightIn(min = 48.dp).testTag("addProfile")) {
                                Icon(Icons.Rounded.Add, null)
                                Spacer(Modifier.width(8.dp))
                                Text(t("Dodaj numer", "Add number"))
                            }
                        }
                    }
                }
            }
            items(profiles, key = { it.getString("id") }) { profile ->
                val id = profile.getString("id")
                val integrations = accounts[id].orEmpty()
                Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.TopCenter) {
                    ProfileCard(
                        vm, profile, integrations, progress?.activeAccounts.orEmpty(),
                        edit = { editor = id }, connect = {
                            if (profile.optBoolean("canAddIntegration")) connecting = id else vm.pro()
                        }
                    )
                }
            }
            if (profiles.isNotEmpty()) {
                item(span = { GridItemSpan(maxLineSpan) }) {
                    Text(t("UPS, FedEx i inni przewoźnicy bez logowania: dodaj paczkę ręcznie po numerze przesyłki w zakładce „Paczki”.",
                        "For UPS, FedEx and other carriers without login, enter the tracking number under Parcels."),
                        Modifier.padding(horizontal = 8.dp), color = MaterialTheme.colorScheme.onSurfaceVariant,
                        style = MaterialTheme.typography.bodyMedium)
                }
            }
        }
    }
    editor?.let { id ->
        if (id.isEmpty()) ProfileEditor(vm) { editor = null }
        else profiles.firstOrNull { it.optString("id") == id }?.let {
            EditProfileDialog(vm, it) { editor = null }
        }
    }
    connecting?.let { id ->
        profiles.firstOrNull { it.optString("id") == id }?.let {
            CarrierPicker(vm, it) { connecting = null }
        }
    }
}

@Composable
private fun ProfileCard(
    vm: ParcelViewModel, profile: JSONObject, integrations: List<JSONObject>,
    activeAccounts: Set<String>,
    edit: () -> Unit, connect: () -> Unit
) {
    val id = profile.getString("id")
    val alias = profile.optString("alias")
    val phone = profile.formattedPhone()
    val displayName = alias.ifBlank { phone }
    val visible = profile.optBoolean("isEnabled")
    val canAdd = profile.optBoolean("canAddIntegration")
    val colors = MaterialTheme.colorScheme
    Surface(color = colors.surfaceContainerLow, shape = RoundedCornerShape(24.dp)) {
        Column(Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
            Row(Modifier.fillMaxWidth().padding(start = 12.dp, end = 16.dp),
                verticalAlignment = Alignment.CenterVertically) {
                val editLabel = t("Edycja numeru", "Edit number")
                Row(Modifier.weight(1f).clip(RoundedCornerShape(16.dp))
                    .clickable(onClickLabel = editLabel, role = Role.Button, onClick = edit)
                    .padding(start = 6.dp, end = 10.dp, top = 10.dp, bottom = 10.dp)
                    .heightIn(min = 48.dp).semantics(mergeDescendants = true) { heading() },
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(12.dp).background(profile.optString("colorHex").markerColor(), CircleShape))
                    Column {
                        if (alias.isNotBlank()) Text(alias, style = MaterialTheme.typography.titleLarge,
                            fontWeight = FontWeight.SemiBold)
                        PhoneLabel(profile, prominent = alias.isBlank())
                    }
                }
                val switchLabel = t("Pokazuj na liście", "Show in list") + " · " + displayName
                Switch(checked = visible, onCheckedChange = {
                    vm.send("enableProfile", "id" to id, "enabled" to it)
                }, modifier = Modifier.semantics { contentDescription = switchLabel })
            }
            integrations.forEach { account ->
                IntegrationRow(vm, profile, account, account.getString("id") in activeAccounts)
            }
            if (availableCarriers(integrations).isNotEmpty()) {
                val title = if (integrations.isEmpty()) t("Zaloguj do przewoźnika", "Log in to carrier")
                    else t("Dodaj przewoźnika", "Add carrier")
                TextButton(onClick = connect,
                    modifier = Modifier.padding(horizontal = 8.dp).fillMaxWidth().heightIn(min = 52.dp)
                        .testTag("connectCarrier-$id"),
                    contentPadding = PaddingValues(horizontal = 10.dp, vertical = 10.dp)
                ) {
                    Icon(Icons.Rounded.Add, null, Modifier.width(36.dp))
                    Spacer(Modifier.width(12.dp))
                    Text(title, Modifier.weight(1f))
                    if (!canAdd) AccountProLabel()
                }
            }
        }
    }
}

@Composable
internal fun PhoneLabel(profile: JSONObject, prominent: Boolean) {
    val phone = profile.formattedPhone()
    Text(phone, Modifier.semantics { contentDescription = phone.filter(Char::isDigit).toList().joinToString(" ") },
        style = if (prominent) MaterialTheme.typography.titleLarge else MaterialTheme.typography.bodyMedium,
        color = if (prominent) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant,
        fontFamily = FontFamily.Monospace)
}

@Composable
private fun AccountProLabel() {
    Surface(shape = RoundedCornerShape(6.dp), color = MaterialTheme.colorScheme.primary) {
        Text("PRO", Modifier.padding(horizontal = 6.dp, vertical = 2.dp),
            style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.Bold)
    }
}

@Composable
private fun IntegrationRow(vm: ParcelViewModel, profile: JSONObject, account: JSONObject, checking: Boolean) {
    val id = account.getString("id")
    val carrier = account.getString("carrier")
    val name = carrierName(carrier)
    val profileName = profile.optString("displayName")
    val allowed = account.optBoolean("canUse")
    val enabled = account.optBoolean("isEnabled")
    val needsLogin = account.optString("state") == "needsLogin"
    val error = account.optString("lastError")
    val large = LocalDensity.current.fontScale >= 1.4f
    val status = if (checking) t("Sprawdzam paczki…", "Checking parcels…") else account.optString("statusText")
    var login by remember(id) { mutableStateOf(false) }
    var menu by remember(id) { mutableStateOf(false) }
    var deleting by remember(id) { mutableStateOf(false) }
    val colors = MaterialTheme.colorScheme

    Column(Modifier.fillMaxWidth().padding(horizontal = 8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            val more = t("Więcej", "More")
            Row(Modifier.weight(1f).clip(RoundedCornerShape(14.dp))
                .clickable(role = Role.Button, onClickLabel = more) { menu = true }
                .semantics(mergeDescendants = true) { contentDescription = "$name · $profileName · $status" }
                .heightIn(min = 64.dp).padding(horizontal = 10.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                if (!large) CarrierIcon(carrier, 36.dp)
                Column(Modifier.weight(1f)) {
                    Text(name, style = MaterialTheme.typography.titleMedium)
                    Text(status, style = MaterialTheme.typography.bodySmall, color =
                        if (checking) colors.primary
                        else if (allowed && enabled && (needsLogin || error.isNotBlank())) colors.error
                        else colors.onSurfaceVariant)
                }
                if (checking) CircularProgressIndicator(
                    modifier = Modifier.size(18.dp).clearAndSetSemantics {}, strokeWidth = 2.dp
                )
                Box {
                    Icon(Icons.Rounded.MoreVert, null, tint = colors.onSurfaceVariant)
                    DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                        if (allowed) {
                            DropdownMenuItem(text = { Text(t("Sprawdź teraz", "Check now")) }, enabled = !checking,
                                onClick = { menu = false; vm.send("refreshAccount", "id" to id) })
                            DropdownMenuItem(text = { Text(t("Zaloguj ponownie", "Log in again")) },
                                onClick = { menu = false; login = true })
                            DropdownMenuItem(text = { Text(if (enabled)
                                t("Wstrzymaj sprawdzanie", "Pause checking") else t("Wznów sprawdzanie", "Resume checking")) },
                                onClick = {
                                    menu = false
                                    vm.send("enableAccount", "id" to id, "enabled" to !enabled)
                                })
                        } else {
                            DropdownMenuItem(text = { Text("Multi Parcels Pro") },
                                onClick = { menu = false; vm.pro() })
                        }
                        HorizontalDivider()
                        DropdownMenuItem(text = { Text(t("Wyloguj i usuń konto", "Log out and remove account"), color = colors.error) },
                            onClick = { menu = false; deleting = true })
                    }
                }
            }
            if (!allowed) {
                TextButton(onClick = { vm.pro() }, modifier = Modifier.heightIn(min = 48.dp)
                    .semantics { contentDescription = "Pro · $name · $profileName" }) { AccountProLabel() }
            } else if (!checking && needsLogin && !large) {
                LoginButton(name, profileName) { login = true }
            }
        }
        if (!checking && needsLogin && allowed && large) LoginButton(name, profileName) { login = true }
    }
    if (login) CarrierLogin(vm, profile, carrier, id) { login = false }
    if (deleting) AccountRemovalDialog(t("Wyloguj i usuń konto", "Log out and remove account"),
        "$name · $profileName", t("Wyloguj", "Log out"), { deleting = false }) {
        vm.send("removeAccount", "id" to id)
    }
}

@Composable
private fun LoginButton(carrier: String, profile: String, action: () -> Unit) {
    val label = t("Zaloguj", "Log in")
    FilledTonalButton(onClick = action, modifier = Modifier.heightIn(min = 48.dp)
        .semantics { contentDescription = "$label · $carrier · $profile" },
        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp)) {
        Text(label)
    }
}

@Composable
internal fun AccountRemovalDialog(
    title: String, detail: String, action: String, dismiss: () -> Unit, remove: () -> Unit
) {
    AlertDialog(
        onDismissRequest = dismiss,
        title = { Text(title) }, text = { Text(detail) },
        confirmButton = {
            TextButton(onClick = { dismiss(); remove() }) {
                Text(action, color = MaterialTheme.colorScheme.error)
            }
        },
        dismissButton = { TextButton(onClick = dismiss) { Text(t("Anuluj", "Cancel")) } }
    )
}

@Composable
fun ProfileEditor(vm: ParcelViewModel, onDismiss: () -> Unit) {
    EditProfileDialog(vm, null, onDismiss)
}

private fun normalizedPhone(value: String): String {
    val digits = value.filter { it in '0'..'9' }
    return when {
        digits.length <= 9 -> digits
        digits.startsWith("0048") -> digits.drop(4)
        digits.startsWith("48") -> digits.drop(2)
        else -> digits
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun EditProfileDialog(vm: ParcelViewModel, profile: JSONObject?, onDismiss: () -> Unit) {
    val id = profile?.optString("id")
    var phone by remember { mutableStateOf(profile?.formattedPhone().orEmpty()) }
    var alias by remember { mutableStateOf(profile?.optString("alias").orEmpty()) }
    var notifications by remember { mutableStateOf(profile?.optString("notifications") ?: "inherit") }
    var color by remember {
        val used = vm.snapshot.objects("profiles").map { it.optString("colorHex") }
        mutableStateOf(profile?.optString("colorHex") ?: profileColors.firstOrNull { it !in used } ?: profileColors.first())
    }
    var confirming by remember { mutableStateOf(false) }
    var saving by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val digits = normalizedPhone(phone)
    val valid = digits.length == 9
    val preview = alias.trim().ifEmpty { digits.chunked(3).joinToString(" ") }
    AccountDialog(
        title = if (id == null) t("Nowy numer", "New number") else t("Edycja numeru", "Edit number"),
        onDismiss = onDismiss
    ) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)) {
            OutlinedTextField(phone, { phone = it; error = null }, modifier = Modifier.fillMaxWidth()
                .testTag("phone").semantics { contentType = ContentType.PhoneNumber },
                singleLine = true, label = { Text(t("Numer telefonu", "Phone number")) },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone, imeAction = ImeAction.Next),
                isError = phone.isNotBlank() && !valid,
                supportingText = if (phone.isNotBlank() && !valid) {
                    { Text(t("Numer telefonu powinien mieć 9 cyfr", "The phone number should have 9 digits")) }
                } else null)
            OutlinedTextField(alias, { alias = it }, modifier = Modifier.fillMaxWidth().testTag("alias"),
                singleLine = true, label = { Text(t("Nazwa, np. Prywatny, Firma", "Name, e.g. Personal, Work")) },
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done))
            val marker = t("Kolor znacznika", "Tag colour")
            Text(marker, style = MaterialTheme.typography.titleMedium,
                modifier = Modifier.semantics { heading() })
            FlowRow(Modifier.fillMaxWidth().selectableGroup()) {
                profileColors.forEach { hex ->
                    val selected = color == hex
                    val tint = hex.markerColor()
                    val label = "$marker · ${colorName(hex)}"
                    Box(Modifier.size(48.dp).clip(CircleShape)
                        .selectable(selected, role = Role.RadioButton) { color = hex }
                        .semantics { contentDescription = label },
                        contentAlignment = Alignment.Center) {
                        if (selected) Box(Modifier.size(40.dp).border(2.dp, MaterialTheme.colorScheme.onSurface, CircleShape))
                        Box(Modifier.size(32.dp).background(tint, CircleShape), contentAlignment = Alignment.Center) {
                            if (selected) Icon(Icons.Rounded.Check, null,
                                tint = if (tint.luminance() > 0.18f) Color.Black else Color.White)
                        }
                    }
                }
            }
            if (preview.isNotEmpty()) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(t("Podgląd", "Preview"), style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Box(Modifier.size(10.dp).background(color.markerColor(), CircleShape))
                    Text(preview, style = MaterialTheme.typography.titleMedium)
                }
            }
            Text(t("Powiadomienia", "Notifications"), style = MaterialTheme.typography.titleMedium,
                modifier = Modifier.semantics { heading() })
            val options = listOf("inherit" to t("Jak w ustawieniach", "As in settings"),
                "on" to t("Zawsze włączone", "Always on"), "off" to t("Wyłączone", "Off"))
            Column(Modifier.fillMaxWidth().selectableGroup()) {
                options.forEach { (mode, label) ->
                    val checked = notifications == mode
                    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
                        .selectable(checked, role = Role.RadioButton) { notifications = mode },
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        RadioButton(checked, onClick = null)
                        Text(label)
                    }
                }
            }
            error?.let { AccountError(it) }
            Button(onClick = {
                saving = true
                vm.send(if (id == null) "addProfile" else "editProfile", "id" to id, "phone" to digits,
                    "alias" to alias.trim(), "colorHex" to color, "notifications" to notifications,
                    failed = { saving = false; error = it }) { onDismiss() }
            }, enabled = valid && !saving, modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)
                .testTag("saveProfile")) {
                Text(t("Zapisz", "Save"))
            }
            if (id != null) {
                TextButton(onClick = { confirming = true }, modifier = Modifier.fillMaxWidth()) {
                    Text(t("Usuń numer", "Remove number"), color = MaterialTheme.colorScheme.error)
                }
                if (confirming) AccountRemovalDialog(
                    t("Usunąć numer i jego konta przewoźników?", "Remove this number and its carrier accounts?"),
                    profile.optString("displayName"), t("Usuń numer", "Remove number"), { confirming = false }) {
                    vm.send("deleteProfile", "id" to id, failed = { error = it }) { onDismiss() }
                }
            }
        }
    }
}

@Composable
internal fun AccountError(text: String) {
    Text(text, Modifier.semantics { liveRegion = LiveRegionMode.Assertive },
        color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodyMedium)
}

@Composable
internal fun AccountDialog(
    title: String, onDismiss: () -> Unit, content: @Composable ColumnScope.() -> Unit
) {
    Dialog(onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false,
            securePolicy = SecureFlagPolicy.SecureOn)) {
        BoxWithConstraints(Modifier.fillMaxSize().safeDrawingPadding().imePadding(),
            contentAlignment = Alignment.Center) {
            val wide = maxWidth >= 600.dp
            val bounds = if (wide) Modifier.widthIn(max = 580.dp).heightIn(max = 800.dp) else Modifier
            Surface(
                modifier = bounds.fillMaxSize(),
                shape = RoundedCornerShape(if (wide) 24.dp else 0.dp)
            ) {
                Column {
                    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        IconButton(onClick = onDismiss) {
                            Icon(Icons.Rounded.Close, t("Zamknij", "Close"))
                        }
                        Text(title, style = MaterialTheme.typography.titleLarge,
                            modifier = Modifier.weight(1f).semantics { heading() })
                    }
                    HorizontalDivider()
                    content()
                }
            }
        }
    }
}
