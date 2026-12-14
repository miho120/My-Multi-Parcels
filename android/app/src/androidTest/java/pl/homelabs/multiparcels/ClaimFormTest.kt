package pl.homelabs.multiparcels

import androidx.compose.foundation.layout.Column
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ClaimFormTest {
    @get:Rule val compose = createComposeRule()

    @Test fun cancelNeverOpensTheFormAndFailedLaunchAllowsRetry() {
        var launches = 0
        compose.setContent {
            MaterialTheme {
                Column { ClaimFormLink("InPost") { ++launches > 1 } }
            }
        }
        val link = t("Zgłoś reklamację", "File a claim")
        val confirm = t("Otwórz stronę przewoźnika", "Open carrier’s website")
        val error = t("Nie można otworzyć strony.", "Can’t open this page.")
        compose.onNodeWithText(link).performClick()
        compose.onNodeWithText(t("Anuluj", "Cancel")).performClick()
        compose.onNodeWithText(confirm).assertDoesNotExist()
        compose.runOnIdle { assertEquals(0, launches) }
        compose.onNodeWithText(link).performClick()
        compose.onNodeWithText(confirm).performClick()
        compose.onNodeWithText(error).assertIsDisplayed()
        compose.onNodeWithText(link).performClick()
        compose.onNodeWithText(confirm).performClick()
        compose.onNodeWithText(error).assertDoesNotExist()
        compose.runOnIdle { assertEquals(2, launches) }
    }
}
