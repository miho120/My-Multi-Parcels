package pl.homelabs.multiparcels

import android.content.SharedPreferences
import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.model.Action
import androidx.car.app.model.MessageTemplate
import androidx.car.app.model.Pane
import androidx.car.app.model.PaneTemplate
import androidx.car.app.model.ParkedOnlyOnClickListener
import androidx.car.app.model.Row
import androidx.car.app.model.Template
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

internal fun parkedAction(title: String, click: () -> Unit): Action = Action.Builder().setTitle(title)
    .setOnClickListener(ParkedOnlyOnClickListener.create { click() }).build()

internal class CarLockerScreen(
    context: CarContext,
    private val app: ParcelApplication,
    private val locker: CarLocker,
    private val label: String,
) : Screen(context) {
    private val prefs = app.prefs
    private var door = Door("ready")
    private var confirmingAgain = false
    private var operation: Job? = null
    private var busy: String? = null
    private var revision = 0
    private val active get() = locker.active(app.data.value)
    private fun visible() = prefs.canShowPoints() && locker.available(app.data.value)
    private val privacyObserver = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
        if (key == "lock" || key == "androidAuto" || key == null) {
            if (!prefs.canShowPoints()) cancelAttempt()
            invalidate()
        }
    }

    init {
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) = prefs.registerOnSharedPreferenceChangeListener(privacyObserver)
            override fun onResume(owner: LifecycleOwner) = invalidate()
            override fun onPause(owner: LifecycleOwner) = cancelAttempt()
            override fun onStop(owner: LifecycleOwner) = prefs.unregisterOnSharedPreferenceChangeListener(privacyObserver)
        })
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                app.data.map { Triple(locker.available(it), locker.active(it), locker.canOpen(it, true)) }
                    .distinctUntilChanged().collect { invalidate() }
            }
        }
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.RESUMED) {
                // Both screens share the native flow. Back/disconnect never abandons an open door.
                while (true) {
                    if (active && prefs.canShowPoints()) request("lockerStatus")
                    delay(2_000)
                }
            }
        }
    }

    private fun cancelAttempt() {
        revision++
        confirmingAgain = false
        operation?.cancel()
    }

    private fun request(op: String) {
        val poll = op == "lockerStatus"
        if (busy != null || !visible() || lifecycle.currentState != Lifecycle.State.RESUMED) return
        if (poll && operation?.isActive == true) return
        if (!poll) {
            // A read waiting for sync must not swallow a tap to confirm closure.
            operation?.cancel()
            busy = op
            confirmingAgain = false
            revision++
            invalidate()
        }
        operation = lifecycleScope.launch {
            try {
                val result = locker.perform(op, { app.data.value }, { prefs.canShowPoints() }, { app.carLocation() }) { command, args, guard ->
                    app.execute(command, *args, guard = {
                        guard() && (command !in setOf("openLocker", "reopenLocker") || app.hasPreciseLocation())
                    })
                }
                if (door != result) {
                    door = result
                    if (!result.canReopen) confirmingAgain = false
                    revision++
                    invalidate()
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                door = Door("failed")
                confirmingAgain = false
                revision++
                invalidate()
            } finally {
                if (!poll) {
                    busy = null
                    invalidate()
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    override fun onGetTemplate(): Template {
        if (!prefs.canShowPoints()) {
            return MessageTemplate.Builder(t("Punkty są ukryte. Sprawdź ustawienia prywatności na telefonie po zaparkowaniu.",
                "Pickup points are hidden. Check privacy settings on your phone when parked.")).setHeaderAction(Action.BACK).build()
        }
        if (locker.demo != app.data.value.optBoolean("demo") || (!visible() && door.phase != "finished")) {
            return MessageTemplate.Builder(t("Punkt jest już niedostępny.", "This point is no longer available."))
                .setHeaderAction(Action.BACK).build()
        }
        val current = revision
        return LockerPanel(locker, label, door, active, busy, confirmingAgain, app.hasPreciseLocation(),
            locker.canOpen(app.data.value, true)).template { action ->
            if (current != revision || busy != null || lifecycle.currentState != Lifecycle.State.RESUMED) return@template
            if (action == "done") {
                screenManager.popToRoot()
                return@template
            }
            if (!visible()) return@template
            when (action) {
                "confirmAgain", "cancel" -> {
                    if (action == "cancel" && !confirmingAgain) finish() else {
                        confirmingAgain = action == "confirmAgain"
                        revision++
                        invalidate()
                    }
                }
                else -> request(action)
            }
        }
    }
}

internal class LockerPanel(
    private val locker: CarLocker,
    private val label: String,
    private val door: Door,
    private val active: Boolean,
    private val busy: String? = null,
    private val confirmingAgain: Boolean = false,
    private val preciseLocation: Boolean = false,
    private val mayReopen: Boolean = false,
) {
    @Suppress("DEPRECATION")
    fun template(click: (String) -> Unit): PaneTemplate {
        val pane = Pane.Builder()
        fun action(title: String, command: String) {
            pane.addAction(parkedAction(title) { click(command) })
        }
        val status = when {
            busy == "openLocker" || busy == "reopenLocker" -> t("Automat otwiera skrytkę…", "Opening compartment…")
            busy != null || door.phase == "checkingClosed" || (active && !door.pending) ->
                t("Sprawdzam, czy skrytka jest zamknięta…", "Checking whether the compartment is closed…")
            door.phase == "finished" -> {
                action(t("Gotowe", "Done"), "done")
                t("Gotowe — paczka odebrana, skrytka zamknięta.", "Done. Parcel collected and compartment closed.")
            }
            door.phase == "noFix" -> t("Nie udało się potwierdzić pozycji przy automacie. Użyj kodu odbioru lub spróbuj ponownie.",
                "We couldn’t verify your location at the locker. Use the pickup code or try again.")
            door.phase == "failed" || (door.pending && !active && !locker.demo) ->
                t("Tej skrytki nie da się teraz otworzyć z aplikacji. Użyj kodu odbioru na ekranie automatu.",
                    "You can’t open this compartment in the app right now. Use your pickup code at the locker.")
            door.pending && !(confirmingAgain && door.canReopen && mayReopen && (preciseLocation || locker.demo)) -> {
                action(t("Potwierdź zamknięcie", "Confirm closure"), "closeLocker")
                if (door.canReopen && mayReopen && (preciseLocation || locker.demo)) {
                    action(t("Otwórz ponownie", "Open again"), "confirmAgain")
                }
                if (door.warning && door.phase == "open") t("Nie udało się otworzyć skrytki.", "Couldn’t open the compartment.")
                else if (door.phase == "notClosed") t("Automat nadal widzi otwartą skrytkę. Dociśnij drzwiczki, aż się zatrzasną.",
                    "The locker still reports an open door. Push it until it clicks shut.")
                else t("Wyjmij paczkę i zamknij drzwiczki.", "Take out your parcel and close the door.")
            }
            !locker.demo && !preciseLocation ->
                t("Aplikacja nie ma dostępu do lokalizacji, więc nie może sprawdzić, czy stoisz przy automacie.",
                    "The app needs location access to check that you’re at the locker.")
            else -> {
                val command = if (confirmingAgain) "reopenLocker" else "openLocker"
                action(t("Otwórz skrytkę", "Open compartment"), command)
                action(t("Anuluj", "Cancel"), "cancel")
                if (locker.demo) t("Tryb demonstracyjny", "Demo mode")
                else t("Drzwiczki otworzą się od razu. Przewoźnik otrzyma numer paczki i Twoją dokładną pozycję.",
                    "The door will open immediately. The carrier will receive your tracking number and precise location.")
            }
        }
        // Stable row titles let Android Auto refresh the status within its five-template limit.
        val detail = door.compartment.ifBlank { locker.point.address.ifBlank { locker.point.name } }
        pane.addRow(Row.Builder().setTitle(locker.point.name).addText(detail).build())
        pane.addRow(Row.Builder().setTitle(listOfNotNull(label, locker.deadlineLabel()).joinToString(" · ")).addText(status).build())
        return PaneTemplate.Builder(pane.build()).setTitle(t("Odbiór", "Pickup")).setHeaderAction(Action.BACK).build()
    }
}
