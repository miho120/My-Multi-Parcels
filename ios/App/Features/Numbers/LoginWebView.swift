import SwiftUI
import WebKit
import ParcelKit

/// Strona logowania przewoźnika w `WKWebView`. Każde konto ma własny magazyn danych strony,
/// więc dwa numery u tego samego przewoźnika nie mieszają sesji.
/// Nawigacja do adresu zwrotnego (`callbackPrefix`) kończy logowanie — strona pod tym adresem nie jest ładowana.
/// Dla logowania sesją strony zgłaszamy ciasteczko dopiero na stronie wybranego widoku zakupów.
struct LoginWebView: UIViewRepresentable {
    let startURL: URL
    var callbackPrefix: String?
    var sessionCookie: CookieLoginRequest?
    let storeIdentifier: UUID
    var onCallback: (URL) -> Void = { _ in }
    var onSessionCookie: (String) -> Void = { _ in }
    let onLoading: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(callbackPrefix: callbackPrefix, sessionCookie: sessionCookie, sessionHost: startURL.host()?.lowercased(),
                    onCallback: onCallback,
                    onSessionCookie: onSessionCookie, onLoading: onLoading)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: storeIdentifier)
        // Pozwalamy powiększać także formularz przewoźnika z ograniczeniem skali w metadanych.
        configuration.ignoresViewportScaleLimits = true
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.load(URLRequest(url: startURL))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        private let callbackPrefix: String?
        private let sessionCookie: CookieLoginRequest?
        private let sessionHost: String?
        private let onCallback: (URL) -> Void
        private let onSessionCookie: (String) -> Void
        private let onLoading: (Bool) -> Void
        private var didFinishLogin: Bool = false
        private var pageID = 0

        init(callbackPrefix: String?, sessionCookie: CookieLoginRequest?, sessionHost: String?, onCallback: @escaping (URL) -> Void,
             onSessionCookie: @escaping (String) -> Void, onLoading: @escaping (Bool) -> Void) {
            self.callbackPrefix = callbackPrefix
            self.sessionCookie = sessionCookie
            self.sessionHost = sessionHost
            self.onCallback = onCallback
            self.onSessionCookie = onSessionCookie
            self.onLoading = onLoading
        }

        private func handleCallback(_ url: URL) -> Bool {
            guard let callbackPrefix, url.absoluteString.hasPrefix(callbackPrefix) else { return false }
            if !didFinishLogin {
                didFinishLogin = true
                onCallback(url)
            }
            return true
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            if let url = navigationAction.request.url, handleCallback(url) {
                return .cancel
            }
            return .allow
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            pageID += 1
            onLoading(true)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onLoading(false)
            reportSessionCookie(of: webView)
        }

        /// Podczas logowania firmowego Allegro może najpierw przekierować na stronę prywatną.
        /// Czekamy na powrót na wybrany host. Samo wspólne ciasteczko nie potwierdza widoku zakupów.
        private func matchesSessionPage(_ url: URL, domain: String) -> Bool {
            guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
                  url.port == nil || url.port == 443, let host = url.host()?.lowercased(),
                  let sessionHost, sessionHost == domain || sessionHost.hasSuffix("." + domain) else { return false }
            return host == sessionHost || (sessionHost == domain && host == "www." + domain)
        }

        private func reportSessionCookie(of webView: WKWebView) {
            guard let sessionCookie, let page = webView.url,
                  matchesSessionPage(page, domain: sessionCookie.cookieDomain) else { return }
            let currentPage = pageID
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self, weak webView] cookies in
                let match: HTTPCookie? = cookies.first { sessionCookie.matches(name: $0.name, domain: $0.domain) }
                guard let value = match?.value, !value.isEmpty else { return }
                Task { @MainActor in
                    guard let self, self.pageID == currentPage, webView?.url == page else { return }
                    self.onSessionCookie(value)
                }
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            onLoading(false)
        }

        /// Przekierowanie na własny schemat (`msauth://`, `pocztex://`) bywa zgłaszane jako błąd ładowania —
        /// adres zwrotny jest wtedy w szczegółach błędu.
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            onLoading(false)
            let info: [String: Any] = (error as NSError).userInfo
            if let url = info[NSURLErrorFailingURLErrorKey] as? URL {
                _ = handleCallback(url)
            }
        }
    }
}

/// Dane stron logowania (ciasteczka sesji przeglądarki) trzymane osobno dla każdego konta.
@MainActor
enum LoginWebData {
    /// Usuwa dane strony logowania jednego konta — po „Wyloguj i usuń konto”.
    static func remove(accountID: String) {
        guard let identifier = UUID(uuidString: accountID) else { return }
        clear(identifier)
    }

    /// Po zimnym starcie na iOS 27.2 usuwanie magazynu po samym UUID powoduje
    /// EXC_BAD_ACCESS w WebKit. Otwórz magazyn konta i wyczyść jego zawartość.
    private static func clear(_ identifier: UUID) {
        let store = WKWebsiteDataStore(forIdentifier: identifier)
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
    }

    /// Usuwa dane stron logowania wszystkich kont — po „Usuń wszystkie dane”.
    static func removeAll() {
        // Zainicjuj WebKit również wtedy, gdy od uruchomienia nie pokazano żadnej strony.
        _ = WKWebsiteDataStore.default()
        WKWebsiteDataStore.fetchAllDataStoreIdentifiers { identifiers in
            for identifier in identifiers {
                clear(identifier)
            }
        }
    }
}
