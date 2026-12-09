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
        case .unavailable: return "Strona przewoźnika jest sprawdzana tylko przy otwartej aplikacji"
        case .noData(let message): return message
        }
    }
}

/// Przeglądarka aplikacji widziana z pakietu.
public protocol WebPageCapture: Sendable {
    func capture(_ request: WebCaptureRequest) async throws -> WebCaptureResult
}

/// Żadne źródło nie mogło teraz odpowiedzieć, ale nic się nie zepsuło (przeglądarka działa tylko przy otwartej
/// aplikacji). Silnik pomija wtedy paczkę bez wpisu o błędzie i wraca do niej przy następnym otwarciu.
public struct TrackingDeferred: Error, Sendable, Equatable {
    public init() {}
}

/// Kilka dróg śledzenia tego samego numeru, próbowanych po kolei: wygrywa pierwsza, która zwróci paczkę.
///
/// Kolejność to priorytet: najpierw drogi bez klucza, na końcu oficjalne API z kluczem użytkownika jako zapas.
/// Błąd jednej drogi nie przerywa łańcucha; zgłaszany jest dopiero wtedy, gdy żadna nie dała paczki.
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
        throw CarrierError.unsupported("Brak dostępnej drogi śledzenia \(carrier.displayName) po numerze")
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
