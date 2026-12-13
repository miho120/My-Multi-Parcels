package pl.homelabs.multiparcels

import android.Manifest.permission.ACCESS_COARSE_LOCATION
import android.Manifest.permission.ACCESS_FINE_LOCATION
import android.annotation.SuppressLint
import android.content.Context
import android.location.Location
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.RequestMultiplePermissions
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.google.android.gms.location.CurrentLocationRequest
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import com.google.android.gms.tasks.CancellationTokenSource
import java.io.IOException
import java.util.Locale
import kotlin.coroutines.resume
import kotlin.math.roundToInt
import kotlinx.coroutines.delay
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject

private val radii = listOf(100, 150, 200, 300, 400, 500, 750, 1000, 1500, 2000)
private val cameraSaver = listSaver<MapGeometry, Double>(
    save = { listOf(it.latitude, it.longitude, it.zoom) },
    restore = { MapGeometry(it[0], it[1], it[2]) }
)
private val labelSaver = listSaver<PlaceResult, Any>(
    save = { listOf(it.latitude, it.longitude, it.label) },
    restore = { PlaceResult(it[0] as Double, it[1] as Double, it[2] as String) }
)

private fun PlaceResult.matches(camera: MapGeometry): Boolean {
    if (label.isBlank()) return false
    val distance = FloatArray(1)
    Location.distanceBetween(latitude, longitude, camera.latitude, camera.longitude, distance)
    return distance[0] <= 25 // Same address tolerance as HomePlacePicker on iOS.
}

private fun MapGeometry.coordinates() = String.format(Locale.ROOT, "%.5f, %.5f", latitude, longitude)

@Composable
internal fun PlaceEditor(
    initial: JSONObject?, first: Boolean, demo: Boolean, busy: Boolean, error: String?,
    close: () -> Unit, remove: () -> Unit, save: (String, PlaceResult, Int) -> Unit,
    search: suspend (Context, String) -> List<PlaceResult> = ::searchPlaces,
    reverse: suspend (Context, Double, Double) -> String? = ::addressForPlace,
    autoLocate: Boolean = true
) {
    val context = LocalContext.current
    var name by rememberSaveable { mutableStateOf(initial?.optString("name") ?: if (first) t("Dom", "Home") else "") }
    var radius by rememberSaveable { mutableIntStateOf(initial?.optInt("radius", 200) ?: 200) }
    var camera by rememberSaveable(stateSaver = cameraSaver) {
        mutableStateOf(if (initial == null) MapGeometry(52.07, 19.48, 5.0) else {
            val lat = initial.getDouble("lat")
            MapGeometry(lat, initial.getDouble("lon"), MapGeometry.zoomForRadius(lat, radius))
        })
    }
    var address by rememberSaveable(stateSaver = labelSaver) {
        mutableStateOf(PlaceResult(camera.latitude, camera.longitude, initial?.optString("label").orEmpty()))
    }
    var searchOpen by rememberSaveable { mutableStateOf(false) }
    var manual by rememberSaveable { mutableStateOf(false) }
    var deleting by rememberSaveable { mutableStateOf(false) }
    var locationError by remember { mutableStateOf<String?>(null) }
    var locate by rememberSaveable {
        mutableStateOf(if (!demo && autoLocate && initial == null && context.has(ACCESS_FINE_LOCATION)) "auto" else "")
    }
    val canPlace = camera.zoom >= MapGeometry.PLACEMENT_ZOOM
    val currentLabel = address.label.takeIf { address.matches(camera) }.orEmpty()
    fun stopLocating() {
        locate = ""
        locationError = null
    }
    fun select(point: PlaceResult) {
        stopLocating()
        camera = MapGeometry(point.latitude, point.longitude, MapGeometry.zoomForRadius(point.latitude, radius))
        address = point
        searchOpen = false
    }
    val permission = rememberLauncherForActivityResult(RequestMultiplePermissions()) {
        if (context.has(ACCESS_FINE_LOCATION)) locate = "user"
        else locationError = t("Do przypomnień potrzebna jest dokładna lokalizacja.", "Precise location is needed for reminders.")
    }
    LaunchedEffect(locate) {
        if (locate.isEmpty() || demo) return@LaunchedEffect
        val fix = currentPosition(context)
        if (locate.isEmpty()) return@LaunchedEffect
        if (fix != null && fix.accuracy <= 500) select(PlaceResult(fix.latitude, fix.longitude, ""))
        else {
            if (locate == "user") locationError = t("Nie udało się ustalić pozycji. Spróbuj ponownie bliżej okna albo wpisz adres.",
                "Couldn’t determine your position. Try again closer to a window or enter an address.")
            locate = ""
        }
    }
    // A previous lookup must never overwrite a later search result or a moved pin.
    LaunchedEffect(camera.latitude, camera.longitude, canPlace, searchOpen, currentLabel) {
        if (!canPlace || demo || searchOpen || currentLabel.isNotEmpty()) return@LaunchedEffect
        val target = camera
        delay(550)
        val label = reverse(context, target.latitude, target.longitude) ?: return@LaunchedEffect
        if (camera.latitude == target.latitude && camera.longitude == target.longitude) address = PlaceResult(target.latitude, target.longitude, label)
    }

    fun back() {
        if (searchOpen) searchOpen = false else close()
    }
    Dialog(onDismissRequest = ::back, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        val focus = LocalFocusManager.current
        BackHandler(enabled = searchOpen) { searchOpen = false }
        Surface(Modifier.fillMaxSize()) {
            Column(Modifier.fillMaxSize().safeDrawingPadding().imePadding()) {
                Row(Modifier.fillMaxWidth().padding(horizontal = 6.dp).heightIn(min = 56.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    IconButton(onClick = ::back) { Icon(Icons.AutoMirrored.Filled.ArrowBack, t("Wróć", "Back")) }
                    Text(initial?.optString("name") ?: t("Dodaj miejsce", "Add place"),
                        Modifier.weight(1f).semantics { heading() }, style = MaterialTheme.typography.titleLarge,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (!searchOpen) {
                        if (initial != null) IconButton(onClick = { deleting = true }, enabled = !busy) {
                            Icon(Icons.Default.DeleteOutline, t("Usuń zapisane miejsce", "Delete saved place"))
                        }
                        Button(onClick = { save(name.trim(), PlaceResult(camera.latitude, camera.longitude, currentLabel), radius) },
                            enabled = !busy && name.isNotBlank() && canPlace && locate != "user",
                            modifier = Modifier.testTag("placeSave")) { Text(t("Zapisz", "Save")) }
                    }
                }
                (error ?: locationError)?.let {
                    Text(it, Modifier.padding(horizontal = 16.dp).semantics { liveRegion = LiveRegionMode.Polite },
                        color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodyMedium)
                }
                if (searchOpen) {
                    AddressSearch(search, ::select)
                } else {
                    if (!demo) Surface(
                        onClick = { stopLocating(); focus.clearFocus(); searchOpen = true },
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp).fillMaxWidth().testTag("openPlaceSearch"),
                        shape = RoundedCornerShape(28.dp), color = MaterialTheme.colorScheme.surfaceContainerHigh
                    ) {
                        Row(Modifier.heightIn(min = 52.dp).padding(horizontal = 16.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Icon(Icons.Default.Search, null)
                            Text(t("Ulica i numer, miasto", "Street and number, city"), color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                    val map = @Composable { modifier: Modifier ->
                        Box(modifier.clip(RoundedCornerShape(20.dp))) {
                            PlaceMap(camera.latitude, camera.longitude, camera.zoom, radius, { lat, lon, zoom ->
                                stopLocating()
                                focus.clearFocus()
                                camera = MapGeometry(lat, lon, zoom)
                            }, Modifier.fillMaxSize())
                            FilledTonalIconButton(modifier = Modifier.align(Alignment.TopEnd).padding(6.dp).testTag("locatePlace"),
                                onClick = {
                                    focus.clearFocus()
                                    locationError = null
                                    if (context.has(ACCESS_FINE_LOCATION)) locate = "user"
                                    else permission.launch(arrayOf(ACCESS_COARSE_LOCATION, ACCESS_FINE_LOCATION))
                                }, enabled = locate != "user") {
                                if (locate.isNotEmpty()) CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp)
                                else Icon(Icons.Default.MyLocation, t("Użyj bieżącej lokalizacji", "Use current location"))
                            }
                        }
                    }
                    val controls = @Composable { modifier: Modifier ->
                        PlaceControls(modifier, demo, name, { name = it.take(80) }, camera, currentLabel, radius, { meters ->
                            radius = meters
                            if (canPlace) camera = camera.copy(zoom = MapGeometry.zoomForRadius(camera.latitude, meters))
                        }, openCoordinates = { stopLocating(); manual = true })
                    }
                    BoxWithConstraints(Modifier.fillMaxWidth().weight(1f).padding(horizontal = 16.dp, vertical = 6.dp)) {
                        when {
                            demo -> Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
                                Text(t("Tryb demonstracyjny — brak połączeń sieciowych", "Demo mode. No network connections."))
                                controls(Modifier.fillMaxWidth())
                            }
                            maxWidth >= 640.dp -> {
                                val panelWidth = (maxWidth * 0.44f).coerceIn(280.dp, 380.dp)
                                Row(Modifier.fillMaxSize(), horizontalArrangement = Arrangement.spacedBy(20.dp)) {
                                    map(Modifier.weight(1f).fillMaxHeight())
                                    controls(Modifier.width(panelWidth).verticalScroll(rememberScrollState()))
                                }
                            }
                            else -> {
                                val mapHeight = (maxHeight - 242.dp).coerceIn(220.dp, 540.dp)
                                Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
                                    map(Modifier.fillMaxWidth().height(mapHeight))
                                    controls(Modifier.fillMaxWidth())
                                }
                            }
                        }
                    }
                }
            }
        }
        if (manual) CoordinateDialog(camera.takeIf { canPlace }, { manual = false }) {
            select(it)
            manual = false
        }
        if (deleting) AlertDialog(onDismissRequest = { deleting = false },
            title = { Text(t("Usuń zapisane miejsce", "Delete saved place")) },
            text = { Text(initial?.optString("name").orEmpty()) },
            confirmButton = { TextButton(onClick = { deleting = false; remove() }) {
                Text(t("Usuń miejsce", "Remove place"), color = MaterialTheme.colorScheme.error)
            } },
            dismissButton = { TextButton({ deleting = false }) { Text(t("Anuluj", "Cancel")) } })
    }
}

@SuppressLint("MissingPermission")
private suspend fun currentPosition(context: Context): Location? {
    if (!context.has(ACCESS_FINE_LOCATION)) return null
    return withTimeoutOrNull(10_000) {
        suspendCancellableCoroutine { result ->
            val source = CancellationTokenSource()
            result.invokeOnCancellation { source.cancel() }
            val request = CurrentLocationRequest.Builder()
                .setPriority(Priority.PRIORITY_HIGH_ACCURACY)
                .setMaxUpdateAgeMillis(30_000)
                .setDurationMillis(9_000)
                .build()
            try {
                LocationServices.getFusedLocationProviderClient(context)
                    .getCurrentLocation(request, source.token).addOnCompleteListener { task ->
                        if (result.isActive) result.resume(if (task.isSuccessful) task.result else null)
                    }
            } catch (_: SecurityException) {
                result.resume(null)
            }
        }
    }
}

@Composable
private fun AddressSearch(search: suspend (Context, String) -> List<PlaceResult>, choose: (PlaceResult) -> Unit) {
    val context = LocalContext.current
    val keyboard = LocalSoftwareKeyboardController.current
    val focus = remember { FocusRequester() }
    var query by rememberSaveable { mutableStateOf("") }
    var retry by remember { mutableIntStateOf(0) }
    val text = query.trim()
    var results by remember(text, retry) { mutableStateOf<List<PlaceResult>?>(null) }
    var failed by remember(text, retry) { mutableStateOf(false) }
    LaunchedEffect(Unit) { focus.requestFocus() }
    LaunchedEffect(text, retry) {
        if (text.length < 2) return@LaunchedEffect
        if (retry == 0) delay(400)
        try {
            results = search(context, text)
        } catch (_: IOException) {
            failed = true
        }
    }
    Column(Modifier.fillMaxSize()) {
        OutlinedTextField(
            query, { query = it; retry = 0 },
            Modifier.padding(horizontal = 16.dp, vertical = 6.dp).fillMaxWidth().focusRequester(focus).testTag("placeSearch"),
            singleLine = true, shape = RoundedCornerShape(28.dp),
            placeholder = { Text(t("Ulica i numer, miasto", "Street and number, city")) },
            leadingIcon = { Icon(Icons.Default.Search, null) },
            trailingIcon = {
                if (query.isNotEmpty()) IconButton(onClick = { query = ""; retry = 0 }) {
                    Icon(Icons.Default.Close, t("Wyczyść", "Clear"))
                }
            },
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words, imeAction = ImeAction.Search),
            keyboardActions = KeyboardActions(onSearch = { keyboard?.hide(); retry++ })
        )
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())) {
            val message = when {
                text.length < 2 -> t("Zacznij pisać adres i wybierz go z podpowiedzi.", "Start typing the address and pick it from the suggestions.")
                failed -> t("Nie udało się znaleźć adresu. Sprawdź połączenie z internetem i spróbuj ponownie.",
                    "Couldn’t find the address. Check your internet connection and try again.")
                results == null -> {
                    LinearProgressIndicator(Modifier.fillMaxWidth().padding(horizontal = 22.dp))
                    null
                }
                results.isNullOrEmpty() -> t("Nie znaleziono takiego adresu. Dopisz miasto albo kod pocztowy.",
                    "Address not found. Add the city or postcode.")
                else -> null
            }
            if (message != null) Text(message,
                Modifier.padding(horizontal = 22.dp, vertical = 12.dp).semantics { liveRegion = LiveRegionMode.Polite },
                style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            if (failed) TextButton(onClick = { retry++ }, modifier = Modifier.padding(horizontal = 12.dp)) {
                Text(t("Spróbuj ponownie", "Try again"))
            }
            results.orEmpty().forEachIndexed { index, point ->
                ListItem(
                    headlineContent = { Text(point.label) },
                    leadingContent = { Icon(Icons.Default.LocationOn, null, tint = MaterialTheme.colorScheme.primary) },
                    modifier = Modifier.testTag("placeResult$index").clickable { keyboard?.hide(); choose(point) }
                )
            }
        }
    }
}

@Composable
private fun PlaceControls(
    modifier: Modifier, demo: Boolean, name: String, updateName: (String) -> Unit, camera: MapGeometry, currentLabel: String,
    radius: Int, changeRadius: (Int) -> Unit, openCoordinates: () -> Unit
) {
    val focus = LocalFocusManager.current
    val canPlace = camera.zoom >= MapGeometry.PLACEMENT_ZOOM
    val radiusTitle = t("Promień", "Radius")
    Column(modifier.padding(vertical = 6.dp)) {
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clip(RoundedCornerShape(12.dp))
            .testTag("placeCoordinates").clickable(onClick = openCoordinates).padding(horizontal = 4.dp, vertical = 6.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Default.Place, null, tint = MaterialTheme.colorScheme.primary)
            Text(
                if (canPlace) currentLabel.ifEmpty { camera.coordinates() }
                else if (demo) t("Położenie", "Position")
                else t("Przybliż mapę, żeby ustawić pinezkę.", "Zoom in to place the pin."),
                Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite },
                style = MaterialTheme.typography.bodyMedium
            )
            Icon(Icons.Default.Edit, t("Położenie", "Position"), modifier = Modifier.size(20.dp))
        }
        OutlinedTextField(name, updateName, Modifier.fillMaxWidth().testTag("placeName"), singleLine = true,
            label = { Text(t("Nazwa miejsca", "Place name")) }, shape = RoundedCornerShape(16.dp),
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences, imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }))
        Row(Modifier.fillMaxWidth().padding(top = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(radiusTitle, Modifier.weight(1f), style = MaterialTheme.typography.titleSmall)
            Text("$radius m", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.primary)
        }
        Slider(
            value = radii.indices.minBy { kotlin.math.abs(radii[it] - radius) }.toFloat(),
            onValueChange = { changeRadius(radii[it.roundToInt()]) },
            steps = radii.size - 2, valueRange = 0f..radii.lastIndex.toFloat(),
            modifier = Modifier.fillMaxWidth().testTag("placeRadius").semantics {
                contentDescription = radiusTitle
                stateDescription = "$radius m"
            }
        )
        if (!demo) Text(t("Przesuń mapę albo dotknij miejsca, żeby ustawić pinezkę. Okrąg to okolica, w której dostaniesz przypomnienie.",
            "Move the map or tap a spot to place the pin. The circle is the area where you will get the reminder."),
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun CoordinateDialog(initial: MapGeometry?, close: () -> Unit, choose: (PlaceResult) -> Unit) {
    var latitude by rememberSaveable { mutableStateOf(initial?.latitude?.toString().orEmpty()) }
    var longitude by rememberSaveable { mutableStateOf(initial?.longitude?.toString().orEmpty()) }
    val lat = latitude.trim().replace(',', '.').toDoubleOrNull()?.takeIf { it in -MapGeometry.MAX_LATITUDE..MapGeometry.MAX_LATITUDE }
    val lon = longitude.trim().replace(',', '.').toDoubleOrNull()?.takeIf { it in -180.0..180.0 }
    AlertDialog(onDismissRequest = close, title = { Text(t("Położenie", "Position")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                OutlinedTextField(latitude, { latitude = it }, Modifier.testTag("latitude"), singleLine = true, isError = latitude.isNotBlank() && lat == null,
                    label = { Text(t("Szerokość geograficzna", "Latitude")) },
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next))
                OutlinedTextField(longitude, { longitude = it }, Modifier.testTag("longitude"), singleLine = true, isError = longitude.isNotBlank() && lon == null,
                    label = { Text(t("Długość geograficzna", "Longitude")) })
            }
        },
        confirmButton = {
            TextButton(onClick = { if (lat != null && lon != null) choose(PlaceResult(lat, lon, "")) },
                enabled = lat != null && lon != null) { Text(t("Gotowe", "Done")) }
        },
        dismissButton = { TextButton(onClick = close) { Text(t("Anuluj", "Cancel")) } })
}
