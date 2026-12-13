package pl.homelabs.multiparcels

import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.net.Uri
import android.provider.OpenableColumns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.core.content.edit
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener
import java.io.ByteArrayOutputStream
import java.security.MessageDigest
import java.text.DateFormat
import java.util.Base64
import java.util.Date
import java.util.UUID

private const val JOB = "parcel-config-sync"
private const val URI_KEY = "configSync.uri"
private const val SESSION = "configSync.session"
private const val CREATE = "configSync.new"
private const val SAVED = "configSync.saved"
private const val ERROR = "configSync.error"
private const val PERMISSIONS = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
private const val SIZE_LIMIT = 4_000_000

private data class Document(val uri: Uri, val create: Boolean)

private fun ParcelApplication.document(): Uri? = prefs.getString(URI_KEY, null)?.let(Uri::parse)

private fun ParcelApplication.connectSync(selection: Document) {
    val uri = selection.uri
    check(uri.scheme == ContentResolver.SCHEME_CONTENT && document() == null)
    contentResolver.takePersistableUriPermission(uri, PERMISSIONS)
    prefs.edit {
        putString(URI_KEY, uri.toString())
        putString(SESSION, UUID.randomUUID().toString())
        putBoolean(CREATE, selection.create)
        remove(SAVED)
        remove(ERROR)
    }
    scheduleConfigSync()
}

// Only the work name is persisted in WorkManager. A document grant identifies
// exactly one file, never a folder or an entire cloud account.
fun ParcelApplication.scheduleConfigSync() {
    if (document() == null || data.value.optBoolean("demo")) return
    WorkManager.getInstance(this).enqueueUniqueWork(
        JOB, ExistingWorkPolicy.KEEP, OneTimeWorkRequestBuilder<ConfigSyncWorker>().build()
    )
}

fun ParcelApplication.disconnectSync() {
    val uri = document() ?: return
    prefs.edit { remove(SESSION).remove(URI_KEY).remove(CREATE).remove(SAVED).remove(ERROR) }
    WorkManager.getInstance(this).cancelUniqueWork(JOB)
    try {
        contentResolver.releasePersistableUriPermission(uri, PERMISSIONS)
    } catch (_: SecurityException) {
        // Already revoked by the user or the provider.
    }
}

@Composable
private fun DocumentName(app: ParcelApplication, uri: Uri) {
    val label by produceState("", uri) {
        value = withContext(Dispatchers.IO) {
            runCatching {
                val key = OpenableColumns.DISPLAY_NAME
                app.contentResolver.query(uri, arrayOf(key), null, null, null)?.use {
                    if (it.moveToFirst()) it.getString(0)?.take(120) else null
                }
            }.getOrNull().orEmpty()
        }
    }
    if (label.isNotBlank()) Text(label, Modifier.padding(horizontal = 16.dp))
}

@Composable
fun SyncSettings(vm: ParcelViewModel) {
    if (vm.demo) return
    val app = vm.app
    var connected by remember { mutableStateOf(app.document()) }
    var saved by remember { mutableLongStateOf(app.prefs.getLong(SAVED, 0)) }
    var error by remember { mutableStateOf(app.prefs.getBoolean(ERROR, false)) }
    DisposableEffect(app) {
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { prefs, key ->
            when (key) {
                URI_KEY -> connected = app.document()
                SAVED -> saved = prefs.getLong(SAVED, 0)
                ERROR -> error = prefs.getBoolean(ERROR, false)
            }
        }
        app.prefs.registerOnSharedPreferenceChangeListener(listener)
        onDispose { app.prefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }
    HorizontalDivider()
    Text(t("Synchronizacja konfiguracji", "Configuration sync"),
        Modifier.padding(16.dp).semantics { heading() }, style = MaterialTheme.typography.titleMedium)
    val uri = connected
    if (uri == null) {
        Text(t("Wybierz ten sam prywatny plik na obu urządzeniach, np. na Dysku Google.", "Choose the same private file on both devices, for example in Google Drive."),
            Modifier.padding(horizontal = 16.dp), style = MaterialTheme.typography.bodyMedium)
        Entry(t("Utwórz plik synchronizacji", "Create sync file")) { vm.syncRequest = "create" }
        Entry(t("Połącz z istniejącym plikiem", "Connect an existing file")) {
            vm.syncRequest = "open"
        }
    } else {
        DocumentName(app, uri)
        val message = when {
            error -> t("Sprawdź połączenie, dostęp do pliku i jego zawartość. Nie udało się potwierdzić zapisu.", "Check your connection, file access and file contents. The save could not be verified.")
            saved == 0L -> t("Oczekiwanie na synchronizację", "Waiting to sync")
            else -> t("Ostatnia synchronizacja • %s", "Last synced • %s").format(DateFormat.getDateTimeInstance().format(Date(saved)))
        }
        Text(message, Modifier.padding(horizontal = 16.dp, vertical = 6.dp),
            color = if (error) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
            style = MaterialTheme.typography.bodyMedium)
        Entry(t("Synchronizuj teraz", "Sync now")) { app.scheduleConfigSync() }
        Entry(t("Odłącz plik", "Disconnect file"),
            t("Plik pozostanie u wybranego dostawcy.", "The file will remain with your selected provider.")) {
            app.disconnectSync()
        }
    }
    HorizontalDivider()
}

// Register launchers outside Settings. The document selector backgrounds the
// activity, which can unmount all settings while the app lock is visible.
@Composable
fun SyncPicker(vm: ParcelViewModel) {
    val app = vm.app
    var selected by remember { mutableStateOf<Document?>(null) }
    val create = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) {
        if (it != null) selected = Document(it, true)
    }
    val open = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) {
        if (it != null) selected = Document(it, false)
    }
    LaunchedEffect(vm.syncRequest, vm.locked) {
        if (vm.locked || vm.demo) return@LaunchedEffect
        val request = vm.syncRequest ?: return@LaunchedEffect
        vm.syncRequest = null
        try {
            if (request == "create") create.launch("MultiParcels-sync.json")
            else open.launch(arrayOf("application/json", "application/octet-stream", "text/plain"))
        } catch (_: ActivityNotFoundException) {
            vm.message(t("Nie można odczytać pliku.", "Could not read the file."))
        }
    }
    if (vm.locked || vm.demo) return
    selected?.let { choice ->
        AlertDialog(
            onDismissRequest = { selected = null },
            title = { Text(t("Włączyć synchronizację?", "Enable sync?")) },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState())) {
                    DocumentName(app, choice.uri)
                    Text(t("Każdy z dostępem do pliku JSON zobaczy numery telefonów, identyfikatory kont, numery przesyłek, nazwy i ustawienia. Plik nie zawiera haseł, sesji, kluczy API, kodów odbioru ani zapisanych miejsc.", "Anyone with access to this JSON file can read phone numbers, account identifiers, tracking numbers, names and settings. It excludes passwords, login sessions, API keys, pickup codes and saved places."),
                        Modifier.padding(vertical = 12.dp))
                    Text(t("Aplikacja będzie odczytywać i aktualizować ten plik po otwarciu, podczas odświeżania w tle i na żądanie. Nowsze zmiany, także usunięcia, trafią na pozostałe urządzenia.", "The app will read and update this file on launch, during background refresh and on request. Newer changes, including deletions, will sync to other devices."))
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    selected = null
                    try { app.connectSync(choice) }
                    catch (_: Exception) {
                        vm.message(t("Wybierz plik z prawem odczytu i zapisu.", "Choose a file with read and write access."))
                    }
                }) { Text(t("Włącz i synchronizuj", "Enable and sync")) }
            },
            dismissButton = { TextButton({ selected = null }) { Text(t("Anuluj", "Cancel")) } }
        )
    }
}

// The envelope identifies files created by the app. A checksum catches
// truncated or corrupted transfers, not deliberate edits by a file owner.
private object SyncFile {
    private const val FORMAT = "multi-parcels-sync-1"

    private fun checksum(payload: String): String =
        Base64.getEncoder().encodeToString(MessageDigest.getInstance("SHA-256").digest(payload.encodeToByteArray()))

    private fun parse(text: String): JSONObject {
        val input = JSONTokener(text)
        val json = JSONObject(input)
        require(!input.more())
        return json
    }

    fun read(text: String): JSONObject {
        val file = parse(text)
        require(file.getString("format") == FORMAT)
        val payload = file.getString("payload")
        require(checksum(payload) == file.getString("sha256"))
        return parse(payload)
    }

    fun write(export: JSONObject): String {
        val payload = JSONObject().put("version", 1).put("exportedAt", export.get("exportedAt"))
            .put("config", normalized(export)).toString()
        return JSONObject().put("format", FORMAT).put("sha256", checksum(payload))
            .put("payload", payload).toString()
    }

    // Ignore export time, local sign-in state, collection order and Swift Set
    // iteration order to avoid rewriting unchanged configurations on refresh.
    fun normalized(export: JSONObject): JSONObject {
        require(export.getInt("version") == 1)
        export.getDouble("exportedAt")
        val config = JSONObject(export.getJSONObject("config").toString())
        for (key in listOf("accounts", "profiles", "manual", "overrides")) {
            val group = config.getJSONObject(key)
            val stamps = group.getJSONObject("stamps")
            stamps.getJSONObject("modified")
            stamps.getJSONObject("deleted")
            val items = group.getJSONArray("items")
            val ordered = (0 until items.length()).map { items.getJSONObject(it) }.sortedBy { it.getString("id") }
            if (key == "accounts") ordered.forEach { it.put("state", "needsLogin") }
            group.put("items", JSONArray(ordered))
        }
        config.getJSONObject("settings").getJSONObject("value")
        val list = config.getJSONObject("listPrefs").getJSONObject("value")
        for (key in listOf("carriers", "profileIDs", "collapsedSections")) {
            list.put(key, JSONArray(list.strings(key).sorted()))
        }
        return config
    }

    fun forImport(remote: JSONObject, local: JSONObject): String {
        fun accounts(export: JSONObject) = export.getJSONObject("config").getJSONObject("accounts").objects("items")
        val here = accounts(local).associateBy { it.getString("id") }
        for (account in accounts(remote)) {
            val current = here[account.getString("id")]
            val state = current?.takeIf { candidate ->
                listOf("carrier", "profileID", "login").all { candidate.getString(it) == account.getString(it) }
            }?.getString("state")
            account.put("state", state ?: "needsLogin")
        }
        return remote.toString()
    }
}

private fun ContentResolver.readSyncFile(uri: Uri): String {
    val result = ByteArrayOutputStream()
    checkNotNull(openInputStream(uri)).use { input ->
        val buffer = ByteArray(8192)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            require(count > 0 && result.size() + count <= SIZE_LIMIT)
            result.write(buffer, 0, count)
        }
    }
    return result.toByteArray().decodeToString(throwOnInvalidSequence = true)
}

private val syncGate = Mutex()

class ConfigSyncWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result = withContext(Dispatchers.IO) {
        syncGate.withLock {
            val app = applicationContext as ParcelApplication
            val session = app.prefs.getString(SESSION, null) ?: return@withLock Result.success()
            val active = {
                !isStopped && session == app.prefs.getString(SESSION, null) && !app.data.value.optBoolean("demo")
            }
            try {
                val uri = app.document() ?: return@withLock Result.success()
                if (!active()) return@withLock Result.success()
                app.sync(uri, active)
                if (active()) app.prefs.edit {
                    putLong(SAVED, System.currentTimeMillis())
                    remove(CREATE)
                    remove(ERROR)
                }
                Result.success()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                if (active()) app.prefs.edit { putBoolean(ERROR, true) }
                // No file content, provider URI or error details in WorkManager.
                // The next app refresh (or an explicit sync) starts another try.
                Result.failure()
            }
        }
    }

    private suspend fun ParcelApplication.sync(uri: Uri, active: () -> Boolean) {
        suspend fun export(): JSONObject {
            val result = execute("export", guard = active)
            check(!result.optBoolean("demo") && !result.has("error"))
            return JSONObject(result.getString("config"))
        }
        val original = contentResolver.readSyncFile(uri)
        val initial = prefs.getBoolean(CREATE, false) && !prefs.contains(SAVED)
        // Never initialize a blank file opened through the existing-file picker.
        val remote = if (original.isEmpty() && initial) null else SyncFile.read(original)
        var local = export()
        if (remote != null) {
            val before = SyncFile.normalized(remote).toString()
            if (before == SyncFile.normalized(local).toString()) return
            val result = execute("import", "config" to SyncFile.forImport(remote, local), guard = active)
            check(!result.optBoolean("demo") && !result.has("error") && !result.optBoolean("paywall"))
            local = export()
            if (before == SyncFile.normalized(local).toString()) return
        }
        // SAF has no cross-device compare-and-swap. Stage the complete payload
        // and recheck the document immediately before opening it for truncation.
        val next = SyncFile.write(local)
        val bytes = next.encodeToByteArray()
        check(bytes.size <= SIZE_LIMIT && active())
        check(contentResolver.readSyncFile(uri) == original && active())
        checkNotNull(contentResolver.openOutputStream(uri, "wt")).use { it.write(bytes) }
        check(active() && contentResolver.readSyncFile(uri) == next)
    }
}
