package pl.homelabs.multiparcels

import android.Manifest.permission.*
import android.annotation.SuppressLint
import android.app.*
import android.appwidget.*
import android.content.*
import android.content.pm.PackageManager.PERMISSION_GRANTED
import android.os.Build
import android.widget.RemoteViews
import androidx.core.app.NotificationCompat
import androidx.work.*
import com.google.android.gms.location.*
import com.google.android.gms.tasks.Tasks
import kotlinx.coroutines.CancellationException
import org.json.JSONObject
import java.security.MessageDigest
import java.util.concurrent.TimeUnit

internal fun Context.has(permission: String) = checkSelfPermission(permission) == PERMISSION_GRANTED
internal fun Context.backgroundLocation() = has(ACCESS_FINE_LOCATION) &&
    (Build.VERSION.SDK_INT < 29 || has(ACCESS_BACKGROUND_LOCATION))
private const val SYNC = "parcel-background-sync"
private const val CHANNEL = "parcel-updates"
private const val MISSED_CHANNEL = "missed-deliveries"
internal const val COURIER_ACTION = "pl.homelabs.multiparcels.COURIER"
private const val REGION_TAG = "pickup-region"

internal fun Context.openParcel(id: String, courier: Boolean = false): PendingIntent = PendingIntent.getActivity(this, id.hashCode(),
    Intent(this, MainActivity::class.java).apply {
        if (courier) {
            action = COURIER_ACTION
            // PendingIntent ignores extras when matching. A hashCode collision must not swap parcels.
            addCategory("$COURIER_ACTION.${digest(id)}")
        }
        if (id.isNotBlank()) putExtra("parcelID", id)
        flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
    }, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

internal fun Context.parcelNotification(alert: JSONObject, channel: String): Notification {
    val id = alert.optString("parcelID")
    val body = listOf(alert.optString("subtitle"), alert.optString("body")).filter(String::isNotBlank).joinToString("\n")
    val builder = NotificationCompat.Builder(this, channel)
        .setSmallIcon(R.drawable.parcel)
        .setContentTitle(alert.optString("title")).setContentText(body)
        .setStyle(NotificationCompat.BigTextStyle().bigText(body))
        .setContentIntent(openParcel(id))
        .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
        .setCategory(NotificationCompat.CATEGORY_STATUS)
        .setAutoCancel(true)
    if (id.isNotBlank() && alert.optBoolean("offersCourierCall")) {
        builder.addAction(NotificationCompat.Action.Builder(android.R.drawable.ic_menu_call,
            t("Zadzwoń do kuriera", "Call courier"), openParcel(id, courier = true))
            .setAuthenticationRequired(true).build())
    }
    return builder.build()
}

private fun Context.deliver(alert: JSONObject) {
    val manager = getSystemService(NotificationManager::class.java)
    if (!manager.areNotificationsEnabled()) return
    manager.createNotificationChannel(NotificationChannel(CHANNEL, t("Paczki", "Parcels"), NotificationManager.IMPORTANCE_DEFAULT))
    // Never upgrade muted parcel notifications. Android controls whether a banner actually appears.
    val normal = manager.getNotificationChannel(CHANNEL) ?: return
    val channel = if (alert.optBoolean("isMissedDeliveryAttempt") &&
        normal.importance >= NotificationManager.IMPORTANCE_DEFAULT && normal.sound != null) {
        manager.createNotificationChannel(NotificationChannel(MISSED_CHANNEL,
            t("Nieudana próba doręczenia", "Delivery attempt failed"), NotificationManager.IMPORTANCE_HIGH))
        MISSED_CHANNEL
    } else CHANNEL
    val notice = parcelNotification(alert, channel)
    if (Build.VERSION.SDK_INT < 33 || has(POST_NOTIFICATIONS)) {
        // A region can refer to several parcels. Keep tracking numbers out of system tags.
        val tag = if (alert.has("lat")) REGION_TAG else alert.optString("parcelID").takeIf { it.isNotBlank() }?.let(::digest)
        manager.notify(tag, alert.optString("id").hashCode(), notice)
    }
}

internal fun Context.sendTestNotification() = deliver(JSONObject()
    .put("id", "test").put("title", "Multi Parcels")
    .put("body", t("Tak będą wyglądały powiadomienia o zmianie statusu paczki.", "This is what parcel status notifications will look like.")))

private fun digest(text: String) = MessageDigest.getInstance("SHA-256")
    .digest(text.encodeToByteArray()).joinToString("") { "%02x".format(it) }

// Swift's notification ID includes localized text and the deadline. A fence
// must keep its identity across changes to that content while the app sleeps.
internal fun JSONObject.fenceID(): String {
    val kind = getString("id").substringBeforeLast('.')
    return digest(listOf(kind, getDouble("lat"), getDouble("lon"), getDouble("radius")).joinToString("|"))
}

internal fun JSONObject.allowsReminder(alert: JSONObject): Boolean {
    if (optBoolean("demo")) return false
    if (alert.has("lat")) return objects("regions").any { it.getString("id") == alert.getString("id") }
    return objects("parcels").any {
        it.optString("id") == alert.optString("parcelID") && !it.optBoolean("isPickupPending") && !it.optBoolean("isProblemResolved")
    }
}

internal class Alerts(private val app: ParcelApplication) {
    private val work = WorkManager.getInstance(app)
    private val prefs = app.prefs
    private var lastWidget: String? = null

    fun apply(snapshot: JSONObject, op: String) {
        if (op == "pickedUp" || op == "problemResolved") dismissHandled(snapshot)
        snapshot.objects("notifications").forEach { app.deliver(it) }
        if (op in setOf("search", "detect", "seen", "toggleSection", "share", "previewParcel", "lockerStatus")) return
        val s = snapshot.getJSONObject("settings")
        val enabled = snapshot.objects("accounts").isNotEmpty() || snapshot.objects("parcels").any { it.optBoolean("manual") }
        val minutes = if (enabled) s.optInt("backgroundRefreshMinutes", 30) else 0
        if (prefs.getInt("interval", 0) != minutes || op == "snapshot") {
            if (minutes > 0) work.enqueueUniquePeriodicWork(SYNC, ExistingPeriodicWorkPolicy.UPDATE,
                PeriodicWorkRequestBuilder<ParcelWorker>(minutes.coerceAtLeast(15).toLong(), TimeUnit.MINUTES)
                    .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                    .setInitialDelay(minutes.toLong(), TimeUnit.MINUTES).build())
            else work.cancelUniqueWork(SYNC)
            prefs.edit().putInt("interval", minutes).apply()
        }
        // Persist only opaque notification identifiers and due times in WorkManager.
        for (alert in snapshot.objects("reminders")) {
            val date = alert.optLong("fireDate")
            val id = alert.getString("id")
            work.enqueueUniqueWork("$id-$date", ExistingWorkPolicy.KEEP,
                OneTimeWorkRequestBuilder<ParcelWorker>()
                    .setInitialDelay((date - System.currentTimeMillis()).coerceAtLeast(0), TimeUnit.MILLISECONDS)
                    .setInputData(workDataOf("id" to id, "date" to date)).addTag("deadlines").build())
        }
        if (op == "erase") {
            clearMapTiles(app)
            work.cancelAllWorkByTag("deadlines")
            app.getSystemService(NotificationManager::class.java).cancelAll()
        }
        registerRegions(snapshot.objects("regions"))
        val widget = snapshot.visibleIncoming().joinToString { it.optString("id") + it.optString("title") +
            it.optString("statusText") } + prefs.getBoolean("lock", false)
        if (lastWidget != widget || op == "snapshot") {
            lastWidget = widget
            updateWidgets(app, snapshot)
        }
    }

    // A worker can finish its native query just before a user marks the parcel.
    // Serialize the last check and post with removal of already delivered alerts.
    @Synchronized
    fun postReminder(alert: JSONObject) {
        if (app.data.value.allowsReminder(alert)) app.deliver(alert)
    }

    @Synchronized
    private fun dismissHandled(snapshot: JSONObject) {
        val handled = snapshot.objects("parcels").filter { it.optBoolean("isPickupPending") || it.optBoolean("isProblemResolved") }
            .map { digest(it.getString("id")) }.toSet()
        val regions = snapshot.objects("regions").map { it.getString("id").hashCode() }.toSet()
        val manager = app.getSystemService(NotificationManager::class.java)
        for (notice in manager.activeNotifications) {
            val tag = notice.tag ?: continue
            if (tag in handled || (tag == REGION_TAG && notice.id !in regions)) manager.cancel(tag, notice.id)
        }
    }

    @SuppressLint("MissingPermission")
    private fun registerRegions(regions: List<JSONObject>) {
        val key = "regionDigest"
        val allowed = app.backgroundLocation()
        val entries = if (allowed) regions.associateBy { it.fenceID() } else emptyMap()
        val signature = if (entries.isEmpty()) "" else digest(entries.keys.sorted().joinToString())
        if (prefs.getString(key, "") == signature) return
        val pending = PendingIntent.getBroadcast(app, 31, Intent(app, RegionReceiver::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE)
        try {
            val client = LocationServices.getGeofencingClient(app)
            Tasks.await(client.removeGeofences(pending), 8, TimeUnit.SECONDS)
            prefs.edit().remove(key).apply()
            if (signature.isNotEmpty()) {
                val fences = entries.map { (id, entry) ->
                    Geofence.Builder().setRequestId(id)
                        .setCircularRegion(entry.getDouble("lat"), entry.getDouble("lon"), entry.getDouble("radius").toFloat())
                        .setExpirationDuration(Geofence.NEVER_EXPIRE)
                        .setTransitionTypes(Geofence.GEOFENCE_TRANSITION_ENTER).build()
                }
                val request = GeofencingRequest.Builder().setInitialTrigger(0).addGeofences(fences).build()
                Tasks.await(client.addGeofences(request, pending), 12, TimeUnit.SECONDS)
            }
            prefs.edit().putString(key, signature).putBoolean("geoFailed", false).apply()
        } catch (_: Exception) {
            prefs.edit().putBoolean("geoFailed", true).apply()
        }
    }
}

class ParcelWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val app = applicationContext as ParcelApplication
        val ids = inputData.getStringArray("regions")
        val id = inputData.getString("id")
        return try {
            if (app.data.value.optBoolean("demo")) return Result.retry()
            when {
                ids != null -> {
                    val data = app.execute("snapshot")
                    if (app.backgroundLocation() && !data.optBoolean("demo")) data.objects("regions")
                        .distinctBy { it.fenceID() }.filter { it.fenceID() in ids }.forEach(app.alerts::postReminder)
                }
                id != null -> {
                    val data = app.execute("due", "date" to inputData.getLong("date", 0L))
                    data.objects("due").firstOrNull { it.optString("id") == id }?.let(app.alerts::postReminder)
                }
                inputData.getBoolean("restore", false) -> app.execute("snapshot")
                else -> {
                    app.billing.refreshForWorker()
                    app.execute("refresh", "reason" to "background")
                }
            }
            Result.success()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            if (runAttemptCount < 3) Result.retry() else Result.failure()
        }
    }
}

class RegionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val event = GeofencingEvent.fromIntent(intent) ?: return
        if (event.hasError()) {
            (context.applicationContext as ParcelApplication).prefs.edit().remove("regionDigest").apply()
            restore(context)
            return
        }
        if (event.geofenceTransition != Geofence.GEOFENCE_TRANSITION_ENTER) return
        val ids = event.triggeringGeofences?.map { it.requestId }?.toTypedArray() ?: return
        WorkManager.getInstance(context).enqueue(OneTimeWorkRequestBuilder<ParcelWorker>()
            .setInputData(workDataOf("regions" to ids)).build())
    }
}

private fun restore(context: Context) {
    WorkManager.getInstance(context).enqueueUniqueWork("restore", ExistingWorkPolicy.KEEP,
        OneTimeWorkRequestBuilder<ParcelWorker>().setInputData(workDataOf("restore" to true)).build())
}

class RestoreReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED && intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        (context.applicationContext as ParcelApplication).prefs.edit().remove("regionDigest").apply()
        restore(context)
    }
}

class ParcelWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = restore(context)
    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: android.os.Bundle) = restore(context)
}

internal fun updateWidgets(app: ParcelApplication, data: JSONObject) {
    val manager = AppWidgetManager.getInstance(app)
    val ids = manager.getAppWidgetIds(ComponentName(app, ParcelWidget::class.java))
    val locked = app.prefs.getBoolean("lock", false)
    val active = data.visibleIncoming().filter {
        it.optString("status") !in setOf("delivered","cancelled","returned")
    }.sortedByDescending { it.optString("status") == "readyForPickup" }
    for (widgetID in ids) {
        val rows = ((manager.getAppWidgetOptions(widgetID).getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT) - 36) / 46).coerceIn(1, 6)
        val view = RemoteViews(app.packageName, R.layout.widget)
        view.setOnClickPendingIntent(R.id.widget, app.openParcel(""))
        view.setTextViewText(R.id.widget_title, if (locked) "Multi Parcels" else t("Paczki", "Parcels") + " · ${active.size}")
        view.removeAllViews(R.id.widget_items)
        if (!locked) active.take(rows).forEach { item ->
            val row = RemoteViews(app.packageName, R.layout.widget_item)
            row.setTextViewText(R.id.widget_item, item.getString("title") + " · " + item.optString("statusText"))
            row.setOnClickPendingIntent(R.id.widget_item, app.openParcel(item.getString("id")))
            view.addView(R.id.widget_items, row)
        }
        manager.updateAppWidget(widgetID, view)
    }
}
