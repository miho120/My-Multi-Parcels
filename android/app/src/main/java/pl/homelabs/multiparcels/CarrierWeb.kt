package pl.homelabs.multiparcels

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.os.SystemClock
import android.webkit.CookieManager
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.net.toUri
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.webkit.ProfileStore
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import java.util.UUID

private fun Uri.isSite(domain: String): Boolean {
    val server = host?.lowercase() ?: return false
    return scheme == "https" && encodedAuthority?.lowercase() in setOf(server, "$server:443") &&
        (server == domain || server.endsWith(".$domain"))
}

// Signing in on allegro.pl can succeed before the buyer returns to the selected business view.
internal fun Uri.isAllegroBusinessPage() =
    isSite("allegro.pl") && host.equals("business.allegro.pl", ignoreCase = true)

private fun webAvailable() = runCatching { WebView.getCurrentWebViewPackage() != null }.getOrDefault(false)

@SuppressLint("SetJavaScriptEnabled")
private fun WebView.configureBrowser() {
    isSaveEnabled = false
    settings.apply {
        // Both login and tracking are carrier web apps. Neither needs local file access.
        allowFileAccess = false
        allowContentAccess = false
        mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
        javaScriptCanOpenWindowsAutomatically = false
        javaScriptEnabled = true
        domStorageEnabled = true
        setGeolocationEnabled(false)
        cacheMode = WebSettings.LOAD_NO_CACHE
        builtInZoomControls = true
        displayZoomControls = false
        mediaPlaybackRequiresUserGesture = true
    }
}

/** Only an exact redirect target plus the nonce generated for this login can finish OAuth. */
internal class CarrierRedirect(private val start: Uri) {
    private val redirect = start.getQueryParameter("redirect_uri")?.toUri()
    private val state = start.getQueryParameter("state")

    fun isTarget(url: Uri): Boolean {
        val expected = redirect ?: return false
        return expected.scheme == url.scheme && expected.encodedAuthority == url.encodedAuthority &&
            expected.path == url.path
    }

    fun isAuthorized(url: Uri) = isTarget(url) && !state.isNullOrBlank() &&
        url.getQueryParameters("state").singleOrNull() == state
}

/**
 * Each login uses a fresh, short-lived profile. The fallback WebView store on older systems
 * is reserved for logins and cleared before opening a page. Tracking requires profile support.
 */
private class LoginSession(context: Context) {
    val view = WebView(context)
    private val name = "carrier_login_" + UUID.randomUUID()
    private val profiles: Boolean
    private val storage: WebStorage
    val cookies: CookieManager
    var destroyed = false
        private set
    var rendererGone = false

    init {
        if (WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)) {
            profiles = true
            val store = ProfileStore.getInstance()
            // WebView can retain a deleted view's profile until next process start.
            store.allProfileNames.filter { it.startsWith("carrier_login_") }.forEach {
                runCatching { store.deleteProfile(it) }
            }
            WebViewCompat.setProfile(view, name)
            val profile = WebViewCompat.getProfile(view)
            cookies = profile.cookieManager
            storage = profile.webStorage
        } else {
            profiles = false
            cookies = CookieManager.getInstance()
            storage = WebStorage.getInstance()
        }
        view.configureBrowser()
        cookies.setAcceptThirdPartyCookies(view, false)
    }

    fun load(start: Uri) {
        if (profiles) {
            view.loadUrl(start.toString())
        } else {
            storage.deleteAllData()
            cookies.removeAllCookies { if (!destroyed) view.loadUrl(start.toString()) }
        }
    }

    fun close() {
        destroyed = true
        if (!rendererGone) {
            view.stopLoading()
            view.webViewClient = WebViewClient()
        }
        cookies.removeAllCookies(null)
        storage.deleteAllData()
        view.destroy()
        if (profiles && WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)) {
            runCatching { ProfileStore.getInstance().deleteProfile(name) }
        }
    }
}

@Composable
internal fun LoginBrowser(
    request: JSONObject,
    carrier: String,
    allegroBusiness: Boolean,
    onFailure: (String) -> Unit,
    onLoading: (Boolean) -> Unit,
    onLogin: (String, Boolean) -> Unit
) {
    val id = request.getString("id")
    val start = remember(id, allegroBusiness) {
        request.optString(if (allegroBusiness) "businessURL" else "startURL").toUri()
    }
    val domain = when (carrier) {
        "inpost" -> "inpost-group.com"
        "gls" -> "gls-group.net"
        "pocztex" -> "pocztex.pl"
        "allegro" -> "allegro.pl"
        else -> ""
    }
    val error = t("Logowanie nie powiodło się", "Login failed")
    val context = LocalContext.current
    val session = remember(id) {
        if (!webAvailable() || domain.isEmpty() || !start.isSite(domain) ||
            (allegroBusiness && !start.isAllegroBusinessPage())) null
        else runCatching { LoginSession(context) }.getOrNull()
    }
    if (session == null) {
        LaunchedEffect(id) { onFailure(error) }
        return
    }

    val redirect = remember(id) { CarrierRedirect(start) }
    var pageVersion by remember { mutableIntStateOf(0) }
    val submit by rememberUpdatedState(onLogin)
    val cookieName = request.optString("cookieName")
    if (carrier == "allegro" && cookieName.isNotBlank() && request.optString("cookieDomain") == domain) {
        var checked by remember { mutableLongStateOf(0L) }
        LaunchedEffect(pageVersion) {
            if (pageVersion == 0) return@LaunchedEffect
            delay((checked + 2000L - SystemClock.elapsedRealtime()).coerceAtLeast(0))
            checked = SystemClock.elapsedRealtime()
            // Only the cookie named by the existing provider is used, only on the carrier's own page.
            if (session.rendererGone || session.destroyed) return@LaunchedEffect
            val page = session.view.url?.toUri() ?: return@LaunchedEffect
            if (!page.isSite(domain)) return@LaunchedEffect
            if (allegroBusiness) {
                if (!page.isAllegroBusinessPage()) return@LaunchedEffect
            } else if (page.host?.lowercase() !in setOf(domain, "www.$domain")) return@LaunchedEffect
            val value = session.cookies.getCookie("https://$domain/")?.split(';')
                ?.firstOrNull { it.substringBefore('=').trim() == cookieName }
                ?.substringAfter('=', "")?.trim()
            if (!value.isNullOrBlank()) submit(value, true)
        }
    }

    // There is no JavaScript bridge, no password interception and no external intent dispatch.
    AndroidView(modifier = Modifier.fillMaxSize(), factory = {
        val view = session.view
        view.webViewClient = object : WebViewClient() {
            private var finished = false
            private fun fail() {
                if (!finished && !session.destroyed) {
                    finished = true
                    onFailure(error)
                }
            }

            private fun redirectOrBlock(url: Uri): Boolean {
                if (finished || session.destroyed) return true
                if (redirect.isTarget(url)) {
                    if (redirect.isAuthorized(url)) {
                        finished = true
                        submit(url.toString(), false)
                    } else fail()
                    return true
                }
                val accepted = url.isSite(domain) ||
                    (carrier == "gls" && (url.isSite("b2clogin.com") || url.isSite("microsoftonline.com"))) ||
                    (carrier == "inpost" && url.isSite("inpost.pl")) ||
                    (carrier == "pocztex" && url.isSite("poczta-polska.pl"))
                if (!accepted) fail()
                return !accepted
            }

            override fun shouldOverrideUrlLoading(v: WebView, r: WebResourceRequest): Boolean =
                if (r.isForMainFrame) redirectOrBlock(r.url) else r.url.scheme != "https"

            override fun onPageStarted(v: WebView, url: String, favicon: Bitmap?) {
                if (redirectOrBlock(url.toUri())) v.stopLoading() else onLoading(true)
            }

            override fun onPageFinished(v: WebView, url: String) {
                if (!finished && !session.destroyed) {
                    onLoading(false)
                    pageVersion++
                }
            }

            override fun doUpdateVisitedHistory(v: WebView, url: String, isReload: Boolean) {
                if (!finished && !session.destroyed) pageVersion++
            }

            override fun onReceivedError(v: WebView, r: WebResourceRequest, failure: WebResourceError) {
                if (r.isForMainFrame && !redirectOrBlock(r.url)) fail()
            }

            override fun onRenderProcessGone(v: WebView, detail: RenderProcessGoneDetail): Boolean {
                session.rendererGone = true
                fail()
                return true
            }
        }
        session.load(start)
        view
    }, onRelease = { session.close() })
}

/** Only public shipment status pages may use this narrow, one-way response channel. */
private val trackingSites = mapOf(
    "ups.com" to "/track/api/Track/GetStatus",
    "dhl.com" to "/utapi",
    "fedex.com" to "/track/v2/shipments"
)

private data class PageResult(val status: Int = 0, val body: String = "", val unavailable: Boolean = false)

@Composable
fun CarrierTracking(vm: ParcelViewModel) {
    val request = vm.snapshot.optJSONObject("webCapture") ?: return
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val id = request.getString("id")
    LaunchedEffect(id) {
        var result = PageResult(unavailable = true)
        try {
            if (!lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED) || !webAvailable()) return@LaunchedEffect
            val uri = request.getString("pageURL").toUri()
            val marker = request.getString("responseMarker")
            val domain = trackingSites.keys.firstOrNull { uri.isSite(it) && trackingSites[it] == marker }
                ?: return@LaunchedEffect
            result = trackPage(context, lifecycle, uri, domain, marker, request.optLong("timeout", 20))
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: RuntimeException) {
            // A disabled or changing System WebView must not take down the parcel list.
        } finally {
            vm.send("webResult", "id" to id, "status" to result.status, "body" to result.body,
                "unavailable" to result.unavailable)
        }
    }
}

private suspend fun trackPage(
    context: Context, lifecycle: Lifecycle, page: Uri, domain: String, marker: String, seconds: Long
): PageResult = coroutineScope {
    val unavailable = PageResult(unavailable = true)
    if (!WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)) return@coroutineScope unavailable
    if (!WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) return@coroutineScope unavailable
    if (!WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) return@coroutineScope unavailable
    val result = CompletableDeferred<PageResult>()
    val observer = LifecycleEventObserver { _, event ->
        if (event == Lifecycle.Event.ON_STOP) result.complete(PageResult(unavailable = true))
    }
    val view = WebView(context)
    var rendererGone = false
    var grace: Job? = null
    var cookies: CookieManager? = null
    var storage: WebStorage? = null
    try {
        lifecycle.addObserver(observer)
        WebViewCompat.setProfile(view, "public_tracking")
        val profile = WebViewCompat.getProfile(view)
        cookies = profile.cookieManager
        storage = profile.webStorage
        view.configureBrowser()
        val rules = setOf("https://$domain", "https://*.$domain")
        var refusal: PageResult? = null
        view.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(v: WebView, r: WebResourceRequest): Boolean =
                if (r.isForMainFrame) !r.url.isSite(domain) else r.url.scheme != "https"

            override fun onReceivedError(v: WebView, r: WebResourceRequest, error: WebResourceError) {
                if (r.isForMainFrame) result.complete(PageResult())
            }

            override fun onRenderProcessGone(v: WebView, detail: RenderProcessGoneDetail): Boolean {
                rendererGone = true
                result.complete(PageResult())
                return true
            }
        }
        WebViewCompat.addWebMessageListener(view, "parcelStatus", rules) { _, message, origin, _, _ ->
            if (result.isCompleted || !origin.isSite(domain)) return@addWebMessageListener
            val payload = runCatching {
                val text = message.data ?: return@addWebMessageListener
                if (text.length > 4_194_304) return@addWebMessageListener
                JSONObject(text)
            }.getOrNull() ?: return@addWebMessageListener
            val url = payload.optString("url").toUri()
            if (!url.isSite(domain) || url.path?.contains(marker) != true) return@addWebMessageListener
            val response = PageResult(payload.optInt("status"), payload.optString("body"))
            if (response.status in 200..299) {
                result.complete(response)
            } else {
                refusal = response
                // Match CarrierPageBrowser on iOS. Give the page's own retry four seconds.
                if (grace == null) grace = launch {
                    delay(4_000)
                    result.complete(refusal ?: response)
                }
            }
        }
        WebViewCompat.addDocumentStartJavaScript(view, publicTrackingScript(marker), rules)
        view.loadUrl(page.toString())
        withTimeoutOrNull(seconds.coerceIn(1, 45) * 1000L) { result.await() } ?: refusal ?: PageResult()
    } finally {
        grace?.cancel()
        lifecycle.removeObserver(observer)
        if (!rendererGone) view.stopLoading()
        // Tracking numbers must not be remembered by the next public web session.
        cookies?.removeAllCookies(null)
        storage?.deleteAllData()
        view.destroy()
    }
}

// Read the single public response consumed by the carrier's own tracking page, as on iOS.
// No extra HTTP requests or changes to the site's request, user agent or authentication.
private fun publicTrackingScript(marker: String) = """
    (() => {
      const match = ${JSONObject.quote(marker)};
      const target = u => {
        try {
          const url = new URL(u, document.baseURI);
          return url.protocol === 'https:' && url.pathname.includes(match) ? url.origin + url.pathname : null;
        } catch { return null; }
      };
      const report = (url, status, body) => {
        if (url && typeof body === 'string' && body.length <= 4194304)
          parcelStatus.postMessage(JSON.stringify({url, status, body}));
      };
      const original = window.fetch;
      window.fetch = function(input) {
        const response = original.apply(this, arguments);
        const url = target(input && input.url || input);
        if (url) response.then(r => r.clone().text().then(text => report(url, r.status, text))).catch(() => {});
        return response;
      };
      const open = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function(method, address) {
        const url = target(address);
        if (url) this.addEventListener('loadend', () => {
          if (this.responseType === 'json') report(url, this.status, JSON.stringify(this.response));
          else if (!this.responseType || this.responseType === 'text') report(url, this.status, this.responseText);
          else if (this.responseType === 'arraybuffer') report(url, this.status, new TextDecoder().decode(this.response));
          else if (this.responseType === 'blob') this.response.text().then(text => report(url, this.status, text));
        }, {once: true});
        return open.apply(this, arguments);
      };
    })();
""".trimIndent()
