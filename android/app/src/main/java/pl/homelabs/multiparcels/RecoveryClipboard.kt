package pl.homelabs.multiparcels

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.os.SystemClock
import java.util.UUID

/** Main thread only. Never read or remove a later clipboard item from another app. */
internal object RecoveryClipboard {
    private const val marker = "pl.homelabs.multiparcels.clip"
    private const val lifetime = 60_000L
    private var current: String? = null
    private var deadline = 0L

    fun copy(context: Context, key: String): Boolean {
        if (Build.VERSION.SDK_INT < 29) return false
        val app = context.applicationContext
        val clipboard = app.getSystemService(ClipboardManager::class.java) ?: return false
        val id = UUID.randomUUID().toString()
        val clip = ClipData.newPlainText("Multi Parcels", key)
        clip.description.extras = PersistableBundle().apply {
            putBoolean("android.content.extra.IS_SENSITIVE", true)
            putString(marker, id)
        }
        try { clipboard.setPrimaryClip(clip) } catch (_: SecurityException) { return false }
        current = id
        deadline = SystemClock.elapsedRealtime() + lifetime
        // Capture neither the plaintext nor the activity in the delayed callback.
        Handler(Looper.getMainLooper()).postDelayed({ clearExpired(app) }, lifetime)
        return true
    }

    fun clearExpired(context: Context) {
        val id = current ?: return
        if (SystemClock.elapsedRealtime() < deadline) return
        val clipboard = context.getSystemService(ClipboardManager::class.java) ?: return
        try {
            // Access may be unavailable until the app regains window focus.
            val description = clipboard.primaryClipDescription ?: return
            if (description.extras?.getString(marker) == id) clipboard.clearPrimaryClip()
            current = null
        } catch (_: SecurityException) { /* Retry on focus. */ }
    }
}
