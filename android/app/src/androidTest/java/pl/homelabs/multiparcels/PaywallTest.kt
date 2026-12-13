package pl.homelabs.multiparcels

import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.Density
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

// Testujemy ekran i przekazanie wybranej oferty bez uruchamiania prawdziwej płatności.
@RunWith(AndroidJUnit4::class)
class PaywallTest {
    @get:Rule val compose = createComposeRule()
    private val annual = ProOffer(Plan.ANNUAL, "29,99 zł", 29_990_000L, "PLN", trial = true, launch = true)
    private val monthly = ProOffer(Plan.MONTHLY, "5,99 zł", 5_990_000L, "PLN", trial = false, launch = true)
    private val plans = ProState(hasPro = false, offers = listOf(annual, monthly))

    @Test fun changingPlanUpdatesTheTrialAndCheckout() {
        var purchase: ProOffer? = null
        compose.setContent {
            MaterialTheme { ProContent(plans, {}, {}, { purchase = it }) }
        }
        compose.onNodeWithTag("plan-annual").assertIsSelected()
        compose.onNodeWithTag("subscribe")
            .assertTextContains(t("Wypróbuj za darmo przez 14 dni", "Try free for 14 days"))
        compose.onNodeWithTag("plan-monthly").performScrollTo().performClick()
        compose.onNodeWithTag("plan-monthly").assertIsSelected()
        compose.onNodeWithTag("plan-annual").assertIsNotSelected()
        compose.onNodeWithTag("subscribe").performScrollTo()
            .assertTextContains(t("Subskrybuj Pro", "Subscribe to Pro")).performClick()
        compose.runOnIdle { assertEquals(monthly, purchase) }
    }

    @Test fun pendingDoesNotPermitAnotherPurchaseAndActiveOffersManagementOnly() {
        val state = mutableStateOf(plans.copy(notice = ProNotice.PENDING))
        compose.setContent {
            MaterialTheme { ProContent(state.value, {}, {}, { fail("Unexpected checkout") }) }
        }
        compose.onNodeWithTag("subscribe").assertIsNotEnabled()
        compose.runOnIdle { state.value = ProState(hasPro = true) }
        compose.onNodeWithTag("subscribe").assertDoesNotExist()
        compose.onNodeWithText(t("Zarządzaj subskrypcją", "Manage subscription"))
            .performScrollTo().assertHasClickAction()
    }

    @Test fun unavailableStoreStillAllowsRetryRestoreAndDismissalWithLargeText() {
        var dismissed = false
        val requests = mutableListOf<Boolean>()
        compose.setContent {
            MaterialTheme {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 1.8f)) {
                    ProContent(ProState(false, notice = ProNotice.UNAVAILABLE), { dismissed = true },
                        { requests.add(it) }, { fail("Unexpected checkout") })
                }
            }
        }
        compose.onNodeWithTag("subscribe").assertDoesNotExist()
        compose.onNodeWithText(t("Spróbuj ponownie", "Try again")).performScrollTo().performClick()
        compose.onNodeWithText(t("Przywróć zakupy", "Restore purchases")).performScrollTo().performClick()
        compose.onNodeWithContentDescription(t("Zamknij", "Close")).assertIsDisplayed().performClick()
        compose.runOnIdle {
            assertEquals(listOf(false, true), requests)
            assertTrue(dismissed)
        }
    }
}
