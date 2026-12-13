package pl.homelabs.multiparcels

import android.location.Address
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import java.io.IOException
import java.text.Normalizer
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.isActive
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONArray
import org.json.JSONObject

/** Only the currently open detail can send pending city names to the system geocoder. */
@Composable
internal fun ResolveRoutePlaces(vm: ParcelViewModel, parcel: JSONObject) {
    if (vm.demo || !vm.settings.optBoolean("showMap", true)) return
    val queries = parcel.strings("routeQueries")
    val id = parcel.optString("id")
    if (queries.isEmpty() || id.isBlank()) return
    val app = vm.app
    // Saving a batch changes the snapshot. Do not start another batch on recomposition.
    LaunchedEffect(app, id) {
        val results = JSONArray()
        withContext(Dispatchers.IO) {
            withTimeoutOrNull(12_000) {
                for (query in queries.take(12)) {
                    val addresses = try {
                        lookupRouteCity(app, query)
                    } catch (_: IOException) {
                        // Network errors must not poison PlaceBook's seven-day negative cache.
                        break
                    }
                    val match = matchedRouteCity(query, addresses)
                    val item = JSONObject().put("query", query)
                    if (match == null) item.put("missing", true)
                    else item.put("lat", match.latitude).put("lon", match.longitude).put("name", match.label)
                    results.put(item)
                }
            }
        }
        if (results.length() == 0) return@LaunchedEffect
        try {
            app.execute("routePlaces", "id" to id, "results" to results) { isActive }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            // An optional map enrichment must not prevent opening the local history.
        }
    }
}

private fun String.placeKey(): String =
    Normalizer.normalize(lowercase(Locale.ROOT).replace('ł', 'l'), Normalizer.Form.NFD).filter(Char::isLetter)

private val countryLanguages = listOf("en", "pl", "de", "fr", "es", "it", "nl", "cs").map(Locale::forLanguageTag)
private val countryAliases = mapOf(
    "uk" to "GB", "greatbritain" to "GB", "england" to "GB", "scotland" to "GB", "wales" to "GB",
    "usa" to "US", "unitedstatesofamerica" to "US", "czechrepublic" to "CZ", "holland" to "NL",
    "thenetherlands" to "NL", "turkey" to "TR", "uae" to "AE", "mainlandchina" to "CN",
    "chinamainland" to "CN", "slovakrepublic" to "SK", "republicofireland" to "IE"
)

private fun Address.matchesCountry(country: String): Boolean {
    val code = countryCode?.uppercase(Locale.ROOT) ?: return false
    if (code.length != 2 || code.any { it !in 'A'..'Z' }) return false
    val key = country.placeKey()
    if (key.isEmpty()) return false
    countryAliases[key]?.let { return it == code }
    if (key.length == 2) return code.equals(key, ignoreCase = true)
    if (countryName?.placeKey() == key) return true
    val region = Locale.Builder().setRegion(code).build()
    return countryLanguages.any { region.getDisplayCountry(it).placeKey() == key }
}

// Never use a country centroid, a namesake across the border or an unrelated first result.
internal fun matchedRouteCity(query: String, candidates: List<Address>): PlaceResult? {
    val parts = query.split(',').map(String::trim)
    if (parts.size !in 2..3) return null
    val city = parts.first().placeKey()
    if (city.isBlank()) return null
    for (address in candidates) {
        if (!address.hasLatitude() || !address.hasLongitude() ||
            address.latitude !in -90.0..90.0 || address.longitude !in -180.0..180.0 ||
            (address.latitude == 0.0 && address.longitude == 0.0) || !address.matchesCountry(parts.last())) continue
        val name = address.locality?.trim()?.takeIf { it.isNotBlank() } ?: continue
        val variants = listOfNotNull(name, address.featureName, address.getAddressLine(0)?.substringBefore(','))
        val matched = variants.any { variant ->
            val original = variant.lowercase(Locale.ROOT)
            original.placeKey() == city ||
                original.replace("ö", "oe").replace("ä", "ae").replace("ü", "ue").replace("ß", "ss").placeKey() == city
        }
        if (matched) return PlaceResult(address.latitude, address.longitude, name)
    }
    return null
}
