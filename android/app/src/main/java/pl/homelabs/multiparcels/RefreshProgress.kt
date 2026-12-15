package pl.homelabs.multiparcels

import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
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
internal fun ParcelRefreshLine(progress: RefreshProgress?, accounts: List<JSONObject>) {
    // Keep the list at the same offset and stop the frame clock as soon as the refresh ends.
    val slot = Modifier.fillMaxWidth().padding(horizontal = 16.dp).height(4.dp)
    if (progress == null) {
        Spacer(slot)
        return
    }

    val label = progress.label(accounts)
    val accent = MaterialTheme.colorScheme.primary
    val scale = rememberCoroutineScope().coroutineContext[MotionDurationScale]?.scaleFactor ?: 1f
    val position = if (scale > 0f) {
        rememberInfiniteTransition(label = "Parcel refresh").animateFloat(
            initialValue = 0f, targetValue = 1f,
            animationSpec = infiniteRepeatable(tween(1300, easing = FastOutSlowInEasing), RepeatMode.Reverse),
            label = "Sweep"
        )
    } else null

    Spacer(slot.testTag("refreshProgress").semantics {
        liveRegion = LiveRegionMode.Polite
        contentDescription = label
        progressBarRangeInfo = ProgressBarRangeInfo.Indeterminate
        if (progress.total > 1) stateDescription = "${progress.completed}/${progress.total}"
    }.drawWithCache {
        val stroke = 2.dp.toPx()
        val length = size.width * 0.32f
        val edge = accent.copy(alpha = 0.08f)
        val brush = Brush.horizontalGradient(listOf(edge, accent, edge), endX = length)
        onDrawBehind {
            drawLine(accent.copy(alpha = 0.10f), Offset(0f, center.y), Offset(size.width, center.y), stroke, StrokeCap.Round)
            // Read animation state only when drawing, without recomposing the list on each frame.
            translate(left = (size.width - length) * (position?.value ?: 0.5f)) {
                drawLine(brush, Offset(0f, center.y), Offset(length, center.y), stroke, StrokeCap.Round)
            }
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
