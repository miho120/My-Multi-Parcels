@file:OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)

package pl.homelabs.multiparcels

import android.content.Intent
import android.net.Uri
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import java.math.BigDecimal
import java.text.NumberFormat
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Currency
import java.util.Locale
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

@Composable
fun Paywall(billing: ProBilling, onClose: () -> Unit) {
    val state by billing.state.collectAsState()
    val wasActive = rememberSaveable { state.hasPro }
    val activity = LocalActivity.current
    val scope = rememberCoroutineScope()
    LaunchedEffect(billing) {
        billing.loadOffers()
        val remaining = REGULAR_FROM - System.currentTimeMillis()
        if (remaining > 0) {
            delay(remaining)
            billing.loadOffers()
        }
    }
    LaunchedEffect(state.hasPro, state.busy) {
        if (!wasActive && state.hasPro && !state.busy && state.notice == null) onClose()
    }
    ProContent(state, onClose, reload = { restore -> billing.loadOffers(restore) }) { choice ->
        if (activity != null) scope.launch { billing.purchase(activity, choice) }
    }
}

@Composable
internal fun ProContent(
    state: ProState, onClose: () -> Unit, reload: (Boolean) -> Unit, subscribe: (ProOffer) -> Unit,
) {
    val context = LocalContext.current
    fun open(url: String) {
        runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) }
            .onFailure {
                Toast.makeText(context,
                    t("Nie udało się otworzyć strony.", "Couldn’t open the page."), Toast.LENGTH_LONG).show()
            }
    }
    val policyLanguage = if (language == "pl") "pl" else "en"
    BackHandler(onBack = onClose)
    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
        Column(Modifier.safeDrawingPadding(), horizontalAlignment = Alignment.CenterHorizontally) {
            // Zamknięcie jest zawsze dostępne, także bez połączenia ze sklepem i przy dużym tekście.
            Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), horizontalArrangement = Arrangement.End) {
                IconButton(onClick = onClose) {
                    Icon(Icons.Rounded.Close, t("Zamknij", "Close"))
                }
            }
            BoxWithConstraints(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.TopCenter) {
                val twoColumns = maxWidth >= 820.dp && LocalDensity.current.fontScale <= 1.5f
                val width = if (twoColumns) 1024.dp else 528.dp
                Column(
                    Modifier.widthIn(max = width).fillMaxWidth().verticalScroll(rememberScrollState())
                        .padding(horizontal = 20.dp).padding(bottom = 20.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    if (twoColumns) {
                        Row(horizontalArrangement = Arrangement.spacedBy(36.dp)) {
                            Box(Modifier.weight(1f)) { Benefits() }
                            Box(Modifier.weight(1.15f)) { PurchaseOptions(state, onClose, reload, subscribe, ::open) }
                        }
                    } else {
                        Benefits()
                        PurchaseOptions(state, onClose, reload, subscribe, ::open)
                    }
                    FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center) {
                        TextButton(onClick = { open("https://multiparcels.home-labs.pl/android/privacy.html#$policyLanguage") }) {
                            Text(t("Polityka prywatności", "Privacy policy"))
                        }
                        TextButton(onClick = { open("https://multiparcels.home-labs.pl/android/terms.html#$policyLanguage") }) {
                            Text(t("Warunki użytkowania", "Terms of use"))
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun Benefits() {
    val palette = MaterialTheme.colorScheme
    Column(
        Modifier.fillMaxWidth(),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Icon(Icons.Rounded.Home, null, tint = palette.onSurfaceVariant)
            Route()
            Image(painterResource(R.drawable.app_mark), null, Modifier.size(60.dp).clip(RoundedCornerShape(17.dp)))
            Route()
            Icon(Icons.Rounded.Work, null, tint = palette.onSurfaceVariant)
        }
        Text("Multi Parcels Pro", Modifier.semantics { heading() }, textAlign = TextAlign.Center,
            style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
        Benefit(Icons.Rounded.Phone, t("Kilka numerów, jedna lista", "Several numbers, one list"),
            t("Śledź razem paczki prywatne i służbowe.", "Track work and personal parcels together."))
        Benefit(Icons.Rounded.LocalShipping, t("Więcej niż 3 integracje", "More than 3 integrations"),
            t("Połącz wszystkie swoje konta u przewoźników.", "Connect all your carrier accounts."))
        Benefit(Icons.Rounded.Place, t("Do %s zapisanych miejsc", "Up to %s saved places").format(8),
            t("Ustaw przypomnienia w domu i w pracy.", "Set reminders for both home and work."))
    }
}

@Composable
private fun Route() {
    val tint = MaterialTheme.colorScheme.primary
    Canvas(Modifier.size(width = 48.dp, height = 28.dp)) {
        val w = size.width
        val h = size.height
        val path = Path().apply {
            moveTo(0f, h * 0.5f)
            cubicTo(w * 0.33f, -h * 0.25f, w * 0.67f, h * 1.25f, w, h * 0.5f)
        }
        drawPath(path, tint, style = Stroke(width = 2.dp.toPx(), cap = StrokeCap.Round,
            pathEffect = PathEffect.dashPathEffect(floatArrayOf(1.dp.toPx(), 5.dp.toPx()))))
    }
}

@Composable
private fun Benefit(icon: ImageVector, title: String, description: String) {
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        if (LocalDensity.current.fontScale < 1.6f) {
            Surface(shape = CircleShape, color = MaterialTheme.colorScheme.secondaryContainer) {
                Icon(icon, null, Modifier.padding(10.dp).size(22.dp))
            }
        }
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            Text(description, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun PurchaseOptions(
    state: ProState, onClose: () -> Unit, reload: (Boolean) -> Unit,
    subscribe: (ProOffer) -> Unit, open: (String) -> Unit,
) {
    val context = LocalContext.current
    var selected by rememberSaveable { mutableStateOf(Plan.ANNUAL) }
    val choice = state.offers.find { it.plan == selected } ?: state.offers.firstOrNull()
    val waiting = state.busy || state.notice == ProNotice.PENDING
    val colors = MaterialTheme.colorScheme
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(9.dp)) {
        if (state.hasPro) {
            Text(t("Subskrypcja jest aktywna", "Your subscription is active"),
                style = MaterialTheme.typography.titleLarge, textAlign = TextAlign.Center)
            Button(onClick = {
                open("https://play.google.com/store/account/subscriptions?sku=$PRO_PRODUCT&package=${context.packageName}")
            }, modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)) {
                Text(t("Zarządzaj subskrypcją", "Manage subscription"), textAlign = TextAlign.Center)
            }
        } else if (choice != null) {
            if (choice.launch) {
                val deadline = Instant.ofEpochMilli(REGULAR_FROM - 1).atZone(ZoneId.of("Europe/Warsaw"))
                    .format(DateTimeFormatter.ofLocalizedDate(FormatStyle.LONG).withLocale(displayLocale()))
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(t("Oferta na start", "Introductory offer"), color = colors.primary,
                        modifier = Modifier.semantics { heading() }, style = MaterialTheme.typography.titleMedium)
                    Text(t("Do %s dla nowych subskrybentów.", "For new subscribers until %s.").format(deadline),
                        style = MaterialTheme.typography.bodyMedium, textAlign = TextAlign.Center)
                }
            }
            Column(Modifier.selectableGroup(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                val monthly = state.offers.find { it.plan == Plan.MONTHLY }
                state.offers.forEach { offer ->
                    PlanOption(offer, offer == choice, !waiting, offer.annualSavings(monthly)) { selected = offer.plan }
                }
            }
            val rate = choice.plan.rate(choice.displayPrice)
            val summary = if (choice.trial)
                t("14 dni bezpłatnie, potem %s.", "14 days free, then %s.").format(rate) else rate
            Column(Modifier.semantics(mergeDescendants = true) {}, horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(summary, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
                if (choice.launch) Text(
                    t("Zachowasz tę cenę przy kolejnych odnowieniach.", "You’ll keep this price when your subscription renews."),
                    color = colors.primary, style = MaterialTheme.typography.labelLarge, textAlign = TextAlign.Center)
                Text(
                    t("Subskrypcja odnawia się automatycznie. Możesz ją anulować w Google Play przed odnowieniem.",
                        "Your subscription renews automatically. Cancel in Google Play before renewal."),
                    style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant, textAlign = TextAlign.Center)
            }
            Button(onClick = { subscribe(choice) }, enabled = !waiting, modifier = Modifier.fillMaxWidth()
                .heightIn(min = 52.dp).testTag("subscribe").semantics { stateDescription = summary }) {
                Text(if (choice.trial) t("Wypróbuj za darmo przez 14 dni", "Try free for 14 days")
                    else t("Subskrybuj Pro", "Subscribe to Pro"), textAlign = TextAlign.Center)
            }
        } else if (!state.busy) {
            Text(t("Nie udało się pobrać planów z Google Play.", "Couldn’t load plans from Google Play."),
                Modifier.semantics { liveRegion = LiveRegionMode.Polite }, textAlign = TextAlign.Center)
            OutlinedButton(onClick = { reload(false) }) { Text(t("Spróbuj ponownie", "Try again")) }
        }
        if (state.busy) CircularProgressIndicator(Modifier.size(28.dp))
        state.notice?.takeUnless { it == ProNotice.UNAVAILABLE && choice == null }?.let {
            Text(it.message(), Modifier.semantics { liveRegion = LiveRegionMode.Polite }, textAlign = TextAlign.Center)
        }
        if (!state.hasPro) {
            FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center) {
                TextButton(onClick = { reload(true) }, enabled = !state.busy) {
                    Text(t("Przywróć zakupy", "Restore purchases"))
                }
                TextButton(onClick = onClose) {
                    Text(t("Zostań przy wersji bezpłatnej", "Stay on the free plan"))
                }
            }
            Text(t("Wersja bezpłatna obejmuje 1 numer telefonu, 3 integracje, 1 zapisane miejsce i przypomnienia przy punktach odbioru.",
                "The free plan includes 1 phone number, 3 integrations, 1 saved place and reminders near pickup points."),
                style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant, textAlign = TextAlign.Center)
        }
    }
}

@Composable
private fun PlanOption(offer: ProOffer, selected: Boolean, enabled: Boolean, savings: Int?, select: () -> Unit) {
    val palette = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(20.dp)
    Surface(Modifier.fillMaxWidth().clip(shape).testTag("plan-${offer.plan.basePlan}")
        .selectable(selected, enabled = enabled, role = Role.RadioButton, onClick = select),
        shape = shape,
        color = if (selected) palette.primaryContainer else palette.surfaceContainerLow,
        border = BorderStroke(if (selected) 2.dp else 1.dp, if (selected) palette.primary else palette.outlineVariant),
    ) {
        Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            RadioButton(selected = selected, onClick = null, enabled = enabled)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(offer.plan.rate(offer.displayPrice), style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.Bold)
                if (offer.launch) {
                    val reference = NumberFormat.getCurrencyInstance(displayLocale()).apply {
                        currency = Currency.getInstance("PLN")
                        minimumFractionDigits = 2
                        maximumFractionDigits = 2
                    }.format(BigDecimal.valueOf(offer.plan.regularPrice, 6))
                    Text(t("Cena regularna: %s", "Regular price: %s").format(offer.plan.rate(reference)),
                        style = MaterialTheme.typography.bodyMedium)
                    if (LocalDensity.current.fontScale > 1.3f) Discount(offer)
                } else if (savings != null) {
                    Text(t("Oszczędzasz %s% w porównaniu z planem miesięcznym", "Save %s% compared with the monthly plan")
                        .replace("%s", savings.toString()), style = MaterialTheme.typography.bodyMedium)
                }
            }
            if (offer.launch && LocalDensity.current.fontScale <= 1.3f) Discount(offer)
        }
    }
}

@Composable
private fun Discount(offer: ProOffer) {
    val discount = offer.discount ?: return
    val label = t("%s% mniej", "%s% off").replace("%s", discount.toString())
    Surface(color = MaterialTheme.colorScheme.primary, shape = CircleShape) {
        Text("−$discount%", Modifier.padding(horizontal = 9.dp, vertical = 5.dp)
            .clearAndSetSemantics { contentDescription = label },
            style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.Bold)
    }
}

private fun Plan.rate(amount: String) = when (this) {
    Plan.ANNUAL -> t("%s rocznie", "%s per year")
    Plan.MONTHLY -> t("%s miesięcznie", "%s per month")
}.format(amount)

private fun displayLocale(): Locale = Locale.forLanguageTag(language)

private fun ProNotice.message() = when (this) {
    ProNotice.UNAVAILABLE -> t("Nie udało się pobrać planów z Google Play.", "Couldn’t load plans from Google Play.")
    ProNotice.PENDING -> t("Zakup czeka na zatwierdzenie.", "Your purchase is awaiting approval.")
    ProNotice.CHANGED -> t("Oferta się zmieniła. Sprawdź warunki i wybierz plan ponownie.",
        "The offer has changed. Check the terms and select a plan again.")
    ProNotice.NOTHING_TO_RESTORE -> t("Nie znaleziono aktywnej subskrypcji.", "No active subscription found.")
    ProNotice.FAILED -> t("Nie udało się potwierdzić zakupu. Spróbuj ponownie.", "Couldn’t confirm the purchase. Try again.")
    ProNotice.OFFLINE -> t("Nie można teraz odświeżyć subskrypcji. Spróbuj ponownie później.",
        "Can’t refresh your subscription right now. Try again later.")
}
