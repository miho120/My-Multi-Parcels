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

// Identyfikatory zostają w telefonie. Host nie dostaje nazw paczek, numerów ani kodów odbioru.
internal data class PickupPoint(val name: String, val address: String, val coordinates: Pair<Double, Double>?) {
    fun destination(): Uri = Uri.parse(coordinates?.let { "geo:${it.first},${it.second}" }
        ?: "geo:0,0?q=${Uri.encode(address).replace("%20", "+")}")
}

internal data class PickupStop(val point: PickupPoint, val lockers: List<CarLocker>)

internal fun pickupPoints(data: JSONObject, now: Long = System.currentTimeMillis()) =
    pickupStops(data, now).map { it.point }

// W trybie demonstracyjnym nigdy nie odczytujemy przesyłek ani pozycji telefonu.
internal fun carStops(data: JSONObject): List<PickupStop> {
    if (!data.optBoolean("demo")) return pickupStops(data, System.currentTimeMillis())
    val point = PickupPoint("DEMO", "Warszawa", 52.2319 to 21.0067)
    return listOf(PickupStop(point, listOf(CarLocker("demo", "inpost", point, demo = true))))
}

private fun pickupStops(data: JSONObject, now: Long): List<PickupStop> {
    val active = data.optString("activeLockerID")
    return data.visibleIncoming().asSequence()
        .filter {
            (active.isNotEmpty() && it.optString("id") == active) ||
                (it.optString("status") == "readyForPickup" && it.optLong("deadline", Long.MAX_VALUE) > now)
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
            val point = PickupPoint(title, address, coords)
            val id = item.optString("id")
            val carrier = item.optString("carrier")
            val locker = if (coords != null && id.isNotBlank() && carrier in setOf("inpost", "dhl") &&
                (if (active.isEmpty()) item.optBoolean("canOpen") else active == id)) {
                CarLocker(id, carrier, point, item.optLong("deadline").takeIf { it > 0 })
            } else null
            point to locker
        }
        .groupBy { (point, _) -> point.coordinates?.toString() ?: point.address.lowercase() }
        .values.map { group ->
            PickupStop(group.first().first, group.mapNotNull { it.second }.distinctBy { it.id })
        }
}

internal fun SharedPreferences.canShowPoints(): Boolean = getBoolean("androidAuto", false) && !getBoolean("lock", false)

private class PickupScreen(
    context: CarContext,
    private val app: ParcelApplication,
    private val detail: PickupPoint? = null,
    private val choosing: Boolean = false,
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
                    app.data.map { if (prefs.canShowPoints()) carStops(it) else emptyList() }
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
        val points = carStops(data)
        if (detail != null) {
            val stop = points.find { it.point == detail } ?: return unavailable()
            val lockers = stop.lockers
            if (choosing) return if (lockers.isEmpty()) unavailable() else choose(stop)
            val directions = Action.Builder().setTitle(t("Nawiguj", "Directions"))
                .setOnClickListener { navigate(detail) }.build()
            val collect = if (lockers.isEmpty()) null else parkedAction(t("Odbiór", "Pickup")) {
                if (!available(stop)) return@parkedAction
                if (lockers.size == 1) showLocker(stop, 0)
                else screenManager.push(PickupScreen(carContext, app, detail, choosing = true))
            }
            return message(detail.address.ifBlank { detail.name }, detail.name, directions, collect)
        }
        val limit = carContext.getCarService(ConstraintManager::class.java)
            .getContentLimit(ConstraintManager.CONTENT_LIMIT_TYPE_PLACE_LIST)
        val items = ItemList.Builder().setNoItemsMessage(t("Brak punktów odbioru.", "No pickup points."))
        points.take(limit).forEachIndexed { index, stop ->
            val point = stop.point
            val row = Row.Builder().setTitle(point.name).setBrowsable(true).setOnClickListener {
                if (available(stop)) screenManager.push(PickupScreen(carContext, app, point))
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

    @Suppress("DEPRECATION")
    private fun choose(stop: PickupStop): Template {
        val limit = carContext.getCarService(ConstraintManager::class.java)
            .getContentLimit(ConstraintManager.CONTENT_LIMIT_TYPE_LIST)
        val items = ItemList.Builder()
        stop.lockers.take(limit).forEachIndexed { index, locker ->
            val row = Row.Builder().setTitle(locker.label(index, stop.lockers.size)).setBrowsable(true)
                .setOnClickListener(ParkedOnlyOnClickListener.create { showLocker(stop, index) })
            locker.deadlineLabel()?.let { row.addText(it) }
            items.addItem(row.build())
        }
        return ListTemplate.Builder().setTitle(t("Wybierz paczkę", "Select a parcel"))
            .setHeaderAction(Action.BACK).setSingleList(items.build()).build()
    }

    private fun showLocker(stop: PickupStop, index: Int) {
        if (!available(stop)) return
        val locker = stop.lockers[index]
        screenManager.push(CarLockerScreen(carContext, app, locker, locker.label(index, stop.lockers.size)))
    }

    private fun available(stop: PickupStop): Boolean {
        if (lifecycle.currentState == Lifecycle.State.RESUMED && prefs.canShowPoints() && stop in carStops(app.data.value)) return true
        invalidate()
        return false
    }

    private fun navigate(point: PickupPoint) {
        if (!prefs.canShowPoints() || carStops(app.data.value).none { it.point == point }) return
        try {
            carContext.startCarApp(Intent(CarContext.ACTION_NAVIGATE, point.destination()))
        } catch (_: RuntimeException) {
            CarToast.makeText(carContext, t("Brak aplikacji do nawigacji.", "Navigation unavailable."),
                CarToast.LENGTH_SHORT).show()
        }
    }

    // Header w MessageTemplate wymaga Car API 7. Obsługujemy także hosty z API 5 i 6.
    @Suppress("DEPRECATION")
    private fun message(text: String, title: String = "Multi Parcels", vararg actions: Action?): Template {
        val template = MessageTemplate.Builder(text).setTitle(title)
            .setHeaderAction(if (detail == null) Action.APP_ICON else Action.BACK)
        actions.filterNotNull().forEach { template.addAction(it) }
        return template.build()
    }

    private fun unavailable() = message(t("Punkt jest już niedostępny.", "This point is no longer available."))
}
