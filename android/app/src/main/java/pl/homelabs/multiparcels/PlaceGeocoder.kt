package pl.homelabs.multiparcels

import android.content.Context
import android.location.Address
import android.location.Geocoder
import android.os.Build
import java.io.IOException
import java.util.Locale
import java.util.concurrent.FutureTask
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asExecutor
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull

internal data class PlaceResult(val latitude: Double, val longitude: Double, val label: String)

/** An empty list means no matches. Provider failures are reported separately to the search UI. */
internal suspend fun searchPlaces(context: Context, query: String): List<PlaceResult> {
    val text = query.trim()
    if (text.length < 2) return emptyList()
    return placeSuggestions(lookup(context.applicationContext, query = text))
}

// Unlike the reminder editor, carrier scans can be on any continent.
internal suspend fun lookupRouteCity(context: Context, query: String): List<Address> =
    lookup(context.applicationContext, query = query, preferPoland = false)

/** A missing address must never prevent saving a point picked on the map. */
internal suspend fun addressForPlace(context: Context, latitude: Double, longitude: Double): String? {
    if (latitude !in -90.0..90.0 || longitude !in -180.0..180.0) return null
    return try {
        lookup(context.applicationContext, latitude = latitude, longitude = longitude)
            .firstNotNullOfOrNull { it.placeLabel() }
    } catch (_: IOException) {
        null
    }
}

internal fun placeSuggestions(addresses: List<Address>): List<PlaceResult> = addresses
    .sortedByDescending { it.countryCode.equals("PL", ignoreCase = true) }
    .mapNotNull { address ->
        if (!address.hasLatitude() || !address.hasLongitude() ||
            address.latitude !in -90.0..90.0 || address.longitude !in -180.0..180.0) return@mapNotNull null
        val label = address.placeLabel() ?: return@mapNotNull null
        PlaceResult(address.latitude, address.longitude, label)
    }
    .distinctBy { it.label.lowercase() }
    .take(6)

private fun Address.placeLabel(): String? {
    val street = thoroughfare?.trim()?.ifBlank { null }
    val number = subThoroughfare?.trim()?.ifBlank { null }
    val town = locality?.trim()?.ifBlank { null } ?: subLocality?.trim()
    val firstLine = getAddressLine(0)?.trim()?.ifBlank { null }
    val primary = when {
        street != null && number != null && (!town.isNullOrBlank() || firstLine == null) ->
            if (street.endsWith(" $number", ignoreCase = true)) street else "$street $number"
        else -> firstLine ?: street ?: featureName
    }
    val country = countryName?.trim()?.takeUnless { countryCode.equals("PL", ignoreCase = true) }
    val parts = primary.orEmpty().split(',').map { it.trim() }
        .filter { it.isNotEmpty() && !it.equals(countryName, ignoreCase = true) }.toMutableList()
    for (part in listOfNotNull(town, country)) {
        if (part.isNotBlank() && parts.none { it.equals(part, true) || it.endsWith(" $part", true) }) parts += part
    }
    return parts.joinToString(", ").ifBlank { null }
}

// Some older system geocoders block even after interruption. Limit outstanding calls and
// detach cancelled requests so typing another character never waits for the previous result.
@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
private val geocoderWorkers = Dispatchers.IO.limitedParallelism(2).asExecutor()

// Android treats the bounds as a preference. Poland is the currently supported region.
private const val SOUTH = 49.0
private const val WEST = 14.1
private const val NORTH = 54.9
private const val EAST = 24.2

@Suppress("DEPRECATION")
private suspend fun lookup(
    context: Context,
    query: String? = null,
    latitude: Double = 0.0,
    longitude: Double = 0.0,
    preferPoland: Boolean = true
): List<Address> = withTimeoutOrNull(8_000L) {
    suspendCancellableCoroutine<List<Address>> { result ->
        val request = FutureTask<Unit> {
            try {
                if (!Geocoder.isPresent()) throw IOException("Geocoder unavailable")
                val geocoder = Geocoder(context, Locale.forLanguageTag("$language-PL"))
                if (Build.VERSION.SDK_INT >= 33) {
                    val listener = object : Geocoder.GeocodeListener {
                        override fun onGeocode(addresses: List<Address>) {
                            if (result.isActive) result.resume(addresses)
                        }

                        override fun onError(errorMessage: String?) {
                            if (result.isActive) result.resumeWithException(IOException("Geocoder unavailable"))
                        }
                    }
                    when {
                        query == null -> geocoder.getFromLocation(latitude, longitude, 1, listener)
                        preferPoland -> geocoder.getFromLocationName(query, 10, SOUTH, WEST, NORTH, EAST, listener)
                        else -> geocoder.getFromLocationName(query, 10, listener)
                    }
                } else {
                    val addresses = when {
                        query == null -> geocoder.getFromLocation(latitude, longitude, 1)
                        preferPoland -> geocoder.getFromLocationName(query, 10, SOUTH, WEST, NORTH, EAST)
                        else -> geocoder.getFromLocationName(query, 10)
                    }
                    if (result.isActive) result.resume(addresses.orEmpty())
                }
            } catch (error: Exception) {
                if (result.isActive) result.resumeWithException(IOException("Geocoder unavailable", error))
            }
        }
        result.invokeOnCancellation { request.cancel(true) }
        geocoderWorkers.execute(request)
    }
} ?: throw IOException("Geocoder timed out")
