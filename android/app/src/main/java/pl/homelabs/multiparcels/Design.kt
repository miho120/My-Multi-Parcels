package pl.homelabs.multiparcels

import android.content.Context
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Inventory2
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import org.json.JSONObject
import java.util.Locale

internal val languages = listOf("pl","en","uk","cs","sk","de","fr","es","it","pt","nl","sv","da","fi","el","hu","ro","bg","hr","sl","lt","lv","et")
@Volatile internal var language = "en"
@Volatile private var catalog = JSONObject()

internal fun setLanguage(context: Context, choice: String) {
    val code = choice.ifEmpty { Locale.getDefault().language }.takeIf { it in languages } ?: "en"
    catalog = if (code == "pl" || code == "en") JSONObject() else {
        val shared = context.assets.open("strings/$code.json").bufferedReader().use { JSONObject(it.readText()).getJSONObject("strings") }
        val extra = context.assets.open("extra/$code.json").bufferedReader().use { JSONObject(it.readText()).getJSONObject("strings") }
        extra.keys().forEach { shared.put(it, extra.getString(it)) }
        shared
    }
    language = code
}

fun t(pl: String, en: String): String {
    if (language == "pl") return pl
    if (language == "en") return en
    val translation = catalog.optString(pl.replace("%s", "%@")).replace("%@", "%s")
    return translation.takeIf { it.isNotBlank() && it.split("%s").size == pl.split("%s").size } ?: en
}

fun carrierName(id: String) = when (id) {
    "inpost" -> "InPost"
    "orlen" -> "ORLEN Paczka"
    "pocztex" -> "Pocztex"
    "fedex" -> "FedEx"
    "allegro" -> "Allegro"
    "dpd","gls","dhl","ups" -> id.uppercase(Locale.ROOT)
    else -> t("Inny", "Other")
}

internal val LocalStorePictures = staticCompositionLocalOf { false }

@Composable
fun CarrierIcon(id: String, size: Dp = 40.dp) {
    val icon = when (id) {
        "inpost" -> R.drawable.carrier_inpost
        "orlen" -> R.drawable.carrier_orlen
        "pocztex" -> R.drawable.carrier_pocztex
        "fedex" -> R.drawable.carrier_fedex
        "allegro" -> R.drawable.carrier_allegro
        "dpd" -> R.drawable.carrier_dpd
        "gls" -> R.drawable.carrier_gls
        "dhl" -> R.drawable.carrier_dhl
        "ups" -> R.drawable.carrier_ups
        else -> null
    }
    val shape = RoundedCornerShape(27)
    Box(Modifier.size(size).clip(shape).background(MaterialTheme.colorScheme.surfaceContainerHigh), contentAlignment = Alignment.Center) {
        if (icon == null) Icon(Icons.Default.Inventory2, null, Modifier.fillMaxSize(.6f))
        else if (LocalStorePictures.current) {
            val color = when (id) {
                "inpost", "dhl" -> 0xFFFFCF47
                "pocztex", "orlen", "dpd" -> 0xFFF9BABA
                "allegro" -> 0xFFFFBD86
                else -> 0xFFBEC9FA
            }
            Box(Modifier.fillMaxSize().background(Color(color)), contentAlignment = Alignment.Center) {
                Text(carrierName(id).take(1), fontWeight = FontWeight.Bold, color = Color(0xFF17171A))
            }
        } else Image(painterResource(icon), null, Modifier.fillMaxSize())
    }
}

@Composable
internal fun ParcelTheme(dark: Boolean, content: @Composable () -> Unit) {
    val scheme = if (dark) darkColorScheme(
        primary = Color(0xFFC1C7FF), onPrimary = Color(0xFF161E66),
        secondaryContainer = Color(0xFF33395D), onSecondaryContainer = Color(0xFFE6E9FF),
        primaryContainer = Color(0xFF363F88), onPrimaryContainer = Color(0xFFE2E5FF),
        background = Color(0xFF101114), surface = Color(0xFF101114), surfaceContainer = Color(0xFF1F2026),
        surfaceContainerLow = Color(0xFF1A1B20), surfaceContainerHigh = Color(0xFF282930),
        outlineVariant = Color(0xFF414149), onSurfaceVariant = Color(0xFFC7C8D1)
    ) else lightColorScheme(
        primary = Color(0xFF414FAE), onPrimary = Color.White,
        secondaryContainer = Color(0xFFE1E5FF), onSecondaryContainer = Color(0xFF172063),
        primaryContainer = Color(0xFFE1E5FF), onPrimaryContainer = Color(0xFF182061),
        background = Color.White, surface = Color.White, onSurface = Color(0xFF16161C),
        surfaceContainer = Color(0xFFF2F3F8), surfaceContainerLow = Color(0xFFF6F7FA),
        surfaceContainerHigh = Color(0xFFECEEF4), onSurfaceVariant = Color(0xFF51535D),
        outlineVariant = Color(0xFFD8D9E2)
    )
    MaterialTheme(colorScheme = scheme, content = content)
}
