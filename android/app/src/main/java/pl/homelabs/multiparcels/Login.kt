package pl.homelabs.multiparcels

import android.os.SystemClock
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.automirrored.rounded.HelpOutline
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Work
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import org.json.JSONObject

private val providers = listOf("inpost", "dpd", "dhl", "orlen", "gls", "pocztex", "allegro")

internal fun availableCarriers(existing: List<JSONObject>) =
    providers - existing.map { it.optString("carrier") }.toSet()

private fun loginHint(carrier: String) = when (carrier) {
    "inpost" -> t("Numer telefonu i kod SMS na stronie InPost", "Phone number and SMS code on the InPost website")
    "gls" -> t("Numer telefonu i hasło konta myGLS", "Phone number and myGLS account password")
    "pocztex" -> t("E-mail i hasło konta z aplikacji Pocztex", "Email and password from the Pocztex app")
    "allegro" -> t("Login i hasło konta Allegro", "Allegro username and password")
    else -> t("Numer telefonu i kod SMS", "Phone number and SMS code")
}

private fun registrationTip() = t(
    "Nie masz konta? Załóż je w aplikacji lub na stronie przewoźnika. Przy pierwszym logowaniu może być potrzebne potwierdzenie numeru.",
    "No account yet? Create one in the carrier’s app or on their website. You may need to verify your phone number the first time you sign in."
)

private fun registrationWithoutPhone() = t(
    "Nie masz konta? Zarejestruj się w aplikacji lub na stronie, a potem wróć tutaj i się zaloguj.",
    "No account yet? Sign up in the app or on the website, then come back here and sign in."
)

private fun usesLoginWithoutPhone(carrier: String?) = carrier == "pocztex" || carrier == "allegro"

private fun retryTip() = t(
    "Sprawdź, czy konto jest aktywne i ma przypisany ten sam numer. Potem spróbuj ponownie.",
    "Check that your account is active and linked to the same phone number. Then try again."
)

// Do not display an HTTP response body returned via the native bridge.
private fun loginMessage(message: String): String =
    if (message.contains("HTTP ")) t("Nieprawidłowa odpowiedź serwera", "Invalid server response") else message

@Composable
internal fun CarrierConnectionSteps(loginHint: String? = null, carrier: String? = null, needsNumber: Boolean = false) {
    val steps = if (usesLoginWithoutPhone(carrier) && loginHint != null) {
        listOf(loginHint, registrationWithoutPhone())
    } else listOf(
        loginHint ?: if (needsNumber)
            t("Dodaj swój numer, a potem zaloguj się u przewoźnika. Możesz też dodawać paczki ręcznie.",
                "Add your number and sign in with a carrier, or track individual parcels by number.")
        else t("Wybierz przewoźnika dla tego numeru.", "Choose a carrier for this number."),
        registrationTip(),
        t("Wróć tutaj i zaloguj się kodem SMS lub hasłem. Paczki pojawią się automatycznie.",
            "Come back here and sign in with an SMS code or password. Your parcels will appear automatically.")
    )
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        steps.forEachIndexed { index, text ->
            Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
                horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.secondaryContainer) {
                    Text((index + 1).toString(), Modifier.padding(horizontal = 8.dp, vertical = 2.dp),
                        style = MaterialTheme.typography.labelLarge)
                }
                Text(text, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

@Composable
private fun CarrierSetupLink(carrier: String) {
    // User-initiated external link. Never pass a phone number or session data.
    val page = when (carrier) {
        "inpost" -> "https://inpost.pl/aplikacja-mobilna"
        "dpd" -> "https://www.dpd.com/pl/pl/moje-dpd/dpd-mobile/"
        "dhl" -> "https://mojdhl.pl/"
        "orlen" -> "https://www.orlenpaczka.pl/aplikacja/"
        "gls" -> "https://gls-group.com/PL/pl/blog/aplikacja-myGLS/"
        "pocztex" -> "https://aplikacja.pocztex.pl/"
        "allegro" -> "https://allegro.pl/rejestracja"
        else -> return
    }
    val context = LocalContext.current
    var openFailed by remember(page) { mutableStateOf(false) }
    OutlinedButton(onClick = { openFailed = !openUri(context, page) },
        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
        Text(if (carrier == "allegro") carrierName(carrier)
            else t("Otwórz stronę przewoźnika", "Open carrier’s website"))
    }
    if (openFailed) AccountError(t("Nie można otworzyć strony.", "Can’t open this page."))
}

@Composable
private fun CarrierConnectionHelp(carrier: String? = null, hint: String? = null, close: () -> Unit) {
    AlertDialog(
        onDismissRequest = close,
        title = { Text(t("Jak połączyć konto?", "How do I connect an account?")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(18.dp)) {
                CarrierConnectionSteps(loginHint = hint, carrier = carrier)
                if (carrier != null) CarrierSetupLink(carrier)
            }
        },
        confirmButton = { TextButton(close) { Text(t("Gotowe", "Done")) } }
    )
}

@Composable
fun CarrierPicker(vm: ParcelViewModel, profile: JSONObject, onDismiss: () -> Unit) {
    val existing = vm.snapshot.objects("accounts").filter { it.optString("profileID") == profile.getString("id") }
    var selected by rememberSaveable(profile.getString("id")) { mutableStateOf<String?>(null) }
    var showsHelp by rememberSaveable { mutableStateOf(false) }
    val carrier = selected
    if (carrier != null) {
        CarrierLogin(vm, profile, carrier, null, onDismiss)
        return
    }
    AccountDialog(t("Dodaj przewoźnika", "Add carrier"), onDismiss) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(vertical = 12.dp)) {
            Text(profile.optString("displayName"),
                Modifier.padding(horizontal = 20.dp, vertical = 6.dp).semantics { heading() },
                style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.primary)
            TextButton({ showsHelp = true }, Modifier.padding(horizontal = 8.dp).heightIn(min = 48.dp)) {
                Icon(Icons.AutoMirrored.Rounded.HelpOutline, null)
                Spacer(Modifier.width(8.dp))
                Text(t("Jak połączyć konto?", "How do I connect an account?"))
            }
            availableCarriers(existing).forEach { id ->
                val title = if (id == "allegro") t("%s (eksperymentalnie)", "%s (experimental)")
                    .replace("%s", carrierName(id)) else carrierName(id)
                ListItem(
                    headlineContent = { Text(title) },
                    supportingContent = { Text(loginHint(id)) },
                    leadingContent = { CarrierIcon(id) },
                    modifier = Modifier.testTag("connect-$id")
                        .clickable(role = Role.Button) { selected = id }
                )
            }
        }
        if (showsHelp) CarrierConnectionHelp { showsHelp = false }
    }
}

@Composable
internal fun CarrierLogin(
    vm: ParcelViewModel, profile: JSONObject, carrier: String, accountID: String?, onDismiss: () -> Unit
) {
    if (vm.snapshot.optBoolean("demo")) {
        AccountDialog(carrierName(carrier), onDismiss) {
            Text(t("Tryb demonstracyjny — brak połączeń sieciowych", "Demo mode. No network connections."),
                Modifier.padding(24.dp))
        }
        return
    }
    val context = LocalContext.current
    val version = vm.snapshot.optInt("connectionNoticeVersion")
    val terms = vm.snapshot.optJSONObject("carrierTerms")?.optString(carrier).orEmpty()
    CarrierConnectionGate(
        profile, carrier, accountID, version, terms, onDismiss, openTerms = { openUri(context, it) }
    ) { confirmedVersion ->
        if (carrier == "allegro") {
            AllegroLoginChoice(onDismiss) { business, restart ->
                CarrierLoginSession(vm, profile, carrier, accountID, confirmedVersion, onDismiss, business, restart)
            }
        } else {
            CarrierLoginSession(vm, profile, carrier, accountID, confirmedVersion, onDismiss)
        }
    }
}

// Returning to the picker disposes the pending login and its private browser profile.
@Composable
internal fun AllegroLoginChoice(onDismiss: () -> Unit, login: @Composable (Boolean, () -> Unit) -> Unit) {
    var choice by remember { mutableStateOf<Boolean?>(null) }
    val business = choice
    if (business != null) {
        login(business) { choice = null }
        return
    }
    AccountDialog("Allegro", onDismiss) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(t("Wybierz, które zakupy z Allegro chcesz śledzić na tym koncie.",
                "Choose which Allegro purchases to track on this account."),
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            listOf(false, true).forEach { company ->
                OutlinedButton(
                    onClick = { choice = company },
                    modifier = Modifier.fillMaxWidth().heightIn(min = 72.dp)
                        .testTag(if (company) "allegroBusiness" else "allegroPersonal"),
                    shape = MaterialTheme.shapes.large,
                    contentPadding = PaddingValues(16.dp)
                ) {
                    Icon(if (company) Icons.Rounded.Work else Icons.Rounded.Person, null)
                    Spacer(Modifier.width(14.dp))
                    Column(Modifier.weight(1f)) {
                        Text(if (company) "Allegro Business" else "Allegro", style = MaterialTheme.typography.titleMedium)
                        Text(if (company) t("Na firmę", "Business") else t("Prywatnie", "Personal"),
                            style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null)
                }
            }
        }
    }
}

// The login session (including its DisposableEffect and any browser) only exists after
// a deliberate opt-in for this profile, carrier and notice. Reading the terms is separate.
@Composable
internal fun CarrierConnectionGate(
    profile: JSONObject, carrier: String, accountID: String?, version: Int, terms: String,
    onDismiss: () -> Unit, openTerms: (String) -> Boolean, login: @Composable (Int?) -> Unit
) {
    key(profile.getString("id"), profile.optString("phone"), carrier, accountID, version, terms) {
        var confirmed by remember { mutableStateOf<Int?>(null) }
        if (!accountID.isNullOrBlank() || confirmed != null) {
            login(confirmed)
        } else {
            CarrierConnectionDialog(profile, carrier, terms, version > 0 && terms.startsWith("https://"), onDismiss, openTerms) {
                confirmed = version
            }
        }
    }
}

@Composable
private fun CarrierConnectionDialog(
    profile: JSONObject, carrier: String, terms: String, available: Boolean,
    onDismiss: () -> Unit, openTerms: (String) -> Boolean, onConfirm: () -> Unit
) {
    var checked by rememberSaveable { mutableStateOf(false) }
    var openFailed by remember { mutableStateOf(false) }
    AccountDialog(t("Warunki korzystania", "Terms of use"), onDismiss) {
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                CarrierIcon(carrier, size = 48.dp)
                Column(Modifier.weight(1f)) {
                    Text(carrierName(carrier), style = MaterialTheme.typography.titleLarge,
                        modifier = Modifier.semantics { heading() })
                    Text(profile.optString("displayName"), style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            Text(t("Multi Parcels będzie pobierać dane przesyłek z tego konta. W każdej chwili możesz odłączyć konto w zakładce Konta.",
                "Multi Parcels will retrieve parcel details from this account. You can disconnect it at any time in the Accounts tab."))
            Text(t("Multi Parcels działa niezależnie od dostawcy. Sprawdź, czy regulamin pozwala na automatyczne pobieranie danych.", "Multi Parcels operates independently of the provider. Check whether the provider’s terms allow automated access to parcel data."),
                style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            OutlinedButton(
                onClick = { openFailed = !openTerms(terms) }, enabled = available,
                modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).testTag("carrierTerms")
            ) {
                Icon(Icons.AutoMirrored.Filled.OpenInNew, null, Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text(t("Regulamin dostawcy", "Provider’s terms"))
            }
            if (!available || openFailed) AccountError(t("Nie można otworzyć strony.", "Can’t open this page."))
            Row(
                Modifier.fillMaxWidth().heightIn(min = 48.dp).testTag("carrierConfirmation")
                    .toggleable(value = checked, enabled = available, role = Role.Checkbox, onValueChange = { checked = it })
                    .padding(vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Checkbox(checked = checked, onCheckedChange = null, enabled = available)
                Text(t("Potwierdzam, że znam regulamin dostawcy i mam prawo korzystać z tego konta. Chcę połączyć je z Multi Parcels.",
                    "I confirm I have read the provider’s terms and am entitled to use this account. I want to connect it to Multi Parcels."))
            }
            Button(
                onClick = { if (checked && available) onConfirm() },
                modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp).testTag("confirmConnection"),
                enabled = checked && available
            ) {
                Text(t("Przejdź do logowania", "Continue to sign in"))
            }
            TextButton(onDismiss, Modifier.fillMaxWidth().heightIn(min = 48.dp).testTag("cancelConnection")) {
                Text(t("Anuluj", "Cancel"))
            }
        }
    }
}

@Composable
private fun CarrierLoginSession(
    vm: ParcelViewModel, profile: JSONObject, carrier: String, accountID: String?, confirmedVersion: Int?, onDismiss: () -> Unit,
    allegroBusiness: Boolean = false, onRestart: (() -> Unit)? = null
) {
    val profileID = profile.getString("id")
    var attempt by remember { mutableIntStateOf(0) }
    var pending by remember { mutableStateOf<JSONObject?>(null) }
    var failure by remember { mutableStateOf<String?>(null) }
    var complete by remember { mutableStateOf(false) }
    val loginFailure = t("Logowanie nie powiodło się", "Login failed")

    // Preparing a session never sends an SMS. Only the user's explicit action does.
    DisposableEffect(attempt) {
        var active = true
        var token: String? = null
        fun cancel() {
            token?.let { vm.send("loginCancel", "id" to it) }
        }
        val confirmation = if (confirmedVersion == null) emptyArray() else arrayOf("confirmedNoticeVersion" to confirmedVersion)
        vm.send("loginBegin", "profileID" to profileID, "carrier" to carrier, "accountID" to accountID,
            *confirmation, failed = { if (active) failure = it }) {
            val login = it.optJSONObject("login")
            token = login?.optString("id")
            if (!active) cancel()
            else if (token.isNullOrBlank()) failure = loginFailure
            else pending = login
        }
        onDispose {
            active = false
            if (!complete) cancel()
        }
    }
    val connected = { account: String ->
        complete = true
        onDismiss()
        vm.send("refreshAccount", "id" to account)
    }
    val current = pending
    AccountDialog(if (allegroBusiness) "Allegro Business" else carrierName(carrier), onDismiss) {
        when {
            failure != null -> Column(
                Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp)) {
                AccountError(loginMessage(failure.orEmpty()))
                if (usesLoginWithoutPhone(carrier)) {
                    Text(loginHint(carrier), style = MaterialTheme.typography.bodyMedium)
                    Text(registrationWithoutPhone(), style = MaterialTheme.typography.bodyMedium)
                } else {
                    Text(retryTip(), style = MaterialTheme.typography.bodyMedium)
                    Text(registrationTip(), style = MaterialTheme.typography.bodyMedium)
                }
                Button(onClick = {
                    if (onRestart != null) onRestart() else {
                        pending = null
                        failure = null
                        attempt++
                    }
                }) {
                    Text(if (onRestart != null) t("Od nowa", "Start over") else t("Spróbuj ponownie", "Try again"))
                }
                CarrierSetupLink(carrier)
            }
            current == null -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator()
            }
            carrier in listOf("dpd", "dhl", "orlen") ->
                SmsLogin(vm, carrier, profile, current.getString("id"), connected)
            else -> BrowserLogin(vm, carrier, profile, current, allegroBusiness, onRestart,
                onError = { failure = it }, onConnected = connected)
        }
    }
}

@Composable
private fun SmsLogin(
    vm: ParcelViewModel, carrier: String, profile: JSONObject, id: String, onConnected: (String) -> Unit
) {
    var code by remember { mutableStateOf("") }
    var resendAt by remember { mutableLongStateOf(0L) }
    var remaining by remember { mutableIntStateOf(0) }
    var working by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val focus = remember { FocusRequester() }
    val focusManager = LocalFocusManager.current
    val hasCode = resendAt > 0
    val retry = t("Wyślij kod ponownie", "Resend code")
    val failure = { message: String -> working = false; error = message }

    fun request() {
        if (working || SystemClock.elapsedRealtime() < resendAt) return
        working = true
        error = null
        vm.send("loginSMS", "id" to id, failed = failure) {
            code = ""
            working = false
            resendAt = SystemClock.elapsedRealtime() + 60_000
        }
    }
    fun confirm() {
        if (working || code.length < 4) return
        working = true
        error = null
        focusManager.clearFocus()
        vm.send("loginConfirm", "id" to id, "code" to code, failed = failure) {
            val account = it.optString("accountID")
            if (account.isEmpty()) failure(t("Logowanie odrzucone", "Login rejected"))
            else onConnected(account)
        }
    }

    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            CarrierIcon(carrier, 48.dp)
            Column {
                profile.optString("alias").takeIf { it.isNotBlank() }?.let {
                    Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                PhoneLabel(profile, prominent = true)
            }
        }
        if (!hasCode) {
            Text(registrationTip(), style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        } else {
            OutlinedTextField(code, { value -> code = value.filter { it in '0'..'9' }.take(12); error = null },
                label = { Text(t("Kod z SMS-a", "Code from SMS")) }, singleLine = true,
                textStyle = MaterialTheme.typography.headlineSmall.copy(fontFamily = FontFamily.Monospace),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { confirm() }),
                modifier = Modifier.fillMaxWidth().focusRequester(focus).testTag("smsCode")
                    .semantics { contentType = ContentType.SmsOtpCode })
            LaunchedEffect(resendAt) {
                focus.requestFocus()
                do {
                    remaining = ((resendAt - SystemClock.elapsedRealtime() + 999).coerceAtLeast(0) / 1000).toInt()
                    if (remaining > 0) delay(1000)
                } while (remaining > 0)
            }
        }
        if (working) LinearProgressIndicator(Modifier.fillMaxWidth())
        error?.let { message ->
            AccountError(loginMessage(message))
            if (!hasCode && carrier != "dhl") {
                Text(retryTip(), style = MaterialTheme.typography.bodyMedium)
            }
        }
        Button(onClick = { if (hasCode) confirm() else request() },
            enabled = !working && (!hasCode || code.length >= 4),
            modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)) {
            Text(if (hasCode) t("Zaloguj", "Log in") else t("Wyślij kod SMS", "Send SMS code"))
        }
        if (hasCode) {
            TextButton(onClick = ::request, enabled = !working && remaining == 0,
                modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                Text(if (remaining == 0) retry else t("Wyślij ponownie za %s s", "Resend in %s s")
                    .replace("%s", remaining.toString()))
            }
        }
        if (!hasCode || error != null) CarrierSetupLink(carrier)
    }
}

@Composable
private fun BrowserLogin(
    vm: ParcelViewModel, carrier: String, profile: JSONObject, request: JSONObject,
    allegroBusiness: Boolean, onRestart: (() -> Unit)?,
    onError: (String) -> Unit, onConnected: (String) -> Unit
) {
    val id = request.getString("id")
    var checking by remember { mutableStateOf(false) }
    var finishing by remember { mutableStateOf(false) }
    var loading by remember { mutableStateOf(true) }
    var showsHelp by rememberSaveable { mutableStateOf(false) }
    val instruction = if (allegroBusiness) t("Zaloguj się i wybierz „Na firmę” w menu Allegro.",
        "Sign in and select “Business” in the Allegro menu.") else loginHint(carrier)
    val hint = if (usesLoginWithoutPhone(carrier))
        t("%s. To oryginalna strona %s — hasło nie trafia do aplikacji. Po zalogowaniu okno zamknie się samo.",
            "%s. This is the official %s page. We do not read your password. This window closes after login.")
            .replaceFirst("%s", loginHint(carrier)).replaceFirst("%s", carrierName(carrier))
    else t("%s. Numer: %s. To oryginalna strona przewoźnika — hasło nie trafia do aplikacji.",
        "%s. Number: %s. This is the carrier’s own page. We do not read your password.")
        .replaceFirst("%s", loginHint(carrier)).replaceFirst("%s", profile.formattedPhone())

    fun finish(value: String, cookie: Boolean) {
        if (checking || finishing) return
        checking = true
        finishing = !cookie
        val view = if (cookie && carrier == "allegro") arrayOf("allegroBusiness" to allegroBusiness) else emptyArray()
        vm.send(if (cookie) "loginCookie" else "loginWeb", "id" to id,
            (if (cookie) "cookie" else "url") to value, *view, failed = onError) {
            val account = it.optString("accountID")
            if (account.isNotEmpty()) onConnected(account)
            else if (cookie) checking = false // A session cookie also exists before sign-in.
            else onError(t("Logowanie odrzucone", "Login rejected"))
        }
    }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.Lock, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.primary)
            Spacer(Modifier.width(8.dp))
            if (usesLoginWithoutPhone(carrier)) {
                Text(instruction, Modifier.weight(1f), style = MaterialTheme.typography.bodySmall,
                    maxLines = if (allegroBusiness) 3 else 2, overflow = TextOverflow.Ellipsis)
            } else {
                Text(profile.formattedPhone(), style = MaterialTheme.typography.labelLarge)
                Spacer(Modifier.weight(1f))
            }
            val label = t("Pierwsze logowanie?", "First time signing in?")
            if (onRestart != null || LocalDensity.current.fontScale > 1.2f) {
                IconButton({ showsHelp = true }) { Icon(Icons.AutoMirrored.Rounded.HelpOutline, label) }
            } else {
                TextButton({ showsHelp = true }) { Text(label) }
            }
            if (onRestart != null) {
                IconButton(onClick = onRestart, enabled = !checking && !finishing) {
                    Icon(Icons.Rounded.Refresh, t("Od nowa", "Start over"))
                }
            }
        }
        if (loading || finishing) LinearProgressIndicator(Modifier.fillMaxWidth())
        if (finishing) {
            Text(t("Kończę logowanie…", "Finishing login…"),
                modifier = Modifier.padding(18.dp).semantics { liveRegion = LiveRegionMode.Polite })
        } else {
            LoginBrowser(request, carrier, allegroBusiness, onError, onLoading = { loading = it }, onLogin = ::finish)
        }
        if (showsHelp) CarrierConnectionHelp(carrier, if (allegroBusiness) "$instruction $hint" else hint) {
            showsHelp = false
        }
    }
}
