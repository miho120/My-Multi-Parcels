package pl.homelabs.multiparcels

import android.security.NetworkSecurityPolicy
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class RuntimeTest {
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
