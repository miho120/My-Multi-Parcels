package pl.homelabs.multiparcels

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.atomic.AtomicReference

@RunWith(AndroidJUnit4::class)
class RefreshProgressTest {
    @get:Rule val ui = createComposeRule()

    @Test fun onlyRefreshCommandsAndWebHandoffsReadProgress() = runBlocking {
        val reply = AtomicReference("""{"accounts":["a","b"],"total":3,"completed":0}""")
        val monitor = RefreshMonitor { reply.get().encodeToByteArray() }
        val results = Channel<RefreshProgress?>(Channel.UNLIMITED)
        monitor.begin("search")
        val job = launch {
            monitor.progress.collect { results.send(it) }
        }
        try {
            withTimeout(10_000) {
                assertNull(results.receive())
                monitor.begin("refresh")
                assertEquals(RefreshProgress(0, 3, setOf("a", "b")), results.receive())
                reply.set("""{"accounts":["b"],"total":3,"completed":1}""")
                assertEquals(RefreshProgress(1, 3, setOf("b")), results.receive())
                monitor.finish(awaitingWebView = true)
                reply.set("""{"accounts":[],"total":3,"completed":2}""")
                assertEquals(RefreshProgress(2, 3, emptySet()), results.receive())
                // WebView can expire while the app still has its last capture request.
                reply.set("{}")
                assertNull(results.receive())
            }
        } finally {
            job.cancel()
        }
    }

    @Test fun bannerShowsLastCarrierAndProgressAtLargeFontSizes() {
        val accounts = listOf(JSONObject().put("id", "a").put("carrier", "dpd"),
            JSONObject().put("id", "b").put("carrier", "gls"))
        ui.setContent {
            MaterialTheme {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 1.8f)) {
                    Box(Modifier.width(304.dp)) {
                        RefreshBanner(RefreshProgress(1, 2, setOf("b")), accounts)
                    }
                }
            }
        }
        ui.onNodeWithTag("refreshProgress").assertIsDisplayed()
        ui.onNodeWithText("1/2", useUnmergedTree = true).assertIsDisplayed()
        ui.onNodeWithText("GLS", substring = true, useUnmergedTree = true).assertIsDisplayed()
        ui.onNodeWithText("DPD", substring = true, useUnmergedTree = true).assertDoesNotExist()
    }

    @Test fun parcelRefreshAnnouncesProgressWithoutMovingTheFirstRow() {
        val accounts = listOf(JSONObject().put("id", "a").put("carrier", "gls"))
        val progress = mutableStateOf<RefreshProgress?>(null)
        ui.setContent {
            MaterialTheme {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 1.8f)) {
                    LazyColumn(Modifier.width(304.dp)) {
                        item { Text("Filters") }
                        stickyHeader(key = "refresh") { ParcelRefreshLine(progress.value, accounts) }
                        item { Text("Parcel", Modifier.testTag("firstParcel")) }
                    }
                }
            }
        }
        fun firstRowTop() = ui.onNodeWithTag("firstParcel").fetchSemanticsNode().boundsInRoot.top
        val initial = firstRowTop()
        ui.onNodeWithTag("refreshProgress").assertDoesNotExist()
        ui.runOnIdle { progress.value = RefreshProgress(1, 2, setOf("a")) }
        ui.onNodeWithTag("refreshProgress").assertIsDisplayed().assertHeightIsEqualTo(4.dp)
            .assert(hasContentDescription("GLS", substring = true) and hasStateDescription("1/2"))
        ui.onNodeWithText("GLS", substring = true).assertDoesNotExist()
        assertEquals(initial, firstRowTop(), 0f)
        ui.runOnIdle { progress.value = null }
        ui.onNodeWithTag("refreshProgress").assertDoesNotExist()
        assertEquals(initial, firstRowTop(), 0f)
    }
}
