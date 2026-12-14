package pl.homelabs.multiparcels

import android.content.ActivityNotFoundException
import android.content.Context
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.filled.DeleteOutline
import androidx.compose.material.icons.filled.QrCode
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

private const val orlenPackage = "pl.orlen.paczka"

// Neither the selected image nor an unconfirmed code belongs in saved instance state.
internal class OrlenPhotoRequest(val id: String, val demo: Boolean, val remove: Boolean = false) {
    var launched = false
    var readFailed by mutableStateOf(false)
    var payload by mutableStateOf<String?>(null)
}

@Composable
internal fun OrlenQRAction(vm: ParcelViewModel, parcel: JSONObject) {
    val imported = parcel.optBoolean("hasImportedPickupQR")
    val hasQR = parcel.optString("qr").isNotBlank()
    Text(if (hasQR) t("Na automacie wybierz „Odbierz paczkę” i pokaż kod QR czytnikowi.",
        "On the locker, choose “Collect parcel” and show the QR code to the scanner.")
    else t("Wybierz zrzut ekranu z kodem odbioru z wiadomości lub aplikacji ORLEN Paczka.",
        "Choose a screenshot of the collection code from the ORLEN Paczka message or app."),
        style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    val enabled = vm.orlenPhoto == null && !vm.busy
    if (imported) {
        TextButton(onClick = { vm.orlenPhoto = OrlenPhotoRequest(parcel.getString("id"), vm.demo, remove = true) },
            enabled = enabled, modifier = Modifier.testTag("orlenRemoveQR")) {
            Icon(Icons.Default.DeleteOutline, null, Modifier.size(18.dp))
            Spacer(Modifier.width(6.dp))
            Text(t("Usuń kod QR", "Remove QR code"))
        }
    } else if (!hasQR) {
        FilledTonalButton(onClick = { vm.orlenPhoto = OrlenPhotoRequest(parcel.getString("id"), vm.demo) },
            enabled = enabled, modifier = Modifier.fillMaxWidth().testTag("orlenImportQR")) {
            if (vm.orlenPhoto?.id == parcel.optString("id")) {
                CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
            } else Icon(Icons.Default.QrCode, null, Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Text(t("Dodaj kod QR ze zdjęcia", "Add QR code from photo"))
        }
    }
}

// Keep the launcher registered while the app lock temporarily replaces the parcel screen.
@Composable
internal fun OrlenPhotoPicker(vm: ParcelViewModel) {
    val unreadable = t("Nie udało się odczytać kodu. Wybierz wyraźne zdjęcie z jednym kodem QR.",
        "Couldn’t read the code. Choose a clear photo with just one QR code.")
    val failure = t("Nie można zapisać kodu dla tej paczki.", "Can’t save a code for this parcel.")
    val picker = rememberLauncherForActivityResult(PickVisualMedia()) { uri ->
        val target = vm.orlenPhoto ?: return@rememberLauncherForActivityResult
        if (target.remove || !target.launched) return@rememberLauncherForActivityResult
        if (uri == null) vm.orlenPhoto = null
        else vm.viewModelScope.launch {
            val code = withContext(Dispatchers.IO) { readOrlenQR(vm.app.contentResolver, uri) }
            if (vm.orlenPhoto !== target) return@launch
            if (code == null) target.readFailed = true else target.payload = code
        }
    }
    val request = vm.orlenPhoto ?: return
    val parcel = vm.snapshot.objects("parcels").firstOrNull { it.optString("id") == request.id }
    if (parcel == null || vm.selected != request.id || vm.tab != 0 || vm.demo != request.demo ||
        !parcel.optBoolean("orlenLocker") || parcel.optBoolean("isPickupPending") ||
        parcel.optBoolean("hasImportedPickupQR") != request.remove || (!request.remove && parcel.optString("qr").isNotBlank())) {
        LaunchedEffect(request) { vm.orlenPhoto = null }
        return
    }
    if (vm.locked) return
    if (request.readFailed) {
        LaunchedEffect(request) {
            vm.orlenPhoto = null
            vm.message(unreadable)
        }
        return
    }
    val payload = request.payload
    if (!request.remove && payload == null) {
        LaunchedEffect(request) {
            if (!request.launched) {
                request.launched = true
                try {
                    picker.launch(PickVisualMediaRequest(PickVisualMedia.ImageOnly))
                } catch (_: ActivityNotFoundException) {
                    request.readFailed = true
                } catch (_: SecurityException) {
                    request.readFailed = true
                }
            }
        }
        return
    }
    val number = parcel.getString("number")
    val dismiss = { vm.orlenPhoto = null }
    val haptics = LocalHapticFeedback.current
    AlertDialog(
        modifier = Modifier.testTag("orlenConfirmQR"),
        onDismissRequest = dismiss,
        title = { Text(if (request.remove) t("Usuń zapisany kod QR?", "Remove the saved QR code?")
            else t("Czy to kod odbioru tej paczki?", "Is this the collection code for this parcel?")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                val title = parcel.getString("title")
                if (title != number) Text(title, style = MaterialTheme.typography.titleMedium)
                Text(number, Modifier.clearAndSetSemantics { contentDescription = spokenDigits(number) },
                    fontFamily = FontFamily.Monospace)
                Text(if (request.remove) t("Kod QR zniknie z tej paczki. Zdjęcie pozostanie bez zmian.",
                    "The QR code will be removed from this parcel. Your photo will stay unchanged.")
                else t("Sprawdź numer przesyłki. Multi Parcels nie może zweryfikować kodu. Na urządzeniu zapiszemy tylko kod QR.",
                    "Check the tracking number. Multi Parcels can’t verify the code. Only the QR code will be saved on this device."))
            }
        },
        confirmButton = {
            TextButton(enabled = !vm.busy, modifier = Modifier.testTag("orlenSaveQR"), onClick = {
                dismiss()
                val args = buildList<Pair<String, Any?>> {
                    add("id" to request.id)
                    if (!request.remove) add("payload" to payload)
                }
                vm.send("orlenPickupQR", *args.toTypedArray(), failed = { vm.message(failure) }) {
                    if (it.optString("resultID") != request.id) vm.message(failure)
                    else if (vm.settings.optBoolean("hapticsEnabled", true)) haptics.performHapticFeedback(
                        if (Build.VERSION.SDK_INT >= 30) HapticFeedbackType.Confirm else HapticFeedbackType.LongPress
                    )
                }
            }) {
                if (request.remove) Text(t("Usuń kod QR", "Remove QR code"), color = MaterialTheme.colorScheme.error)
                else Text(t("Zapisz kod QR", "Save QR code"))
            }
        },
        dismissButton = { TextButton(onClick = dismiss) { Text(t("Anuluj", "Cancel")) } }
    )
}

// Only launch the official app. There is no parcel, PIN, token or location in the intent.
private fun openOrlen(context: Context): Boolean {
    val opened = try {
        context.packageManager.getLaunchIntentForPackage(orlenPackage)?.let {
            context.startActivity(it)
            true
        } ?: false
    } catch (_: ActivityNotFoundException) {
        false
    } catch (_: SecurityException) {
        false
    }
    return opened || try {
        openUri(context, "https://play.google.com/store/apps/details?id=$orlenPackage")
    } catch (_: SecurityException) {
        false
    }
}

@Composable
internal fun OrlenPickup() {
    val context = LocalContext.current
    var failed by remember { mutableStateOf(false) }
    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
    Text(t("Przy automacie wybierz tę przesyłkę w aplikacji ORLEN Paczka i stuknij „Otwórz zdalnie”. Potrzebny jest dostęp do lokalizacji.",
        "At the locker, select this parcel in ORLEN Paczka and tap “Open remotely”. Location access is required."),
        style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    TextButton(
        onClick = { failed = !openOrlen(context) },
        modifier = Modifier.fillMaxWidth().testTag("orlenApp")
    ) {
        Icon(Icons.AutoMirrored.Filled.OpenInNew, null, Modifier.size(18.dp))
        Spacer(Modifier.width(8.dp))
        Text(t("Odbiór w aplikacji ORLEN Paczka", "Collect with ORLEN Paczka"))
    }
    if (failed) Text(t("Nie można otworzyć strony.", "Can’t open this page."), color = MaterialTheme.colorScheme.error)
}
