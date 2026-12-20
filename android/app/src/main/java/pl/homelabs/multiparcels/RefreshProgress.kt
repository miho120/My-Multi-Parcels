package pl.homelabs.multiparcels

import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowDownward
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.pullToRefresh
import androidx.compose.material3.pulltorefresh.rememberPullToRefreshState
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.*
import org.json.JSONObject

internal data class RefreshProgress(val completed: Int, val total: Int, val activeAccounts: Set<String>) {
    companion object {
        fun parse(bytes: ByteArray): RefreshProgress? {
            val data = JSONObject(bytes.decodeToString())
            val total = data.optInt("total")
            if (total <= 0) return null
            return RefreshProgress(data.optInt("completed").coerceIn(0, total), total, data.strings("accounts").toSet())
        }
    }
}

/**
 * A cold stream collected only by visible lists. The JNI getter copies the latest
 * counters without issuing a command or taking the request mutex. The browser
 * can be waiting for WebView between two commands or time out without a reply.
 */
@OptIn(ExperimentalCoroutinesApi::class)
internal class RefreshMonitor(read: () -> ByteArray = { NativeBridge.refreshProgress() }) {
    private enum class Watch { Idle, Request, WebView }
    private val phase = MutableStateFlow(Watch.Idle)

    fun begin(op: String) {
        when (op) {
            "refresh", "refreshAccount", "refreshParcel", "webResult" -> phase.value = Watch.Request
        }
    }

    fun finish(awaitingWebView: Boolean) {
        phase.value = if (awaitingWebView) Watch.WebView else Watch.Idle
    }

    val progress: Flow<RefreshProgress?> = phase.transformLatest<Watch, RefreshProgress?> { watch ->
        while (watch != Watch.Idle) {
            val current = RefreshProgress.parse(read())
            if (current != null) emit(current)
            else if (watch == Watch.WebView) break
            // Keep the last count visible until Kotlin has committed the new parcel list.
            delay(if (current == null) 80L else 200L)
        }
        emit(null)
    }.distinctUntilChanged().flowOn(Dispatchers.Default)
}

private fun RefreshProgress.label(accounts: List<JSONObject>): String {
    val active = activeAccounts.singleOrNull()
    val carrier = active?.let { id -> accounts.firstOrNull { it.optString("id") == id }?.optString("carrier") }
    return t("Sprawdzam paczki…", "Checking parcels…") +
        if (!carrier.isNullOrBlank()) " " + carrierName(carrier) else ""
}

@Composable
internal fun ParcelPullToRefresh(
    listState: LazyListState,
    enabled: Boolean,
    onRefresh: () -> Unit,
    hapticsEnabled: Boolean,
    modifier: Modifier = Modifier,
    content: @Composable () -> Unit
) {
    val pull = rememberPullToRefreshState()
    val hintStyle = MaterialTheme.typography.labelLarge
    val threshold = with(LocalDensity.current) { (hintStyle.lineHeight.toDp() * 2 + 8.dp).coerceAtLeast(64.dp) }
    val pulling by remember(pull) { derivedStateOf { pull.distanceFraction > 0f && !pull.isAnimating } }
    val ready by remember(pull) { derivedStateOf { pull.distanceFraction > 1f } }
    val dragging = listState.interactionSource.collectIsDraggedAsState()
    // Compose also sends accessibility scrolls as UserInput, without a fling to end the pull.
    // Keep their unconsumed distance at the top out of Material's gesture state.
    val dragOnly = remember(dragging) {
        object : NestedScrollConnection {
            override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset =
                if (source == NestedScrollSource.UserInput && available.y > 0f && !dragging.value)
                    Offset(0f, available.y) else Offset.Zero
        }
    }

    // Material owns the drag and springs back on release. The toolbar owns the actual refresh,
    // so neither a long check nor an automatic sync holds the list away from its resting position.
    Box(modifier.clipToBounds().pullToRefresh(
        isRefreshing = false, state = pull, enabled = enabled, threshold = threshold, onRefresh = onRefresh
    ).nestedScroll(dragOnly)) {
        if (enabled && pulling) {
            val haptics = LocalHapticFeedback.current
            LaunchedEffect(ready) {
                if (ready && hapticsEnabled) haptics.performHapticFeedback(HapticFeedbackType.GestureThresholdActivate)
            }
            val color = if (ready) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant
            Row(
                Modifier.align(Alignment.TopCenter).graphicsLayer {
                    val gap = pull.distanceFraction * threshold.toPx()
                    // Reveal the whole hint together, even when it wraps at large font sizes.
                    val reveal = (gap / size.height).coerceIn(0f, 1f)
                    translationY = (gap - size.height) / 2
                    scaleX = reveal
                    scaleY = reveal
                    alpha = reveal
                }.padding(horizontal = 16.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Icon(if (ready) Icons.Default.Refresh else Icons.Default.ArrowDownward, null,
                    Modifier.size(20.dp), tint = color)
                Text(if (ready) t("Puść, aby odświeżyć", "Release to refresh")
                    else t("Pociągnij, aby odświeżyć", "Pull down to refresh"),
                    color = color, style = hintStyle, textAlign = TextAlign.Center)
            }
        }
        Box(Modifier.graphicsLayer { translationY = pull.distanceFraction * threshold.toPx() }) {
            content()
        }
    }
}

@Composable
internal fun ParcelRefreshLine(
    progress: RefreshProgress?,
    accounts: List<JSONObject>,
    requested: Boolean = false
) {
    val active = requested || progress != null
    val count = progress?.takeIf { it.total > 1 }
    val fraction = count?.let { it.completed.toFloat() / it.total }
    val accent = MaterialTheme.colorScheme.primary
    val slot = Modifier.fillMaxWidth().padding(horizontal = 16.dp).height(4.dp)
    val line = if (active) {
        val label = progress?.label(accounts) ?: t("Sprawdzam paczki…", "Checking parcels…")
        slot.testTag("refreshProgress").semantics {
            liveRegion = LiveRegionMode.Polite
            contentDescription = label
            progressBarRangeInfo = fraction?.let { ProgressBarRangeInfo(it, 0f..1f) }
                ?: ProgressBarRangeInfo.Indeterminate
            if (count != null) stateDescription = "${count.completed}/${count.total}"
        }
    } else slot

    // Keep the slot in place between checks. Only show a filled portion for real progress.
    Spacer(line.drawBehind {
        if (!active) return@drawBehind
        val stroke = 2.dp.toPx()
        val track = if (fraction == null) 0.32f else 0.15f
        drawLine(accent.copy(alpha = track), Offset(0f, center.y), Offset(size.width, center.y), stroke)
        if (fraction != null && fraction > 0f) {
            val start = if (layoutDirection == LayoutDirection.Rtl) size.width else 0f
            val end = start + (size.width - 2 * start) * fraction
            drawLine(accent, Offset(start, center.y), Offset(end, center.y), stroke)
        }
    })
}

@Composable
internal fun RefreshBanner(progress: RefreshProgress, accounts: List<JSONObject>) {
    val label = progress.label(accounts)
    Surface(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp)
            .testTag("refreshProgress").semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
        color = MaterialTheme.colorScheme.secondaryContainer, shape = RoundedCornerShape(16.dp)
    ) {
        Row(Modifier.padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            CircularProgressIndicator(Modifier.size(18.dp).clearAndSetSemantics {}, strokeWidth = 2.dp,
                color = MaterialTheme.colorScheme.onSecondaryContainer)
            Text(label, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
            if (progress.total > 1) Text("${progress.completed}/${progress.total}", style = MaterialTheme.typography.labelLarge)
        }
    }
}
