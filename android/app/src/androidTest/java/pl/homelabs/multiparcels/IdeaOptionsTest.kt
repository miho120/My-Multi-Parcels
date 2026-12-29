package pl.homelabs.multiparcels

import android.content.ActivityNotFoundException
import android.content.ContextWrapper
import android.content.Intent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.core.content.IntentCompat
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class IdeaOptionsTest {
    @get:Rule val ui = createComposeRule()

    @Test fun shareAppChooserContainsOnlyThePublicListingLink() {
        val chooser = shareAppChooser(InstrumentationRegistry.getInstrumentation().targetContext)
        assertEquals(Intent.ACTION_CHOOSER, chooser.action)
        val send = requireNotNull(IntentCompat.getParcelableExtra(chooser, Intent.EXTRA_INTENT, Intent::class.java))
        assertEquals(Intent.ACTION_SEND, send.action)
        assertEquals("text/plain", send.type)
        assertEquals(setOf(Intent.EXTRA_TEXT), send.extras?.keySet())
        assertEquals("https://play.google.com/store/apps/details?id=pl.homelabs.multiparcels", send.getStringExtra(Intent.EXTRA_TEXT))
    }

    @Test fun privacyPolicyOpensInALocalizedCustomTab() {
        val launches = mutableListOf<Intent>()
        val context = object : ContextWrapper(InstrumentationRegistry.getInstrumentation().targetContext) {
            override fun startActivity(intent: Intent) { launches.add(intent) }
        }
        for (locale in listOf("pl", "en", "de")) openInfoPage(context, "privacy", locale)
        assertEquals(listOf("pl", "en", "en").map { "https://multiparcels.home-labs.pl/android/privacy.html#$it" },
            launches.map { it.dataString })
        launches.forEach { assertTrue(it.hasExtra("android.support.customtabs.extra.SESSION")) }
    }

    @Test fun onlyExplicitTapsOpenTheLocalizedBoardWithoutPassingParcelData() {
        val launches = mutableListOf<Intent>()
        val locale = mutableStateOf("pl")
        val context = object : ContextWrapper(InstrumentationRegistry.getInstrumentation().targetContext) {
            override fun startActivity(intent: Intent) {
                launches.add(intent)
                if (launches.size == 1) throw ActivityNotFoundException()
            }
        }
        ui.setContent {
            MaterialTheme {
                CompositionLocalProvider(LocalContext provides context) {
                    Column(Modifier.verticalScroll(rememberScrollState())) {
                        IdeaBoard(locale.value)
                    }
                }
            }
        }
        ui.runOnIdle { assertTrue(launches.isEmpty()) }
        ui.onAllNodes(hasClickAction()).assertCountEquals(1)
        val polish = "https://homelabs.userjot.com/pl/feedback"
        val english = "https://homelabs.userjot.com/feedback"
        // A missing browser must leave a usable URL, and a successful retry must clear it.
        ui.onNodeWithTag("ideaBoard").performScrollTo().performClick()
        ui.onNodeWithText(polish, substring = true).performScrollTo().assertIsDisplayed()
        ui.onNodeWithTag("ideaBoard").performScrollTo().performClick()
        ui.onNodeWithText(polish, substring = true).assertDoesNotExist()
        for (code in listOf("en", "de")) {
            ui.runOnIdle { locale.value = code }
            ui.onNodeWithTag("ideaBoard").performScrollTo().performClick()
        }
        ui.runOnIdle {
            assertEquals(listOf(polish, polish, english, english), launches.map { it.dataString })
            launches.forEach { intent ->
                assertEquals(Intent.ACTION_VIEW, intent.action)
                assertNull(intent.data?.query)
                assertEquals(setOf("android.support.customtabs.extra.SESSION"), intent.extras?.keySet())
                assertNull(intent.extras?.getBinder("android.support.customtabs.extra.SESSION"))
            }
        }
    }
}
