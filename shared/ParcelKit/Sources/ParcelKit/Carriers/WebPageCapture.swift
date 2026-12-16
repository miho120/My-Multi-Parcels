import Foundation

// Pobieranie danych „przez przeglądarkę”.
//
// Publiczne strony śledzenia UPS, DHL i FedEx nie wpuszczają zwykłego klienta HTTP. Aplikacja otwiera je więc
// w prawdziwej przeglądarce (WKWebView) i czyta odpowiedź, którą strona sama pobiera, żeby pokazać status.
// Pakiet zna tylko ten protokół — implementacja żyje w aplikacji, a w testach zastępuje ją atrapa.

/// Jedno pobranie przez przeglądarkę: otwórz stronę i oddaj odpowiedź zapytania, które strona wykona sama.
public struct WebCaptureRequest: Sendable, Equatable {
    /// Strona do otwarcia.
    public var pageURL: URL
    /// Fragment adresu zapytania, którego odpowiedź jest wynikiem (np. `/track/api/Track/GetStatus`).
    public var responseMarker: String
    /// Ile czekać na odpowiedź od otwarcia strony.
    public var timeout: TimeInterval

    public init(pageURL: URL, responseMarker: String, timeout: TimeInterval = 20) {
        self.pageURL = pageURL
        self.responseMarker = responseMarker
        self.timeout = timeout
    }
}

/// Odpowiedź przechwycona ze strony.
public struct WebCaptureResult: Sendable, Equatable {
    public var status: Int
    public var body: Data

    public init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }

    public var text: String {
        String(decoding: body, as: UTF8.self)
    }
}

public enum WebCaptureError: Error, Sendable, Equatable, CustomStringConvertible {
    /// Przeglądarka jest teraz niedostępna (aplikacja działa w tle) — to nie błąd, tylko „spróbuj później”.
    case unavailable
    /// Strona nie pobrała danych w wyznaczonym czasie albo nie dała się otworzyć.
    case noData(String)

    public var description: String {
        switch self {
        case .unavailable: return L("Strona przewoźnika jest sprawdzana tylko przy otwartej aplikacji")
        case .noData(let message): return message
        }
    }
}

/// Przeglądarka aplikacji widziana z pakietu.
public protocol WebPageCapture: Sendable {
    func capture(_ request: WebCaptureRequest) async throws -> WebCaptureResult
}

/// Przebieg jednego pobrania przez przeglądarkę: co strona zrobiła i co z tego wynika.
///
/// Czysta logika bez WebKit — przeglądarka aplikacji tylko przekazuje tu zdarzenia strony. Dzięki temu reguły
/// (która odpowiedź kończy czekanie, co trafia do dziennika) są testowane razem z pakietem.
public struct WebCaptureProgress: Sendable {
    public let request: WebCaptureRequest
    /// Kod HTTP, którym odpowiedziała sama strona (dokument główny).
    public private(set) var pageStatus: Int?
    /// Zapytania wykonane przez stronę: host i ścieżka, bez parametrów, w kolejności pierwszego wystąpienia.
    public private(set) var requests: [String] = []
    /// Odpowiedź odmowna (kod spoza 2xx) na zapytanie o dane — trzymana na wypadek, gdyby strona ponowiła próbę.
    public private(set) var refusal: WebCaptureResult?

    static let requestLimit = 40
    static let requestsInMessage = 12

    public init(request: WebCaptureRequest) {
        self.request = request
    }

    public mutating func pageAnswered(status: Int) {
        pageStatus = status
    }

    /// Strona wysłała zapytanie pod ten adres.
    public mutating func sawRequest(_ url: String) {
        let entry = Self.summary(of: url)
        guard !entry.isEmpty, !requests.contains(entry), requests.count < Self.requestLimit else { return }
        requests.append(entry)
    }

    /// Odpowiedź z danymi lub limitem żądań kończy czekanie. Po innym błędzie strona może ponowić zapytanie.
    public mutating func sawResponse(url: String, status: Int, body: String) -> WebCaptureResult? {
        guard url.contains(request.responseMarker) else { return nil }
        let result = WebCaptureResult(status: status, body: Data(body.utf8))
        if (200..<300).contains(status) || status == 429 {
            return result
        }
        refusal = result
        return nil
    }

    /// Wynik, gdy czekanie się skończyło: odmowa strony (z kodem i treścią do dziennika) albo opis tego, co strona
    /// zdążyła zrobić.
    public func resultAtDeadline() -> Result<WebCaptureResult, WebCaptureError> {
        if pageStatus == 429 {
            return .success(WebCaptureResult(status: 429, body: Data()))
        }
        if let refusal, refusal.status != 0 {
            return .success(refusal)
        }
        let seconds = Int(request.timeout.rounded())
        return .failure(.noData(failureMessage(L("nie pobrała danych śledzenia w \(seconds) s"))))
    }

    /// Komunikat o nieudanym pobraniu, z tym, co o stronie wiadomo — trafia do dziennika w aplikacji.
    public func failureMessage(_ reason: String) -> String {
        var details: [String] = []
        if let pageStatus {
            details.append(L("odpowiedź strony: HTTP \(pageStatus)"))
        } else {
            details.append(L("strona nie odpowiedziała"))
        }
        if refusal != nil {
            details.append(L("zapytanie o dane nie dostało odpowiedzi"))
        }
        if requests.isEmpty {
            details.append(L("strona nie wysłała żadnych zapytań"))
        } else {
            // Najpierw adresy wyglądające na zapytanie o przesyłkę — po nich widać, czego szukać po zmianie strony.
            let likely = requests.filter(Self.looksLikeTracking)
            let ordered = likely + requests.filter { !Self.looksLikeTracking($0) }
            let shown = ordered.prefix(Self.requestsInMessage).joined(separator: ", ")
            let more = ordered.count > Self.requestsInMessage ? ", …" : ""
            details.append(L("zapytania strony: \(shown)\(more)"))
        }
        let host = request.pageURL.host ?? request.pageURL.absoluteString
        return L("Strona \(host) \(reason) (\(details.joined(separator: "; ")))")
    }

    /// Czy ramka o tym hoście należy do serwisu otwartej strony (`webapis.ups.com` i `www.ups.com` — tak).
    /// Odpowiedzi zgłaszane z obcych ramek (reklamy, widżety) nie są przyjmowane jako dane śledzenia.
    public func isSameSite(frameHost: String) -> Bool {
        guard let pageHost = request.pageURL.host else { return false }
        func site(_ host: String) -> String {
            host.lowercased().split(separator: ".").suffix(2).joined(separator: ".")
        }
        let frameSite = site(frameHost)
        return !frameSite.isEmpty && frameSite == site(pageHost)
    }

    static func looksLikeTracking(_ entry: String) -> Bool {
        let path = entry.lowercased()
        return ["track", "shipment", "utapi", "status"].contains { path.contains($0) }
    }

    /// „https://webapis.ups.com/track/api/Track/GetStatus?loc=pl_PL” → „webapis.ups.com/track/api/Track/GetStatus”.
    static func summary(of url: String) -> String {
        guard let parsed = URL(string: url), let host = parsed.host, parsed.scheme?.hasPrefix("http") == true else { return "" }
        guard let bare = URL(string: "https://\(host)\(parsed.path)") else { return host }
        return String(Redactor.url(bare).dropFirst("https://".count))
    }
}

/// Żadne źródło nie mogło teraz odpowiedzieć, ale nic się nie zepsuło (przeglądarka działa tylko przy otwartej
/// aplikacji). Silnik pomija wtedy paczkę bez wpisu o błędzie i wraca do niej przy następnym otwarciu.
public struct TrackingDeferred: Error, Sendable, Equatable {
    public init() {}
}

/// Kilka dróg śledzenia tego samego numeru, próbowanych po kolei: wygrywa pierwsza, która zwróci paczkę.
///
/// Kolejność to priorytet: najpierw drogi bez klucza, na końcu oficjalne API z kluczem użytkownika jako zapas.
/// Po wyczerpaniu limitu żądań kończymy sprawdzanie u tego przewoźnika. Inne źródło może pomóc przy zwykłej awarii.
public struct FallbackNumberTracker: NumberTracker {
    public let carrier: Carrier
    let trackers: [any NumberTracker]

    public init(carrier: Carrier, trackers: [any NumberTracker]) {
        self.carrier = carrier
        self.trackers = trackers
    }

    public var usesBrowser: Bool {
        trackers.contains { $0.usesBrowser }
    }

    public func isAvailable(keys: APIKeys) -> Bool {
        trackers.contains { $0.isAvailable(keys: keys) }
    }

    public func track(number: String, keys: APIKeys, http: HTTPSession) async throws -> Parcel? {
        var failures: [any Error] = []
        var deferred = false
        var answered = false
        for tracker in trackers where tracker.isAvailable(keys: keys) {
            try Task.checkCancellation()
            do {
                if let parcel = try await tracker.track(number: number, keys: keys, http: http) {
                    return parcel
                }
                answered = true
            } catch WebCaptureError.unavailable {
                deferred = true
            } catch is TrackingDeferred {
                deferred = true
            } catch is CancellationError {
                throw CancellationError()
            } catch CarrierError.rateLimited {
                throw CarrierError.rateLimited
            } catch let error as HTTPError where error.statusCode == 429 {
                throw CarrierError.rateLimited
            } catch {
                failures.append(error)
            }
        }
        // Źródło, które mogło znać numer, jest chwilowo niedostępne: nie twierdzimy ani że paczki nie ma,
        // ani że coś się zepsuło — błędy pozostałych dróg wrócą, gdy także ono zawiedzie.
        if deferred { throw TrackingDeferred() }
        // Awaria ważniejsza niż „nie znam numeru” z innego źródła: inaczej zepsuta strona wyglądałaby jak brak paczki.
        if failures.count == 1, let only = failures.first { throw only }
        if !failures.isEmpty { throw TrackingSourcesFailed(messages: failures.map(\.userMessage)) }
        if answered { return nil }
        throw CarrierError.unsupported(L("Brak dostępnej drogi śledzenia \(carrier.displayName) po numerze"))
    }
}

/// Zawiodły wszystkie drogi śledzenia numeru — opis wymienia je po kolei, żeby dziennik pokazał każdą przyczynę.
public struct TrackingSourcesFailed: Error, Sendable, Equatable, CustomStringConvertible {
    public var messages: [String]

    public init(messages: [String]) {
        self.messages = messages
    }

    public var description: String {
        messages.joined(separator: " · ")
    }
}
