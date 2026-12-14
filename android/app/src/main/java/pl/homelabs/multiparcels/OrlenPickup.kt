package pl.homelabs.multiparcels

import android.content.ActivityNotFoundException
import android.content.Context
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp

private const val orlenPackage = "pl.orlen.paczka"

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
    FilledTonalButton(
        onClick = { failed = !openOrlen(context) },
        modifier = Modifier.fillMaxWidth().testTag("orlenApp")
    ) {
        Icon(Icons.AutoMirrored.Filled.OpenInNew, null, Modifier.size(18.dp))
        Spacer(Modifier.width(8.dp))
        Text(t("Odbiór w aplikacji ORLEN Paczka", "Collect with ORLEN Paczka"))
    }
    if (failed) Text(t("Nie można otworzyć strony.", "Can’t open this page."), color = MaterialTheme.colorScheme.error)
}
