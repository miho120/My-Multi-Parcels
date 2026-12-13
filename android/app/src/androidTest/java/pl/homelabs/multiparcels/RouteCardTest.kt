package pl.homelabs.multiparcels

import android.graphics.Bitmap
import android.location.Address
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.util.Locale
import java.util.concurrent.ConcurrentLinkedQueue
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class RouteCardTest {
    @get:Rule val compose = createComposeRule()

    private val levels = ConcurrentLinkedQueue<Int>()
    private var opened: String? = null
    private val destination = stop("GDA84M", 54.35, 18.64, "destination")
    private val route = listOf(
        stop("Kraków", 50.06, 19.94, "origin"),
        stop("Łódź", 51.76, 19.46, "waypoint"),
        stop("Toruń", 53.01, 18.61, "current"),
        destination
    )

    private fun stop(name: String, lat: Double, lon: Double, role: String) = JSONObject()
        .put("name", name).put("lat", lat).put("lon", lon).put("role", role)

    private fun showRoute(stops: List<JSONObject>, demo: Boolean = false) {
        val tile = Bitmap.createBitmap(256, 256, Bitmap.Config.ARGB_8888)
        compose.setContent {
            MaterialTheme {
                CompositionLocalProvider(LocalMapTileLoader provides { _, zoom, _, _ ->
                    levels.add(zoom)
                    tile
                }) {
                    Column {
                        RouteCard(stops, demo) { opened = it }
                    }
                }
            }
        }
        compose.mainClock.advanceTimeBy(1_000)
        compose.waitForIdle()
    }

    @Test fun oneKnownLockerStillShowsAMap() {
        showRoute(listOf(destination))
        compose.onNodeWithTag("routeMap").assertIsDisplayed().assertContentDescriptionEquals(
            t("Miejsce przeznaczenia", "Destination") + " · GDA84M"
        )
        assertTrue(levels.isNotEmpty())
        compose.runOnIdle { assertNull(opened) }
        compose.onNodeWithTag("externalRouteMap").performClick()
        compose.runOnIdle { assertEquals("https://www.google.com/maps/search/?api=1&query=54.35,18.64", opened) }
    }

    @Test fun severalStopsAllowZoomingWithoutOpeningAnExternalApp() {
        showRoute(route)
        compose.onNodeWithTag("routeMap").assertIsDisplayed()
        val initial = levels.first()
        compose.onNodeWithTag("routeMapZoomIn").assertIsEnabled().performClick()
        compose.mainClock.advanceTimeBy(1_000)
        compose.waitForIdle()
        assertTrue(levels.any { it > initial })
        compose.onNodeWithTag("routeMapReset").assertIsDisplayed().performClick()
        compose.onNodeWithTag("routeMapReset").assertDoesNotExist()
        compose.onNodeWithTag("routeMapZoomOut").assertIsEnabled().performClick()
        compose.runOnIdle { assertNull(opened) }
    }

    @Test fun demoDoesNotRequestTiles() {
        showRoute(route, demo = true)
        compose.onNodeWithTag("routeMap").assertIsDisplayed()
        compose.onNodeWithTag("externalRouteMap").assertDoesNotExist()
        compose.onNodeWithTag("routeMapZoomIn").assertDoesNotExist()
        assertTrue(levels.isEmpty())
    }

    @Test fun carrierOriginalIsAvailableOnlyOnRequest() {
        val original = "Stored Parcel - Temporary Parcel Locker\nWhat does it mean that the Parcel Locker is temporary?"
        val title = t("Paczka magazynowana w tymczasowym automacie Paczkomat",
            "Parcel stored in a temporary Paczkomat locker")
        val event = JSONObject().put("title", title).put("summary", "temporaryLocker").put("original", original)
        compose.setContent {
            MaterialTheme { TimelineEvent(event, latest = true, last = true) }
        }
        compose.onNodeWithText(title).assertIsDisplayed()
        compose.onNodeWithText(t("Sprawdź w powiadomieniu InPost, w którym automacie jest paczka.",
            "Check your InPost notification for the parcel locker location.")).assertIsDisplayed()
        val carrierText = compose.onNodeWithText("Parcel Locker is temporary?", substring = true, useUnmergedTree = true)
        carrierText.assertDoesNotExist()
        compose.onNodeWithTag("historyOriginal").performClick()
        carrierText.assertIsDisplayed()
        compose.onNodeWithTag("historyOriginal").performClick()
        carrierText.assertDoesNotExist()
        compose.onNodeWithText(title).assertIsDisplayed()
    }
}

@RunWith(AndroidJUnit4::class)
class RouteCityTest {
    private fun city(name: String?, country: String) = Address(Locale.GERMANY).apply {
        locality = name
        countryCode = country
        latitude = 50.94
        longitude = 6.96
    }

    @Test fun matchesDiacriticsAndTransliterationsOnlyInTheRightCountry() {
        val matches = listOf(city("Köln", "AT"), city("Bonn", "DE"), city("Köln", "DE"))
        val expected = PlaceResult(50.94, 6.96, "Köln")
        assertEquals(expected, matchedRouteCity("Koeln, Germany", matches))
        assertEquals(expected, matchedRouteCity("Köln, DE", matches))
    }

    @Test fun rejectsNamesakesCountryCentroidsAndInvalidPositions() {
        val candidates = listOf(
            city("Köln", "AT"),
            city(null, "DE"),
            city("Bonn", "DE"),
            city("Köln", "DE").apply { clearLatitude() },
            city("Köln", "DE").apply { longitude = 190.0 },
            city("Köln", "DE").apply { latitude = 0.0; longitude = 0.0 }
        )
        assertNull(matchedRouteCity("Koeln, Germany", candidates))
    }
}
