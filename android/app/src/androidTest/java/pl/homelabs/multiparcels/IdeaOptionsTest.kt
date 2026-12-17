package pl.homelabs.multiparcels

import android.content.ActivityNotFoundException
import android.content.ContextWrapper
import android.content.Intent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class IdeaOptionsTest {
    @get:Rule val ui = createComposeRule()

    @Test fun onlyExplicitTapsOpenTheRequestedPublicUrlWithoutPassingParcelData() {
        val launches = mutableListOf<Intent>()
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
                        IdeaOptions()
                    }
                }
            }
        }
        ui.runOnIdle { assertTrue(launches.isEmpty()) }
        val submit = "https://homelabs.userjot.com/feedback/features?openFeedback=true"
        // A missing browser must leave a usable URL, and a successful retry must clear it.
        ui.onNodeWithTag("ideaSubmit").performScrollTo().performClick()
        ui.onNodeWithText(submit, substring = true).performScrollTo().assertIsDisplayed()
        ui.onNodeWithTag("ideaSubmit").performScrollTo().performClick()
        ui.onNodeWithText(submit, substring = true).assertDoesNotExist()
        ui.onNodeWithTag("ideaBoard").performScrollTo().performClick()
        ui.onNodeWithTag("ideaRoadmap").performScrollTo().performClick()
        ui.runOnIdle {
            assertEquals(listOf(submit, submit, "https://homelabs.userjot.com/feedback",
                "https://homelabs.userjot.com/roadmap"), launches.map { it.dataString })
            launches.forEach { intent ->
                assertEquals(Intent.ACTION_VIEW, intent.action)
                assertEquals(setOf("android.support.customtabs.extra.SESSION"), intent.extras?.keySet())
                assertNull(intent.extras?.getBinder("android.support.customtabs.extra.SESSION"))
            }
        }
    }
}
