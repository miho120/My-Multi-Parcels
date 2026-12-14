package pl.homelabs.multiparcels

import android.content.Context
import android.graphics.Bitmap
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.IOException
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PlaceEditorTest {
    @get:Rule val compose = createComposeRule()
    private val warsaw = PlaceResult(52.22968, 21.01222, "Prosta 1, Warszawa")
    private val poznan = PlaceResult(52.40821, 16.93232, "Prosta 1, Poznań")
    private val office = JSONObject().put("name", "Biuro").put("radius", 500)
        .put("lat", warsaw.latitude).put("lon", warsaw.longitude).put("label", warsaw.label)
    private var saved: Triple<String, PlaceResult, Int>? = null

    private fun showEditor(
        initial: JSONObject? = null, demo: Boolean = false,
        search: suspend (Context, String) -> List<PlaceResult> = { _, _ -> emptyList() },
        reverse: suspend (Context, Double, Double) -> String? = { _, _, _ -> null }
    ) {
        val tile = Bitmap.createBitmap(256, 256, Bitmap.Config.ARGB_8888)
        compose.setContent {
            MaterialTheme {
                CompositionLocalProvider(LocalMapTileLoader provides { _, _, _, _ -> tile }) {
                    PlaceEditor(
                        initial = initial, first = initial == null, demo = demo, busy = false, error = null,
                        close = {}, remove = {}, save = { name, point, radius -> saved = Triple(name, point, radius) },
                        search = search, reverse = reverse, autoLocate = false
                    )
                }
            }
        }
        compose.awaitTag("placeName")
    }

    private fun searchAddress() {
        compose.onNodeWithTag("openPlaceSearch").performClick()
        compose.onNodeWithTag("placeSearch").performClick().performTextInput("Prosta 1")
        compose.mainClock.advanceTimeBy(1_000)
    }

    @Test fun firstPlaceRequiresAPointAndSavesTheChosenSuggestion() {
        showEditor(search = { _, query -> if (query == "Prosta 1") listOf(warsaw, poznan) else emptyList() })
        val home = t("Dom", "Home")
        compose.onNodeWithTag("placeName").assertTextContains(home)
        compose.onNodeWithTag("placeSave").assertIsNotEnabled()
        searchAddress()
        compose.onNodeWithTag("placeResult0").assertTextContains(warsaw.label)
        compose.onNodeWithTag("placeResult1").assertTextContains(poznan.label).performScrollTo().performClick()
        compose.onNodeWithTag("placeSearch").assertDoesNotExist()
        compose.onNodeWithText(poznan.label).assertExists()
        compose.onNodeWithTag("placeSave").assertIsEnabled().performClick()
        compose.runOnIdle { assertEquals(Triple(home, poznan, 200), saved) }
    }

    @Test fun tappingMapSavesTheTappedLocationAndItsAddress() {
        var lookedUp: PlaceResult? = null
        showEditor(reverse = { _, lat, lon ->
            lookedUp = PlaceResult(lat, lon, "Wybrane miejsce")
            lookedUp?.label
        })
        compose.onNodeWithTag("placeMap").performTouchInput { click(percentOffset(0.3f, 0.4f)) }
        compose.mainClock.advanceTimeBy(1_000)
        compose.onNodeWithTag("placeSave").assertIsEnabled().performClick()
        compose.runOnIdle {
            val point = requireNotNull(lookedUp)
            // Tapping above and left of center picks a point to the northwest at any density.
            assertTrue(point.latitude > 52.07 && point.longitude < 19.48)
            assertEquals(point, saved?.second)
        }
    }

    @Test fun failedSearchWhileEditingKeepsOriginalAddressAndRadius() {
        showEditor(initial = office, search = { _, _ -> throw IOException("offline") })
        searchAddress()
        compose.onNodeWithText(t("Spróbuj ponownie", "Try again")).assertHasClickAction()
        compose.onNodeWithTag("placeResult0").assertDoesNotExist()
        compose.onNodeWithContentDescription(t("Wróć", "Back")).performClick()
        compose.onNodeWithTag("placeName").assertTextContains("Biuro").performScrollTo().performTextClearance()
        compose.onNodeWithTag("placeSave").assertIsNotEnabled()
        compose.onNodeWithTag("placeName").performTextReplacement("Praca")
        compose.onNodeWithTag("placeSave").assertIsEnabled().performClick()
        compose.runOnIdle { assertEquals(Triple("Praca", warsaw, 500), saved) }
    }

    @Test fun demoUsesManualCoordinatesWithoutNetworkOrGps() {
        showEditor(demo = true, search = { _, _ -> error("Unexpected search") },
            reverse = { _, _, _ -> error("Unexpected lookup") })
        compose.onNodeWithTag("placeMap").assertDoesNotExist()
        compose.onNodeWithTag("openPlaceSearch").assertDoesNotExist()
        compose.onNodeWithTag("locatePlace").assertDoesNotExist()
        compose.onNodeWithTag("placeCoordinates").performClick()
        compose.onNodeWithTag("latitude").performTextReplacement("52,23")
        compose.onNodeWithTag("longitude").performTextReplacement("181")
        compose.onNodeWithText(t("Gotowe", "Done")).assertIsNotEnabled()
        compose.onNodeWithTag("longitude").performTextReplacement("21.01")
        compose.onNodeWithText(t("Gotowe", "Done")).performClick()
        compose.mainClock.advanceTimeBy(1_000)
        compose.onNodeWithTag("placeSave").assertIsEnabled().performClick()
        compose.runOnIdle { assertEquals(PlaceResult(52.23, 21.01, ""), saved?.second) }
    }

    @Test fun changingZoomAndRadiusLeavesPinAndAddressInPlace() {
        showEditor(initial = office)
        compose.onNodeWithTag("placeMapZoomIn").performClick()
        compose.onNodeWithTag("placeMapZoomOut").performClick()
        compose.onNodeWithTag("placeRadius").performSemanticsAction(SemanticsActions.SetProgress) { it(0f) }
        compose.onNodeWithTag("placeSave").performClick()
        compose.runOnIdle { assertEquals(Triple("Biuro", warsaw, 100), saved) }
    }

    @Test fun movingPinWithoutReverseGeocodingDoesNotKeepTheOldAddress() {
        showEditor(initial = office)
        compose.onNodeWithTag("placeMap").performTouchInput { click(percentOffset(0.3f, 0.4f)) }
        compose.mainClock.advanceTimeBy(1_000)
        compose.onNodeWithTag("placeSave").assertIsEnabled().performClick()
        compose.runOnIdle {
            val point = requireNotNull(saved).second
            assertTrue(point.latitude > warsaw.latitude && point.longitude < warsaw.longitude)
            assertEquals("", point.label)
        }
    }
}
