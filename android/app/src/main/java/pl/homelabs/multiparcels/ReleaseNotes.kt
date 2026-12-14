package pl.homelabs.multiparcels

import android.content.SharedPreferences
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.NewReleases
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.edit
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.delay

private const val LAST_VERSION = "lastSeenMarketingVersion"

internal data class Release(val version: String, val items: List<String>)
internal data class ReleaseCatalog(
    val locale: String, val all: List<Release>, val updates: List<Release>, val versionToRemember: String?
)

/** The shared catalog owns version ordering, including skipped versions and downgrades. */
internal class ReleaseNotesState(
    private val prefs: SharedPreferences,
    private val version: String = BuildConfig.VERSION_NAME
) {
    val wasOnboarded = prefs.getBoolean("onboarded", false)
    private val previous get() = prefs.getString(LAST_VERSION, null)
    val needsCheck get() = previous != version
    private var deferred by mutableStateOf(!wasOnboarded)
    private var loading: String? = null
    private var cached by mutableStateOf<ReleaseCatalog?>(null)
    val catalog get() = cached?.takeIf { it.locale == language }
    val highlights get() = catalog?.takeIf { !deferred && it.versionToRemember != null && it.updates.isNotEmpty() }
    val needsTranslation get() = !deferred && cached?.updates?.isNotEmpty() == true && catalog == null && needsCheck
    var failed by mutableStateOf(false)
        private set

    fun defer() { deferred = true }

    fun load(vm: ParcelViewModel) {
        val locale = language
        if (catalog != null || loading == locale) return
        loading = locale
        failed = false
        vm.send("releaseNotes", "currentVersion" to version, "lastSeenVersion" to previous,
            "wasOnboarded" to wasOnboarded, failed = {
                if (loading == locale) {
                    loading = null
                    failed = true
                }
            }) { response ->
            if (loading != locale) return@send
            loading = null
            if (locale != language) {
                load(vm)
                return@send
            }
            fun entries(key: String) = response.objects(key).map { Release(it.getString("version"), it.strings("items")) }
            accept(ReleaseCatalog(locale, entries("allReleases"), entries("releaseUpdates"),
                response.opt("versionToRemember") as? String))
        }
    }

    internal fun accept(result: ReleaseCatalog) {
        cached = result
        if (result.updates.isEmpty()) rememberVersion(result)
    }

    fun rememberVersion(result: ReleaseCatalog) {
        val target = result.versionToRemember ?: return
        if (target == version && target != previous) prefs.edit { putString(LAST_VERSION, target) }
    }
}

@Composable
internal fun AutomaticReleaseNotes(vm: ParcelViewModel) {
    if (vm.locked || vm.onboarding || vm.demo || vm.review || vm.selected != null || vm.showPro || vm.showAdd ||
        vm.tab != 0 || vm.payload != null || vm.orlenPhoto != null || vm.fileRequest != null || vm.syncRequest != null ||
        vm.pendingDocument != null || vm.snapshot.has("activeLockerID") || vm.snapshot.has("webCapture") ||
        LocalStorePictures.current) return
    val notes = vm.releaseNotes
    if (notes.needsTranslation) LaunchedEffect(language) { notes.load(vm) }
    if (notes.highlights == null) return
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateFlow.collectAsState()
    if (lifecycle != Lifecycle.State.RESUMED) return
    // Let Android deliver pending intents before opening a modal over the list.
    var ready by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { delay(900); ready = true }
    if (ready) ReleaseHighlights(notes)
}

@Composable
internal fun ReleaseHighlights(notes: ReleaseNotesState) {
    val catalog = notes.highlights ?: return
    // Keep an already visible dialog through rotation, even after its version is recorded.
    val open = rememberSaveable(catalog.versionToRemember) { notes.needsCheck }
    if (!open) return
    val title = t("Co nowego", "What’s new")
    val colors = MaterialTheme.colorScheme
    // Explicit dismissal counts even if large text put every entry below the fold.
    val dismiss = {
        notes.rememberVersion(catalog)
        notes.defer()
    }
    Dialog(onDismissRequest = dismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.safeDrawingPadding().padding(16.dp).widthIn(max = 560.dp).fillMaxWidth()
            .testTag("releaseHighlights").semantics { paneTitle = title },
            shape = RoundedCornerShape(28.dp), color = colors.surfaceContainerHigh) {
            Column(Modifier.padding(20.dp)) {
                Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState())) {
                    Row(Modifier.fillMaxWidth().padding(bottom = 20.dp), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Icon(Icons.Default.NewReleases, null,
                            Modifier.size(44.dp).background(colors.primaryContainer, CircleShape).padding(10.dp),
                            tint = colors.onPrimaryContainer)
                        Text(title, Modifier.weight(1f).semantics { heading() },
                            style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
                    }
                    ReleaseList(catalog.updates) { notes.rememberVersion(catalog) }
                }
                Spacer(Modifier.height(18.dp))
                Button(onClick = dismiss, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)
                    .testTag("dismissReleaseHighlights")) {
                    Text(t("Gotowe", "Done"))
                }
            }
        }
    }
}

@Composable
internal fun ReleaseHistory(vm: ParcelViewModel) {
    val notes = vm.releaseNotes
    LaunchedEffect(language) { notes.load(vm) }
    val catalog = notes.catalog
    Box(Modifier.fillMaxWidth().padding(18.dp).testTag("releaseHistory")) {
        when {
            catalog != null -> ReleaseList(catalog.all) {
                if (!vm.demo) notes.rememberVersion(catalog)
            }
            notes.failed -> TextButton(onClick = { notes.load(vm) }) { Text(t("Spróbuj ponownie", "Try again")) }
            else -> CircularProgressIndicator(Modifier.align(Alignment.Center))
        }
    }
}

@Composable
private fun ReleaseList(releases: List<Release>, onDisplayed: () -> Unit) {
    var visible by remember(releases) { mutableStateOf(false) }
    // A native response can arrive while a different window or app lock is on top.
    if (visible) LifecycleResumeEffect(releases) {
        onDisplayed()
        onPauseOrDispose {}
    }
    Column(Modifier.fillMaxWidth().onGloballyPositioned { visible = !it.boundsInWindow().isEmpty },
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        releases.forEachIndexed { index, release ->
            if (index > 0) HorizontalDivider(Modifier.padding(vertical = 6.dp))
            Text(t("Wersja", "Version") + " " + release.version,
                Modifier.semantics { heading() }.testTag("release-" + release.version),
                style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.primary)
            release.items.forEach { item ->
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text("•", Modifier.alignByBaseline().clearAndSetSemantics {}, color = MaterialTheme.colorScheme.primary,
                        style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.Bold)
                    Text(item, Modifier.weight(1f).alignByBaseline(), style = MaterialTheme.typography.bodyLarge)
                }
            }
        }
    }
}
