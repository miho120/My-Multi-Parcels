@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package pl.homelabs.multiparcels

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.PersistableBundle
import android.view.WindowManager
import android.widget.Toast
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.content.FileProvider
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.CancellationException
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.oned.Code128Writer
import com.google.zxing.qrcode.QRCodeWriter
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

internal fun copyParcelValue(context: Context, text: String) {
    val clip = ClipData.newPlainText("Multi Parcels", text)
    // Keep tracking numbers and one-time codes out of keyboard previews.
    clip.description.extras = PersistableBundle().apply { putBoolean("android.content.extra.IS_SENSITIVE", true) }
    context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(clip)
    if (Build.VERSION.SDK_INT < 33) Toast.makeText(context, t("Skopiowano", "Copied"), Toast.LENGTH_SHORT).show()
}

internal fun shareParcelText(context: Context, text: String) {
    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
    context.startActivity(Intent.createChooser(send, t("Udostępnij paczkę", "Share parcel")))
}

// Each transfer has a new URI. A previous recipient must never gain access to a later export.
private suspend fun shareParcelFile(context: Context, content: String, allowed: () -> Boolean) {
    val uri = withContext(Dispatchers.IO) {
        val dir = File(context.cacheDir, "shares").apply { mkdirs() }
        val file = File.createTempFile("MultiParcels-", ".mmparcel", dir)
        file.writeText(content)
        FileProvider.getUriForFile(context, context.packageName + ".files", file)
    }
    if (!allowed()) return
    val send = Intent(Intent.ACTION_SEND).apply {
        type = "application/vnd.homelabs.mmparcel"
        putExtra(Intent.EXTRA_STREAM, uri)
        clipData = ClipData.newRawUri("Multi Parcels", uri)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    context.startActivity(Intent.createChooser(send, t("Udostępnij paczkę", "Share parcel")))
}

internal fun clearStaleShares(context: Context, all: Boolean = false) {
    val cutoff = System.currentTimeMillis() - 60L * 60L * 1000L
    File(context.cacheDir, "shares").listFiles()?.filter {
        it.extension == "mmparcel" && (all || it.lastModified() < cutoff)
    }?.forEach { it.delete() }
}

@Composable
internal fun ShareParcel(vm: ParcelViewModel, parcel: JSONObject, onClose: () -> Unit) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val scope = rememberCoroutineScope()
    val id = parcel.optString("id")
    val importedQR = parcel.optBoolean("hasImportedPickupQR")
    var includeCode by remember(id, importedQR) { mutableStateOf(false) }
    var includePhone by remember { mutableStateOf(false) }
    var canSharePhone by remember { mutableStateOf(false) }
    var canShareCode by remember { mutableStateOf(false) }
    var canShareQR by remember { mutableStateOf(false) }
    var qr by remember { mutableStateOf("") }
    fun allowed() = !vm.locked && lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)
    LaunchedEffect(id, importedQR) {
        withContext(Dispatchers.IO) { clearStaleShares(context) }
        vm.send("share", "id" to id, "includesPhone" to false, "includesPickupCode" to false) {
            canSharePhone = it.optBoolean("hasPhone")
            // A locally imported QR is never a share option. A separate carrier PIN is still opt-in.
            canShareCode = it.optBoolean("hasCode") && (!importedQR || parcel.optString("code").isNotBlank())
            canShareQR = it.optBoolean("hasQR") && !importedQR
        }
    }
    fun share(mode: String) {
        vm.send("share", "id" to id, "includesPhone" to includePhone, "includesPickupCode" to (canShareCode && includeCode)) { result ->
            scope.launch {
                if (!allowed()) return@launch
                try {
                    when (mode) {
                        "qr" -> qr = result.getString("link")
                        "text" -> shareParcelText(context, result.getString("text"))
                        "file" -> shareParcelFile(context, result.getString("file"), ::allowed)
                    }
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    vm.message(t("Nie udało się przygotować pliku.", "Couldn’t prepare the file."))
                }
            }
        }
    }
    ModalBottomSheet(onDismissRequest = onClose, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 22.dp).verticalScroll(rememberScrollState()).padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(t("Udostępnij paczkę", "Share parcel"), style = MaterialTheme.typography.headlineSmall)
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                CarrierIcon(parcel.optString("carrier"))
                Column(Modifier.weight(1f)) {
                    Text(parcel.optString("title"), style = MaterialTheme.typography.titleMedium)
                    Text(parcel.optString("number"), style = MaterialTheme.typography.bodyMedium, fontFamily = FontFamily.Monospace)
                }
            }
            if (canShareCode) {
                ShareSwitch(t("Dołącz kod odbioru", "Include pickup code"), includeCode) { includeCode = it }
                if (includeCode) Text(t("Kto ma kod odbioru, może odebrać paczkę. Wysyłaj go tylko zaufanej osobie.",
                    "Anyone with the code can collect the parcel. Share it only with people you trust."),
                    color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodyMedium)
            }
            if (canSharePhone) {
                val source = parcel.objects("tags").firstOrNull()?.optString("id")
                val phone = vm.snapshot.objects("profiles").firstOrNull {
                    it.optString("id") == source
                }?.optString("phone")?.chunked(3)?.joinToString(" ")
                val phoneLabel = if (!phone.isNullOrBlank()) t("Dołącz mój numer: %s", "Include my phone number %s").format(phone)
                    else t("Numer telefonu", "Phone number")
                ShareSwitch(phoneLabel, includePhone) { includePhone = it }
                if (includePhone) Text(t("Twój numer będzie etykietą tej paczki na liście drugiej osoby.",
                    "Your number will be visible beside the parcel in the other person’s app."),
                    style = MaterialTheme.typography.bodyMedium)
            }
            if (canShareQR && includeCode && !includePhone) {
                Text(t("Kod QR przewoźnika może zawierać Twój numer telefonu. Dołącz numer, aby wysłać też ten kod QR.",
                    "The carrier’s QR code may contain your phone number. Include your number to share that QR code."),
                    style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            val ready = !vm.busy && !(includeCode && canShareQR && !parcel.has("code") && !includePhone)
            Button(onClick = { share("file") }, enabled = ready, modifier = Modifier.fillMaxWidth()) {
                Icon(Icons.Default.AttachFile, null, Modifier.size(20.dp))
                Spacer(Modifier.width(8.dp))
                Text(t("Wyślij do aplikacji", "Send to app"))
            }
            OutlinedButton(onClick = { share("text") }, enabled = ready, modifier = Modifier.fillMaxWidth()) {
                Icon(Icons.Default.Share, null, Modifier.size(20.dp))
                Spacer(Modifier.width(8.dp))
                Text(t("Jako tekst", "As text"))
            }
            OutlinedButton(onClick = { share("qr") }, enabled = ready, modifier = Modifier.fillMaxWidth()) {
                Icon(Icons.Default.QrCode, null, Modifier.size(20.dp))
                Spacer(Modifier.width(8.dp))
                Text(t("Kod QR", "QR code"))
            }
            Text(t("Druga osoba otwiera plik albo skanuje kod i paczka pojawia się w jej Multi Parcels. Bez aplikacji przeczyta wszystko w wiadomości tekstowej.",
                "The recipient can open the file or scan the code in Multi Parcels. They can also read a text message without the app."),
                style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
    if (qr.isNotEmpty()) CodeScreen(qr, "", t("Kod QR z udostępnianą paczką", "QR code for the shared parcel"),
        parcel.optString("carrier"), vm.boostBrightness) { qr = "" }
}

@Composable
private fun ShareSwitch(label: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).toggleable(checked, role = Role.Switch, onValueChange = onChange),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(label, Modifier.weight(1f))
        Switch(checked = checked, onCheckedChange = null)
    }
}

@Composable
internal fun CodeScreen(
    payload: String, code: String, label: String, carrier: String, boost: Boolean,
    barcode: String = "", close: () -> Unit
) {
    ParcelDialog(close) {
        val window = (LocalView.current.parent as? DialogWindowProvider)?.window
        val context = LocalContext.current
        DisposableEffect(window, boost) {
            val original = window?.attributes?.screenBrightness
            window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            if (window != null && boost) window.attributes = window.attributes.apply { screenBrightness = 1f }
            onDispose {
                window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                if (original != null && boost)
                    window.attributes = window.attributes.apply { screenBrightness = original }
            }
        }
        val numbers: @Composable () -> Unit = {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                CarrierIcon(carrier, 52.dp)
                Text(label, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
                if (code.isNotBlank()) {
                    Text(groupedCode(code), Modifier.clearAndSetSemantics { contentDescription = spokenDigits(code) },
                        style = MaterialTheme.typography.displaySmall, fontFamily = FontFamily.Monospace,
                        fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                    TextButton(onClick = { copyParcelValue(context, code) }) {
                        Icon(Icons.Default.ContentCopy, null, Modifier.size(18.dp))
                        Spacer(Modifier.width(8.dp))
                        Text(t("Kopiuj kod", "Copy code"))
                    }
                }
                FilledTonalButton(onClick = close) { Text(t("Zamknij", "Close")) }
            }
        }
        BoxWithConstraints(Modifier.fillMaxWidth().testTag("fullCode").padding(20.dp), contentAlignment = Alignment.Center) {
            val screenHeight = maxHeight
            if (payload.isNotBlank() && maxWidth > screenHeight && maxWidth >= 500.dp) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    ParcelQR(payload, Modifier.weight(1f).heightIn(max = screenHeight).aspectRatio(1f))
                    Box(Modifier.weight(1f).verticalScroll(rememberScrollState()), contentAlignment = Alignment.Center) { numbers() }
                }
            } else {
                Column(Modifier.verticalScroll(rememberScrollState()), horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(20.dp)) {
                    if (barcode.isNotBlank()) {
                        ParcelBarcode(barcode, Modifier.widthIn(max = 580.dp).fillMaxWidth().aspectRatio(3.2f))
                    } else if (payload.isNotBlank()) ParcelQR(payload, Modifier.widthIn(max = 420.dp).fillMaxWidth().aspectRatio(1f))
                    numbers()
                }
            }
        }
    }
}

@Composable
internal fun ParcelBarcode(payload: String, modifier: Modifier) {
    val bars = remember(payload) { runCatching { Code128Writer().encode(payload) }.getOrNull() } ?: return
    val label = t("Kod odbioru", "Pickup code")
    Canvas(modifier.testTag("pickupBarcode").semantics { contentDescription = label }) {
        drawRect(Color.White)
        // ZXing returns just the symbol. Keep at least 12 white modules on either side.
        val step = size.width.toInt() / (bars.size + 24)
        if (step == 0) return@Canvas
        val left = (size.width.toInt() - step * bars.size) / 2
        val top = size.height.toInt() / 10
        val bar = Size(step.toFloat(), size.height - 2 * top)
        for (x in bars.indices) {
            if (bars[x]) drawRect(Color.Black, Offset((left + x * step).toFloat(), top.toFloat()), bar)
        }
    }
}

@Composable
internal fun ParcelQR(payload: String, modifier: Modifier) {
    val matrix = remember(payload) {
        runCatching {
            QRCodeWriter().encode(payload, BarcodeFormat.QR_CODE, 0, 0,
                mapOf(EncodeHintType.CHARACTER_SET to "UTF-8", EncodeHintType.MARGIN to 4))
        }.getOrNull()
    }
    if (matrix == null) {
        Text(t("Nie udało się przygotować kodu QR.", "Unable to generate QR code."))
        return
    }
    val label = t("Kod QR", "QR code")
    // Integer module widths and a white quiet zone preserve scanability on every screen density.
    Canvas(modifier.semantics { contentDescription = label }) {
        drawRect(Color.White)
        val step = (size.minDimension / matrix.width).toInt().coerceAtLeast(1)
        val left = (size.width.toInt() - step * matrix.width) / 2
        val top = (size.height.toInt() - step * matrix.height) / 2
        val cell = Size(step.toFloat(), step.toFloat())
        for (y in 0 until matrix.height) for (x in 0 until matrix.width) {
            if (matrix[x, y]) drawRect(Color.Black, Offset((left + x * step).toFloat(), (top + y * step).toFloat()), cell)
        }
    }
}

@Composable
fun IncomingShare(vm: ParcelViewModel, payload: String, onClose: () -> Unit) {
    var preview by remember(payload) { mutableStateOf<JSONObject?>(null) }
    var requested by remember(payload) { mutableStateOf(false) }
    LaunchedEffect(payload) {
        if (payload.length in 1..32768) {
            vm.send("previewParcel", "text" to payload) { response ->
                preview = response.optJSONObject("preview")
            }
        }
        requested = true
    }
    val parcel = preview
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(t("Udostępniona paczka", "Shared parcel")) },
        modifier = Modifier.testTag("incomingShare"),
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (parcel == null) {
                    if (!requested || vm.busy) CircularProgressIndicator()
                    else Text(t("Nie udało się odczytać udostępnionej paczki — poproś o ponowne wysłanie.",
                        "Could not read the shared parcel. Ask the sender to send it again."))
                } else {
                    val carrier = parcel.optString("carrier")
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        CarrierIcon(carrier)
                        Text(carrierName(carrier), style = MaterialTheme.typography.titleMedium)
                    }
                    parcel.optString("name").takeIf { it.isNotBlank() }?.let { Text(it) }
                    Text(parcel.optString("number"), fontFamily = FontFamily.Monospace)
                    if (parcel.has("phone")) Text(t("Udostępniona przez", "Shared by") + " " + parcel.optString("phone"))
                    Text(t("Paczka trafi na Twoją listę jako udostępniona. Status będzie odświeżany, jeśli przewoźnik pozwala śledzić po numerze przesyłki.",
                        "The parcel will appear in your list as shared. Tracking updates depend on the carrier."))
                }
            }
        },
        confirmButton = {
            if (parcel != null) TextButton(enabled = !vm.busy, onClick = {
                vm.send("importParcel", "text" to payload) { response ->
                    response.optString("resultID").takeIf { it.isNotBlank() }?.let { vm.tab = 0; vm.selected = it }
                    vm.showAdd = false
                    onClose()
                }
            }) { Text(t("Dodaj do moich paczek", "Add to my parcels")) }
        },
        dismissButton = { TextButton(onClick = onClose) { Text(t("Nie dodawaj", "Don’t add")) } }
    )
}
