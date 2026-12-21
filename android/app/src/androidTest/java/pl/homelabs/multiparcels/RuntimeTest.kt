package pl.homelabs.multiparcels

import android.content.Intent
import android.graphics.Color
import android.graphics.drawable.AdaptiveIconDrawable
import android.os.Build
import android.security.NetworkSecurityPolicy
import androidx.core.graphics.drawable.toBitmap
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertFalse
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertNotEquals
import org.json.JSONObject
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class RuntimeTest {
    @Test fun courierActionIsPrivateImmutableAndDifferentForEachParcel() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val alert = JSONObject().put("title", "DPD").put("parcelID", "dpd:Aa")
        assertTrue(context.parcelNotification(alert, "test").actions.isNullOrEmpty())
        alert.put("offersCourierCall", true)
        val notice = context.parcelNotification(alert, "test")
        val action = notice.actions.single()
        assertNotEquals(notice.contentIntent, action.actionIntent)
        // "Aa" and "BB" have the same JVM hashCode.
        assertNotEquals(action.actionIntent, context.openParcel("dpd:BB", courier = true))
        if (Build.VERSION.SDK_INT >= 31) {
            assertTrue(action.actionIntent.isImmutable)
            assertTrue(action.isAuthenticationRequired)
        }
        assertTrue(context.parcelNotification(alert.put("parcelID", ""), "test").actions.isNullOrEmpty())
    }

    @Test fun resolvingAnIssueCancelsQueuedRemindersForThatParcelOnly() {
        val first = JSONObject().put("id", "first")
        val second = JSONObject().put("id", "second")
        val snapshot = JSONObject().put("parcels", org.json.JSONArray().put(first).put(second))
        val alert = JSONObject().put("parcelID", "first")
        assertTrue(snapshot.allowsReminder(alert))
        first.put("isProblemResolved", true)
        assertFalse(snapshot.allowsReminder(alert))
        assertTrue(snapshot.allowsReminder(JSONObject().put("parcelID", "second")))
        first.put("isProblemResolved", false)
        assertTrue(snapshot.allowsReminder(alert))
    }

    @Test fun courierContactOpensDialerOrBlankMessageOnlyForTheCurrentNumber() {
        val number = "+48600100200"
        val row = JSONObject().put("id", "dpd:1").put("courierDialNumber", number)
        val snapshot = JSONObject().put("parcels", org.json.JSONArray().put(row))
        val intent = requireNotNull(snapshot.courierIntent("dpd:1", number, CourierAction.Call))
        assertEquals(Intent.ACTION_DIAL, intent.action)
        assertEquals("tel", intent.data?.scheme)
        assertEquals(number, intent.data?.schemeSpecificPart)
        val sms = requireNotNull(snapshot.courierIntent("dpd:1", number, CourierAction.Sms))
        assertEquals(Intent.ACTION_SENDTO, sms.action)
        assertEquals("smsto", sms.data?.scheme)
        assertEquals(number, sms.data?.schemeSpecificPart)
        assertEquals("smsto:$number", sms.dataString)
        assertNull(sms.extras)
        assertEquals(CourierAction.Call, CourierRequest("dpd:1").action)
        fun rejected(id: String = "dpd:1", confirmed: String = number) {
            for (action in CourierAction.entries) assertNull(snapshot.courierIntent(id, confirmed, action))
        }
        rejected(id = "dpd:2")
        rejected(confirmed = "+48600100300")
        snapshot.put("demo", true)
        rejected()
        snapshot.put("demo", false)
        row.put("isPickupPending", true)
        rejected()
        row.put("isPickupPending", false)
        val regional = "+48911234567"
        row.put("courierDialNumber", regional)
        assertEquals(regional, snapshot.courierIntent("dpd:1", regional, CourierAction.Call)?.data?.schemeSpecificPart)
        for (invalid in listOf("", "112", "*123#", "$number;45", "$number,123", "tel:$number",
            "+48700123456", "+48709123456", "+48555555555", "+48123123456")) {
            row.put("courierDialNumber", invalid)
            rejected(confirmed = invalid)
        }
    }

    @Test fun launcherArtworkFitsTheAdaptiveIconSafeZone() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val icon = context.getDrawable(context.applicationInfo.icon) as AdaptiveIconDrawable
        // Android reserves a 66 dp safe circle inside each 108 dp adaptive layer.
        val foreground = requireNotNull(icon.foreground).toBitmap(108, 108)
        var visible = false
        for (y in 0 until 108) for (x in 0 until 108) {
            if (Color.alpha(foreground.getPixel(x, y)) == 0) continue
            visible = true
            val dx = x - 53.5
            val dy = y - 53.5
            assertTrue("Artwork outside safe zone at $x,$y", dx * dx + dy * dy <= 33 * 33)
        }
        assertTrue("Missing launcher artwork", visible)
        if (Build.VERSION.SDK_INT >= 33) {
            val themed = requireNotNull(icon.monochrome).toBitmap(108, 108)
            assertTrue(foreground.extractAlpha().sameAs(themed.extractAlpha()))
        }
    }

    @Test fun geofenceSurvivesRelocalizationButNotMovingAPlace() {
        val alert = JSONObject().put("id", "place-reminder.near.123").put("body", "Paczki")
            .put("lat", 54.35).put("lon", 18.64).put("radius", 200)
        val original = alert.fenceID()
        assertEquals(original, alert.put("body", "Parcels").put("id", "place-reminder.near.456").fenceID())
        assertNotEquals(original, alert.put("lat", 54.36).fenceID())
        assertNotEquals(original, alert.put("lat", 54.35).put("id", "place-reminder.home.789").fenceID())
    }

    @Test fun encryptedStateSurvivesReopeningAndRejectsTampering() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val path = File(context.cacheDir, "vault-test")
        val sample = "Zażółć 📦 · 8675432186754321"
        path.delete()
        try {
            val vault = PrivateState(path)
            assertNull(vault.read())
            vault.save(sample)
            assertEquals(sample, PrivateState(path).read())
            val first = path.readBytes()
            assertFalse(first.decodeToString().contains(sample))
            vault.save(sample)
            assertFalse(first.contentEquals(path.readBytes()))
            first[12] = (first[12].toInt() xor 1).toByte()
            path.writeBytes(first)
            assertTrue(runCatching { vault.read() }.isFailure)
        } finally {
            path.delete()
        }
    }

    @Test fun platformCertificatesAreReadableWithoutNetworkAccess() {
        assertFalse(NetworkSecurityPolicy.getInstance().isCleartextTrafficPermitted)
        // Same search order as Swift 6.4.3 FoundationNetworking on Android.
        val certs = listOf("/apex/com.android.conscrypt/cacerts", "/system/etc/security/cacerts")
            .map(::File).first { it.isDirectory }
        assertTrue(certs.listFiles()?.any { it.isFile && it.canRead() } == true)
    }

    @Test(timeout = 30_000) fun nativeDeadlinesMatchAndroidWarsawTime() {
        val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as ParcelApplication
        val warsaw = DateTimeFormatter.ofPattern("HH:mm", Locale.ROOT).withZone(ZoneId.of("Europe/Warsaw"))
        runBlocking {
            val wasDemo = app.data.value.optBoolean("demo")
            try {
                val demo = app.execute(if (wasDemo) "snapshot" else "demo")
                val pickups = demo.objects("parcels").filter { it.has("deadline") && it.has("deadlineText") }
                assertTrue(pickups.isNotEmpty())
                pickups.forEach {
                    val time = warsaw.format(Instant.ofEpochMilli(it.getLong("deadline")))
                    assertTrue(it.getString("deadlineText").contains(time))
                }
            } finally {
                if (!wasDemo) app.execute("exitDemo")
            }
        }
    }
}
