package pl.homelabs.multiparcels

import android.location.Location
import android.os.SystemClock
import androidx.car.app.OnDoneCallback
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CarLockerTest {
    private fun parcel(id: String = "a", carrier: String = "inpost") = JSONObject()
        .put("id", id).put("carrier", carrier).put("hidden", false).put("canOpen", true)
        .put("direction", "incoming").put("status", "readyForPickup")
        .put("point", "GDA001").put("address", "Gdańsk").put("lat", 54.35).put("lon", 18.64)
        .put("title", "PRIVATE").put("code", "PRIVATE").put("number", "PRIVATE").put("recipient", "PRIVATE")

    private fun data(vararg parcels: JSONObject) = JSONObject().put("parcels", JSONArray(parcels.toList()))

    private fun fix() = Location("test").apply {
        latitude = 54.35
        longitude = 18.64
        accuracy = 12f
        time = System.currentTimeMillis()
        elapsedRealtimeNanos = SystemClock.elapsedRealtimeNanos()
    }

    private fun opened(id: String) = JSONObject().put("activeLockerID", id)
        .put("locker", JSONObject().put("phase", "open").put("position", "A3").put("canReopen", true))

    @Test fun oneMapMarkerAndExplicitSelectionOfTheRightParcel() = runBlocking {
        val snapshot = data(parcel(), parcel("b", "dhl"), parcel("c", "orlen"),
            parcel("d").put("canOpen", false), parcel("e").put("lat", 200.0).put("address", ""))
        val stop = carStops(snapshot).single()
        assertEquals(listOf("a", "b"), stop.lockers.map { it.id })
        val target = stop.lockers.last()
        assertFalse(target.toString().contains("PRIVATE"))
        assertTrue(target.label(1, 2).contains("DHL"))
        val result = target.perform("openLocker", { snapshot }, { true }, { fix() }) { op, args, guard ->
            assertTrue(guard())
            assertEquals("openLocker", op)
            val payload = args.toMap()
            assertEquals("b", payload["id"])
            assertEquals(true, payload["confirmed"])
            assertEquals(12.0, payload["accuracy"])
            assertEquals(54.35, payload["lat"])
            assertEquals(18.64, payload["lon"])
            assertTrue(payload["date"] is Long)
            opened("b")
        }
        assertEquals(Door("open", "A3", true), result)
    }

    @Test fun missingStaleImpreciseOrDistantFixNeverReachesBridge() = runBlocking {
        val snapshot = data(parcel())
        val target = carStops(snapshot).single().lockers.single()
        for (location in listOf(null, fix().apply { removeAccuracy() }, fix().apply { accuracy = 51f },
            fix().apply { latitude += 0.003 }, fix().apply { elapsedRealtimeNanos -= 16_000_000_000 },
            fix().apply { time -= 16_000 })) {
            val result = target.perform("openLocker", { snapshot }, { true }, { location }) { _, _, _ -> error("sent") }
            assertEquals("noFix", result.phase)
        }
    }

    @Test fun queuedConfirmationExpiresWhenPrivacyParcelOrSessionChanges() = runBlocking {
        val item = parcel()
        val snapshot = data(item)
        val target = carStops(snapshot).single().lockers.single()
        var enabled = true
        target.perform("openLocker", { snapshot }, { enabled }, { fix() }) { _, _, guard ->
            assertTrue(guard())
            enabled = false
            assertFalse(guard())
            enabled = true
            for ((key, value) in listOf("activeLockerID" to "a", "activeLockerID" to "other", "demo" to true)) {
                snapshot.put(key, value)
                assertFalse(guard())
                snapshot.remove(key)
            }
            for ((key, value) in listOf("status" to "delivered", "hidden" to true, "isPickupPending" to true,
                "canOpen" to false, "deadline" to 1L, "lat" to 54.351, "carrier" to "dhl", "id" to "other")) {
                val old = item.opt(key)
                item.put(key, value)
                assertFalse(key, guard())
                if (old == null) item.remove(key) else item.put(key, old)
            }
            JSONObject().put("error", "PRIVATE")
        }.also { assertEquals(Door("failed"), it) }
        Unit
    }

    @Test fun resumeThenRecheckLocationForReopenAndKeepClosureAfterExpiry() = runBlocking {
        val item = parcel()
        val snapshot = data(item, parcel("b")).put("activeLockerID", "a")
        val target = carStops(snapshot).single().lockers.single()
        var fixes = 0
        suspend fun run(op: String, reply: JSONObject) = target.perform(op, { snapshot }, { true }, {
            fixes++
            fix()
        }) { operation, args, guard ->
            assertTrue(guard())
            assertEquals(op, operation)
            assertEquals("a", args.toMap()["id"])
            assertEquals(op == "reopenLocker", args.toMap()["confirmed"] == true)
            reply
        }
        assertTrue(run("lockerStatus", opened("a")).canReopen)
        assertEquals(0, fixes)
        val refusal = opened("a")
        refusal.getJSONObject("locker").put("message", "PRIVATE").put("canReopen", false)
        val door = run("reopenLocker", refusal)
        assertTrue(door.warning)
        assertFalse(door.canReopen)
        assertFalse(door.toString().contains("PRIVATE"))
        assertEquals(1, fixes)
        item.put("deadline", 1L).put("status", "delivered").put("canOpen", false)
        assertTrue(target.available(snapshot))
        assertFalse(target.canOpen(snapshot, true))
        assertEquals(Door("finished"), run("closeLocker", JSONObject().put("locker", JSONObject().put("phase", "finished"))))
        assertEquals(1, fixes)
    }

    @Test fun demoCannotReachLocationOrNetworkAndCannotCrossIntoLiveMode() = runBlocking {
        val snapshot = data(parcel()).put("demo", true)
        val target = carStops(snapshot).single().lockers.single()
        assertTrue(target.demo)
        assertEquals("DEMO", target.point.name)
        suspend fun run(op: String) = target.perform(op, { snapshot }, { true }, { error("GPS") }) { _, _, _ -> error("sent") }
        assertTrue(run("openLocker").pending)
        assertEquals("finished", run("closeLocker").phase)
        snapshot.put("demo", false)
        assertFalse(target.available(snapshot))
        assertTrue(runCatching { run("openLocker") }.exceptionOrNull() is IllegalStateException)
    }

    @Test fun hostTemplatesUseParkedClicksAndRequireASecondConfirmationToReopen() {
        val target = carStops(data(parcel())).single().lockers.single()
        val clicks = mutableListOf<String>()
        val device = InstrumentationRegistry.getInstrumentation()
        device.runOnMainSync {
            fun render(door: Door, again: Boolean = false, busy: String? = null, precise: Boolean = true) =
                LockerPanel(target, target.label(0, 1), door, door.pending, busy, again, precise, mayReopen = true)
                    .template { clicks.add(it) }.pane
            val confirm = render(Door("ready"))
            assertTrue(clicks.isEmpty())
            assertTrue(render(Door("ready"), precise = false).actions.isEmpty())
            assertTrue(render(Door("ready"), busy = "openLocker").actions.isEmpty())
            val opened = render(Door("open", "A3", true))
            val reopen = render(Door("open", "A3", true), again = true)
            val closed = render(Door("finished"))
            for (panel in listOf(confirm, opened, reopen, closed)) {
                assertEquals(confirm.rows.map { it.title.toString() }, panel.rows.map { it.title.toString() })
                assertTrue(panel.actions.all { it.onClickDelegate!!.isParkedOnly })
            }
            val callback = object : OnDoneCallback {}
            confirm.actions.first().onClickDelegate!!.sendClick(callback)
            opened.actions.last().onClickDelegate!!.sendClick(callback)
            assertEquals(listOf("openLocker", "confirmAgain"), clicks)
            reopen.actions.first().onClickDelegate!!.sendClick(callback)
            opened.actions.first().onClickDelegate!!.sendClick(callback)
            assertEquals(listOf("openLocker", "confirmAgain", "reopenLocker", "closeLocker"), clicks)
        }
    }
}
