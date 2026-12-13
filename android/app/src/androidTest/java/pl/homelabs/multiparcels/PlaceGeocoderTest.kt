package pl.homelabs.multiparcels

import android.location.Address
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PlaceGeocoderTest {
    private fun address() = Address(Locale.forLanguageTag("pl-PL")).apply {
        latitude = 52.23
        longitude = 21.01
        locality = "Warszawa"
        countryCode = "PL"
        countryName = "Polska"
    }

    @Test fun preservesHouseNumbersAndDistinctCitiesWithTheSameStreet() {
        val street = address().apply { thoroughfare = "Długa"; subThoroughfare = "12A" }
        val duplicate = address().apply { thoroughfare = "DŁUGA 12A"; subThoroughfare = "12A" }
        val other = address().apply {
            latitude = 54.35
            longitude = 18.65
            locality = "Gdańsk"
            setAddressLine(0, "Długa 12A")
        }
        assertEquals(
            listOf(PlaceResult(52.23, 21.01, "Długa 12A, Warszawa"), PlaceResult(54.35, 18.65, "Długa 12A, Gdańsk")),
            placeSuggestions(listOf(street, duplicate, other))
        )
    }

    @Test fun prefersPolishAddressesAndKeepsForeignResultsWithoutDuplicatingTheCity() {
        val local = address().apply { setAddressLine(0, "Złota 1, 00-001 Warszawa, Polska") }
        val foreign = address().apply {
            latitude = 52.52
            longitude = 13.41
            locality = "Berlin"
            countryCode = "DE"
            countryName = "Niemcy"
        }
        val results = placeSuggestions(listOf(foreign, local))
        assertEquals(listOf("Złota 1, 00-001 Warszawa", "Berlin, Niemcy"), results.map { it.label })
    }

    @Test fun missingOrInvalidPositionsAreDiscardedBeforeApplyingTheLimit() {
        val invalid = listOf(address().apply { clearLatitude() }, address().apply { longitude = 181.0 })
        val cities = (1..8).map { n -> address().apply { locality = "Miasto $n"; longitude += n / 100.0 } }
        assertEquals((1..6).map { "Miasto $it" }, placeSuggestions(invalid + cities).map { it.label })
    }
}
