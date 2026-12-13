package pl.homelabs.multiparcels

import android.Manifest.permission.*
import android.annotation.SuppressLint
import android.app.NotificationManager
import android.content.Intent
import android.location.Geocoder
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import com.google.android.gms.tasks.CancellationTokenSource
import kotlinx.coroutines.*
import org.json.JSONObject

@Composable
internal fun notificationPermission(vm: ParcelViewModel): () -> Unit {
    val context = LocalContext.current
    val ask = rememberLauncherForActivityResult(RequestPermission()) { allowed ->
        if (allowed) vm.send("settings", "notificationsEnabled" to true)
        else vm.message(t("Powiadomienia można włączyć w ustawieniach Androida.", "You can enable notifications in Android settings."))
    }
    return {
        if (Build.VERSION.SDK_INT >= 33 && !context.has(POST_NOTIFICATIONS) && !vm.app.prefs.getBoolean("askedAlerts", false)) {
            vm.app.prefs.edit().putBoolean("askedAlerts", true).apply()
            ask.launch(POST_NOTIFICATIONS)
        } else context.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName))
    }
}

@Composable
internal fun Onboarding(vm: ParcelViewModel) {
    var step by rememberSaveable { mutableIntStateOf(0) }
    var edit by rememberSaveable { mutableStateOf(false) }
    var connect by rememberSaveable { mutableStateOf(false) }
    val profile = vm.snapshot.objects("profiles").firstOrNull()
    val notifications = notificationPermission(vm)
    val context = LocalContext.current
    var granted by remember { mutableStateOf(false) }
    LifecycleResumeEffect(Unit) {
        granted = context.getSystemService(NotificationManager::class.java).areNotificationsEnabled()
        onPauseOrDispose {}
    }
    BackHandler(step > 0) { step-- }
    Column(Modifier.fillMaxSize().safeDrawingPadding().imePadding().padding(horizontal = 20.dp),
        horizontalAlignment = Alignment.CenterHorizontally) {
        Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            if (step > 0) IconButton(onClick = { step-- }) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, t("Wróć", "Back"))
            }
            Spacer(Modifier.weight(1f))
            TextButton(onClick = { vm.finishOnboarding() }, modifier = Modifier.testTag("skip")) { Text(t("Pomiń", "Skip")) }
        }
        LinearProgressIndicator(progress = { (step+1)/4f }, modifier = Modifier.widthIn(max = 540.dp).fillMaxWidth())
        key(step) {
            Column(Modifier.weight(1f).widthIn(max = 540.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(vertical = 26.dp)) {
                if (step == 0) Image(painterResource(R.drawable.app_mark), null, Modifier.size(72.dp).clip(RoundedCornerShape(20.dp)))
                else Icon(when (step) { 1 -> Icons.Default.PersonAdd; 2 -> Icons.Default.NotificationsActive; else -> Icons.Default.NearMe },
                    null, Modifier.size(58.dp), tint = MaterialTheme.colorScheme.primary)
                Text(when (step) {
                    0 -> t("Wszystkie paczki w jednym miejscu", "All your parcels in one place")
                    1 -> t("Połącz konto przewoźnika", "Connect a carrier")
                    2 -> t("Nie przegap odbioru", "Never miss a pickup")
                    else -> t("Przypomnienia o miejscu", "Location reminders")
                }, style = MaterialTheme.typography.headlineLarge, fontWeight = FontWeight.Bold,
                    modifier = Modifier.padding(vertical = 20.dp).semantics { heading() })
                Text(when (step) {
                    0 -> t("Sprawdzaj, co jest w drodze i do kiedy odebrać paczkę. Kod odbioru masz zawsze pod ręką.",
                        "See what’s on the way, when to collect it and find your pickup code in an instant.")
                    1 -> t("Dodaj swój numer, a potem zaloguj się u przewoźnika. Możesz też dodawać paczki ręcznie.",
                        "Add your number and sign in with a carrier, or track individual parcels by number.")
                    2 -> t("Dostaniesz powiadomienie, gdy paczka dotrze do punktu, zmieni status lub zbliży się termin odbioru.",
                        "Get notified when a parcel arrives, its status changes or your pickup deadline approaches.")
                    else -> t("Telefon może przypomnieć o paczce, kiedy zbliżysz się do punktu odbioru, domu lub pracy.",
                        "Your phone can remind you when you approach a pickup point, home or work.")
                }, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Spacer(Modifier.height(26.dp))
                Group {
                    when (step) {
                        0 -> {
                            LanguageCountry(vm)
                            Entry(t("Wypróbuj na przykładowych paczkach", "Try sample parcels"), icon = Icons.Default.Preview,
                                modifier = Modifier.testTag("startDemo")) { vm.finishOnboarding(true) }
                        }
                        1 -> {
                            Entry(profile?.optString("displayName") ?: t("Dodaj numer", "Add phone number"),
                                icon = Icons.Default.PersonAdd) {
                                if (vm.snapshot.optBoolean("canAddProfile")) edit = true else if (profile != null) connect = true
                            }
                            if (profile != null) Entry(t("Dodaj przewoźnika", "Add carrier"), icon = Icons.Default.Add) {
                                if (profile.optBoolean("canAddIntegration")) connect = true else vm.pro()
                            }
                        }
                        2 -> if (granted) Text(t("Powiadomienia są włączone", "Notifications are on"), Modifier.padding(16.dp))
                            else Entry(t("Włącz powiadomienia", "Enable notifications"), icon = Icons.Default.Notifications, action = notifications)
                        else -> Places(vm)
                    }
                }
            }
        }
        Button(onClick = { if (step < 3) step++ else vm.finishOnboarding() },
            modifier = Modifier.widthIn(max = 540.dp).fillMaxWidth().padding(vertical = 12.dp).heightIn(min = 56.dp)) {
            Text(if (step < 3) t("Dalej", "Next") else t("Gotowe", "Done"))
        }
    }
    if (edit) ProfileEditor(vm) { edit = false }
    if (connect && profile != null) CarrierPicker(vm, profile) { connect = false }
}

@Composable
internal fun Places(vm: ParcelViewModel) {
    val c = LocalContext.current
    val places = vm.snapshot.objects("places")
    val s = vm.settings
    var selected by remember { mutableStateOf<JSONObject?>(null) }
    var fine by remember { mutableStateOf(c.has(ACCESS_FINE_LOCATION)) }
    var background by remember { mutableStateOf(c.backgroundLocation()) }
    var failed by remember { mutableStateOf(false) }
    var disclose by rememberSaveable { mutableStateOf(false) }
    var requested by rememberSaveable { mutableStateOf("nearPickupReminderEnabled") }
    fun enable(key: String) {
        if (c.backgroundLocation()) vm.send("settings", key to true)
        else {
            requested = key
            disclose = true
        }
    }
    fun permissionResult() {
        fine = c.has(ACCESS_FINE_LOCATION)
        background = c.backgroundLocation()
        if (background) vm.send("settings", requested to true)
    }
    val notification = notificationPermission(vm)
    val askForeground = rememberLauncherForActivityResult(RequestMultiplePermissions()) {
        permissionResult()
        if (!fine) vm.message(t("Do przypomnień potrzebna jest dokładna lokalizacja.", "Precise location is needed for reminders."))
        else if (!background) disclose = true
    }
    val askBackground = rememberLauncherForActivityResult(RequestPermission()) { permissionResult() }
    val openSettings = rememberLauncherForActivityResult(StartActivityForResult()) { permissionResult() }
    LifecycleResumeEffect(Unit) {
        fine = c.has(ACCESS_FINE_LOCATION)
        background = c.backgroundLocation()
        failed = vm.app.prefs.getBoolean("geoFailed", false)
        if (background) vm.send("snapshot")
        onPauseOrDispose {}
    }
    if (!background) {
        Text(t("Multi Parcels korzysta z dokładnej lokalizacji także w tle, gdy aplikacja jest zamknięta, aby przypominać o paczkach w pobliżu wybranych miejsc. Możesz pominąć tę funkcję.",
            "Multi Parcels uses precise location in the background, even when the app is closed, to remind you of parcels near selected places. This is optional."),
            Modifier.padding(16.dp), style = MaterialTheme.typography.bodyMedium)
        Entry(if (fine) t("Zezwól zawsze", "Allow all the time") else t("Zezwól na lokalizację", "Allow location"),
            icon = Icons.Default.LocationOn, modifier = Modifier.testTag("allowLocation")) { disclose = true }
    }
    if (!c.getSystemService(NotificationManager::class.java).areNotificationsEnabled())
        Entry(t("Włącz powiadomienia", "Enable notifications"), action = notification)
    if (failed) Text(t("Sprawdź usługi lokalizacyjne i Google Play.", "Check location services and Google Play services."), Modifier.padding(16.dp))
    SwitchLine(t("Przy punkcie odbioru", "Near a pickup point"), background && s.optBoolean("nearPickupReminderEnabled")) {
        if (it) enable("nearPickupReminderEnabled") else vm.send("settings", "nearPickupReminderEnabled" to false)
    }
    Choice(t("Promień punktu odbioru", "Pickup radius"), s.optInt("nearPickupRadius").toString(),
        listOf(200, 500, 1000, 2000).associate { it.toString() to "$it m" }) { vm.send("settings", "nearPickupRadius" to it.toInt()) }
    SwitchLine(t("W zapisanych miejscach", "At saved places"), background && s.optBoolean("homeReminderEnabled")) {
        if (it) enable("homeReminderEnabled") else vm.send("settings", "homeReminderEnabled" to false)
    }
    places.forEach { place ->
        Entry(place.optString("name"), "${place.optInt("radius")} m " + (if (!place.optBoolean("canUse")) "· Pro" else ""),
            Icons.Default.Place) { selected = place }
    }
    if (places.size < 8) Entry(t("Dodaj miejsce", "Add place"), if (!vm.snapshot.optBoolean("canAddPlace")) "Pro" else "", Icons.Default.Add) {
        if (!vm.snapshot.optBoolean("canAddPlace")) vm.pro() else selected = JSONObject()
    }
    if (disclose) AlertDialog(
        onDismissRequest = { disclose = false },
        title = { Text(t("Przypomnij w pobliżu", "Remind me nearby")) },
        text = { Text(if (fine) t("Otwórz Uprawnienia → Lokalizacja i wybierz „Zezwalaj zawsze”. Android będzie wykrywał wejście w wybrany obszar nawet po zamknięciu aplikacji.",
            "Open Permissions → Location and choose “Allow all the time”. Android can then detect entry even when the app is closed.")
            else t("Zezwól najpierw na dokładną lokalizację podczas używania aplikacji. W kolejnym kroku włącz dostęp w tle, aby otrzymywać przypomnienia w pobliżu punktu, gdy aplikacja jest zamknięta.",
                "First allow precise location while using the app. Next, enable background location for pickup reminders even when the app is closed.")) },
        confirmButton = { TextButton({
            disclose = false
            if (!fine && !vm.app.prefs.getBoolean("requestedFine", false)) {
                vm.app.prefs.edit().putBoolean("requestedFine", true).apply()
                askForeground.launch(arrayOf(ACCESS_COARSE_LOCATION, ACCESS_FINE_LOCATION))
            } else if (Build.VERSION.SDK_INT == 29 && fine) askBackground.launch(ACCESS_BACKGROUND_LOCATION)
            else {
                openSettings.launch(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${c.packageName}")))
            }
        }) { Text(t("Dalej", "Continue")) } },
        dismissButton = { TextButton({ disclose = false }) { Text(t("Pomiń", "Skip")) } })
    selected?.let { PlaceEditor(vm, it, onAdded = { enable("homeReminderEnabled") }) { selected = null } }
}

@SuppressLint("MissingPermission")
@Suppress("DEPRECATION")
@Composable
private fun PlaceEditor(vm: ParcelViewModel, initial: JSONObject, onAdded: () -> Unit, close: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var name by remember { mutableStateOf(initial.optString("name")) }
    var address by remember { mutableStateOf(initial.optString("label")) }
    var lat by remember { mutableStateOf(initial.optString("lat")) }
    var lon by remember { mutableStateOf(initial.optString("lon")) }
    var radius by remember { mutableIntStateOf(initial.optInt("radius", 200)) }
    var error by remember { mutableStateOf("") }
    val source = remember { CancellationTokenSource() }
    DisposableEffect(Unit) { onDispose { source.cancel() } }
    val notFound = t("Nie znaleziono miejsca. Wpisz współrzędne.", "No location found. Enter coordinates.")
    val latitude = lat.replace(',', '.').toDoubleOrNull()
    val longitude = lon.replace(',', '.').toDoubleOrNull()
    AlertDialog(onDismissRequest = close, title = { Text(t("Miejsce", "Place")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(name, { name = it.take(80) }, label = { Text(t("Nazwa", "Name")) }, singleLine = true)
                OutlinedTextField(address, { address = it; lat = ""; lon = "" }, label = { Text(t("Adres", "Address")) })
                TextButton(onClick = {
                    scope.launch {
                        val match = withContext(Dispatchers.IO) { runCatching {
                            Geocoder(context).getFromLocationName(address, 1)?.firstOrNull()
                        }.getOrNull() }
                        if (match == null) error = notFound
                        else { lat = match.latitude.toString(); lon = match.longitude.toString(); address = match.getAddressLine(0).orEmpty(); error = "" }
                    }
                }, enabled = address.isNotBlank()) { Text(t("Znajdź adres", "Find address")) }
                if (context.has(ACCESS_FINE_LOCATION)) TextButton(onClick = {
                    LocationServices.getFusedLocationProviderClient(context).getCurrentLocation(Priority.PRIORITY_HIGH_ACCURACY, source.token)
                        .addOnSuccessListener {
                            if (it == null) error = notFound
                            else { address = ""; lat = it.latitude.toString(); lon = it.longitude.toString(); error = "" }
                        }.addOnFailureListener { error = notFound }
                }) { Text(t("Użyj bieżącej lokalizacji", "Use current location")) }
                OutlinedTextField(lat, { lat = it }, label = { Text(t("Szerokość geograficzna", "Latitude")) }, singleLine = true)
                OutlinedTextField(lon, { lon = it }, label = { Text(t("Długość geograficzna", "Longitude")) }, singleLine = true)
                Choice(t("Promień", "Radius"), radius.toString(), listOf(100,150,200,300,400,500,750,1000,1500,2000)
                    .associate { it.toString() to "$it m" }) { radius = it.toInt() }
                if (latitude != null && longitude != null) TextButton(onClick = {
                    openUri(context, "geo:$latitude,$longitude?q=$latitude,$longitude")
                }) { Text(t("Pokaż na mapie", "Show on map")) }
                if (initial.has("id")) TextButton(onClick = { vm.send("removePlace", "id" to initial.getString("id")) { close() } }) {
                    Text(t("Usuń miejsce", "Remove place"), color = MaterialTheme.colorScheme.error)
                }
                if (error.isNotBlank()) Text(error, color = MaterialTheme.colorScheme.error)
            }
        },
        confirmButton = {
            Button(onClick = {
                vm.send("savePlace", "id" to initial.optString("id"), "name" to name.trim(), "label" to address,
                    "lat" to latitude, "lon" to longitude, "radius" to radius, failed = { error = it }) {
                    if (!initial.has("id")) onAdded()
                    close()
                }
            }, enabled = !vm.busy && name.isNotBlank() && latitude != null && latitude in -90.0..90.0 &&
                longitude != null && longitude in -180.0..180.0) { Text(t("Zapisz", "Save")) }
        },
        dismissButton = { TextButton(close) { Text(t("Anuluj", "Cancel")) } })
}
