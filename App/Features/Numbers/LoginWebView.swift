import SwiftUI
import WebKit

/// Strona logowania przewoźnika w `WKWebView`. Każde konto ma własny magazyn danych strony,
/// więc dwa numery u tego samego przewoźnika nie mieszają sesji.
/// Nawigacja do adresu zwrotnego (`callbackPrefix`) kończy logowanie — strona pod tym adresem nie jest ładowana.
struct LoginWebView: UIViewRepresentable {
    let startURL: URL
    let callbackPrefix: String
    let storeIdentifier: UUID
    let onCallback: (URL) -> Void
    let onLoading: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(callbackPrefix: callbackPrefix, onCallback: onCallback, onLoading: onLoading)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: storeIdentifier)
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.load(URLRequest(url: startURL))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        private let callbackPrefix: String
        private let onCallback: (URL) -> Void
        private let onLoading: (Bool) -> Void
        private var didFinishLogin: Bool = false

        init(callbackPrefix: String, onCallback: @escaping (URL) -> Void, onLoading: @escaping (Bool) -> Void) {
            self.callbackPrefix = callbackPrefix
            self.onCallback = onCallback
            self.onLoading = onLoading
        }

        private func handleCallback(_ url: URL) -> Bool {
            guard url.absoluteString.hasPrefix(callbackPrefix) else { return false }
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
            onLoading(true)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onLoading(false)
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
            } else if let text = info[NSURLErrorFailingURLStringErrorKey] as? String, let url = URL(string: text) {
                _ = handleCallback(url)
            }
        }
    }
}
