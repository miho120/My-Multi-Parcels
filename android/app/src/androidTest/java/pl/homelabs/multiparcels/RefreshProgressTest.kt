package pl.homelabs.multiparcels

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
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

    @Test fun shortListFollowsThePullAndRefreshesOnlyOnReleasePastTheThreshold() {
        var requests = 0
        val enabled = mutableStateOf(true)
        ui.setContent {
            CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f)) {
                val state = rememberLazyListState()
                ParcelPullToRefresh(
                    listState = state, enabled = enabled.value, onRefresh = { requests++ }, hapticsEnabled = false,
                    modifier = Modifier.width(304.dp).height(360.dp).testTag("area")
                ) {
                    LazyColumn(Modifier.fillMaxSize().testTag("shortList"), state = state) {
                        item { Text("Parcel", Modifier.testTag("row")) }
                    }
                }
            }
        }
        val area = ui.onNodeWithTag("area")
        val hint = ui.onNodeWithText(t("Pociągnij, aby odświeżyć", "Pull down to refresh"))
        val release = ui.onNodeWithText(t("Puść, aby odświeżyć", "Release to refresh"))
        fun rowTop() = ui.onNodeWithTag("row").fetchSemanticsNode().boundsInRoot.top
        val initial = rowTop()
        fun startPull() = area.performTouchInput {
            down(Offset(centerX, 32.dp.toPx()))
            moveBy(Offset(0f, 20.dp.toPx()))
            moveBy(Offset(0f, 72.dp.toPx()))
        }

        // A scroll action at the top has no touch release to finish a pull.
        ui.onNodeWithTag("shortList").performSemanticsAction(SemanticsActions.ScrollBy) { it(0f, -500f) }
        assertEquals(initial, rowTop(), 0f)
        hint.assertDoesNotExist()
        release.assertDoesNotExist()

        startPull()
        hint.assertIsDisplayed()
        assertTrue(rowTop() > initial)
        area.performTouchInput { up() }
        hint.assertDoesNotExist()
        assertEquals(initial, rowTop(), 0f)
        assertEquals(0, requests)

        startPull()
        area.performTouchInput { moveBy(Offset(0f, 112.dp.toPx())) }
        release.assertIsDisplayed()
        assertTrue(release.fetchSemanticsNode().boundsInRoot.bottom <= rowTop())
        area.performTouchInput { moveBy(Offset(0f, -112.dp.toPx())) }
        hint.assertIsDisplayed()
        area.performTouchInput { up() }
        assertEquals(initial, rowTop(), 0f)
        assertEquals(0, requests)

        startPull()
        area.performTouchInput { moveBy(Offset(0f, 112.dp.toPx())) }
        release.assertIsDisplayed()
        assertEquals(0, requests)
        area.performTouchInput { up() }
        release.assertDoesNotExist()
        assertEquals(initial, rowTop(), 0f)
        assertEquals(1, requests)

        ui.runOnIdle { enabled.value = false }
        area.performTouchInput { swipeDown() }
        assertEquals(initial, rowTop(), 0f)
        assertEquals(1, requests)
    }

    @Test fun downwardScrollWithinTheListDoesNotRefresh() {
        var requests = 0
        ui.setContent {
            val state = rememberLazyListState()
            ParcelPullToRefresh(listState = state, enabled = true, onRefresh = { requests++ }, hapticsEnabled = false) {
                LazyColumn(Modifier.height(320.dp).testTag("rows"), state = state) {
                    items(40) { Text("Parcel $it", Modifier.height(48.dp)) }
                }
            }
        }
        ui.onNodeWithTag("rows").performScrollToIndex(20).performTouchInput {
            swipeDown(durationMillis = 600)
        }
        ui.runOnIdle { assertEquals(0, requests) }
    }

    @Test fun parcelRefreshAnnouncesProgressWithoutMovingTheFirstRow() {
        val accounts = listOf(JSONObject().put("id", "a").put("carrier", "gls"))
        val progress = mutableStateOf<RefreshProgress?>(null)
        val requested = mutableStateOf(false)
        ui.setContent {
            MaterialTheme {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 1.8f)) {
                    Column(Modifier.width(304.dp)) {
                        Text("Filters")
                        ParcelRefreshLine(progress.value, accounts, requested.value)
                        LazyColumn(Modifier.height(128.dp).testTag("rows")) {
                            items(24) { Text("Parcel", Modifier.testTag("parcel-$it")) }
                        }
                    }
                }
            }
        }
        fun top(tag: String) = ui.onNodeWithTag(tag).fetchSemanticsNode().boundsInRoot.top
        val initial = top("parcel-0")
        ui.onNodeWithTag("refreshProgress").assertDoesNotExist()
        ui.runOnIdle { requested.value = true }
        ui.onNodeWithTag("refreshProgress").assert(SemanticsMatcher.expectValue(
            SemanticsProperties.ProgressBarRangeInfo, ProgressBarRangeInfo.Indeterminate))
        assertEquals(initial, top("parcel-0"), 0f)
        val lineTop = top("refreshProgress")
        ui.runOnIdle { progress.value = RefreshProgress(1, 2, setOf("a")) }
        ui.onNodeWithTag("refreshProgress").assertIsDisplayed().assertHeightIsEqualTo(4.dp)
            .assert(hasContentDescription("GLS", substring = true) and hasStateDescription("1/2"))
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.ProgressBarRangeInfo, ProgressBarRangeInfo(0.5f, 0f..1f)))
        ui.onNodeWithText("GLS", substring = true).assertDoesNotExist()
        assertEquals(initial, top("parcel-0"), 0f)
        ui.onNodeWithTag("rows").performScrollToIndex(8)
        assertEquals(lineTop, top("refreshProgress"), 0f)
        val scrolled = top("parcel-8")
        ui.runOnIdle {
            progress.value = null
            requested.value = false
        }
        ui.onNodeWithTag("refreshProgress").assertDoesNotExist()
        assertEquals(scrolled, top("parcel-8"), 0f)
    }
}
