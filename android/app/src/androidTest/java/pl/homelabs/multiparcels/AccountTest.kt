package pl.homelabs.multiparcels

import android.net.Uri
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CarrierRedirectTest {
    @Test fun businessSignInWaitsForTheExactHttpsSite() {
        assertTrue(Uri.parse("https://business.allegro.pl/").isAllegroBusinessPage())
        assertTrue(Uri.parse("https://business.allegro.pl:443/moje-allegro/zakupy").isAllegroBusinessPage())
        for (page in listOf(
            "https://allegro.pl/", "https://allegro.pl/login?next=https://business.allegro.pl/",
            "https://login.business.allegro.pl/", "https://business.allegro.pl.invalid/",
            "https://user@business.allegro.pl/", "http://business.allegro.pl/", "https://business.allegro.pl:8443/"
        )) assertFalse(Uri.parse(page).isAllegroBusinessPage())
    }

    private fun login(target: String) = CarrierRedirect(
        Uri.Builder().scheme("https").authority("login.example.org").path("authorize")
            .appendQueryParameter("redirect_uri", target)
            .appendQueryParameter("state", "attempt-1").build()
    )

    @Test fun onlyExactCallbacksWithThisAttemptsStateAreAccepted() {
        for (target in listOf(
            "https://account.inpost-group.com/callback",
            "pocztex://auth/redirect",
            "msauth://pl.gls.mygls/token%2Btest%3D"
        )) {
            val redirect = login(target)
            val ok = "?code=example&state=attempt-1"
            assertTrue(redirect.isAuthorized(Uri.parse(target + ok)))
            assertFalse(redirect.isAuthorized(Uri.parse("$target/other$ok")))
            assertFalse(redirect.isAuthorized(Uri.parse("$target?code=example")))
            assertFalse(redirect.isAuthorized(Uri.parse("$target?state=attempt-2")))
            assertFalse(redirect.isAuthorized(Uri.parse("$target$ok&state=attempt-2")))
        }
        val https = login("https://account.inpost-group.com/callback")
        assertFalse(https.isAuthorized(Uri.parse("https://account.inpost-group.com.invalid/callback?state=attempt-1")))
        assertFalse(https.isAuthorized(Uri.parse("http://account.inpost-group.com/callback?state=attempt-1")))
    }
}

@RunWith(AndroidJUnit4::class)
class AllegroLoginChoiceTest {
    @get:Rule val ui = createComposeRule()

    @Test fun choosingAViewPrecedesTheSessionAndStartOverRestoresBothChoices() {
        ui.setContent {
            MaterialTheme {
                AllegroLoginChoice(onDismiss = {}) { business, restart ->
                    Button(onClick = restart, modifier = Modifier.testTag("loginSession")) {
                        Text(if (business) "company" else "personal")
                    }
                }
            }
        }
        ui.awaitTag("allegroBusiness")
        ui.onNodeWithTag("loginSession").assertDoesNotExist()
        ui.onNodeWithTag("allegroBusiness").assertTextContains("Allegro Business")
            .assertTextContains(t("Na firmę", "Business")).performScrollTo().assertIsDisplayed().performClick()
        ui.awaitTag("loginSession")
        ui.onNodeWithTag("loginSession").assertTextEquals("company").performClick()
        ui.awaitTag("allegroPersonal")
        ui.onNodeWithTag("allegroBusiness").assertHasClickAction()
        ui.onNodeWithTag("allegroPersonal").assertTextContains("Allegro")
            .assertTextContains(t("Prywatnie", "Personal")).performScrollTo().assertIsDisplayed().performClick()
        ui.awaitTag("loginSession")
        ui.onNodeWithTag("loginSession").assertTextEquals("personal")
    }
}

@RunWith(AndroidJUnit4::class)
class AccountTest {
    @get:Rule val ui = createAndroidComposeRule<MainActivity>()
    private lateinit var vm: ParcelViewModel

    @Before fun enterOfflineSession() {
        vm = ui.activity.vm
        ui.waitUntil(20_000) { vm.snapshot.has("settings") }
        ui.runOnIdle {
            vm.send("demo") {
                vm.onboarding = false
                vm.tab = 1
            }
        }
        ui.waitUntil(20_000) { vm.demo && vm.tab == 1 && !vm.onboarding && !vm.busy }
        ui.waitForIdle()
    }

    @After fun leaveOfflineSession() {
        if (::vm.isInitialized && vm.demo) {
            ui.runOnIdle { vm.send("exitDemo") }
            ui.waitUntil(20_000) { !vm.demo }
        }
    }

    @Test fun invalidNumberCannotBeSavedAndValidNumberIsNormalised() {
        ui.onNodeWithTag("addProfile").performClick()
        ui.onNodeWithTag("phone").performTextInput("123")
        ui.onNodeWithTag("saveProfile").assertIsNotEnabled()
        ui.onNodeWithTag("phone").performTextReplacement("+48 700 000 111")
        ui.onNodeWithTag("alias").performTextInput("Android Demo")
        ui.onNodeWithTag("alias").performImeAction()
        ui.onNodeWithTag("phone").assertTextContains("+48 700 000 111")
        ui.onNodeWithTag("alias").assertTextContains("Android Demo")
        // The scrollable dialog moves as the IME closes. Activate its visible button
        // through Compose so a stale screen coordinate cannot miss the save action.
        ui.onNodeWithTag("saveProfile").performScrollTo().assertIsDisplayed().assertIsEnabled()
            .performSemanticsAction(SemanticsActions.OnClick)
        ui.waitUntil(10_000) {
            vm.snapshot.objects("profiles").any {
                it.optString("phone") == "700000111" && it.optString("alias") == "Android Demo"
            }
        }
        ui.onNodeWithTag("saveProfile").assertDoesNotExist()
        assertTrue(vm.demo)
    }

    private fun openPrivateCarrierPicker() {
        val id = ui.runOnIdle {
            vm.snapshot.objects("profiles").single { it.optString("phone") == "600100200" }.getString("id")
        }
        val button = "connectCarrier-$id"
        ui.onNodeWithTag("profiles").performScrollToNode(hasTestTag(button))
        ui.onNodeWithTag(button).performScrollTo().assertIsDisplayed().assertIsEnabled().performClick()
        ui.awaitTag("connect-dhl")
    }

    @Test fun carrierHelpExplainsRegistrationAndLeavesThePickerOpen() {
        openPrivateCarrierPicker()
        ui.onNodeWithText(t("Jak połączyć konto?", "How do I connect an account?")).performScrollTo().performClick()
        val registration = t(
            "Nie masz konta? Załóż je w aplikacji lub na stronie przewoźnika. Przy pierwszym logowaniu może być potrzebne potwierdzenie numeru.",
            "No account yet? Create one in the carrier’s app or on their website. You may need to verify your phone number the first time you sign in."
        )
        ui.awaitNode(hasText(registration), unmerged = true)
        ui.onNodeWithText(registration, useUnmergedTree = true).assertExists()
        ui.onNodeWithText(t("Gotowe", "Done")).performClick()
        ui.onNodeWithText(registration, useUnmergedTree = true).assertDoesNotExist()
        ui.onNodeWithTag("connect-dhl").performScrollTo().assertIsDisplayed()
        ui.onNodeWithTag("smsCode").assertDoesNotExist()
    }

    @Test fun choosingAnSmsCarrierInDemoDoesNotOfferToSendRealMessages() {
        openPrivateCarrierPicker()
        // The first demo number is already connected to DPD but not to DHL.
        ui.onNodeWithTag("connect-dpd").assertDoesNotExist()
        ui.onNodeWithTag("connect-dhl").performScrollTo().performClick()
        val demo = t("Tryb demonstracyjny — brak połączeń sieciowych", "Demo mode. No network connections.")
        ui.awaitNode(hasText(demo))
        ui.onNodeWithText(demo).assertIsDisplayed()
        ui.onNodeWithText(t("Wyślij kod SMS", "Send SMS code")).assertDoesNotExist()
        ui.onNodeWithTag("smsCode").assertDoesNotExist()
    }
}
