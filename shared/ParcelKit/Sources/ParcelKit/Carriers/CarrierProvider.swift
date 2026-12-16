import Foundation

/// Błędy zgłaszane przez dostawców przewoźników — w postaci zrozumiałej dla użytkownika.
public enum CarrierError: Error, Sendable, Equatable, CustomStringConvertible {
    /// Sesja wygasła lub została unieważniona — trzeba zalogować się ponownie.
    case needsLogin(String)
    /// Błędny kod SMS, hasło albo inna odmowa logowania.
    case loginRejected(String)
    /// Przewoźnik ogranicza liczbę żądań.
    case rateLimited
    /// Odpowiedź nie pasuje do oczekiwanego kształtu.
    case unexpectedResponse(String)
    /// Funkcja niedostępna (np. brak klucza API do śledzenia po numerze).
    case unsupported(String)

    public var description: String {
        switch self {
        case .needsLogin(let message): return message.nilIfBlank ?? L("Wymagane ponowne logowanie")
        case .loginRejected(let message): return message.nilIfBlank ?? L("Logowanie odrzucone")
        case .rateLimited: return L("Przewoźnik chwilowo ogranicza zapytania — spróbuj później")
        case .unexpectedResponse(let message): return L("Nieoczekiwana odpowiedź przewoźnika: \(message)")
        case .unsupported(let message): return message
        }
    }

    public var requiresLogin: Bool {
        if case .needsLogin = self { return true }
        return false
    }
}

extension Error {
    /// Krótki opis błędu do pokazania użytkownikowi i zapisania w dzienniku.
    public var userMessage: String {
        if let carrier = self as? CarrierError { return carrier.description }
        if let http = self as? HTTPError { return http.description }
        if self is CancellationError { return L("Przerwano") }
        return String(describing: self)
    }
}

/// Dane uwierzytelniające konta z natychmiastowym utrwalaniem zmian.
///
/// Tokeny odświeżania rotują (InPost, DPD…), więc nowa para musi trafić do Keychain,
/// zanim zostanie użyta — inaczej przerwane zadanie w tle zostawia konto bez ważnego tokenu.
public actor SecretsBox {
    public private(set) var value: AccountSecrets
    private let persist: @Sendable (AccountSecrets) async -> Void
    private var refreshTask: Task<Void, Error>?

    public init(_ value: AccountSecrets = AccountSecrets(),
                persist: @escaping @Sendable (AccountSecrets) async -> Void = { _ in }) {
        self.value = value
        self.persist = persist
    }

    public func update(_ mutate: @Sendable (inout AccountSecrets) -> Void) async {
        var copy = value
        mutate(&copy)
        guard copy != value else { return }
        value = copy
        await persist(copy)
    }

    /// Uruchamia odświeżanie tokenu „pojedynczym lotem”: równoległe wywołania czekają na to samo zadanie.
    public func singleFlight(_ operation: @escaping @Sendable () async throws -> Void) async throws {
        if let running = refreshTask {
            try await running.value
            return
        }
        let task = Task { try await operation() }
        refreshTask = task
        defer { refreshTask = nil }
        try await task.value
    }
}

/// Wszystko, czego dostawca potrzebuje do rozmowy z przewoźnikiem w imieniu jednego konta.
public struct ProviderContext: Sendable {
    public let http: HTTPSession
    public let secrets: SecretsBox
    public let random: RandomSource
    public let now: @Sendable () -> Date
    /// 9-cyfrowy numer telefonu konta (albo e-mail dla Pocztex).
    public let login: String
    /// Only records previously returned by this account. Empty on a full sync.
    public let previousParcels: [String: Parcel]

    public init(http: HTTPSession, secrets: SecretsBox, login: String, previousParcels: [String: Parcel] = [:],
                random: RandomSource = SystemRandomSource(),
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.http = http
        self.secrets = secrets
        self.login = login
        self.previousParcels = previousParcels
        self.random = random
        self.now = now
    }
}

/// Dostawca paczek z konta przewoźnika.
public protocol CarrierProvider: Sendable {
    var carrier: Carrier { get }

    /// Pobiera wszystkie paczki konta. Sam odświeża token, gdy trzeba.
    /// Rzuca `CarrierError.needsLogin`, gdy sesji nie da się odnowić.
    func fetchParcels(_ context: ProviderContext) async throws -> [Parcel]
}

/// Dostawca, który paczki nadane przez użytkownika pobiera osobnym zapytaniem.
///
/// Rozdzielenie pozwala potraktować to zapytanie jako dodatek: gdy zawiedzie, paczki odbierane z tego samego
/// konta i tak trafiają na listę. Przewoźnicy, którzy zwracają oba kierunki jedną listą, oznaczają kierunek
/// od razu w `fetchParcels`.
public protocol SentParcelsProvider: CarrierProvider {
    /// Paczki nadane z konta. Kierunek ustawia wywołujący.
    func fetchSentParcels(_ context: ProviderContext) async throws -> [Parcel]
}

/// Logowanie natywne: numer telefonu + kod SMS.
public protocol SMSLoginProvider: CarrierProvider {
    /// Prosi przewoźnika o wysłanie kodu SMS na numer konta.
    func requestCode(_ context: ProviderContext) async throws
    /// Potwierdza kod i zapisuje tokeny w `context.secrets`.
    func confirmCode(_ code: String, _ context: ProviderContext) async throws
}

/// Opis logowania w przeglądarce: adres startowy i wzorzec adresu zwrotnego do przechwycenia.
public struct WebLoginRequest: Sendable, Equatable, Codable {
    public var startURL: URL
    /// Nawigacja do adresu zaczynającego się od tego prefiksu kończy logowanie.
    public var callbackPrefix: String
    public var state: String
    public var pkce: PKCE

    public init(startURL: URL, callbackPrefix: String, state: String, pkce: PKCE) {
        self.startURL = startURL
        self.callbackPrefix = callbackPrefix
        self.state = state
        self.pkce = pkce
    }

    /// Czy dany adres jest adresem zwrotnym tego logowania.
    public func matchesCallback(_ url: URL) -> Bool {
        url.absoluteString.lowercased().hasPrefix(callbackPrefix.lowercased())
    }
}

/// Logowanie na stronie przewoźnika (OAuth 2 + PKCE): aplikacja otwiera stronę, przechwytuje adres zwrotny
/// i wymienia kod na tokeny.
public protocol WebLoginProvider: CarrierProvider {
    func makeWebLogin(random: RandomSource) -> WebLoginRequest
    /// Wymienia kod z adresu zwrotnego na tokeny i zapisuje je w `context.secrets`.
    /// Zwraca identyfikator konta odczytany z tokenu (np. numer telefonu), jeśli jest dostępny.
    @discardableResult
    func completeWebLogin(_ request: WebLoginRequest, callbackURL: URL, _ context: ProviderContext) async throws -> String?
}

/// Opis logowania sesją strony: aplikacja otwiera stronę logowania, a potem odczytuje ciasteczko sesji.
public struct CookieLoginRequest: Sendable, Equatable {
    public var startURL: URL
    public var cookieName: String
    /// Ciasteczko musi pochodzić z tej domeny albo jej poddomeny.
    public var cookieDomain: String

    public init(startURL: URL, cookieName: String, cookieDomain: String) {
        self.startURL = startURL
        self.cookieName = cookieName
        self.cookieDomain = cookieDomain
    }

    /// Czy ciasteczko o tej nazwie i domenie jest ciasteczkiem sesji tego logowania.
    public func matches(name: String, domain: String) -> Bool {
        guard name == cookieName else { return false }
        let host = domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return host == cookieDomain || host.hasSuffix("." + cookieDomain)
    }
}

/// Logowanie sesją strony (serwis bez API dla aplikacji): po zalogowaniu w przeglądarce
/// dostawca sprawdza ciasteczko sesji i zapisuje je w sekretach.
public protocol CookieLoginProvider: CarrierProvider {
    func makeCookieLogin() -> CookieLoginRequest
    /// Sprawdza ciasteczko. Zwraca nazwę konta i zapisuje sesję w `context.secrets`, gdy użytkownik jest zalogowany;
    /// `nil`, gdy jeszcze nie (ciasteczko istnieje także przed zalogowaniem).
    func completeCookieLogin(cookie: String, _ context: ProviderContext) async throws -> String?
}

/// Śledzenie pojedynczej przesyłki po numerze — dla paczek dodanych ręcznie.
public protocol NumberTracker: Sendable {
    var carrier: Carrier { get }
    /// Czy klient otwiera stronę przewoźnika w przeglądarce aplikacji (`WebPageCapture`). Takie śledzenie działa
    /// tylko przy otwartej aplikacji i trwa dłużej, więc aplikacja prowadzi je poza zwykłym odświeżaniem.
    var usesBrowser: Bool { get }
    /// Czy przy tych kluczach API śledzenie jest w ogóle możliwe.
    func isAvailable(keys: APIKeys) -> Bool
    /// Zwraca `nil`, gdy przewoźnik nie zna (jeszcze) tego numeru.
    func track(number: String, keys: APIKeys, http: HTTPSession) async throws -> Parcel?
}

extension NumberTracker {
    public var usesBrowser: Bool { false }
    public func isAvailable(keys: APIKeys) -> Bool { true }
}

/// Wspólne operacje OAuth używane przez kilku dostawców.
enum OAuthSupport {
    /// Odczytuje `code` z adresu zwrotnego i sprawdza `state`.
    static func authorizationCode(from callbackURL: URL, expectedState: String) throws -> String {
        let items = FormEncoding.queryItems(of: callbackURL)
        if let error = items["error"] {
            let description = items["error_description"] ?? error
            throw CarrierError.loginRejected(description)
        }
        if let state = items["state"], !expectedState.isEmpty, state != expectedState {
            throw CarrierError.loginRejected(L("Niezgodny parametr state — spróbuj zalogować się ponownie"))
        }
        guard let code = items["code"]?.nilIfBlank else {
            throw CarrierError.loginRejected(L("Brak kodu autoryzacji w adresie zwrotnym"))
        }
        return code
    }

    /// Zapisuje odpowiedź tokenową (`access_token`, `refresh_token`, `expires_in`…) w sekretach.
    static func storeTokens(_ json: JSONValue, in context: ProviderContext, defaultLifetime: TimeInterval) async throws {
        guard let access = json["access_token"].text else {
            throw CarrierError.unexpectedResponse(L("brak access_token"))
        }
        let refresh = json["refresh_token"].text
        let lifetime = json["expires_in"].double ?? defaultLifetime
        let refreshLifetime = json["refresh_expires_in"].double
        let now = context.now()
        let expiry = JWT.expiry(access) ?? now.addingTimeInterval(lifetime)
        await context.secrets.update { secrets in
            secrets.accessToken = access
            if let refresh {
                secrets.refreshToken = refresh
            }
            secrets.expiresAt = expiry
            if let refreshLifetime, refreshLifetime > 0 {
                secrets.refreshExpiresAt = now.addingTimeInterval(refreshLifetime)
            }
        }
    }

    /// Czy token trzeba odświeżyć (wygasa w ciągu `margin` sekund albo go nie ma).
    static func needsRefresh(_ secrets: AccountSecrets, now: Date, margin: TimeInterval) -> Bool {
        guard secrets.accessToken != nil else { return true }
        guard let expiresAt = secrets.expiresAt else { return false }
        return now.addingTimeInterval(margin) >= expiresAt
    }
}

/// Ograniczona współbieżność dla pobierania szczegółów wielu paczek.
enum Concurrency {
    static func map<Input: Sendable, Output: Sendable>(
        _ inputs: [Input], limit: Int, _ transform: @escaping @Sendable (Input) async throws -> Output
    ) async throws -> [Output] {
        guard !inputs.isEmpty else { return [] }
        return try await withThrowingTaskGroup(of: (Int, Output).self) { group in
            var results = [Output?](repeating: nil, count: inputs.count)
            var next = 0
            func addNext(_ group: inout ThrowingTaskGroup<(Int, Output), Error>) {
                guard next < inputs.count else { return }
                let index = next
                let input = inputs[index]
                next += 1
                group.addTask {
                    try Task.checkCancellation()
                    return (index, try await transform(input))
                }
            }
            for _ in 0..<min(limit, inputs.count) {
                addNext(&group)
            }
            while let (index, output) = try await group.next() {
                try Task.checkCancellation()
                results[index] = output
                addNext(&group)
            }
            return results.compactMap { $0 }
        }
    }
}
