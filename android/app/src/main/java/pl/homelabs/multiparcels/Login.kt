package pl.homelabs.multiparcels

import android.os.SystemClock
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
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

@Composable
fun CarrierPicker(vm: ParcelViewModel, profile: JSONObject, onDismiss: () -> Unit) {
    val existing = vm.snapshot.objects("accounts").filter { it.optString("profileID") == profile.getString("id") }
    var selected by remember { mutableStateOf<String?>(null) }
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
    }
}

@Composable
internal fun CarrierLogin(
    vm: ParcelViewModel, profile: JSONObject, carrier: String, accountID: String?, onDismiss: () -> Unit
) {
    val demo = vm.snapshot.optBoolean("demo")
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
        if (!demo) {
            vm.send("loginBegin", "profileID" to profileID, "carrier" to carrier, "accountID" to accountID,
                failed = { if (active) failure = it }) {
                val login = it.optJSONObject("login")
                token = login?.optString("id")
                if (!active) cancel()
                else if (token.isNullOrBlank()) failure = loginFailure
                else pending = login
            }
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
    AccountDialog(carrierName(carrier), onDismiss) {
        when {
            demo -> Text(t("Tryb demonstracyjny — brak połączeń sieciowych", "Demo mode. No network connections."),
                Modifier.padding(24.dp))
            failure != null -> Column(
                Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp)) {
                AccountError(failure.orEmpty())
                Button(onClick = { pending = null; failure = null; attempt++ }) {
                    Text(t("Spróbuj ponownie", "Try again"))
                }
            }
            current == null -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator()
            }
            carrier in listOf("dpd", "dhl", "orlen") ->
                SmsLogin(vm, carrier, profile, current.getString("id"), connected)
            else -> BrowserLogin(vm, carrier, profile, current, onError = { failure = it }, connected)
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
        if (hasCode) {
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
            AccountError(message)
            if (carrier == "dhl") {
                val context = LocalContext.current
                var openFailed by remember(message) { mutableStateOf(false) }
                OutlinedButton(
                    onClick = { openFailed = !openUri(context, "https://mojdhl.pl/") },
                    modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)
                ) {
                    Text(t("Otwórz stronę przewoźnika", "Open carrier’s website"))
                }
                if (openFailed) AccountError(t("Nie można otworzyć strony.", "Can’t open this page."))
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
    }
}

@Composable
private fun BrowserLogin(
    vm: ParcelViewModel, carrier: String, profile: JSONObject, request: JSONObject,
    onError: (String) -> Unit, onConnected: (String) -> Unit
) {
    val id = request.getString("id")
    var checking by remember { mutableStateOf(false) }
    var finishing by remember { mutableStateOf(false) }
    var loading by remember { mutableStateOf(true) }
    val hint = if (carrier == "allegro")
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
        vm.send(if (cookie) "loginCookie" else "loginWeb", "id" to id,
            (if (cookie) "cookie" else "url") to value, failed = onError) {
            val account = it.optString("accountID")
            if (account.isNotEmpty()) onConnected(account)
            else if (cookie) checking = false // A session cookie also exists before sign-in.
            else onError(t("Logowanie odrzucone", "Login rejected"))
        }
    }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val hintHeight = maxHeight / 3
        Column {
            Text(hint, Modifier.heightIn(max = hintHeight).verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 10.dp), style = MaterialTheme.typography.bodyMedium)
            if (loading || finishing) LinearProgressIndicator(Modifier.fillMaxWidth())
            if (finishing) {
                Text(t("Kończę logowanie…", "Finishing login…"),
                    modifier = Modifier.padding(18.dp).semantics { liveRegion = LiveRegionMode.Polite })
            } else {
                LoginBrowser(request, carrier, onError, onLoading = { loading = it }, onLogin = ::finish)
            }
        }
    }
}
