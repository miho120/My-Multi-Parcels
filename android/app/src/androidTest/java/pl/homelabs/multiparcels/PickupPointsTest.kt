package pl.homelabs.multiparcels

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PickupPointsTest {
    private fun parcel() = JSONObject()
        .put("direction", "incoming").put("status", "readyForPickup").put("hidden", false)
        .put("point", "GDA001").put("address", "Gdańsk, ulica 1").put("lat", 54.35).put("lon", 18.64)
        .put("title", "PRIVATE").put("code", "PRIVATE").put("number", "PRIVATE").put("qr", "PRIVATE")

    @Test fun listIncludesOnlyCurrentVisibleIncomingPickups() {
        val rejected = listOf(
            parcel().put("direction", "outgoing"),
            parcel().put("hidden", true),
            parcel().put("status", "delivered"),
            parcel().put("status", "inTransit"),
            parcel().put("profileID", "disabled"),
            parcel().put("profileID", "expired"),
            parcel().put("deadline", 100L),
            parcel().put("lat", 500.0).put("address", ""),
        )
        val profiles = JSONArray()
            .put(JSONObject().put("id", "disabled").put("isEnabled", false).put("canUse", true))
            .put(JSONObject().put("id", "expired").put("isEnabled", true).put("canUse", false))
            .put(JSONObject().put("id", "enabled").put("isEnabled", true).put("canUse", true))
        val data = JSONObject().put("parcels", JSONArray(rejected)).put("profiles", profiles)
        assertTrue(pickupPoints(data, 100L).isEmpty())
        val items = data.getJSONArray("parcels")
        items.put(parcel().put("profileID", "enabled").put("deadline", 200L))
        assertEquals(1, pickupPoints(data, 100L).size)
        items.put(parcel())
        val point = pickupPoints(data, 100L).single()
        assertFalse(point.toString().contains("PRIVATE"))
        assertEquals("geo:54.35,18.64", point.destination().toString())
        assertTrue(pickupPoints(data.put("demo", true), 100L).isEmpty())
    }

    @Test fun elapsedEstimateDoesNotRemoveAnActivePickupFromAndroidAuto() {
        val item = parcel().put("id", "sample").put("carrier", "inpost")
            .put("canOpen", true).put("estimatedCountdownEnd", 100L)
        val data = JSONObject().put("parcels", JSONArray().put(item))
        val locker = carStops(data).single().lockers.single()
        assertNull(locker.deadlineLabel())
        assertTrue(locker.canOpen(data, again = false))
        item.put("deadline", 100L)
        assertTrue(carStops(data).isEmpty())
    }

    @Test fun manualCollectionImmediatelyRemovesWidgetAutoAndStaleReminders() {
        val item = parcel().put("id", "sample")
        val reminder = JSONObject().put("parcelID", "sample")
        val group = JSONObject().put("lat", 54.35).put("id", "place-reminder.near.first")
        val data = JSONObject().put("parcels", JSONArray().put(item)).put("regions", JSONArray().put(group))
        assertTrue(data.allowsReminder(reminder))
        assertTrue(data.allowsReminder(group))
        assertEquals(1, pickupPoints(data).size)
        item.put("isPickupPending", true)
        data.put("regions", JSONArray().put(JSONObject().put("lat", 54.35).put("id", "place-reminder.near.updated")))
        assertTrue(data.visibleIncoming().isEmpty())
        assertTrue(pickupPoints(data).isEmpty())
        assertFalse(data.allowsReminder(reminder))
        assertFalse(data.allowsReminder(group))
        item.put("isPickupPending", false)
        assertTrue(data.allowsReminder(reminder))
        assertEquals(1, pickupPoints(data).size)
    }

    @Test fun addressFallbackEncodesUserData() {
        val source = parcel().put("address", "Łódź 1&2").put("lon", 400.0)
        val data = JSONObject().put("parcels", JSONArray().put(source))
        val point = pickupPoints(data).single()
        assertNull(point.coordinates)
        assertEquals("geo:0,0?q=%C5%81%C3%B3d%C5%BA+1%262", point.destination().toString())
    }

    @Test fun lockedAppOrNoOptInDisablesProjection() {
        val prefs = InstrumentationRegistry.getInstrumentation().targetContext
            .getSharedPreferences("auto_test", 0)
        prefs.edit().clear().apply()
        try {
            assertFalse(prefs.canShowPoints())
            prefs.edit().putBoolean("androidAuto", true).apply()
            assertTrue(prefs.canShowPoints())
            prefs.edit().putBoolean("lock", true).apply()
            assertFalse(prefs.canShowPoints())
        } finally {
            prefs.edit().clear().apply()
        }
    }
}
