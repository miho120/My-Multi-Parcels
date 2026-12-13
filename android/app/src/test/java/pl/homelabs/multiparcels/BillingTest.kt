package pl.homelabs.multiparcels

import com.android.billingclient.api.ProductDetails.RecurrenceMode
import java.time.Instant
import org.junit.Assert.*
import org.junit.Test

class BillingTest {
    private val annual = Phase(29_990_000L, "PLN", "29,99 zł", "P1Y", RecurrenceMode.INFINITE_RECURRING, 0)
    private val monthly = annual.copy(price = 5_990_000L, displayPrice = "5,99 zł", period = "P1M")
    private val trial = Phase(0, "PLN", "0 zł", "P14D", RecurrenceMode.FINITE_RECURRING, 1)
    private val lastSecond = Instant.parse("2027-01-31T22:59:59Z").toEpochMilli()

    @Test fun promoIsBasedOnTheActualPriceOfEachPlan() {
        val year = playOffer("annual", null, listOf(annual), "PL", lastSecond)!!
        val month = playOffer("monthly", null, listOf(monthly), "PL", lastSecond)!!
        assertEquals(50, year.discount)
        assertEquals(40, month.discount)
        assertEquals(annual.displayPrice, year.displayPrice)
        assertFalse(year.trial)
        assertFalse(month.trial)
    }

    @Test fun neverClaimDiscountAfterMidnightInPolandOrInOtherStores() {
        assertEquals(lastSecond + 1000L, REGULAR_FROM)
        assertNull(playOffer("annual", null, listOf(annual), "PL", REGULAR_FROM)!!.discount)
        assertNull(playOffer("annual", null, listOf(annual), "DE", lastSecond)!!.discount)
        assertNull(playOffer("annual", null, listOf(annual), null, lastSecond)!!.discount)
        assertNull(playOffer("annual", null, listOf(annual.copy(currency = "EUR")), "PL", lastSecond)!!.discount)
        assertNull(playOffer("annual", null, listOf(annual.copy(price = 59_990_000L)), "PL", lastSecond)!!.discount)
    }

    @Test fun annualSavingsNeverStackWithLaunchDiscountOrCompareDifferentCurrencies() {
        val year = playOffer("annual", null, listOf(annual), "PL", lastSecond)!!
        val month = playOffer("monthly", null, listOf(monthly), "PL", lastSecond)!!
        assertNull(year.annualSavings(month))
        val regularYear = year.copy(amount = 59_990_000L, launch = false)
        val regularMonth = month.copy(amount = 9_990_000L, launch = false)
        assertEquals(49, regularYear.annualSavings(regularMonth))
        assertNull(regularYear.annualSavings(regularMonth.copy(currency = "EUR")))
        assertNull(regularYear.annualSavings(regularMonth.copy(amount = 1_000_000L)))
    }

    @Test fun trialRequiresAnEligibleGoogleOfferAndExactlyTwoWeeksFree() {
        val withTrial = playOffer("annual", "trial-annual", listOf(trial, annual), "PL", lastSecond)!!
        assertTrue(withTrial.trial)
        assertEquals(annual.price, withTrial.amount)
        assertTrue(playOffer("monthly", "trial-monthly", listOf(trial.copy(period = "P2W"), monthly), "PL", lastSecond)!!.trial)
        assertNull(playOffer("annual", null, listOf(trial, annual), "PL", lastSecond))
        assertNull(playOffer("annual", "trial-monthly", listOf(trial, annual), "PL", lastSecond))
        assertNull(playOffer("annual", "trial-annual", listOf(annual), "PL", lastSecond))
        for (invalid in listOf(trial.copy(period = "P7D"), trial.copy(price = 1), trial.copy(cycles = 3))) {
            assertNull(playOffer("annual", "trial-annual", listOf(invalid, annual), "PL", lastSecond))
        }
    }

    @Test fun unknownProductsPeriodsAndPrepaidPlansAreRejected() {
        assertNull(playOffer("lifetime", null, listOf(annual), "PL", lastSecond))
        assertNull(playOffer("monthly", null, listOf(annual), "PL", lastSecond))
        assertNull(playOffer("annual", null, emptyList(), "PL", lastSecond))
        assertNull(playOffer("annual", null, listOf(annual.copy(recurrence = RecurrenceMode.NON_RECURRING)), "PL", lastSecond))
        assertNull(playOffer("annual", null, listOf(annual.copy(price = 0)), "PL", lastSecond))
        assertNull(playOffer("annual", "other", listOf(annual), "PL", lastSecond))
    }

    @Test fun offlineFallbackIsBoundedAndRejectsFutureTimestamps() {
        assertTrue(recentEntitlement(lastSecond, lastSecond + 86_399_999L))
        assertFalse(recentEntitlement(lastSecond, lastSecond + 86_400_000L))
        assertFalse(recentEntitlement(0L, lastSecond))
        assertFalse(recentEntitlement(lastSecond + 1000L, lastSecond))
    }
}
