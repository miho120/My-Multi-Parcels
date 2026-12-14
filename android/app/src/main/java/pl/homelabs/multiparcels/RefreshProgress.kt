package pl.homelabs.multiparcels

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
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

@Composable
internal fun RefreshBanner(progress: RefreshProgress, accounts: List<JSONObject>) {
    val active = progress.activeAccounts.singleOrNull()
    val carrier = active?.let { id -> accounts.firstOrNull { it.optString("id") == id }?.optString("carrier") }
    val label = t("Sprawdzam paczki…", "Checking parcels…") +
        if (!carrier.isNullOrBlank()) " " + carrierName(carrier) else ""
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
