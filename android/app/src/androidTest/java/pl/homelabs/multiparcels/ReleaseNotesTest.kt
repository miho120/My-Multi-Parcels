package pl.homelabs.multiparcels

import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.Density
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ReleaseNotesTest {
    @get:Rule val ui = createComposeRule()
    private val prefs = InstrumentationRegistry.getInstrumentation().targetContext
        .getSharedPreferences("release-tests", 0)
    private val marker = "lastSeenMarketingVersion"
    private val latest = Release("1.2", listOf("New feature", "Another change"), listOf("scan", "courier"))
    private val skipped = Release("1.1", listOf("Previous feature"))
    private val first = Release("1.0", listOf("Original release"))
    private val plan = ReleaseCatalog(language, listOf(latest, skipped, first), listOf(latest, skipped), latest.version)

    @Before @After fun reset() { prefs.edit().clear().apply() }

    @Test fun releaseIconsUseSystemSymbolsAndHandleMissingOrUnknownKeys() {
        val names = listOf("parcel", "scan", "recipient", "courier", "pickup", "reminder",
            "sync", "account", "map", "idea", "improvement")
        val release = Release("1.0", names, names)
        assertEquals(names.size, names.indices.map { release.icon(it).name }.toSet().size)
        assertEquals(release.icon(names.lastIndex), first.icon(0))
        assertEquals(first.icon(0), first.copy(icons = listOf("unknown")).icon(0))
    }

    @Test fun iconsAreCenteredBesideSingleAndMultilineNotes() {
        prefs.edit().putBoolean("onboarded", true).putString(marker, "1.0").apply()
        val release = latest.copy(items = listOf("Short", "First line\nSecond line\nThird line"))
        val notes = ReleaseNotesState(prefs, release.version)
        notes.accept(plan.copy(updates = listOf(release)))
        ui.setContent {
            MaterialTheme {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 1f)) {
                    ReleaseHighlights(notes)
                }
            }
        }
        ui.awaitTag("releaseHighlights")
        val icons = release.items.mapIndexed { position, item ->
            val label = ui.onNodeWithText(item).performScrollTo().fetchSemanticsNode().boundsInRoot
            val icon = ui.onNodeWithTag("releaseIcon-${release.version}-$position").fetchSemanticsNode().boundsInRoot
            assertEquals(label.center.y, icon.center.y, 1f)
            icon
        }
        assertEquals(icons[0].center.x, icons[1].center.x, 1f)
    }

    @Test fun onlyUpdatesAreShownAndMarkedAfterBecomingVisible() {
        prefs.edit().putBoolean("onboarded", true).putString(marker, "1.0").apply()
        val notes = ReleaseNotesState(prefs, latest.version)
        notes.accept(plan)
        val ready = mutableStateOf(false)
        ui.setContent {
            MaterialTheme {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 1.8f)) {
                    if (ready.value) ReleaseHighlights(notes)
                }
            }
        }
        ui.onNodeWithTag("releaseHighlights").assertDoesNotExist()
        assertEquals("1.0", prefs.getString(marker, null))
        ui.runOnIdle { ready.value = true }
        ui.awaitTag("releaseHighlights")
        ui.onNodeWithTag("release-1.2").performScrollTo().assertIsDisplayed()
        ui.onNodeWithText("Previous feature").performScrollTo().assertIsDisplayed()
        ui.onNodeWithText("Original release").assertDoesNotExist()
        ui.waitUntil(5_000) { prefs.getString(marker, null) == latest.version }
        ui.onNodeWithTag("dismissReleaseHighlights").assertIsDisplayed().performClick()
        ui.onNodeWithTag("releaseHighlights").assertDoesNotExist()
        assertFalse(ReleaseNotesState(prefs, latest.version).needsCheck)
    }

    @Test fun firstRunRecordsVersionWithoutPopupEvenIfOnboardingFinishesDuringLoad() {
        val notes = ReleaseNotesState(prefs, latest.version)
        prefs.edit().putBoolean("onboarded", true).apply()
        notes.accept(plan.copy(updates = emptyList()))
        ui.setContent { MaterialTheme { ReleaseHighlights(notes) } }
        assertFalse(notes.wasOnboarded)
        ui.onNodeWithTag("releaseHighlights").assertDoesNotExist()
        assertEquals(latest.version, prefs.getString(marker, null))
        assertEquals(plan.all, notes.catalog?.all)
    }

    @Test fun deferralLeavesUpdatesUnreadAndDowngradeDoesNotRewindTheMarker() {
        prefs.edit().putBoolean("onboarded", true).apply()
        val deferred = ReleaseNotesState(prefs, latest.version)
        deferred.defer()
        deferred.accept(plan)
        assertNull(deferred.highlights)
        assertNull(prefs.getString(marker, null))
        prefs.edit().putString(marker, "2.0").apply()
        val older = ReleaseNotesState(prefs, latest.version)
        older.accept(plan.copy(updates = emptyList(), versionToRemember = null))
        assertNull(older.highlights)
        assertEquals("2.0", prefs.getString(marker, null))
    }
}
