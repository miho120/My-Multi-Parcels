package pl.homelabs.multiparcels

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CarrierConnectionTest {
    @get:Rule val ui = createComposeRule()

    private val profile = JSONObject().put("id", "p1").put("displayName", "Dom")
    private val terms = "https://example.test/terms"

    @Test fun readingTermsAndCheckingTheBoxDoNotStartLogin() {
        val opened = mutableListOf<String>()
        val cancelled = mutableStateOf(false)
        ui.setContent {
            MaterialTheme {
                if (cancelled.value) {
                    Text("Cancelled", Modifier.testTag("cancelled"))
                } else {
                    CarrierConnectionGate(profile, "gls", null, 3, terms, { cancelled.value = true },
                        openTerms = { opened.add(it) }) {
                        Text("Login", Modifier.testTag("loginSession"))
                    }
                }
            }
        }
        ui.awaitTag("carrierConfirmation")
        ui.onNodeWithTag("confirmConnection").assertIsNotEnabled()
        ui.onNodeWithTag("carrierTerms").performScrollTo().performClick()
        ui.onNodeWithTag("carrierConfirmation").assertIsOff().performScrollTo().performClick().assertIsOn()
        ui.onNodeWithTag("carrierTerms").performScrollTo().performClick()
        ui.runOnIdle { assertEquals(listOf(terms, terms), opened) }
        ui.onNodeWithTag("carrierConfirmation").assertIsOn()
        ui.onNodeWithTag("confirmConnection").assertIsEnabled()
        ui.onNodeWithTag("loginSession").assertDoesNotExist()
        ui.onNodeWithTag("cancelConnection").performScrollTo().performClick()
        ui.awaitTag("cancelled")
        ui.onNodeWithTag("loginSession").assertDoesNotExist()
    }

    @Test fun confirmationIsBoundToOneConnectionAndNoticeVersion() {
        val carrier = mutableStateOf("dpd")
        val version = mutableIntStateOf(1)
        val target = mutableStateOf(profile)
        val account = mutableStateOf<String?>(null)
        ui.setContent {
            MaterialTheme {
                CarrierConnectionGate(target.value, carrier.value, account.value, version.intValue, terms,
                    onDismiss = {}, openTerms = { false }) { confirmed ->
                    Text(confirmed?.toString() ?: "renew", Modifier.testTag("loginSession"))
                }
            }
        }
        fun select() {
            ui.awaitTag("carrierConfirmation")
            ui.onNodeWithTag("carrierConfirmation").assertIsOff().performScrollTo().performClick()
            ui.onNodeWithTag("confirmConnection").assertIsEnabled()
        }
        select()
        ui.runOnIdle { carrier.value = "inpost" }
        select()
        ui.runOnIdle { target.value = JSONObject().put("id", "p2").put("displayName", "Praca") }
        select()
        ui.runOnIdle { version.intValue = 2 }
        select()
        ui.onNodeWithTag("loginSession").assertDoesNotExist()
        ui.onNodeWithTag("confirmConnection").performScrollTo().performClick()
        ui.awaitNode(hasText("2"))
        ui.onNodeWithTag("loginSession").assertTextEquals("2")
        ui.runOnIdle { account.value = "existing-account" }
        ui.awaitNode(hasText("renew"))
        ui.onNodeWithTag("carrierConfirmation").assertDoesNotExist()
        ui.onNodeWithTag("loginSession").assertTextEquals("renew")
    }
}
