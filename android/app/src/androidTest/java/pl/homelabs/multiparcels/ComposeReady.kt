package pl.homelabs.multiparcels

import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.junit4.ComposeTestRule
import androidx.compose.ui.test.SemanticsMatcher

// A dialog or a new activity can be awaiting its first drawing pass even after the
// previous window is idle. Wait for its own content without repeating user actions.
internal fun ComposeTestRule.awaitTag(tag: String) = awaitNode(hasTestTag(tag))

internal fun ComposeTestRule.awaitNode(matcher: SemanticsMatcher, unmerged: Boolean = false) {
    waitUntil(timeoutMillis = 15_000) {
        onAllNodes(matcher, useUnmergedTree = unmerged).fetchSemanticsNodes(atLeastOneRootRequired = false).size == 1
    }
}
