package pl.homelabs.multiparcels

import androidx.compose.ui.test.*
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import android.graphics.Bitmap
import org.junit.*
import org.junit.runner.RunWith
import java.io.File

/** Only the offline, isolated demo can be photographed for the store. */
@RunWith(AndroidJUnit4::class)
class StoreTest {
    @get:Rule val ui = createAndroidComposeRule<MainActivity>()

    @Test fun gallery() {
        val device = InstrumentationRegistry.getArguments().getString("gallery") ?: return
        val activity = ui.activity
        val vm = activity.vm
        ui.waitUntil(40_000) { vm.snapshot.has("settings") }
        val startingLanguage = vm.languageChoice
        fun settled() {
            ui.waitUntil(30_000) { !vm.busy }
            ui.waitForIdle()
        }
        try {
            for (locale in listOf("pl-PL", "en-US")) {
                ui.runOnIdle {
                    activity.storePictures = true
                    vm.chooseLanguage(locale.substringBefore('-'))
                    vm.send("demo") { vm.tab = 0; vm.selected = null; vm.onboarding = false }
                }
                ui.waitUntil(30_000) { vm.demo && !vm.onboarding && !vm.busy }
                // The normal demo includes an expired session to teach reconnection.
                // Use a clean, signed-in sample profile for the store.
                ui.runOnIdle {
                    check(vm.demo)
                    vm.snapshot.objects("accounts").filter { it.optString("state") == "needsLogin" }
                        .forEach { vm.send("removeAccount", "id" to it.getString("id")) }
                }
                settled()
                val ready = vm.snapshot.objects("parcels").first { it.optString("code") == "482913" }
                val path = File(activity.filesDir, "gallery/$locale/$device").apply { mkdirs() }
                fun capture(name: String) {
                    settled()
                    check(vm.demo && !vm.locked && !vm.showPro && vm.payload == null)
                    ui.mainClock.advanceTimeBy(600)
                    ui.waitForIdle()
                    // Capture the rendered app window, excluding the emulator's
                    // notification area and any unrelated system overlays.
                    val bitmap = ui.onRoot().captureToImage().asAndroidBitmap()
                    check(minOf(bitmap.width, bitmap.height) >= 1080)
                    check((device == "tablet10") == (bitmap.width > bitmap.height))
                    File(path, "$name.png").outputStream().use {
                        check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it))
                    }
                    bitmap.recycle()
                }
                ui.onNodeWithTag("parcelList").assertIsDisplayed()
                if (device == "tablet10") {
                    val other = vm.snapshot.objects("parcels").first {
                        it.optString("carrier") == "orlen" && it.optString("status") == "readyForPickup"
                    }
                    ui.onNodeWithTag("parcel-${other.getString("id")}").performClick()
                    settled()
                    ui.onNodeWithTag("pickupCode").assertIsDisplayed()
                    ui.onAllNodesWithContentDescription(spokenDigits(other.getString("code"))).onLast().assertIsDisplayed()
                }
                capture("01-list")
                ui.runOnIdle { vm.selected = ready.getString("id") }
                settled()
                ui.onNodeWithTag("pickupCode").assertIsDisplayed()
                ui.onAllNodesWithContentDescription("4 8 2 9 1 3").onLast().assertIsDisplayed()
                capture("02-detail")
                ui.onNodeWithTag("tab-1").performClick()
                ui.onNodeWithTag("profiles").assertIsDisplayed()
                capture("03-accounts")
                ui.onNodeWithTag("tab-2").performClick()
                ui.onNodeWithTag("showPro").assertIsDisplayed()
                capture("04-settings")
            }
        } finally {
            ui.runOnIdle {
                activity.storePictures = false
                vm.chooseLanguage(startingLanguage)
                vm.send("exitDemo")
            }
            settled()
        }
    }
}
