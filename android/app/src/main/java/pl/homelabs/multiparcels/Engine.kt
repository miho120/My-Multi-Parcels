package pl.homelabs.multiparcels

import android.app.Application
import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import androidx.compose.runtime.*
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import java.time.LocalDate
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal object NativeBridge {
    init { System.loadLibrary("parcel_jni") }
    external fun request(data: ByteArray): ByteArray
    external fun refreshProgress(): ByteArray
}

fun JSONObject.objects(key: String): List<JSONObject> {
    val items = optJSONArray(key) ?: return emptyList()
    return (0 until items.length()).mapNotNull { items.optJSONObject(it) }
}

fun JSONObject.strings(key: String): List<String> {
    val items = optJSONArray(key) ?: return emptyList()
    return (0 until items.length()).map { items.optString(it) }
}

/** Widgets and Android Auto only show incoming parcels that still need attention. */
internal fun JSONObject.visibleIncoming(): List<JSONObject> {
    if (optBoolean("demo")) return emptyList()
    val profiles = objects("profiles").filter { it.optBoolean("canUse") && it.optBoolean("isEnabled") }
        .map { it.optString("id") }.toSet()
    return objects("parcels").filter { parcel ->
        val owner = parcel.optString("profileID")
        parcel.optString("direction") == "incoming" && !parcel.optBoolean("hidden", true) && !parcel.optBoolean("isPickupPending") &&
            (owner.isBlank() || owner in profiles || parcel.objects("tags").any { it.optString("id") in profiles })
    }
}

internal class PrivateState(path: File, private val alias: String = "parcel-key-v1") {
    private val file = AtomicFile(path)
    private val key: SecretKey by lazy {
        val storage = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        storage.getKey(alias, null) as? SecretKey ?: KeyGenerator.getInstance("AES", "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256).build())
            generateKey()
        }
    }

    fun read(): String? {
        val bytes = try { file.readFully() } catch (_: java.io.FileNotFoundException) { return null }
        require(bytes.size >= 28)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, bytes, 0, 12))
        return cipher.doFinal(bytes, 12, bytes.size - 12).decodeToString()
    }

    fun save(state: String) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key)
        check(cipher.iv.size == 12)
        val encrypted = cipher.doFinal(state.encodeToByteArray())
        val stream = file.startWrite()
        try {
            stream.write(cipher.iv)
            stream.write(encrypted)
            file.finishWrite(stream)
        } catch (e: Exception) {
            file.failWrite(stream)
            throw e
        }
    }
}

class ParcelApplication : Application() {
    val prefs by lazy { getSharedPreferences("device", MODE_PRIVATE) }
    val billing by lazy { ProBilling(this) }
    private val vault by lazy { PrivateState(File(noBackupFilesDir, "parcels.v1")) }
    private val gate = Mutex()
    internal val backups by lazy { SessionBackups(this) }

    internal suspend fun configureBackup(key: BackupCipher?) = withContext(Dispatchers.IO) {
        gate.withLock {
            check(initialized && !data.value.optBoolean("demo"))
            if (key == null) backups.disable() else backups.enable(key)
        }
    }

    internal suspend fun exportDocument(): String {
        // Recheck the selected policy after the platform picker returns.
        if (backups.mode.value != null) return withContext(Dispatchers.IO) {
            gate.withLock {
                check(initialized && !data.value.optBoolean("demo"))
                backups.export()
            }
        }
        val result = execute("export", guard = { backups.mode.value == null && !data.value.optBoolean("demo") })
        return result.getString("config")
    }
    val data = MutableStateFlow(JSONObject())
    private val refreshMonitor = RefreshMonitor()
    internal val refreshProgress = refreshMonitor.progress
    private var initialized = false
    private var unsavedState: String? = null
    internal val alerts by lazy { Alerts(this) }

    override fun onCreate() {
        super.onCreate()
        setLanguage(this, prefs.getString("language", "").orEmpty())
    }

    // All entry points (including workers and widget) share one native session.
    suspend fun execute(op: String, vararg args: Pair<String, Any?>, guard: () -> Boolean = { true }): JSONObject = withContext(Dispatchers.IO) {
        gate.withLock {
            check(guard())
            fun request(action: String, params: Array<out Pair<String, Any?>>): JSONObject {
                unsavedState?.let { vault.save(it); unsavedState = null }
                val input = JSONObject()
                params.forEach { (key, value) -> input.put(key, value ?: JSONObject.NULL) }
                input.put("op", action).put("lang", language).put("pro", billing.state.value.hasPro)
                val response = JSONObject(NativeBridge.request(input.toString().encodeToByteArray()).decodeToString())
                check(!response.optBoolean("fatal") && response.has("settings"))
                val changed = response.remove("state") as? String
                changed?.let {
                    unsavedState = it
                    vault.save(it)
                    unsavedState = null
                }
                // Never retain an export, share payload or a login callback in observable state.
                val visible = JSONObject(response, response.keys().asSequence().filterNot {
                    it in setOf("config", "text", "file", "link", "fileName", "due", "preview", "login", "error", "paywall",
                        "allReleases", "releaseUpdates", "versionToRemember")
                }.toList().toTypedArray())
                data.value = visible
                if (!visible.optBoolean("demo") && !response.has("error")) {
                    if (action == "erase") backups.disable()
                    else if (changed != null || action == "init") backups.update()
                }
                return response
            }
            if (!initialized) {
                val restored = request("init", arrayOf("state" to vault.read()))
                initialized = true
                if (op == "snapshot") {
                    alerts.apply(restored, op)
                    return@withLock restored
                }
            }
            // Background workers and the UI share this gate. Expose only calls
            // that may refresh a parcel, never login, search or a settings edit.
            refreshMonitor.begin(op)
            val result = try {
                request(op, args)
            } finally {
                refreshMonitor.finish(data.value.has("webCapture"))
            }
            if (!result.optBoolean("demo")) alerts.apply(result, op)
            if (op == "refresh" && !result.optBoolean("demo")) scheduleConfigSync()
            result
        }
    }
}

class ParcelViewModel(val app: ParcelApplication) : AndroidViewModel(app) {
    var snapshot by mutableStateOf(app.data.value)
        private set
    var selected by mutableStateOf<String?>(null)
    internal var courierRequest by mutableStateOf<CourierRequest?>(null)
    var tab by mutableIntStateOf(0)
    var settingsPage by mutableStateOf<String?>(null)
    var syncRequest by mutableStateOf<String?>(null)
    internal var backupPrompt by mutableStateOf<BackupPrompt?>(null)
    internal var offeredBackup = false
    var fileRequest by mutableStateOf<String?>(null)
    var pendingDocument by mutableStateOf<Pair<String, android.net.Uri>?>(null)
    internal var orlenPhoto by mutableStateOf<OrlenPhotoRequest?>(null)
    var showAdd by mutableStateOf(false)
    var showPro by mutableStateOf(false)
    internal val releaseNotes = ReleaseNotesState(app.prefs)
    var onboarding by mutableStateOf(!releaseNotes.wasOnboarded)
    var payload by mutableStateOf<String?>(null)
    var busy by mutableStateOf(false)
    var startupError by mutableStateOf(false)
    var review by mutableStateOf(false)
    var locked by mutableStateOf(app.prefs.getBoolean("lock", false))
    // Kept only in memory. A fresh process always requires authentication.
    var graceUntil = 0L
    var languageChoice by mutableStateOf(app.prefs.getString("language", "").orEmpty())
    var navPackage by mutableStateOf(app.prefs.getString("maps", null))
    var notices = kotlinx.coroutines.channels.Channel<String>(kotlinx.coroutines.channels.Channel.BUFFERED)
    val settings get() = snapshot.optJSONObject("settings") ?: JSONObject()
    val demo get() = snapshot.optBoolean("demo")
    val boostBrightness get() = settings.optBoolean("boostBrightness", true)
    private var pending = 0

    init {
        viewModelScope.launch { app.data.collect { snapshot = it } }
        viewModelScope.launch {
            // The releaseNotes response already contains a full snapshot.
            var first = true
            app.billing.state.map { it.hasPro }.distinctUntilChanged().collect {
                if (first && releaseNotes.needsCheck) releaseNotes.load(this@ParcelViewModel)
                else send("snapshot")
                first = false
            }
        }
    }

    fun message(text: String) { notices.trySend(text) }
    fun openAccounts() { tab = 1 }
    fun pro() { showPro = true }

    fun send(op: String, vararg args: Pair<String, Any?>, failed: (String) -> Unit = ::message,
             done: (JSONObject) -> Unit = {}) {
        viewModelScope.launch {
            busy = true
            pending++
            try {
                val result = app.execute(op, *args)
                startupError = false
                snapshot = app.data.value
                when {
                    result.optBoolean("paywall") -> pro()
                    result.has("error") -> failed(result.getString("error"))
                    else -> done(result)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                startupError = !snapshot.has("settings")
                failed(t("Nie udało się odczytać lub zapisać danych na urządzeniu.", "Could not read or save data on this device."))
            } finally {
                busy = --pending > 0
            }
        }
    }

    fun chooseLanguage(code: String) {
        app.prefs.edit().putString("language", code).apply()
        setLanguage(app, code)
        languageChoice = code
        send("snapshot")
    }

    fun finishOnboarding(demo: Boolean = false) {
        onboarding = false
        if (!demo) app.prefs.edit().putBoolean("onboarded", true).apply()
        selected = null
        tab = 0
        if (demo) send("demo") else send("refresh", "reason" to "appOpened")
    }

    fun recordListVisit() {
        if (demo || snapshot.objects("parcels").isEmpty() || onboarding || locked) return
        val day = LocalDate.now().toEpochDay()
        if (app.prefs.getLong("lastDay", -1) < day) app.prefs.edit()
            .putLong("lastDay", day).putInt("days", app.prefs.getInt("days", 0) + 1).apply()
    }

    fun reviewedDelivery() {
        if (demo || BuildConfig.DEBUG || app.prefs.getBoolean("rated", false) || app.prefs.getInt("days", 0) < 3) return
        app.prefs.edit().putBoolean("rated", true).apply()
        releaseNotes.defer()
        review = true
    }
}
