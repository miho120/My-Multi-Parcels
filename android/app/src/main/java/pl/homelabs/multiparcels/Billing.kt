package pl.homelabs.multiparcels

import android.app.Activity
import android.content.Context
import android.util.Base64
import com.android.billingclient.api.AcknowledgePurchaseParams
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClient.BillingResponseCode
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingFlowParams
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.GetBillingConfigParams
import com.android.billingclient.api.PendingPurchasesParams
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.android.billingclient.api.QueryProductDetailsParams
import com.android.billingclient.api.QueryPurchasesParams
import java.math.BigDecimal
import java.math.RoundingMode
import java.security.KeyFactory
import java.security.Signature
import java.security.spec.X509EncodedKeySpec
import java.time.LocalDate
import java.time.ZoneId
import kotlin.coroutines.resume
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.withTimeoutOrNull

internal const val PRO_PRODUCT = "multiparcels_pro"
internal val REGULAR_FROM = LocalDate.of(2027, 2, 1)
    .atStartOfDay(ZoneId.of("Europe/Warsaw")).toInstant().toEpochMilli()

// Kwoty w milionowych częściach PLN służą wyłącznie do porównania z harmonogramem.
// Wszystkie ceny pobierane od użytkownika i wyświetlane na przyciskach pochodzą z Google Play.
enum class Plan(val basePlan: String, val period: String, val launchPrice: Long, val regularPrice: Long) {
    ANNUAL("annual", "P1Y", 29_990_000, 59_990_000),
    MONTHLY("monthly", "P1M", 5_990_000, 9_990_000),
}

data class ProOffer(
    val plan: Plan,
    val displayPrice: String,
    val amount: Long,
    val currency: String,
    val trial: Boolean,
    val launch: Boolean,
) {
    val discount: Int?
        get() = if (launch) (((plan.regularPrice - amount) * 100) / plan.regularPrice).toInt() else null

    fun annualSavings(monthly: ProOffer?): Int? {
        if (plan != Plan.ANNUAL || launch || monthly == null || monthly.launch ||
            monthly.plan != Plan.MONTHLY || monthly.currency != currency || monthly.amount <= 0
        ) return null
        val full = BigDecimal.valueOf(monthly.amount) * BigDecimal(12)
        val saved = full - BigDecimal.valueOf(amount)
        if (saved.signum() <= 0) return null
        return saved.movePointRight(2).divide(full, 0, RoundingMode.DOWN).toInt().takeIf { it > 0 }
    }
}

internal data class Phase(
    val price: Long,
    val currency: String,
    val displayPrice: String,
    val period: String,
    val recurrence: Int,
    val cycles: Int,
)

// Odrzucamy nieznane fazy zamiast sprzedawać np. okres ratalny jako zwykłą subskrypcję.
internal fun playOffer(
    basePlan: String, offerId: String?, phases: List<Phase>, country: String?, now: Long,
): ProOffer? {
    val plan = Plan.entries.find { it.basePlan == basePlan } ?: return null
    val paid = phases.lastOrNull() ?: return null
    if (paid.recurrence != ProductDetails.RecurrenceMode.INFINITE_RECURRING ||
        paid.period != plan.period || paid.price <= 0 || paid.displayPrice.isBlank() || paid.currency.isBlank()
    ) return null
    if (offerId == null) {
        if (phases.size != 1) return null
    } else {
        if (offerId != "trial-${plan.basePlan}" || phases.size != 2) return null
        val trial = phases.first()
        val onePeriod = when (trial.recurrence) {
            ProductDetails.RecurrenceMode.FINITE_RECURRING -> trial.cycles == 1
            ProductDetails.RecurrenceMode.NON_RECURRING -> trial.cycles == 0
            else -> false
        }
        if (trial.price != 0L || !onePeriod || trial.period !in listOf("P14D", "P2W")
        ) return null
    }
    val launch = country == "PL" && paid.currency == "PLN" &&
        now < REGULAR_FROM && paid.price == plan.launchPrice
    return ProOffer(plan, paid.displayPrice, paid.price, paid.currency, offerId != null, launch)
}

enum class ProNotice { UNAVAILABLE, FAILED, PENDING, CHANGED, NOTHING_TO_RESTORE, OFFLINE }

data class ProState(
    val hasPro: Boolean,
    val offers: List<ProOffer> = emptyList(),
    val notice: ProNotice? = null,
    val busy: Boolean = false,
)

internal fun recentEntitlement(checkedAt: Long, now: Long): Boolean =
    checkedAt > 0 && checkedAt <= now && now - checkedAt < 86_400_000L

/**
 * Jedno połączenie z Google Play na proces. Odczyty są szeregowe, aby stara odpowiedź
 * nie nadpisała zakupu. Po powrocie do aplikacji ponawiamy także zaległe potwierdzenia.
 */
class ProBilling(context: Context) {
    private val app = context.applicationContext
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val mutex = Mutex()
    private val prefs = app.getSharedPreferences("play_entitlements", Context.MODE_PRIVATE)
    private fun cached() = recentEntitlement(prefs.getLong("confirmed", 0), System.currentTimeMillis())
    private val current = MutableStateFlow(ProState(hasPro = cached()))
    val state = current.asStateFlow()

    private val client = BillingClient.newBuilder(app)
        .setListener { result, _ -> handlePurchaseResult(result.responseCode) }
        .enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build())
        .enableAutoServiceReconnection()
        .build()

    fun close() {
        scope.cancel()
        client.endConnection()
    }

    fun refresh() = runRequest(interactive = false) { checkAccess() }

    // Po dłuższej przerwie proces może zostać uruchomiony najpierw przez WorkManager.
    // Nie łączymy się ze sklepem przy każdym sprawdzeniu paczek.
    suspend fun refreshForWorker() {
        val lastCheck = prefs.getLong("last_check", 0)
        if (lastCheck > 0 && System.currentTimeMillis() - lastCheck in 0L until 21_600_000L) return
        withContext(Dispatchers.Main.immediate) {
            withTimeoutOrNull(12_000L) { request(interactive = false) { checkAccess() } }
        }
    }

    internal fun loadOffers(restore: Boolean = false) = runRequest {
        if (!checkAccess(restore)) {
            val catalog = catalog()
            current.update { it.copy(offers = catalog.map { item -> item.offer }) }
        }
    }

    private fun handlePurchaseResult(code: Int) {
        when (code) {
            BillingResponseCode.OK, BillingResponseCode.ITEM_ALREADY_OWNED -> refresh()
            BillingResponseCode.USER_CANCELED -> current.update { it.copy(busy = false, notice = null) }
            else -> current.update { it.copy(busy = false, notice = ProNotice.FAILED) }
        }
    }

    // Wywołanie jest powiązane z ekranem. Zamknięcie go w trakcie weryfikacji
    // anuluje oczekiwanie, aby okno płatności nie otworzyło się później.
    internal suspend fun purchase(activity: Activity, selected: ProOffer) {
        if (current.value.busy || current.value.hasPro || selected !in current.value.offers) return
        request(interactive = true) {
            if (checkAccess() || current.value.notice == ProNotice.PENDING) return@request
            // Google odradza przechowywanie ProductDetails. Tuż przed zakupem weryfikujemy
            // jeszcze raz kwotę, walutę, okres, uprawnienie do próby i termin oferty na start.
            val fresh = catalog()
            val checkout = fresh.find { it.offer == selected }
            current.update {
                it.copy(offers = fresh.map { item -> item.offer }, notice = if (checkout == null) ProNotice.CHANGED else null)
            }
            if (checkout == null || activity.isFinishing || activity.isDestroyed) return@request
            val product = BillingFlowParams.ProductDetailsParams.newBuilder()
                .setProductDetails(checkout.product)
                .setOfferToken(checkout.token)
                .build()
            val params = BillingFlowParams.newBuilder().setProductDetailsParamsList(listOf(product)).build()
            val result = client.launchBillingFlow(activity, params)
            if (result.responseCode != BillingResponseCode.OK) handlePurchaseResult(result.responseCode)
        }
    }

    private fun runRequest(interactive: Boolean = true, action: suspend () -> Unit) {
        scope.launch { request(interactive, action) }
    }

    private suspend fun request(interactive: Boolean, action: suspend () -> Unit) {
        mutex.withLock {
            if (interactive) current.update { it.copy(notice = null, busy = true) }
            try {
                connect()
                action()
            } catch (_: TimeoutCancellationException) {
                unavailable()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                unavailable()
            } finally {
                if (interactive) current.update { it.copy(busy = false) }
            }
        }
    }

    private fun unavailable() {
        val active = cached()
        current.value = ProState(hasPro = active, notice = if (active) ProNotice.OFFLINE else ProNotice.UNAVAILABLE)
    }

    private suspend fun connect() {
        if (client.isReady) return
        awaitBilling<BillingResult> { done ->
            client.startConnection(object : BillingClientStateListener {
                override fun onBillingSetupFinished(result: BillingResult) = done(result)
                override fun onBillingServiceDisconnected() = Unit
            })
        }.requireSuccess()
    }

    private suspend fun checkAccess(restore: Boolean = false): Boolean {
        val params = QueryPurchasesParams.newBuilder().setProductType(BillingClient.ProductType.SUBS).build()
        val (response, purchases) = awaitBilling<Pair<BillingResult, List<Purchase>>> { done ->
            client.queryPurchasesAsync(params) { result, items -> done(result to items) }
        }
        response.requireSuccess()
        val matches = purchases.filter { PRO_PRODUCT in it.products && it.packageName == app.packageName }
        val pending = matches.any { it.purchaseState == Purchase.PurchaseState.PENDING }
        // Anulowanie odnowienia nie odbiera opłaconego okresu. Play usuwa wygasłe subskrypcje z wyniku.
        val purchased = matches.filter {
            it.purchaseState == Purchase.PurchaseState.PURCHASED && !it.isSuspended && it.purchaseToken.isNotBlank()
        }
        val active = purchased.filter(::hasValidSignature)
        val hasPro = active.isNotEmpty()
        val now = System.currentTimeMillis()
        val editor = prefs.edit().putLong("last_check", now)
        if (hasPro) editor.putLong("confirmed", now) else editor.remove("confirmed")
        editor.apply()
        val notice = when {
            hasPro -> null
            purchased.isNotEmpty() -> ProNotice.FAILED
            pending -> ProNotice.PENDING
            restore -> ProNotice.NOTHING_TO_RESTORE
            else -> null
        }
        current.update {
            it.copy(hasPro = hasPro, notice = notice, offers = if (hasPro) emptyList() else it.offers)
        }
        active.filterNot { it.isAcknowledged }.forEach { acknowledge(it) }
        return current.value.hasPro
    }

    private fun hasValidSignature(purchase: Purchase): Boolean {
        // Opcjonalny publiczny klucz licencyjny z Google Play. Aplikacja nie wysyła
        // tokenu zakupu do innych usług ani nie zapisuje go w ustawieniach.
        val encoded = BuildConfig.PLAY_LICENSE_KEY.trim()
        if (encoded.isEmpty()) return true
        return runCatching {
            val key = KeyFactory.getInstance("RSA").generatePublic(X509EncodedKeySpec(Base64.decode(encoded, Base64.DEFAULT)))
            Signature.getInstance("SHA1withRSA").run {
                initVerify(key)
                update(purchase.originalJson.toByteArray(Charsets.UTF_8))
                verify(Base64.decode(purchase.signature, Base64.DEFAULT))
            }
        }.getOrDefault(false)
    }

    private suspend fun acknowledge(purchase: Purchase) {
        val params = AcknowledgePurchaseParams.newBuilder().setPurchaseToken(purchase.purchaseToken).build()
        repeat(3) { attempt ->
            val response = awaitBilling<BillingResult> { done ->
                client.acknowledgePurchase(params) { done(it) }
            }
            if (response.responseCode == BillingResponseCode.OK) return
            if (response.responseCode == BillingResponseCode.ITEM_NOT_OWNED) {
                prefs.edit().remove("confirmed").apply()
                current.value = ProState(hasPro = false, notice = ProNotice.FAILED)
                return
            }
            if (attempt < 2) delay(1000L shl attempt)
        }
        current.update { it.copy(notice = ProNotice.FAILED) }
    }

    private data class Checkout(val offer: ProOffer, val product: ProductDetails, val token: String)

    private suspend fun catalog(): List<Checkout> {
        val product = QueryProductDetailsParams.Product.newBuilder().setProductId(PRO_PRODUCT)
            .setProductType(BillingClient.ProductType.SUBS).build()
        val params = QueryProductDetailsParams.newBuilder().setProductList(listOf(product)).build()
        val (result, products) = awaitBilling<Pair<BillingResult, List<ProductDetails>>> { done ->
            client.queryProductDetailsAsync(params) { response, data -> done(response to data.productDetailsList) }
        }
        result.requireSuccess()
        val details = products.firstOrNull {
            it.productId == PRO_PRODUCT && it.productType == BillingClient.ProductType.SUBS
        } ?: return emptyList()
        // Kraj Play dotyczy tylko tej odpowiedzi, nie trafia do profilu użytkownika.
        val country = withTimeoutOrNull(4000L) {
            awaitBilling<String?> { done ->
                client.getBillingConfigAsync(GetBillingConfigParams.newBuilder().build()) { response, config ->
                    done(config?.countryCode?.takeIf { response.responseCode == BillingResponseCode.OK })
                }
            }
        }
        val now = System.currentTimeMillis()
        return details.subscriptionOfferDetails.orEmpty().mapNotNull { item ->
            if (item.installmentPlanDetails != null || item.offerToken.isBlank()) return@mapNotNull null
            val phases = item.pricingPhases.pricingPhaseList.map {
                Phase(it.priceAmountMicros, it.priceCurrencyCode, it.formattedPrice, it.billingPeriod,
                    it.recurrenceMode, it.billingCycleCount)
            }
            val offer = playOffer(item.basePlanId, item.offerId, phases, country, now) ?: return@mapNotNull null
            Checkout(offer, details, item.offerToken)
        }.sortedWith(compareBy<Checkout> { it.offer.plan }.thenByDescending { it.offer.trial })
            .distinctBy { it.offer.plan }
    }
}

private fun BillingResult.requireSuccess() = check(responseCode == BillingResponseCode.OK)

private suspend fun <T> awaitBilling(register: ((T) -> Unit) -> Unit): T = withTimeout(20_000L) {
    suspendCancellableCoroutine { continuation ->
        register { if (continuation.isActive) continuation.resume(it) }
    }
}
