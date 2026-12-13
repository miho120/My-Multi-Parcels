package pl.homelabs.multiparcels

import android.app.KeyguardManager
import android.content.*
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.selection.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.*
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.*
import java.text.DateFormat
import java.util.*

internal fun openUri(context: Context, url: String): Boolean = try {
    context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
    true
} catch (_: ActivityNotFoundException) { false }

@Composable
internal fun Entry(title: String, subtitle: String = "", icon: ImageVector? = null,
                   modifier: Modifier = Modifier, action: () -> Unit) {
    Row(modifier.fillMaxWidth().heightIn(min = 60.dp).clickable(role = Role.Button, onClick = action)
        .padding(horizontal = 16.dp, vertical = 13.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        if (icon != null) Icon(icon, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.bodyLarge)
            if (subtitle.isNotBlank()) Text(subtitle, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
internal fun SwitchLine(title: String, checked: Boolean, action: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 60.dp)
        .toggleable(value = checked, role = Role.Switch, onValueChange = action)
        .padding(horizontal = 16.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, Modifier.weight(1f).padding(end = 14.dp))
        Switch(checked = checked, onCheckedChange = null)
    }
}

@Composable
internal fun Choice(title: String, value: String, choices: Map<String, String>, pick: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Entry(title, choices[value] ?: choices.values.firstOrNull().orEmpty()) { open = true }
    if (open) AlertDialog(
        onDismissRequest = { open = false }, title = { Text(title) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                choices.forEach { (key, label) ->
                    Row(Modifier.fillMaxWidth().heightIn(min = 50.dp).selectable(key == value, role = Role.RadioButton) {
                        open = false; pick(key)
                    }, verticalAlignment = Alignment.CenterVertically) {
                        RadioButton(key == value, onClick = null)
                        Text(label, Modifier.padding(start = 16.dp))
                    }
                }
            }
        },
        confirmButton = { TextButton({ open = false }) { Text(t("Anuluj", "Cancel")) } }
    )
}

@Composable
internal fun LanguageCountry(vm: ParcelViewModel) {
    val labels = mapOf("" to t("Systemowy", "System default")) + languages.associateWith {
        val locale = Locale.forLanguageTag(it)
        locale.getDisplayLanguage(locale).replaceFirstChar { c -> c.titlecase(locale) }
    }
    Choice(t("Język", "Language"), vm.languageChoice, labels, vm::chooseLanguage)
    Choice(t("Kraj", "Country"), "PL", mapOf("PL" to Locale("","PL").getDisplayCountry(Locale.forLanguageTag(language)))) {}
}

@Composable
internal fun Group(title: String = "", content: @Composable ColumnScope.() -> Unit) {
    if (title.isNotBlank()) Text(title, Modifier.padding(start = 14.dp, top = 18.dp, bottom = 8.dp),
        style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary)
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(MaterialTheme.colorScheme.surfaceContainerLow), content = content)
}

@Composable
private fun ProCard(vm: ParcelViewModel) {
    val colors = MaterialTheme.colorScheme
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp))
        .background(Brush.linearGradient(listOf(colors.primaryContainer, colors.surfaceContainerHigh)))
        .clickable(role = Role.Button, onClick = vm::pro).testTag("showPro").padding(18.dp),
        horizontalArrangement = Arrangement.spacedBy(13.dp), verticalAlignment = Alignment.CenterVertically) {
        Image(painterResource(R.drawable.app_mark), null, Modifier.size(48.dp).clip(RoundedCornerShape(14.dp)))
        Column(Modifier.weight(1f)) {
            Text("Multi Parcels Pro", fontWeight = FontWeight.Bold, color = colors.onPrimaryContainer, style = MaterialTheme.typography.titleMedium)
            Text(if (vm.snapshot.optBoolean("pro")) t("Zarządzaj subskrypcją", "Manage subscription")
                else t("Więcej numerów, integracji i zapisanych miejsc", "More phone numbers, integrations and saved places"),
                color = colors.onPrimaryContainer, style = MaterialTheme.typography.bodyMedium)
        }
        Icon(Icons.AutoMirrored.Filled.ArrowForward, null, tint = colors.onPrimaryContainer)
    }
}

@Composable
fun SettingsScreen(vm: ParcelViewModel, wide: Boolean) {
    val context = LocalContext.current
    var page by rememberSaveable { mutableStateOf<String?>(null) }
    val sections = mapOf(
        "notifications" to (Icons.Default.NotificationsNone to t("Powiadomienia", "Notifications")),
        "places" to (Icons.Default.NearMe to t("Przypomnienia o miejscu", "Location reminders")),
        "list" to (Icons.Default.Inventory2 to t("Lista paczek", "Parcel list")),
        "sync" to (Icons.Default.Sync to t("Sprawdzanie paczek", "Parcel checks")),
        "look" to (Icons.Default.Contrast to t("Wygląd", "Appearance")),
        "language" to (Icons.Default.Language to t("Język i kraj", "Language and country")),
        "privacy" to (Icons.Default.Lock to t("Blokada aplikacji", "App lock")),
        "accounts" to (Icons.Default.ManageAccounts to t("Zakładka Konta", "Accounts tab")),
        "api" to (Icons.Default.Key to t("Śledzenie po numerze", "Track by number")),
        "data" to (Icons.Default.Storage to t("Dane", "Data")),
        "log" to (Icons.Default.MonitorHeart to t("Dziennik synchronizacji", "Sync log")),
        "about" to (Icons.Default.Info to t("O aplikacji", "About"))
    )
    val menuScroll = rememberScrollState()
    BackHandler(page != null) { page = null }
    Row(Modifier.fillMaxSize()) {
        if (wide || page == null) Column((if (wide) Modifier.width(340.dp) else Modifier.fillMaxWidth())
            .verticalScroll(menuScroll).padding(horizontal = 18.dp, vertical = 20.dp)) {
            Text(t("Ustawienia", "Settings"), style = MaterialTheme.typography.headlineLarge, fontWeight = FontWeight.Bold,
                modifier = Modifier.padding(start = 6.dp, bottom = 20.dp))
            ProCard(vm)
            val s = vm.settings
            val sub = mapOf(
                "notifications" to if (s.optBoolean("notificationsEnabled")) t("Włączone", "On") else t("Wyłączone", "Off"),
                "places" to vm.snapshot.objects("places").joinToString { it.optString("name") },
                "sync" to t("co %s min", "every %s min").format(s.optInt("foregroundRefreshMinutes")),
                "language" to Locale.forLanguageTag(language).getDisplayLanguage(Locale.forLanguageTag(language))
            )
            listOf(t("Paczki", "Parcels") to sections.keys.take(4),
                t("Aplikacja", "App") to sections.keys.drop(4).take(4),
                t("Dane i pomoc", "Data and support") to sections.keys.drop(8)).forEach { (header, keys) ->
                Group(header) {
                    keys.forEachIndexed { index, id ->
                        if (index != 0) HorizontalDivider(Modifier.padding(start = 56.dp), thickness = .5.dp)
                        val (icon, label) = sections.getValue(id)
                        Entry(label, sub[id].orEmpty(), icon, Modifier.testTag("settings-$id").background(
                            if (wide && page == id) MaterialTheme.colorScheme.secondaryContainer else Color.Transparent
                        )) { page = id }
                    }
                }
            }
            Group(t("Kontakt", "Contact")) {
                Entry(t("Kontakt i opinie", "Contact and feedback"), "hello@home-labs.pl", Icons.Default.Email) {
                    try { context.startActivity(Intent(Intent.ACTION_SENDTO, Uri.parse("mailto:hello@home-labs.pl"))) }
                    catch (_: ActivityNotFoundException) {
                        context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Email", "hello@home-labs.pl"))
                        vm.message(t("Skopiowano adres e-mail", "Email address copied"))
                    }
                }
                Entry(t("Oceń aplikację", "Rate the app"), icon = Icons.Default.StarOutline) {
                    if (!openUri(context, "market://details?id=${context.packageName}"))
                        openUri(context, "https://play.google.com/store/apps/details?id=${context.packageName}")
                }
            }
        }
        if (wide) VerticalDivider()
        val selected = page ?: if (wide) "notifications" else null
        if (selected != null) key(selected) {
            Column(Modifier.weight(1f).fillMaxHeight().verticalScroll(rememberScrollState()).padding(16.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(bottom = 16.dp)) {
                    if (!wide) IconButton(onClick = { page = null }) { Icon(Icons.AutoMirrored.Filled.ArrowBack, t("Wróć", "Back")) }
                    Text(sections.getValue(selected).second, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
                }
                PreferencePage(vm, selected)
            }
        }
    }
}

@Composable
private fun PreferencePage(vm: ParcelViewModel, page: String) {
    val context = LocalContext.current
    val settings = vm.settings
    val notifications = notificationPermission(vm)
    @Composable fun toggle(key: String, label: String) {
        SwitchLine(label, settings.optBoolean(key)) {
            if (key == "notificationsEnabled" && it) notifications()
            vm.send("settings", key to it)
        }
    }
    @Composable fun amount(key: String, title: String, values: List<Int>, suffix: String) {
        Choice(title, settings.optInt(key).toString(), values.associate {
            it.toString() to when (it) {
                0 -> t("Wyłączone", "Off")
                -1 -> t("Zawsze", "Always")
                else -> "$it $suffix"
            }
        }) { vm.send("settings", key to it.toInt()) }
    }
    Group {
        when (page) {
            "language" -> LanguageCountry(vm)
            "notifications" -> {
                toggle("notificationsEnabled", t("Powiadomienia", "Notifications"))
                Entry(t("Ustawienia systemowe", "System settings")) { notifications() }
                Choice(t("Zmiany statusu", "Status updates"), settings.optString("notificationLevel"),
                    mapOf("all" to t("Każda zmiana statusu", "Every status change"), "important" to t("Tylko najważniejsze", "Only important updates"))
                ) { vm.send("settings", "notificationLevel" to it) }
                toggle("notifyNewParcel", t("Nowa paczka", "New parcel"))
                toggle("notifySentParcels", t("Paczki wysłane", "Sent parcels"))
                toggle("showPickupCodeInNotification", t("Kod odbioru w powiadomieniach", "Pickup codes in notifications"))
                toggle("badgeEnabled", t("Liczba paczek do odbioru", "Pickup badge"))
                toggle("pickupReminderEnabled", t("Przypomnienie o odbiorze", "Pickup reminder"))
                amount("pickupReminderHours", t("Przed końcem terminu", "Before the deadline"), listOf(2,6,12,24), "h")
            }
            "places" -> Places(vm)
            "list" -> {
                amount("keepDeliveredMinutes", t("Doręczone na liście aktywnych", "Keep delivered in active"), listOf(0,30,60,720,1440,2880,10080,-1), "min")
                toggle("hideDeadLabels", t("Ukrywaj nieaktywne etykiety", "Hide inactive labels"))
                toggle("showEstimates", t("Szacowany termin dostawy", "Estimated delivery"))
                toggle("showETALabel", t("Etykieta z terminem dostawy", "Delivery date label"))
                toggle("showMap", t("Mapa trasy", "Route map"))
                if (BuildConfig.ANDROID_AUTO) {
                    var car by remember { mutableStateOf(vm.app.prefs.getBoolean("androidAuto", false)) }
                    SwitchLine("Android Auto", car) { car = it; vm.app.prefs.edit().putBoolean("androidAuto", it).apply() }
                }
                amount("historyDays", t("Historia", "History"), listOf(30,90,180,365), t("dni", "days"))
                Choice(t("Nawigacja", "Navigation"), vm.navPackage.orEmpty(),
                    mapOf("" to t("Pytaj za każdym razem", "Ask every time"), "com.google.android.apps.maps" to "Google Maps", "com.waze" to "Waze")) {
                    vm.navPackage = it.ifBlank { null }
                    vm.app.prefs.edit().putString("maps", vm.navPackage).apply()
                }
            }
            "look" -> {
                Choice(t("Motyw", "Theme"), settings.optString("theme"), mapOf("system" to t("Systemowy", "System"),
                    "light" to t("Jasny", "Light"), "dark" to t("Ciemny", "Dark"))) { vm.send("settings", "theme" to it) }
                toggle("boostBrightness", t("Rozjaśnij ekran z kodem QR", "Brighten the QR code screen"))
            }
            "accounts" -> {
                toggle("numbersTabBadge", t("Liczba kont do zalogowania", "Show account sign-in badge"))
                toggle("countHiddenInNumbers", t("Wliczaj ukryte paczki", "Count hidden parcels"))
            }
            "sync" -> {
                amount("foregroundRefreshMinutes", t("W aplikacji", "In the app"), listOf(1,2,5,10,15,30), "min")
                amount("backgroundRefreshMinutes", t("W tle", "In the background"), listOf(0,15,30,60,120,240), "min")
                Text(t("Android może odłożyć sprawdzanie w tle, aby oszczędzać baterię.",
                    "Android may delay background checks to save battery."), Modifier.padding(16.dp))
            }
            "privacy" -> {
                var lock by remember { mutableStateOf(vm.app.prefs.getBoolean("lock", false)) }
                SwitchLine(t("Odblokuj biometrią lub kodem urządzenia", "Unlock with biometrics or device credentials"), lock) {
                    if (it && !context.getSystemService(KeyguardManager::class.java).isDeviceSecure)
                        vm.message(t("Najpierw ustaw kod blokady urządzenia.", "First set a screen lock on your device."))
                    else {
                        lock = it
                        vm.app.prefs.edit().putBoolean("lock", it).apply()
                        if (it) vm.locked = true
                        vm.send("snapshot")
                    }
                }
                Text(t("Blokada ukrywa treść widżetów i blokuje zrzuty ekranu.",
                    "App lock hides widget content and blocks screenshots."), Modifier.padding(16.dp))
            }
            "api" -> Keys(vm)
            "data" -> DataActions(vm)
            "log" -> {
                Entry(t("Wyczyść dziennik", "Clear log"), icon = Icons.Default.DeleteOutline) { vm.send("clearLog") }
                if (vm.snapshot.objects("log").isEmpty()) Text(t("Brak wpisów", "No entries"), Modifier.padding(16.dp))
                vm.snapshot.objects("log").take(100).forEach {
                    Column(Modifier.padding(16.dp)) {
                        Text(it.optString("title"), fontWeight = FontWeight.SemiBold)
                        Text(DateFormat.getDateTimeInstance().format(Date(it.optLong("date"))), style = MaterialTheme.typography.labelMedium)
                        Text(it.optString("message"), color = if (it.optBoolean("isError")) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
            "about" -> {
                Text("Multi Parcels  ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})", Modifier.padding(16.dp))
                Entry(t("Samouczek", "Tutorial")) { vm.onboarding = true }
                Entry(t("Tryb demonstracyjny", "Demo mode")) { vm.finishOnboarding(true) }
                val root = "https://multiparcels.home-labs.pl/android/"
                val locale = if (language == "pl") "pl" else "en"
                Entry(t("Polityka prywatności", "Privacy policy")) { openUri(context, "${root}privacy.html#$locale") }
                Entry(t("Warunki korzystania", "Terms of use")) { openUri(context, "${root}terms.html#$locale") }
                Entry(t("Pomoc", "Support")) { openUri(context, "${root}support.html#$locale") }
            }
        }
    }
}

@Composable
private fun Keys(vm: ParcelViewModel) {
    val fields = remember { mutableStateMapOf<String,String>() }
    val configured = vm.snapshot.optJSONObject("configuredKeys")
    mapOf("dhlAPIKey" to "DHL API key", "upsClientID" to "UPS Client ID", "upsClientSecret" to "UPS Client Secret",
        "fedexClientID" to "FedEx Client ID", "fedexClientSecret" to "FedEx Client Secret").forEach { (key, title) ->
        val set = configured?.optBoolean(key.takeWhile(Char::isLowerCase)) == true
        OutlinedTextField(fields[key].orEmpty(), { fields[key] = it.trim() },
            Modifier.fillMaxWidth().padding(12.dp), singleLine = true,
            label = { Text(title) }, placeholder = { if (set) Text("••••••") }, visualTransformation = PasswordVisualTransformation())
    }
    Button(onClick = { vm.send("apiKeys", *fields.toList().toTypedArray()) { fields.clear(); vm.message(t("Zapisano", "Saved")) } },
        enabled = fields.isNotEmpty(), modifier = Modifier.padding(16.dp)) { Text(t("Zapisz", "Save")) }
}

@Composable
private fun DataActions(vm: ParcelViewModel) {
    val scope = rememberCoroutineScope()
    val resolver = LocalContext.current.contentResolver
    var erase by remember { mutableStateOf(false) }
    var exported by remember { mutableStateOf<String?>(null) }
    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { uri ->
        val data = exported
        exported = null
        if (uri != null && data != null) scope.launch {
            val ok = withContext(Dispatchers.IO) { runCatching { checkNotNull(resolver.openOutputStream(uri)).use { it.write(data.encodeToByteArray()) } }.isSuccess }
            vm.message(if (ok) t("Zapisano", "Saved") else t("Błąd zapisu", "Save failed"))
        }
    }
    val load = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) scope.launch {
            val data = withContext(Dispatchers.IO) { runCatching {
                resolver.openInputStream(uri)?.bufferedReader()?.use { reader ->
                    val result = StringBuilder()
                    val buffer = CharArray(4096)
                    while (true) {
                        val count = reader.read(buffer)
                        if (count < 0) break
                        require(result.length + count <= 4_000_000)
                        result.append(buffer, 0, count)
                    }
                    result.toString()
                }
            }.getOrNull() }
            if (data != null) vm.send("import", "config" to data) { vm.message(t("Zaimportowano", "Imported")) }
            else vm.message(t("Nie można odczytać pliku.", "Could not read the file."))
        }
    }
    Text(t("Eksport zawiera numery telefonów i konfigurację. Nie obejmuje danych logowania ani miejsc.",
        "The export contains phone numbers and settings. It excludes login credentials and places."), Modifier.padding(16.dp))
    Entry(t("Eksportuj konfigurację", "Export configuration")) { vm.send("export") { exported = it.getString("config"); save.launch("MultiParcels.json") } }
    Entry(t("Importuj konfigurację", "Import configuration")) { load.launch(arrayOf("application/json")) }
    Entry(t("Usuń wszystkie dane", "Erase all data"), icon = Icons.Default.DeleteForever) { erase = true }
    if (erase) AlertDialog(onDismissRequest = { erase = false }, title = { Text(t("Usunąć wszystkie dane z urządzenia?", "Erase all data on this device?")) },
        text = { Text(t("Tej operacji nie można cofnąć. Subskrypcją zarządzasz w Google Play.", "This cannot be undone. Manage your subscription in Google Play.")) },
        confirmButton = { TextButton({
            erase = false
            vm.send("erase") {
                if (!vm.demo) {
                    scope.launch(Dispatchers.IO) { clearStaleShares(vm.app, all = true) }
                    vm.app.prefs.edit().remove("onboarded").apply()
                    vm.onboarding = true
                }
            }
        }) { Text(t("Usuń", "Erase"), color = MaterialTheme.colorScheme.error) } },
        dismissButton = { TextButton({ erase = false }) { Text(t("Anuluj", "Cancel")) } })
}
