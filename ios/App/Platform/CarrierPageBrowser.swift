import UIKit
import WebKit
import ParcelKit

/// Przeglądarka aplikacji do śledzenia przez publiczne strony przewoźników (UPS, DHL, FedEx).
///
/// Otwiera stronę w zwykłym `WKWebView` — z jego własnym przedstawieniem się i bez ingerencji w to, co strona
/// wysyła — i czeka, aż strona sama pobierze dane śledzenia. Wstrzyknięty skrypt (`CarrierPageHook`) tylko podgląda
/// odpowiedzi jej zapytań. Jeśli strona odmówi (blokada automatów, wyzwanie), ta droga po prostu się nie udaje
/// i paczkę sprawdza zapas: oficjalne API z kluczem użytkownika, o ile jest wpisany.
///
/// Strony są ładowane po jednej i tylko wtedy, gdy aplikacja jest na ekranie: w tle system wstrzymuje przeglądarkę.
@MainActor
final class CarrierPageBrowser: WebPageCapture {
    /// Osobny magazyn danych stron śledzenia (ciasteczka, pamięć podręczna) — nie miesza się z logowaniem do kont.
    static let dataStoreID = UUID(uuidString: "6D2B7C1E-5A0F-4B63-9C8E-3F1A2D4E5B60") ?? UUID()

    private let recorder: (any HTTPRecorder)?
    /// Koniec kolejki: następne pobranie czeka, aż poprzednie się skończy.
    private var queueTail: Task<Void, Never>?

    init(recorder: (any HTTPRecorder)?) {
        self.recorder = recorder
    }

    nonisolated func capture(_ request: WebCaptureRequest) async throws -> WebCaptureResult {
        try await enqueue(request)
    }

    private func enqueue(_ request: WebCaptureRequest) async throws -> WebCaptureResult {
        guard Self.hostWindow() != nil else { throw WebCaptureError.unavailable }
        let previous: Task<Void, Never>? = queueTail
        let job = Task { @MainActor [weak self] () throws -> WebCaptureResult in
            _ = await previous?.value
            guard let self else { throw WebCaptureError.unavailable }
            return try await self.load(request)
        }
        queueTail = Task { @MainActor in
            _ = try? await job.value
        }
        return try await withTaskCancellationHandler {
            try await job.value
        } onCancel: {
            job.cancel()
        }
    }

    private func load(_ request: WebCaptureRequest) async throws -> WebCaptureResult {
        try Task.checkCancellation()
        guard let window = Self.hostWindow() else { throw WebCaptureError.unavailable }
        let started = Date()
        let page = CarrierPageLoad(request: request)
        do {
            let result = try await page.run(in: window)
            // Udane pobranie zostawia w dzienniku szkielet danych (same nazwy pól): gdy strona zmieni kształt
            // odpowiedzi, widać to bez zaglądania w treść. Odmowa zostawia początek treści.
            let isSuccess: Bool = (200..<300).contains(result.status)
            let outline: String? = result.outline().map { "pola: \($0)" }
            record(request, started: started, status: result.status,
                   note: isSuccess ? outline : Redactor.text(String(result.text.prefix(300))))
            return result
        } catch {
            record(request, started: started, status: page.pageStatus, note: Redactor.text(error.userMessage))
            throw error
        }
    }

    /// Wpis w „Ostatnich żądaniach HTTP” — strona przewoźnika widoczna obok zwykłych zapytań aplikacji.
    private func record(_ request: WebCaptureRequest, started: Date, status: Int?, note: String?) {
        recorder?.record(HTTPLogEntry(
            date: started,
            method: "WWW",
            url: Redactor.url(request.pageURL),
            status: status,
            durationMs: Int(Date().timeIntervalSince(started) * 1000),
            note: note
        ))
    }

    /// Okno aplikacji na ekranie; `nil`, gdy aplikacja działa w tle.
    private static func hostWindow() -> UIWindow? {
        guard UIApplication.shared.applicationState != .background else { return nil }
        let scenes: [UIWindowScene] = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene: UIWindowScene? = scenes.first { $0.activationState == .foregroundActive }
            ?? scenes.first { $0.activationState == .foregroundInactive }
        guard let scene else { return nil }
        return scene.keyWindow ?? scene.windows.first
    }
}

/// Jedno otwarcie strony: przeglądarka, licznik czasu i zebrane po drodze informacje.
@MainActor
private final class CarrierPageLoad: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    /// Ile czekać na ponowienie zapytania po odmownej odpowiedzi, zanim odmowa zostanie uznana za wynik.
    private static let retryGrace: TimeInterval = 4

    private var progress: WebCaptureProgress
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<WebCaptureResult, any Error>?
    private var timeoutTask: Task<Void, Never>?
    private var graceTask: Task<Void, Never>?
    private var backgroundObserver: (any NSObjectProtocol)?

    init(request: WebCaptureRequest) {
        progress = WebCaptureProgress(request: request)
        super.init()
    }

    var pageStatus: Int? {
        progress.pageStatus
    }

    func run(in window: UIWindow) async throws -> WebCaptureResult {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<WebCaptureResult, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                self.continuation = continuation
                self.start(in: window)
            }
        } onCancel: {
            Task { @MainActor in
                self.finish(.failure(CancellationError()))
            }
        }
    }

    private func start(in window: UIWindow) {
        let request: WebCaptureRequest = progress.request
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: CarrierPageBrowser.dataStoreID)
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        let controller: WKUserContentController = configuration.userContentController
        controller.addUserScript(WKUserScript(source: CarrierPageHook.source(marker: request.responseMarker),
                                              injectionTime: .atDocumentStart, forMainFrameOnly: false))
        controller.add(WeakScriptMessageHandler(self), name: CarrierPageHook.handlerName)

        // Strona musi być w oknie, żeby przeglądarka traktowała ją jak widoczną (inaczej wstrzymuje jej skrypty).
        // Leży pod całym interfejsem aplikacji, jest przezroczysta i nie reaguje na dotyk.
        let webView = WKWebView(frame: window.bounds, configuration: configuration)
        webView.navigationDelegate = self
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true
        webView.alpha = 0.01
        // Dwa przewijane widoki z tą opcją wyłączyłyby w aplikacji powrót na górę listy po dotknięciu paska stanu.
        webView.scrollView.scrollsToTop = false
        window.insertSubview(webView, at: 0)
        self.webView = webView

        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                // W tle strona stoi w miejscu — to nie błąd, tylko „spróbuj przy następnym otwarciu”.
                self?.finish(.failure(WebCaptureError.unavailable))
            }
        }
        let timeout: TimeInterval = request.timeout
        timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(1, timeout) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.deadlineReached()
        }
        webView.load(URLRequest(url: request.pageURL))
    }

    private func deadlineReached() {
        switch progress.resultAtDeadline() {
        case .success(let result): finish(.success(result))
        case .failure(let error): finish(.failure(error))
        }
    }

    private func finish(_ result: Result<WebCaptureResult, any Error>) {
        guard let continuation else { return }
        self.continuation = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        graceTask?.cancel()
        graceTask = nil
        if let backgroundObserver {
            NotificationCenter.default.removeObserver(backgroundObserver)
        }
        backgroundObserver = nil
        if let webView {
            webView.navigationDelegate = nil
            webView.stopLoading()
            let controller: WKUserContentController = webView.configuration.userContentController
            controller.removeScriptMessageHandler(forName: CarrierPageHook.handlerName)
            controller.removeAllUserScripts()
            webView.removeFromSuperview()
        }
        webView = nil
        continuation.resume(with: result)
    }

    // MARK: Wiadomości ze strony

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == CarrierPageHook.handlerName, let body = message.body as? [String: Any],
              let url = body["url"] as? String else { return }
        switch body["kind"] as? String {
        case "request":
            progress.sawRequest(url)
        case "response":
            // Dane przyjmujemy tylko z samej strony i z ramek jej serwisu — nie z obcych (reklamy, widżety).
            let frame: WKFrameInfo = message.frameInfo
            guard frame.isMainFrame || progress.isSameSite(frameHost: frame.securityOrigin.host) else { return }
            let status: Int = (body["status"] as? NSNumber)?.intValue ?? 0
            let text: String = body["body"] as? String ?? ""
            if let result = progress.sawResponse(url: url, status: status, body: text) {
                finish(.success(result))
            } else if progress.refusal != nil {
                waitForRetry()
            }
        default:
            break
        }
    }

    /// Po odmownej odpowiedzi strona może ponowić zapytanie — chwilę na to czekamy.
    private func waitForRetry() {
        guard graceTask == nil, continuation != nil else { return }
        graceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(CarrierPageLoad.retryGrace * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.deadlineReached()
        }
    }

    // MARK: Nawigacja

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        // Tylko strony www: odnośniki do innych aplikacji (sklep, telefon, poczta) nie są otwierane.
        guard let scheme = navigationAction.request.url?.scheme?.lowercased() else { return .cancel }
        return ["http", "https", "about", "blob", "data"].contains(scheme) ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if navigationResponse.isForMainFrame, let http = navigationResponse.response as? HTTPURLResponse {
            progress.pageAnswered(status: http.statusCode)
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        pageFailed(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        pageFailed(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(.failure(WebCaptureError.noData(progress.failureMessage(L("przestała działać w trakcie ładowania")))))
    }

    private func pageFailed(_ error: Error) {
        let details = error as NSError
        // Przerwane przejście (przekierowanie w trakcie ładowania, odrzucony odnośnik) nie jest awarią strony.
        if details.domain == NSURLErrorDomain, details.code == NSURLErrorCancelled { return }
        if details.domain == "WebKitErrorDomain", details.code == 102 { return }
        finish(.failure(WebCaptureError.noData(progress.failureMessage(L("nie dała się otworzyć: \(details.localizedDescription)")))))
    }
}

/// `WKUserContentController` trzyma odbiorcę wiadomości mocną referencją — pośrednik przerywa ten cykl.
@MainActor
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: (any WKScriptMessageHandler)?

    init(_ target: any WKScriptMessageHandler) {
        self.target = target
        super.init()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}
