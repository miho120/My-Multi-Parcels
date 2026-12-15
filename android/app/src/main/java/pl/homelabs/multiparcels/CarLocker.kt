package pl.homelabs.multiparcels

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.os.SystemClock
import androidx.core.content.ContextCompat
import androidx.core.location.LocationCompat
import com.google.android.gms.location.CurrentLocationRequest
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import com.google.android.gms.tasks.CancellationTokenSource
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.isActive
import kotlinx.coroutines.suspendCancellableCoroutine
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.coroutines.resume

internal data class CarLocker(
    val id: String,
    val carrier: String,
    val point: PickupPoint,
    val deadline: Long? = null,
    val demo: Boolean = false,
) {
    fun label(index: Int, count: Int): String =
        carrierName(carrier) + if (count > 1) " · ${index + 1}/$count" else ""

    fun deadlineLabel(): String? = deadline?.let {
        t("Odbierz do %s", "Collect by %s").format(SimpleDateFormat("dd.MM HH:mm", Locale.getDefault()).format(Date(it)))
    }

    // A changed deadline must not hide an already open door. Opening always requires
    // a current, eligible pickup with the exact ID and location the user confirmed.
    fun active(data: JSONObject) = !demo && data.optString("activeLockerID") == id &&
        data.visibleIncoming().any { it.optString("id") == id && it.optString("carrier") == carrier }

    fun available(data: JSONObject): Boolean = active(data) || carStops(data).any { this in it.lockers }

    fun canOpen(data: JSONObject, again: Boolean): Boolean {
        if (demo) return data.optBoolean("demo")
        if (data.optString("activeLockerID") != (if (again) id else "")) return false
        return carStops(data).any { this in it.lockers } && data.visibleIncoming().any {
            it.optString("id") == id && it.optBoolean("canOpen") && it.optString("status") == "readyForPickup" &&
                it.optLong("deadline", Long.MAX_VALUE) > System.currentTimeMillis()
        }
    }

    private fun permits(data: JSONObject, op: String): Boolean {
        return when (op) {
            "openLocker" -> canOpen(data, false)
            "reopenLocker" -> canOpen(data, true)
            "closeLocker", "lockerStatus" -> active(data)
            else -> false
        }
    }

    // The guard is evaluated again inside the same mutex used by phone, widget and workers.
    // A queued request must not outlive the parked confirmation or switch to a different parcel.
    suspend fun perform(
        op: String,
        snapshot: () -> JSONObject,
        allowed: () -> Boolean,
        locate: suspend () -> Location?,
        send: suspend (String, Array<Pair<String, Any>>, () -> Boolean) -> JSONObject,
    ): Door {
        val scope = currentCoroutineContext()
        val started = SystemClock.elapsedRealtime()
        fun valid() = scope.isActive && allowed() && permits(snapshot(), op)
        if (demo) {
            check(scope.isActive && allowed() && available(snapshot()))
            return when (op) {
                "openLocker", "reopenLocker" -> Door("open", "DEMO · A3", true)
                "closeLocker" -> Door("finished")
                else -> Door("failed")
            }
        }
        check(valid())
        val args = mutableListOf<Pair<String, Any>>("id" to id)
        val opening = op == "openLocker" || op == "reopenLocker"
        val fix = if (opening) locate() else null
        if (opening) {
            if (fix == null || !nearby(fix)) return Door("noFix")
            args += listOf("confirmed" to true, "lat" to fix.latitude, "lon" to fix.longitude,
                "accuracy" to fix.accuracy.toDouble(), "date" to fix.time)
        }
        check(valid())
        val response = send(op, args.toTypedArray()) {
            valid() && (fix == null || (SystemClock.elapsedRealtime() - started <= 15_000 && nearby(fix)))
        }
        val locker = response.optJSONObject("locker")
        if (response.has("error") || response.has("paywall") || locker == null) return Door("failed")
        val phase = locker.optString("phase")
        if (phase == "finished") return Door(phase)
        if (phase !in setOf("open", "notClosed", "checkingClosed") || response.optString("activeLockerID") != id) {
            return Door("failed")
        }
        // Never put raw carrier errors, account details or a pickup code on the projection.
        val compartment = locker.optString("position").ifBlank { locker.optString("name") }
        return Door(phase, compartment, phase != "checkingClosed" && locker.optBoolean("canReopen"),
            warning = locker.optString("message").isNotBlank())
    }

    private fun nearby(fix: Location): Boolean {
        val (lat, lon) = point.coordinates ?: return false
        if (LocationCompat.isMock(fix) || !fix.hasAccuracy() || fix.accuracy !in 0f..50f ||
            SystemClock.elapsedRealtimeNanos() - fix.elapsedRealtimeNanos !in 0L..15_000_000_000L ||
            System.currentTimeMillis() - fix.time !in 0L..15_000L ||
            fix.latitude !in -90.0..90.0 || fix.longitude !in -180.0..180.0) return false
        // ParcelKit also checks the carrier account, target and location at dispatch.
        val distance = FloatArray(1)
        Location.distanceBetween(fix.latitude, fix.longitude, lat, lon, distance)
        return distance[0] <= 100f
    }
}

internal data class Door(
    val phase: String,
    val compartment: String = "",
    val canReopen: Boolean = false,
    val warning: Boolean = false,
) {
    val pending get() = phase in setOf("open", "checkingClosed", "notClosed")
}

internal fun Context.hasPreciseLocation() =
    ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED

@SuppressLint("MissingPermission")
internal suspend fun Context.carLocation(): Location? {
    if (!hasPreciseLocation()) return null
    val token = CancellationTokenSource()
    val request = CurrentLocationRequest.Builder().setPriority(Priority.PRIORITY_HIGH_ACCURACY)
        .setMaxUpdateAgeMillis(0).setDurationMillis(15_000).build()
    return suspendCancellableCoroutine { continuation ->
        continuation.invokeOnCancellation { token.cancel() }
        LocationServices.getFusedLocationProviderClient(this).getCurrentLocation(request, token.token)
            .addOnCompleteListener { continuation.resume(if (it.isSuccessful) it.result else null) }
    }
}
