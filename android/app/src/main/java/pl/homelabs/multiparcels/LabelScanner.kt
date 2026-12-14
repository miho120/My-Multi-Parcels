package pl.homelabs.multiparcels

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.RequestPermission
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.graphics.withSave
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.google.zxing.BarcodeFormat
import com.journeyapps.barcodescanner.BarcodeView
import com.journeyapps.barcodescanner.CameraPreview
import com.journeyapps.barcodescanner.DefaultDecoderFactory

internal const val TRACKING_DASHES = "-‐‑‒–—−"

internal fun validTrackingNumber(value: String) = value.length in 6..40 &&
    value.all { it in '0'..'9' || it in 'A'..'Z' || it in 'a'..'z' }

// Keep in sync with CarrierDetector.scannedNumber. Scans are never opened as links or imported as shares.
internal fun scannedTrackingNumber(raw: String): String? {
    if (raw.length > 160) return null
    val value = raw.filterNot { it == ' ' || it in TRACKING_DASHES }
    if (!validTrackingNumber(value) || value.none { it in '0'..'9' }) return null
    return value.uppercase()
}

internal fun labelDecoderFactory() = DefaultDecoderFactory(listOf(
    BarcodeFormat.CODE_128, BarcodeFormat.CODE_39, BarcodeFormat.CODE_93,
    BarcodeFormat.ITF, BarcodeFormat.EAN_13, BarcodeFormat.EAN_8
))

@Composable
internal fun ScanLabelButton(haptics: Boolean, onError: (String) -> Unit, onNumber: (String) -> Unit) {
    val context = LocalContext.current
    val focus = LocalFocusManager.current
    var open by rememberSaveable { mutableStateOf(false) }
    fun unavailable() {
        open = false
        onError(t("Aparat jest niedostępny. Wpisz numer przesyłki ręcznie.",
            "Camera unavailable. Enter the tracking number manually."))
    }
    val permission = rememberLauncherForActivityResult(RequestPermission()) { allowed ->
        if (allowed) open = true
        else onError(t("Zezwól na dostęp do aparatu w ustawieniach lub wpisz numer przesyłki ręcznie.",
            "Allow camera access in Settings or enter the tracking number manually."))
    }
    IconButton(onClick = {
        focus.clearFocus()
        if (context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)) {
            permission.launch(Manifest.permission.CAMERA)
        } else unavailable()
    }, modifier = Modifier.testTag("scanLabel")) {
        Icon(painterResource(R.drawable.ic_scan_barcode), t("Skanuj kod kreskowy", "Scan barcode"))
    }
    if (open) ParcelDialog(onClose = { open = false }) {
        val feedback = LocalHapticFeedback.current
        LabelScanner(
            onClose = { open = false },
            onFailure = { if (open) unavailable() },
            onNumber = { value ->
                if (open) {
                    open = false
                    if (haptics) feedback.performHapticFeedback(
                        if (Build.VERSION.SDK_INT >= 30) HapticFeedbackType.Confirm else HapticFeedbackType.LongPress
                    )
                    onNumber(value)
                }
            }
        )
    }
}

@Composable
private fun LabelScanner(onClose: () -> Unit, onFailure: () -> Unit, onNumber: (String) -> Unit) {
    var invalid by remember { mutableStateOf(false) }
    var preview by remember { mutableStateOf<LabelPreview?>(null) }
    val failure by rememberUpdatedState(onFailure)
    val submit by rememberUpdatedState(onNumber)
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(8.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onClose) { Icon(Icons.Default.Close, t("Anuluj", "Cancel")) }
            Text(
                if (invalid) t("Ten kod nie zawiera numeru przesyłki. Zeskanuj inny kod.",
                    "This barcode doesn't contain a tracking number. Scan another barcode.")
                else t("Umieść kod kreskowy z etykiety w ramce.", "Fit the label's barcode inside the frame."),
                Modifier.weight(1f).heightIn(max = 112.dp).verticalScroll(rememberScrollState()).padding(8.dp)
                    .semantics { liveRegion = LiveRegionMode.Polite },
                color = if (invalid) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface
            )
        }
        AndroidView(
            factory = { context ->
                LabelPreview(context).also { view ->
                    view.onFailure = { failure() }
                    preview = view
                }
            },
            modifier = Modifier.fillMaxWidth().weight(1f)
        )
    }
    preview?.let { view ->
        LifecycleResumeEffect(view) {
            view.decodeContinuous { result ->
                val value = scannedTrackingNumber(result.text)
                if (value == null) invalid = true
                else {
                    // ZXing delivers results on the main thread. Discard queued frames before closing.
                    view.stopDecoding()
                    submit(value)
                }
            }
            view.resume()
            onPauseOrDispose {
                view.stopDecoding()
                view.pause()
            }
        }
    }
}

private class LabelPreview(context: Context) : BarcodeView(context) {
    var onFailure: () -> Unit = {}
    private val outline = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        style = Paint.Style.STROKE
        strokeWidth = 2 * resources.displayMetrics.density
    }

    init {
        decoderFactory = labelDecoderFactory()
        addStateListener(object : CameraPreview.StateListener {
            override fun previewSized() = invalidate()
            override fun previewStarted() = Unit
            override fun previewStopped() = Unit
            override fun cameraClosed() = Unit
            override fun cameraError(error: Exception) {
                if (isAttachedToWindow) onFailure()
            }
        })
    }

    // Restrict decoding to the highlighted horizontal strip on multi-barcode labels.
    override fun calculateFramingRect(container: Rect, surface: Rect): Rect =
        super.calculateFramingRect(container, surface).apply {
            inset(0, ((height() - width() / 3) / 2).coerceAtLeast(0))
        }

    override fun dispatchDraw(canvas: Canvas) {
        super.dispatchDraw(canvas)
        val frame = framingRect ?: return
        canvas.withSave {
            clipOutRect(frame)
            drawColor(0x88000000.toInt())
        }
        canvas.drawRect(frame, outline)
    }
}
