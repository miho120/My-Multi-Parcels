package pl.homelabs.multiparcels

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.google.zxing.BinaryBitmap
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.oned.Code128Reader
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.json.JSONObject

@RunWith(AndroidJUnit4::class)
class ParcelUiTest {
    @get:Rule val ui = createAndroidComposeRule<MainActivity>()
    private lateinit var vm: ParcelViewModel

    @Before fun enterDemo() {
        vm = ui.activity.vm
        ui.waitUntil(20_000) { vm.snapshot.has("settings") }
        ui.runOnIdle {
            vm.send("demo") {
                vm.onboarding = false
                vm.tab = 0
                vm.selected = null
            }
        }
        ui.waitUntil(20_000) { vm.demo && !vm.onboarding && !vm.busy }
        ui.waitForIdle()
    }

    @After fun exitDemo() {
        if (::vm.isInitialized && vm.demo) {
            ui.runOnIdle { vm.send("exitDemo") }
            ui.waitUntil(20_000) { !vm.demo }
        }
    }

    @Test fun demoShowsFullReleaseHistoryOnlyWhenRequestedInSettings() {
        ui.onNodeWithTag("releaseHighlights").assertDoesNotExist()
        ui.onNodeWithTag("tab-2").performClick()
        ui.onNodeWithTag("settings-whatsNew").performScrollTo().performClick()
        ui.awaitTag("release-1.0.2")
        ui.onNodeWithTag("release-1.0.2").performScrollTo().assertIsDisplayed()
        ui.onNodeWithTag("release-1.0.1").performScrollTo().assertIsDisplayed()
        ui.onNodeWithTag("release-1.0").performScrollTo().assertIsDisplayed()
        ui.onNodeWithTag("releaseHighlights").assertDoesNotExist()
    }

    @Test fun settingsExplainHowToSuggestFeaturesReportBugsAndVote() {
        ui.onNodeWithTag("tab-2").performClick()
        ui.onNodeWithTag("ideaBoard").performScrollTo().assertIsDisplayed().assertHasClickAction()
            .assertTextContains(t("Zgłoś pomysł lub błąd", "Suggest an idea or report a bug"))
            .assertTextContains(t("Zaproponuj funkcję, opisz problem lub zagłosuj na pomysł innej osoby.",
                "Suggest a feature, describe a problem or vote for someone else’s idea."))
        ui.onNodeWithText("UserJot", substring = true, ignoreCase = true).assertDoesNotExist()
        ui.onNodeWithTag("shareApp").performScrollTo().assertIsDisplayed().assertHasClickAction()
    }

    @Test fun apiKeyEditorRevealsOnlyTheDraftAndKeepsSaveReachableWhileTyping() {
        ui.onNodeWithTag("tab-2").performClick()
        fun checkFreshEditor() {
            ui.awaitTag("saveKeys")
            ui.onNodeWithTag("saveKeys").assertIsNotEnabled()
        }
        ui.onNodeWithTag("settings-api").performScrollTo().performClick()
        checkFreshEditor()
        val masked = SemanticsMatcher.keyIsDefined(SemanticsProperties.Password)
        val dhl = ui.onNodeWithTag("key-dhlAPIKey")
        val reveal = ui.onNodeWithTag("reveal-dhlAPIKey")
        reveal.assertIsNotEnabled()
        dhl.performScrollTo().performTextInput("example-key")
        dhl.assert(masked)
        reveal.performScrollTo().performClick()
        dhl.assertTextContains("example-key")
        ui.onNodeWithTag("key-upsClientSecret").assert(masked)
        reveal.performClick()
        dhl.assert(masked)
        val last = ui.onNodeWithTag("key-fedexClientSecret")
        last.performScrollTo().performTextInput("temporary")
        ui.onNodeWithTag("saveKeys").assertIsNotEnabled()
        ui.onNodeWithText(t("Wypełnij oba pola.", "Fill in both fields.")).assertExists()
        last.assert(masked).performTextClearance()
        // The last field still has focus. Save must remain tappable without an IME dismissal.
        ui.onNodeWithTag("saveKeys").performScrollTo().assertIsDisplayed().assertIsEnabled()
            .performSemanticsAction(SemanticsActions.OnClick)
        ui.waitUntil(15_000) { vm.settingsPage == null && vm.snapshot.optJSONObject("configuredKeys")?.optBoolean("dhl") == true }
        assertFalse(vm.snapshot.toString().contains("example-key"))
        ui.onNodeWithTag("saveKeys").assertDoesNotExist()
        // The confirmation snackbar can cover this row while the IME is closing.
        // Reopen via the row's click action, independent of transient screen coordinates.
        ui.onNodeWithTag("settings-api").performScrollTo().assertIsDisplayed().assertIsEnabled()
            .performSemanticsAction(SemanticsActions.OnClick)
        checkFreshEditor()
        reveal.assertIsNotEnabled()
        dhl.performScrollTo().performTextInput("draft")
        dhl.performTextClearance()
        ui.onNodeWithTag("saveKeys").assertIsNotEnabled()
    }

    @Test fun closingTheKeyFormRequiresConfirmationOnlyForUnsavedEdits() {
        ui.onNodeWithTag("tab-2").performClick()
        ui.onNodeWithTag("settings-api").performScrollTo().performClick()
        ui.awaitTag("saveKeys")
        ui.onNodeWithTag("key-fedexClientID").performScrollTo().performTextInput("id")
        ui.onNodeWithTag("saveKeys").assertIsNotEnabled()
        ui.onNodeWithTag("key-fedexClientSecret").performScrollTo().performTextInput("draft")
        ui.onNodeWithTag("key-fedexClientSecret").performImeAction()
        val close = ui.onNodeWithContentDescription(t("Zamknij", "Close"))
        val discard = t("Odrzuć zmiany", "Discard changes")
        close.performClick()
        ui.awaitNode(hasText(discard))
        ui.onNodeWithText(t("Anuluj", "Cancel")).performClick()
        ui.onNodeWithTag("saveKeys").assertIsEnabled()
        close.performClick()
        ui.awaitNode(hasText(discard))
        ui.onNodeWithText(discard).performClick()
        ui.waitUntil(15_000) { vm.settingsPage == null }
        ui.onNodeWithTag("saveKeys").assertDoesNotExist()
    }

    @Test fun detectsNumberAndRespectsManualOverrideOnOuterTile() {
        ui.onNodeWithTag("addParcel").performClick()
        ui.onNodeWithTag("scanLabel", useUnmergedTree = true).assertHasClickAction().assertIsDisplayed()
        ui.onNodeWithTag("confirmAdd").assertIsNotEnabled()
        ui.onNodeWithTag("trackingNumber").performTextInput("0000777888999D")
        ui.onNodeWithTag("trackingNumber").performImeAction()
        ui.waitUntil(15_000) { "dpd" in vm.snapshot.strings("candidates") && !vm.busy }
        ui.onNodeWithTag("carrier-dpd").performScrollTo().assertIsSelected()
        ui.onNodeWithTag("carrier-orlen").performScrollTo().performClick().assertIsSelected()
        ui.onNodeWithTag("carrier-dpd").assertIsNotSelected()
        ui.onNodeWithTag("confirmAdd").performScrollTo().assertIsEnabled().performClick()
        ui.waitUntil(15_000) { vm.selected == "orlen:0000777888999D" && !vm.showAdd }
        assertTrue(vm.demo)
    }

    @Test fun pickupCodeCanBeOpenedAndReadOneDigitAtATime() {
        val parcel = vm.snapshot.objects("parcels").first { it.optString("code") == "482913" }
        val id = parcel.getString("id")
        ui.onNodeWithTag("parcelList").performScrollToNode(hasTestTag("parcel-$id"))
        ui.onNodeWithTag("parcel-$id").assertHasClickAction().performClick()
        ui.waitUntil(15_000) { vm.selected == id }
        ui.onNodeWithTag("pickupCode").performScrollTo().performClick()
        ui.onNodeWithTag("fullCode").assertIsDisplayed()
        ui.onAllNodesWithContentDescription("4 8 2 9 1 3").onLast().assertExists()
        ui.onAllNodesWithContentDescription(t("Kod QR", "QR code")).onLast().assertExists()
    }

    @Test fun markOrlenPickupFromLongPressAndUndoInDetails() {
        val id = vm.snapshot.objects("parcels").first { it.optBoolean("orlenLocker") }.getString("id")
        val mark = t("Oznacz jako odebraną", "Mark as collected")
        val undo = t("Cofnij oznaczenie", "Undo collection")
        val status = t("Odebrano · czeka na potwierdzenie", "Collected · awaiting confirmation")
        fun waitForMark(pending: Boolean) = ui.waitUntil(15_000) {
            !vm.busy && vm.snapshot.objects("parcels").any { it.optString("id") == id && it.optBoolean("isPickupPending") == pending }
        }
        ui.onNodeWithTag("parcelList").performScrollToNode(hasTestTag("parcel-$id"))
        ui.onNodeWithTag("parcel-$id").performSemanticsAction(SemanticsActions.OnLongClick)
        ui.awaitNode(hasText(mark) and isEnabled())
        ui.onNodeWithText(mark).performClick()
        waitForMark(true)
        // The parcel moves to another section. Its new position can be behind the
        // confirmation snackbar, which sits above the bottom of the list.
        ui.waitForIdle()
        ui.waitUntil(15_000) { ui.onAllNodesWithText(status).fetchSemanticsNodes().isEmpty() }
        ui.onNodeWithTag("parcelList").performScrollToNode(hasTestTag("parcel-$id"))
        ui.onNodeWithTag("parcel-$id").performScrollTo().assertIsDisplayed()
            .assertContentDescriptionContains(status, substring = true).performClick()
        ui.waitUntil(15_000) { vm.selected == id }
        ui.awaitNode(hasText(undo) and isEnabled())
        ui.onNodeWithTag("pickupCode").assertDoesNotExist()
        ui.onNodeWithTag("orlenApp").assertDoesNotExist()
        ui.onNodeWithTag("shareParcel").assertDoesNotExist()
        ui.onNodeWithText(undo).performScrollTo().assertIsDisplayed().performClick()
        waitForMark(false)
        ui.awaitTag("pickupCode")
        ui.onNodeWithTag("shareParcel").assertIsDisplayed()
        ui.onNodeWithText(mark).performScrollTo().assertIsDisplayed().assertHasClickAction().assertIsEnabled()
        ui.onNodeWithTag("orlenApp").performScrollTo().assertIsDisplayed().assertHasClickAction()
    }

    @Test fun resolveDeliveryProblemInDetailsAndUndoWithoutCollecting() {
        val id = vm.snapshot.objects("parcels").first { it.optString("status") == "exception" }.getString("id")
        val resolve = hasText(t("Problem rozwiązany", "Issue resolved")) and hasClickAction()
        val undo = hasText(t("Cofnij rozwiązanie", "Undo resolution")) and hasClickAction()
        fun parcel() = vm.snapshot.objects("parcels").first { it.optString("id") == id }
        val original = parcel().getString("statusText")
        val history = parcel().objects("timeline").map { it.getString("title") }
        ui.onNodeWithTag("parcelList").performScrollToNode(hasTestTag("parcel-$id"))
        ui.onNodeWithTag("parcel-$id").performClick()
        ui.awaitNode(resolve and isEnabled())
        ui.onNode(resolve).performScrollTo().assertIsDisplayed().performClick()
        ui.waitUntil(15_000) { !vm.busy && parcel().optBoolean("isProblemResolved") }
        ui.awaitNode(undo and isEnabled())
        assertEquals("outForDelivery", parcel().getString("status"))
        assertEquals(2, parcel().getInt("stage"))
        assertNotEquals(original, parcel().getString("statusText"))
        assertNotEquals(t("Problem rozwiązany", "Issue resolved"), parcel().getString("statusText"))
        ui.onNodeWithTag("detailStatus").assertTextEquals(parcel().getString("statusText"))
        assertFalse(parcel().optBoolean("isPickupPending"))
        assertEquals(history, parcel().objects("timeline").map { it.getString("title") })
        ui.onNode(undo).performScrollTo().assertIsDisplayed().performClick()
        ui.awaitNode(resolve and isEnabled())
        assertFalse(parcel().optBoolean("isProblemResolved"))
        assertEquals("exception", parcel().getString("status"))
        ui.onNodeWithTag("detailStatus").assertTextEquals(original)
    }

    @Test fun orlenQRRequiresConfirmationAndCanBeRemoved() {
        val id = vm.snapshot.objects("parcels").first { it.optBoolean("orlenLocker") }.getString("id")
        val code = "  003210p-Łódź  "
        fun parcel() = vm.snapshot.objects("parcels").first { it.optString("id") == id }
        ui.onNodeWithTag("parcelList").performScrollToNode(hasTestTag("parcel-$id"))
        ui.onNodeWithTag("parcel-$id").performClick()
        ui.awaitTag("orlenImportQR")
        ui.onNodeWithTag("orlenImportQR").performScrollTo().assertHasClickAction().assertIsDisplayed()
        ui.onNodeWithTag("orlenApp").performScrollTo().assertHasClickAction()
        // Simulate a decoded image without opening the real photo library.
        ui.runOnIdle {
            vm.orlenPhoto = OrlenPhotoRequest(id, demo = true).apply { launched = true; payload = code }
        }
        ui.awaitTag("orlenConfirmQR")
        assertFalse(parcel().has("qr"))
        ui.onNodeWithText(code).assertDoesNotExist()
        ui.onNodeWithTag("orlenSaveQR").performClick()
        ui.waitUntil(15_000) { !vm.busy && parcel().optBoolean("hasImportedPickupQR") }
        assertEquals(code, parcel().getString("qr"))
        ui.onNodeWithTag("orlenImportQR").assertDoesNotExist()
        ui.onNodeWithTag("orlenRemoveQR").performScrollTo().performClick()
        ui.awaitTag("orlenConfirmQR")
        assertEquals(code, parcel().getString("qr"))
        ui.onNodeWithTag("orlenSaveQR").performClick()
        ui.waitUntil(15_000) { !vm.busy && !parcel().has("qr") }
        ui.awaitTag("orlenImportQR")
    }

    @Test fun filtersScrollAwayAndReturnWhileParcelToolbarStaysStill() {
        fun bounds(tag: String) = ui.onNodeWithTag(tag).assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        val header = bounds("parcelHeader")
        val list = bounds("parcelList")
        assertTrue(header.bottom <= list.top)
        val tabs = bounds("direction-incoming")
        val chips = bounds("scope-active")
        assertTrue(list.top <= tabs.top && tabs.bottom <= chips.top)
        fun assertHeaderPosition() {
            assertEquals(header, bounds("parcelHeader"))
            assertEquals(list, bounds("parcelList"))
            ui.onNodeWithTag("filterParcels").assertIsDisplayed().assertHasClickAction()
        }
        val parcels = ui.onNodeWithTag("parcelList")
        parcels.performScrollToIndex(2)
        assertHeaderPosition()
        ui.onNodeWithTag("direction-incoming").assertIsNotDisplayed()
        ui.onNodeWithTag("scope-active").assertIsNotDisplayed()
        parcels.performScrollToIndex(0)
        assertEquals(tabs, bounds("direction-incoming"))
        assertEquals(chips, bounds("scope-active"))
        // Cross the last few pixels in both directions, including the first scrollable pixel.
        for (dy in listOf(1f, 8f, -8f, -1f)) {
            parcels.performSemanticsAction(SemanticsActions.ScrollBy) { it(0f, dy) }
            assertHeaderPosition()
        }
    }

    @Test fun filterSheetCanChangeDirectionAndStatusFromDownTheList() {
        ui.onNodeWithTag("parcelList").performScrollToIndex(2)
        ui.onNodeWithTag("filterParcels").performClick()
        ui.awaitTag("parcelFilterSheet")
        fun sheetTag(tag: String) = ui.onNode(hasTestTag(tag) and hasAnyAncestor(hasTestTag("parcelFilterSheet")))
        sheetTag("direction-outgoing").performClick()
        sheetTag("scope-toPickup").performScrollTo().performClick()
        ui.onNodeWithTag("saveParcelFilters").assertIsDisplayed().performClick()
        ui.waitUntil(15_000) {
            val prefs = vm.snapshot.optJSONObject("prefs")
            !vm.busy && prefs?.optString("direction") == "outgoing" && prefs.optString("scope") == "toPickup"
        }
        val inList = hasAnyAncestor(hasTestTag("parcelList"))
        ui.onNode(hasTestTag("direction-outgoing") and inList).assertIsDisplayed().assertIsSelected()
        ui.onNode(hasTestTag("scope-toPickup") and inList).assertIsDisplayed().assertIsSelected()
    }

    @Test fun outgoingToSendFilterShowsOnlyParcelsReadyForDropOff() {
        ui.onNodeWithTag("direction-outgoing").performClick()
        ui.waitUntil(15_000) { vm.settings.length() > 0 && vm.snapshot.optJSONObject("prefs")?.optString("direction") == "outgoing" }
        ui.onNodeWithTag("scope-toPickup").performScrollTo().performClick()
        ui.waitUntil(15_000) { vm.snapshot.optJSONObject("prefs")?.optString("scope") == "toPickup" }
        ui.runOnIdle {
            val ids = vm.snapshot.objects("sections").flatMap { it.strings("rows") }
            val shown = vm.snapshot.objects("parcels").filter { it.optString("id") in ids }
            assertTrue(shown.isNotEmpty())
            assertTrue(shown.all { it.optString("direction") == "outgoing" && it.optString("status") == "created" })
        }
    }

    @Test fun pastedShareNeedsConsentAndCanBeDeclined() {
        val count = vm.snapshot.objects("parcels").size
        ui.runOnIdle {
            vm.payload = """{"app":"mmp","v":1,"c":"dpd","n":"0077772223334D","at":${System.currentTimeMillis() / 1000}}"""
        }
        ui.waitUntil(15_000) { ui.onAllNodesWithText("0077772223334D").fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithTag("incomingShare").assertIsDisplayed()
        ui.onNodeWithText(t("Nie dodawaj", "Don’t add")).performClick()
        ui.runOnIdle {
            assertNull(vm.payload)
            assertEquals(count, vm.snapshot.objects("parcels").size)
        }
    }
}

@RunWith(AndroidJUnit4::class)
class PocztexSMSActionTest {
    @get:Rule val ui = createComposeRule()

    @Test fun onlyPasteReadsTheClipboardAndEmptyTextDoesNotChangeTheParcel() {
        val imported = mutableStateOf(false)
        val date = java.time.LocalDate.now().plusDays(3)
        val message = "Przesylka PX0000000001 czeka w Sklep Test ul. Przykładowa 1 Miasto do $date Kod Odbioru: 001234"
        var reads = 0
        var pasted: String? = null
        var error: String? = null
        ui.setContent {
            ParcelTheme(dark = true) {
                PocztexSMSAction(
                    imported = imported.value, enabled = true,
                    readMessage = { if (++reads == 1) "   " else message },
                    onPaste = { pasted = it; imported.value = true },
                    onError = { error = it },
                    onRemove = { imported.value = false }
                )
            }
        }
        val paste = ui.onNodeWithTag("pocztexPasteSMS")
        paste.assertIsDisplayed()
        ui.runOnIdle { assertEquals(0, reads) }
        paste.performClick()
        ui.runOnIdle {
            assertNotNull(error)
            assertNull(pasted)
            assertFalse(imported.value)
        }
        paste.performClick()
        ui.onNodeWithTag("pocztexPasteSMS").assertDoesNotExist()
        ui.onNodeWithText(message).assertDoesNotExist()
        ui.runOnIdle { assertEquals(message, pasted) }
        ui.onNodeWithTag("pocztexRemoveSMS").assertIsDisplayed().performClick()
        ui.onNodeWithTag("pocztexPasteSMS").assertIsDisplayed()
        ui.runOnIdle { assertEquals(2, reads) }
    }
}

@RunWith(AndroidJUnit4::class)
class PocztexBarcodeTest {
    @get:Rule val ui = createComposeRule()

    @Test fun enlargedBarcodeScansInDarkModeAndKeepsLeadingZeros() {
        val payload = "PP001234"
        ui.setContent {
            ParcelTheme(dark = true) {
                CodeScreen("", "001234", t("Kod odbioru", "Pickup code"), "pocztex", false, payload) {}
            }
        }
        ui.awaitTag("fullCode")
        ui.onNodeWithContentDescription(payload).assertDoesNotExist()
        ui.onNodeWithContentDescription(spokenDigits("001234")).assertExists()
        val image = ui.onNodeWithTag("pickupBarcode").assertIsDisplayed().captureToImage().asAndroidBitmap()
        val pixels = IntArray(image.width * image.height)
        image.getPixels(pixels, 0, image.width, 0, 0, image.width, image.height)
        val source = RGBLuminanceSource(image.width, image.height, pixels)
        assertEquals(payload, Code128Reader().decode(BinaryBitmap(HybridBinarizer(source))).text)
    }
}

@RunWith(AndroidJUnit4::class)
class OrlenQRScreenTest {
    @get:Rule val ui = createComposeRule()

    @Test fun fullScreenQRWorksWithoutAPinAndDoesNotSpeakThePayload() {
        val text = "  ORLEN-0000112233  "
        ui.setContent {
            ParcelTheme(dark = true) {
                CodeScreen(text, "", t("Kod odbioru", "Pickup code"), "orlen", false) {}
            }
        }
        ui.awaitTag("fullCode")
        ui.onNodeWithContentDescription(t("Kod QR", "QR code")).assertIsDisplayed()
        ui.onNodeWithContentDescription(text).assertDoesNotExist()
        ui.onNodeWithText(text).assertDoesNotExist()
        ui.onNodeWithText(t("Kopiuj kod", "Copy code")).assertDoesNotExist()
    }
}

@RunWith(AndroidJUnit4::class)
class SharedCompartmentRowTest {
    @get:Rule val ui = createComposeRule()

    @Test fun aSingleHeadingJoinsRowsButEachRetainsItsOwnActions() {
        val label = "Multiskrytka · 2 paczki"
        fun parcel(id: String) = JSONObject().put("id", id).put("title", id).put("carrier", "inpost")
            .put("status", "readyForPickup").put("statusText", "Do odbioru")
        val first = parcel("A").put("compartmentLabel", label).put("startsCompartment", true)
        val second = parcel("B").put("compartmentLabel", label).put("endsCompartment", true)
        val third = parcel("C")
        val actions = mutableListOf<String>()
        ui.setContent {
            ParcelTheme(dark = false) {
                Column(Modifier.width(310.dp)) {
                    for (row in listOf(first, second, third)) {
                        val id = row.getString("id")
                        ParcelRow(row, false, { actions += "open-$id" }, { actions += "menu-$id" })
                    }
                }
            }
        }
        // Only the first row draws a label. TalkBack still announces it for each member.
        ui.onAllNodesWithText(label, useUnmergedTree = true).assertCountEquals(1)
        val a = ui.onNodeWithTag("parcel-A").assertContentDescriptionContains(label, substring = true)
        val b = ui.onNodeWithTag("parcel-B").assertContentDescriptionContains(label, substring = true)
        ui.onNodeWithTag("parcel-C").assert(!hasContentDescription(label, substring = true))
        assertEquals(a.fetchSemanticsNode().boundsInRoot.bottom, b.fetchSemanticsNode().boundsInRoot.top, .5f)
        a.assertIsDisplayed().performClick()
        b.assertIsDisplayed().performSemanticsAction(SemanticsActions.OnLongClick)
        b.performClick()
        ui.runOnIdle { assertEquals(listOf("open-A", "menu-B", "open-B"), actions) }
    }
}

@RunWith(AndroidJUnit4::class)
class PickupTimeTest {
    @get:Rule val ui = createComposeRule()

    @Test fun pointShowsLabeledEstimateAndHidesBarAtItsEnd() {
        val now = System.currentTimeMillis()
        val end = mutableStateOf(now + 3_600_000L)
        ui.setContent {
            ParcelTheme(dark = true) {
                PickupTime(JSONObject().put("estimatedPickupLabel", "Szacowany termin odbioru")
                    .put("estimatedPickupText", "dziś")
                    .put("countdownStart", now - 86_400_000L)
                    .put("estimatedCountdownEnd", end.value)
                    .put("fraction", 0.1))
            }
        }
        ui.onNodeWithText("Szacowany termin odbioru").assertIsDisplayed()
        ui.onNodeWithText("dziś").assertIsDisplayed()
        ui.onNodeWithTag("pickupCountdown").assertIsDisplayed()
        ui.runOnIdle { end.value = now - 1000L }
        ui.onNodeWithTag("pickupCountdown").assertDoesNotExist()
    }
}

@RunWith(AndroidJUnit4::class)
class CourierCallRowTest {
    @get:Rule val ui = createComposeRule()

    @Test fun narrowRowKeepsTheNumberAndSeparateCallAndSmsActionsAtLargeFontSizes() {
        val number = "+48600100200"
        val taps = mutableListOf<CourierAction>()
        ui.setContent {
            ParcelTheme(dark = true) {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 1.8f)) {
                    Column(Modifier.width(280.dp)) {
                        CourierContactRow(number) { taps += it }
                    }
                }
            }
        }
        ui.onNodeWithText(t("Zadzwoń do kuriera", "Call courier"), useUnmergedTree = true).assertIsDisplayed()
        ui.onNodeWithContentDescription(spokenDigits(number), useUnmergedTree = true).assertIsDisplayed()
        ui.onNodeWithTag("callCourier").assertHasClickAction().assertHeightIsAtLeast(48.dp).performClick()
        ui.onNodeWithTag("smsCourier").assertIsDisplayed().assertHasClickAction().assertHeightIsAtLeast(48.dp)
            .performClick()
        ui.runOnIdle { assertEquals(listOf(CourierAction.Call, CourierAction.Sms), taps) }
    }
}

@RunWith(AndroidJUnit4::class)
class CarrierGridTest {
    @get:Rule val ui = createComposeRule()

    @Test fun narrowWindowWithLargeTextKeepsLastCarrierReachable() {
        val selected = mutableStateOf("orlen")
        ui.setContent {
            ParcelTheme(dark = true) {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 1.8f)) {
                    Column(Modifier.width(310.dp).verticalScroll(rememberScrollState())) {
                        CarrierTiles(selected.value, emptyList()) { selected.value = it }
                    }
                }
            }
        }
        ui.awaitTag("carrier-orlen")
        ui.onNodeWithTag("carrier-orlen").performScrollTo().assertIsSelected()
        ui.onNodeWithTag("carrier-other").performScrollTo().assertIsDisplayed().performClick()
        ui.awaitNode(hasTestTag("carrier-other") and isSelected())
        ui.onNodeWithTag("carrier-other").assertIsSelected()
    }
}
