package pl.homelabs.multiparcels

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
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
internal fun ParcelRefreshLine(
    progress: RefreshProgress?,
    accounts: List<JSONObject>,
    requested: Boolean = false,
    pullFraction: () -> Float = { 0f }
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

    // The slot never changes height. A single check has no intermediate steps, so its line stays still.
    Spacer(line.drawBehind {
        val fill = if (active) fraction else pullFraction().coerceIn(0f, 1f)
        if (!active && fill == 0f) return@drawBehind
        val stroke = 1.dp.toPx()
        val track = if (fill == null) 0.32f else 0.15f
        drawLine(accent.copy(alpha = track), Offset(0f, center.y), Offset(size.width, center.y), stroke)
        if (fill != null && fill > 0f) {
            val start = if (layoutDirection == LayoutDirection.Rtl) size.width else 0f
            val end = start + (size.width - 2 * start) * fill
            drawLine(accent.copy(alpha = 0.48f), Offset(start, center.y), Offset(end, center.y), stroke)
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
