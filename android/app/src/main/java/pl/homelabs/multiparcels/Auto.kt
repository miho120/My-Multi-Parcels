package pl.homelabs.multiparcels

import android.content.Intent
import android.content.SharedPreferences
import android.net.Uri
import androidx.car.app.CarAppService
import androidx.car.app.CarContext
import androidx.car.app.CarToast
import androidx.car.app.Screen
import androidx.car.app.Session
import androidx.car.app.constraints.ConstraintManager
import androidx.car.app.model.*
import androidx.car.app.validation.HostValidator
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject

/** Usługę rejestruje tylko wariant dla Android Auto (projekcja z telefonu). */
class PickupCarService : CarAppService() {
    override fun createHostValidator(): HostValidator = HostValidator.Builder(this)
        .addAllowedHosts(androidx.car.app.R.array.hosts_allowlist_sample)
        .build()

    override fun onCreateSession(): Session = object : Session() {
        override fun onCreateScreen(intent: Intent): Screen =
            PickupScreen(carContext, application as ParcelApplication)
    }
}

// Do hosta przekazujemy tylko miejsca. Nie przenosimy nazw paczek, numerów ani kodów odbioru.
internal data class PickupPoint(val name: String, val address: String, val coordinates: Pair<Double, Double>?) {
    fun destination(): Uri = Uri.parse(coordinates?.let { "geo:${it.first},${it.second}" }
        ?: "geo:0,0?q=${Uri.encode(address).replace("%20", "+")}")
}

internal fun pickupPoints(data: JSONObject, now: Long = System.currentTimeMillis()): List<PickupPoint> {
    if (data.optBoolean("demo")) return emptyList()
    val profiles = data.objects("profiles").filter { it.optBoolean("canUse") && it.optBoolean("isEnabled") }
        .map { it.optString("id") }.toSet()
    return data.objects("parcels").asSequence()
        .filter { it.optString("direction") == "incoming" && it.optString("status") == "readyForPickup" }
        .filter { !it.optBoolean("hidden", true) && it.optLong("deadline", Long.MAX_VALUE) > now }
        .filter { parcel ->
            val owner = parcel.optString("profileID")
            owner.isBlank() || owner in profiles || parcel.objects("tags").any { it.optString("id") in profiles }
        }
        .sortedBy { it.optLong("deadline", Long.MAX_VALUE) }
        .mapNotNull { item ->
            val lat = item.optDouble("lat")
            val lon = item.optDouble("lon")
            val coords = if (lat in -90.0..90.0 && lon in -180.0..180.0 && (lat != 0.0 || lon != 0.0)) {
                lat to lon
            } else null
            val address = item.optString("address").trim()
            if (address.isEmpty() && coords == null) return@mapNotNull null
            val title = item.optString("point").trim().ifEmpty { t("Punkt odbioru", "Pickup point") }
            PickupPoint(title, address, coords)
        }
        .distinctBy { it.coordinates?.toString() ?: it.address.lowercase() }
        .toList()
}

internal fun SharedPreferences.canShowPoints(): Boolean = getBoolean("androidAuto", false) && !getBoolean("lock", false)

private class PickupScreen(
    context: CarContext,
    private val app: ParcelApplication,
    private val detail: PickupPoint? = null,
) : Screen(context) {
    private var failed = false
    private val prefs = app.prefs
    private val privacyObserver = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
        if (key == "lock" || key == "androidAuto" || key == null) {
            if (prefs.canShowPoints()) loadSnapshot()
            invalidate()
        }
    }

    init {
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                prefs.registerOnSharedPreferenceChangeListener(privacyObserver)
                try {
                    if (prefs.canShowPoints()) loadSnapshot()
                    app.data.map { if (prefs.canShowPoints()) pickupPoints(it) else emptyList() }
                        .distinctUntilChanged().collect { invalidate() }
                } finally {
                    prefs.unregisterOnSharedPreferenceChangeListener(privacyObserver)
                }
            }
        }
    }

    private fun loadSnapshot() {
        if (app.data.value.has("parcels")) return
        lifecycleScope.launch {
            failed = try {
                withTimeoutOrNull(7_500L) { app.execute("snapshot") } == null
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                true
            }
            invalidate()
        }
    }

    override fun onGetTemplate(): Template {
        if (!prefs.canShowPoints()) {
            return message(t("Punkty są ukryte. Sprawdź ustawienia prywatności na telefonie po zaparkowaniu.",
                "Pickup points are hidden. Check privacy settings on your phone when parked."))
        }
        val data = app.data.value
        val title = t("Do odbioru", "To collect")
        val map = PlaceListMapTemplate.Builder().setTitle(title).setHeaderAction(Action.APP_ICON)
        if (!data.has("parcels")) {
            if (failed) return message(t("Nie udało się odczytać punktów odbioru.", "Couldn’t load pickup points."))
            return map.setLoading(true).build()
        }
        val points = pickupPoints(data)
        if (detail != null) {
            if (detail !in points) return message(t("Punkt jest już niedostępny.", "This point is no longer available."))
            return message(detail.address.ifBlank { detail.name }, detail.name, Action.Builder()
                .setTitle(t("Nawiguj", "Directions")).setOnClickListener { navigate(detail) }.build())
        }
        val limit = carContext.getCarService(ConstraintManager::class.java)
            .getContentLimit(ConstraintManager.CONTENT_LIMIT_TYPE_PLACE_LIST)
        val items = ItemList.Builder().setNoItemsMessage(t("Brak punktów odbioru.", "No pickup points."))
        points.take(limit).forEachIndexed { index, point ->
            val row = Row.Builder().setTitle(point.name).setBrowsable(true).setOnClickListener {
                if (available(point)) screenManager.push(PickupScreen(carContext, app, point))
            }
            if (point.address.isNotBlank()) row.addText(point.address)
            point.coordinates?.let { (lat, lon) ->
                val marker = PlaceMarker.Builder().setLabel((index + 1).toString()).build()
                val place = Place.Builder(CarLocation.create(lat, lon)).setMarker(marker).build()
                row.setMetadata(Metadata.Builder().setPlace(place).build())
            }
            items.addItem(row.build())
        }
        return map.setItemList(items.build()).build()
    }

    private fun available(point: PickupPoint): Boolean {
        if (prefs.canShowPoints() && point in pickupPoints(app.data.value)) return true
        invalidate()
        return false
    }

    private fun navigate(point: PickupPoint) {
        if (!available(point)) return
        try {
            carContext.startCarApp(Intent(CarContext.ACTION_NAVIGATE, point.destination()))
        } catch (_: RuntimeException) {
            CarToast.makeText(carContext, t("Brak aplikacji do nawigacji.", "Navigation unavailable."),
                CarToast.LENGTH_SHORT).show()
        }
    }

    // Header w MessageTemplate wymaga Car API 7. Obsługujemy także hosty z API 5 i 6.
    @Suppress("DEPRECATION")
    private fun message(text: String, title: String = "Multi Parcels", action: Action? = null): Template {
        val template = MessageTemplate.Builder(text).setTitle(title)
            .setHeaderAction(if (detail == null) Action.APP_ICON else Action.BACK)
        if (action != null) template.addAction(action)
        return template.build()
    }
}
