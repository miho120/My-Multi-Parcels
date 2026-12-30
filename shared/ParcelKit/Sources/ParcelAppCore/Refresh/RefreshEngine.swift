import Foundation
import ParcelKit

/// Wynik odpytania jednego konta — z informacją o błędzie do dziennika i decyzji o ponowieniu.
public struct AccountOutcome: Sendable {
    public var accountID: String
    public var carrier: Carrier
    public var parcels: [Parcel]?
    public var errorMessage: String?
    public var needsLogin: Bool
    public var rateLimited: Bool
    public var durationMs: Int
    /// Czy `parcels` zawiera komplet paczek nadanych (osobne zapytanie mogło się nie powieść).
    public var includesSent: Bool = true
    /// Dlaczego nie udało się pobrać paczek nadanych — do dziennika; konto mimo to jest zsynchronizowane.
    public var sentErrorMessage: String?
    var incomingCheckpoint: SyncCheckpoint?
    var outgoingCheckpoint: SyncCheckpoint?
    var incomingIsPartial = false
    var sentIsPartial = false

    public var isSuccess: Bool { parcels != nil }
}

/// Wynik śledzenia jednej paczki ręcznej.
public struct ManualOutcome: Sendable {
    public var manual: ManualParcel
    public var parcel: Parcel?
    public var errorMessage: String?
    /// Zapytanie się udało (także gdy przewoźnik nie zna jeszcze numeru).
    public var completed: Bool
    /// Paczki nie dało się teraz sprawdzić, choć nic się nie zepsuło: jej jedyne źródło to strona przewoźnika,
    /// a ta jest otwierana tylko przy aplikacji na ekranie. Bez wpisu o błędzie; następna okazja ponawia próbę.
    public var deferred: Bool = false
}

public struct RefreshReport: Sendable {
    public var accounts: [AccountOutcome]
    public var manual: [ManualOutcome]
    public var startedAt: Date
    public var finishedAt: Date
}

/// An old request can still rotate credentials while the user completes a new login.
/// Retain only the revision of each login, never its credentials.
private final class LoginRevisions: @unchecked Sendable {
    private let lock = NSLock()
    private var values = [String: Int]()

    func current(_ id: String) -> Int { lock.withLock { values[id] ?? 0 } }

    func write(_ id: String, revision: Int? = nil, _ action: () -> Void) {
        lock.withLock {
            if let revision {
                guard revision == values[id] ?? 0 else { return }
            } else {
                values[id, default: 0] += 1
            }
            action()
        }
    }
}

/// Publiczne śledzenie współdzieli limit między numerami tego samego przewoźnika.
/// Obejmuje kolejkę stron, równoległe odczyty HTTP i odświeżanie z widoku paczki.
private actor PublicTrackingLimits {
    private var resumeAt: [Carrier: Date] = [:]

    func isPaused(_ carrier: Carrier, now: Date) -> Bool {
        guard let deadline = resumeAt[carrier] else { return false }
        return now < deadline
    }

    func pause(_ carrier: Carrier, now: Date) {
        resumeAt[carrier] = now.addingTimeInterval(300)
    }
}

/// Wykonuje pracę sieciową: odpytuje konta przewoźników i śledzi paczki ręczne.
public struct RefreshEngine: Sendable {
    private let revisions = LoginRevisions()
    private let publicLimits = PublicTrackingLimits()
    public var transport: HTTPTransport
    public var secretStore: SecretStore
    public var providerFor: @Sendable (Carrier) -> CarrierProvider?
    public var trackerFor: @Sendable (Carrier, String, APIKeys) -> NumberTracker?
    public var recorder: HTTPRecorder?
    public var random: RandomSource
    public var now: @Sendable () -> Date
    /// Limit czasu na jedno konto (zadania w tle mają ok. 30 s na całość).
    public var accountTimeout: TimeInterval
    /// Limit czasu na dodatkowe zapytanie o paczki nadane.
    public var sentTimeout: TimeInterval = 20

    public init(transport: HTTPTransport, secretStore: SecretStore,
                providerFor: @escaping @Sendable (Carrier) -> CarrierProvider?,
                trackerFor: @escaping @Sendable (Carrier, String, APIKeys) -> NumberTracker?,
                recorder: HTTPRecorder? = nil, random: RandomSource = SystemRandomSource(),
                now: @escaping @Sendable () -> Date = { Date() }, accountTimeout: TimeInterval = 45) {
        self.transport = transport
        self.secretStore = secretStore
        self.providerFor = providerFor
        self.trackerFor = trackerFor
        self.recorder = recorder
        self.random = random
        self.now = now
        self.accountTimeout = accountTimeout
    }

    /// Silnik z prawdziwymi dostawcami i klientami śledzenia po numerze.
    ///
    /// `browser` to przeglądarka aplikacji: z nią UPS, DHL i FedEx są śledzone przez publiczne strony przewoźników,
    /// a klucze API użytkownika zostają zapasem. Bez niej (testy, rozszerzenia) działają tylko drogi HTTP.
    public static func live(transport: HTTPTransport, secretStore: SecretStore, recorder: HTTPRecorder? = nil,
                            accountTimeout: TimeInterval = 45, browser: (any WebPageCapture)? = nil) -> RefreshEngine {
        RefreshEngine(
            transport: transport,
            secretStore: secretStore,
            providerFor: { carrier in CarrierProviders.provider(for: carrier) },
            trackerFor: { carrier, number, keys in
                NumberTrackers.tracker(for: carrier, number: number, keys: keys, browser: browser)
            },
            recorder: recorder,
            accountTimeout: accountTimeout
        )
    }

    /// Sesja HTTP i sekrety jednego konta. Zmiany sekretów (rotacja tokenów) trafiają od razu do magazynu.
    public func makeContext(accountID: String, carrier: Carrier, login: String, persist: Bool = true,
                            previousParcels: [String: Parcel] = [:]) -> ProviderContext {
        let store = secretStore
        let revisions = self.revisions
        let revision = revisions.current(accountID)
        let initial = store.secrets(for: accountID) ?? AccountSecrets()
        let box = SecretsBox(initial) { secrets in
            if persist {
                revisions.write(accountID, revision: revision) { store.save(secrets, for: accountID) }
            }
        }
        // DHL działa na ciasteczkach sesji strony; pozostałe API są czysto tokenowe.
        let session = HTTPSession(transport: transport, usesCookies: carrier == .dhl, recorder: recorder, clock: now)
        return ProviderContext(http: session, secrets: box, login: login, previousParcels: previousParcels, random: random, now: now)
    }

    public func refresh(accounts: [CarrierAccount], manual: [ManualParcel], keys: APIKeys) async -> RefreshReport {
        await refresh(accounts: accounts, manual: manual, keys: keys, plans: [:], completed: { _ in })
    }

    func refresh(accounts: [CarrierAccount], manual: [ManualParcel], keys: APIKeys,
                 plans: [String: AccountRefreshPlan],
                 completed: @escaping @Sendable (RefreshWork) async -> Void) async -> RefreshReport {
        let started = now()
        async let accountResults = fetchAccounts(accounts, plans: plans, completed: completed)
        async let manualResults = fetchManual(manual, keys: keys, completed: completed)
        let report = RefreshReport(accounts: await accountResults, manual: await manualResults, startedAt: started, finishedAt: now())
        return report
    }

    func fetchAccounts(_ accounts: [CarrierAccount], plans: [String: AccountRefreshPlan],
                       completed: @escaping @Sendable (RefreshWork) async -> Void) async -> [AccountOutcome] {
        await withTaskGroup(of: AccountOutcome.self) { group in
            for account in accounts {
                group.addTask { await fetch(account, plan: plans[account.id] ?? AccountRefreshPlan()) }
            }
            var results: [AccountOutcome] = []
            for await outcome in group {
                results.append(outcome)
                await completed(.account(outcome.accountID))
            }
            // Kolejność jak na wejściu — dziennik i testy są wtedy przewidywalne.
            return accounts.compactMap { account in results.first { $0.accountID == account.id } }
        }
    }

    public func fetch(_ account: CarrierAccount) async -> AccountOutcome {
        await fetch(account, plan: AccountRefreshPlan())
    }

    func fetch(_ account: CarrierAccount, plan: AccountRefreshPlan) async -> AccountOutcome {
        let started = now()
        let language = L10n.language.rawValue
        func outcome(parcels: [Parcel]? = nil, error: String? = nil, needsLogin: Bool = false, rateLimited: Bool = false) -> AccountOutcome {
            AccountOutcome(accountID: account.id, carrier: account.carrier, parcels: parcels, errorMessage: error,
                           needsLogin: needsLogin, rateLimited: rateLimited,
                           durationMs: Int(now().timeIntervalSince(started) * 1000))
        }
        guard let provider = providerFor(account.carrier) else {
            return outcome(error: L("Przewoźnik nie jest obsługiwany"))
        }
        guard let stored = secretStore.secrets(for: account.id), !stored.isEmpty else {
            return outcome(error: L("Brak zapisanej sesji — zaloguj się ponownie"), needsLogin: true)
        }
        let context = makeContext(accountID: account.id, carrier: account.carrier, login: account.login,
                                  previousParcels: plan.previous)
        func checkpoint(_ page: InPostPageResult?, previous: SyncCheckpoint?) -> SyncCheckpoint {
            let full = page?.isFull ?? plan.previous.isEmpty
            return SyncCheckpoint(lastFullAt: full ? started : (previous?.lastFullAt ?? started),
                                  language: language, updatedUntil: page?.updatedUntil, endpoint: page?.endpoint,
                                  historyDays: full ? 0 : (previous?.historyDays ?? 0))
        }
        do {
            let (parcels, incoming, isPartial) = try await Self.withTimeout(accountTimeout) { () -> ([Parcel], InPostPageResult?, Bool) in
                if let inpost = provider as? InPostProvider {
                    let page = try await inpost.fetchChanges(context, outgoing: false, updatedAfter: plan.incoming?.updatedUntil,
                                                            endpoint: plan.incoming?.endpoint)
                    return (page.parcels, page, !page.isFull)
                }
                if let allegro = provider as? AllegroProvider {
                    let page = try await allegro.fetchOrderPage(context)
                    return (page.parcels, nil, page.isPartial)
                }
                return (try await provider.fetchParcels(context), nil, false)
            }
            var result = outcome(parcels: parcels)
            result.incomingCheckpoint = checkpoint(incoming, previous: plan.incoming)
            result.incomingIsPartial = isPartial
            guard let sender = provider as? SentParcelsProvider else {
                // Some carriers return both directions in a single list.
                result.outgoingCheckpoint = result.incomingCheckpoint
                return result
            }
            // Paczki nadane to dodatek: ich błąd nie może zabrać z listy paczek odbieranych.
            do {
                let (sent, outgoing) = try await Self.withTimeout(min(accountTimeout, sentTimeout)) { () -> ([Parcel], InPostPageResult?) in
                    if let inpost = sender as? InPostProvider {
                        let page = try await inpost.fetchChanges(context, outgoing: true, updatedAfter: plan.outgoing?.updatedUntil,
                                                                endpoint: plan.outgoing?.endpoint)
                        return (page.parcels, page)
                    }
                    return (try await sender.fetchSentParcels(context), nil)
                }
                let marked = sent.map { parcel -> Parcel in
                    var copy = parcel
                    copy.direction = .outgoing
                    return copy
                }
                result.parcels = parcels + marked
                result.outgoingCheckpoint = checkpoint(outgoing, previous: plan.outgoing)
                result.sentIsPartial = outgoing?.isFull == false
            } catch {
                result.includesSent = false
                result.rateLimited = (error as? CarrierError) == .rateLimited || (error as? HTTPError)?.statusCode == 429
                result.sentErrorMessage = error is TimeoutError ? L("Przekroczono czas oczekiwania") : error.userMessage
            }
            result.durationMs = Int(now().timeIntervalSince(started) * 1000)
            return result
        } catch let error as CarrierError {
            switch error {
            case .needsLogin: return outcome(error: error.description, needsLogin: true)
            case .rateLimited: return outcome(error: error.description, rateLimited: true)
            default: return outcome(error: error.description)
            }
        } catch let error as HTTPError {
            let limited = error.statusCode == 429 || error.statusCode == 403
            return outcome(error: error.userMessage, rateLimited: limited)
        } catch is TimeoutError {
            return outcome(error: L("Przekroczono czas oczekiwania na odpowiedź przewoźnika"))
        } catch {
            return outcome(error: error.userMessage)
        }
    }

    func fetchManual(_ manual: [ManualParcel], keys: APIKeys,
                     completed: @escaping @Sendable (RefreshWork) async -> Void) async -> [ManualOutcome] {
        guard !manual.isEmpty else { return [] }
        let session = HTTPSession(transport: transport, recorder: recorder, clock: now)
        return await withTaskGroup(of: ManualOutcome.self) { group in
            // Najwyżej 4 zapytania naraz — publiczne endpointy śledzenia nie lubią serii.
            var iterator = manual.makeIterator()
            var running = 0
            var results: [ManualOutcome] = []
            func addNext(_ group: inout TaskGroup<ManualOutcome>) -> Bool {
                guard let item = iterator.next() else { return false }
                group.addTask { await track(item, keys: keys, session: session) }
                return true
            }
            while running < 4, addNext(&group) {
                running += 1
            }
            while let outcome = await group.next() {
                results.append(outcome)
                _ = addNext(&group)
                await completed(.manual(outcome.manual.id))
            }
            return manual.compactMap { item in results.first { $0.manual.id == item.id } }
        }
    }

    public func track(_ manual: ManualParcel, keys: APIKeys, session: HTTPSession? = nil) async -> ManualOutcome {
        guard let tracker = trackerFor(manual.carrier, manual.number, keys), tracker.isAvailable(keys: keys) else {
            return ManualOutcome(manual: manual, parcel: nil, errorMessage: nil, completed: false)
        }
        if await publicLimits.isPaused(manual.carrier, now: now()) {
            return ManualOutcome(manual: manual, parcel: nil, errorMessage: CarrierError.rateLimited.description, completed: false)
        }
        let http = session ?? HTTPSession(transport: transport, recorder: recorder, clock: now)
        do {
            let parcel = try await Self.withTimeout(accountTimeout) {
                try await tracker.track(number: manual.number, keys: keys, http: http)
            }
            // Numer zapisany przez użytkownika jest kluczem paczki — także gdy przewoźnik zwróci inną pisownię.
            // Publiczne śledzenie nie zna kierunku: wie go tylko użytkownik, który dodał numer.
            var normalized = parcel
            if var found = normalized {
                found.id = manual.id
                found.direction = manual.direction
                normalized = found
            }
            return ManualOutcome(manual: manual, parcel: normalized, errorMessage: nil, completed: true)
        } catch is TrackingDeferred {
            return ManualOutcome(manual: manual, parcel: nil, errorMessage: nil, completed: false, deferred: true)
        } catch WebCaptureError.unavailable {
            return ManualOutcome(manual: manual, parcel: nil, errorMessage: nil, completed: false, deferred: true)
        } catch is TimeoutError {
            return ManualOutcome(manual: manual, parcel: nil, errorMessage: L("Przekroczono czas oczekiwania na odpowiedź przewoźnika"),
                                 completed: false)
        } catch {
            if (error as? CarrierError) == .rateLimited || (error as? HTTPError)?.statusCode == 429 {
                await publicLimits.pause(manual.carrier, now: now())
            }
            return ManualOutcome(manual: manual, parcel: nil, errorMessage: error.userMessage, completed: false)
        }
    }

    /// Czy dla tej paczki ręcznej aplikacja potrafi sama pobierać status.
    public func canTrack(_ manual: ManualParcel, keys: APIKeys) -> Bool {
        guard let tracker = trackerFor(manual.carrier, manual.number, keys) else { return false }
        return tracker.isAvailable(keys: keys)
    }

    /// Czy śledzenie tej paczki otwiera stronę przewoźnika w przeglądarce aplikacji — trwa wtedy dłużej
    /// i działa tylko przy aplikacji na ekranie.
    public func usesBrowser(_ manual: ManualParcel, keys: APIKeys) -> Bool {
        guard let tracker = trackerFor(manual.carrier, manual.number, keys), tracker.isAvailable(keys: keys) else { return false }
        return tracker.usesBrowser
    }

    // MARK: Limit czasu

    struct TimeoutError: Error {}

    static func withTimeout<T: Sendable>(_ seconds: TimeInterval, _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(max(0.05, seconds) * 1_000_000_000))
                throw TimeoutError()
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw TimeoutError() }
            return first
        }
    }
}

// MARK: - Logowanie

/// Logowanie w toku: trzyma sesję HTTP i sekrety między krokami (prośba o kod → potwierdzenie).
public final class PendingLogin: Sendable {
    public let carrier: Carrier
    public let accountID: String
    public let profileID: String
    public let login: String
    /// Opis logowania w przeglądarce (dla InPost / GLS / Pocztex).
    public let webRequest: WebLoginRequest?
    /// Opis logowania sesją strony (dla Allegro).
    public let cookieRequest: CookieLoginRequest?
    let confirmation: AccountSecrets.ConnectionConfirmation?
    let context: ProviderContext

    init(carrier: Carrier, accountID: String, profileID: String, login: String, webRequest: WebLoginRequest?,
         cookieRequest: CookieLoginRequest? = nil, confirmation: AccountSecrets.ConnectionConfirmation?, context: ProviderContext) {
        self.carrier = carrier
        self.accountID = accountID
        self.profileID = profileID
        self.login = login
        self.webRequest = webRequest
        self.cookieRequest = cookieRequest
        self.confirmation = confirmation
        self.context = context
    }
}

extension RefreshEngine {
    /// Rozpoczyna logowanie. Dla istniejącego konta zachowuje identyfikator urządzenia z poprzedniej sesji.
    public func beginLogin(carrier: Carrier, profileID: String, login: String, existingAccountID: String? = nil,
                           confirmedNoticeVersion: Int? = nil) throws -> PendingLogin {
        guard let provider = providerFor(carrier) else {
            throw CarrierError.unsupported(L("Logowanie do \(carrier.displayName) nie jest obsługiwane"))
        }
        let existingID = existingAccountID?.nilIfBlank
        let confirmation: AccountSecrets.ConnectionConfirmation?
        if existingID == nil {
            guard confirmedNoticeVersion == CarrierConnectionNotice.version,
                  let terms = CarrierConnectionNotice.termsURL(for: carrier) else {
                throw CarrierError.loginRejected(L("Warunki korzystania"))
            }
            confirmation = .init(noticeVersion: CarrierConnectionNotice.version, confirmedAt: now(),
                                 carrier: carrier, termsURL: terms)
        } else {
            confirmation = nil
        }
        let accountID = existingID ?? UUID().uuidString
        // Sekrety trafiają do magazynu dopiero po udanym logowaniu.
        let context = makeContext(accountID: accountID, carrier: carrier, login: login, persist: false)
        let webRequest = (provider as? WebLoginProvider)?.makeWebLogin(random: random)
        let cookieRequest = (provider as? CookieLoginProvider)?.makeCookieLogin()
        return PendingLogin(carrier: carrier, accountID: accountID, profileID: profileID, login: login, webRequest: webRequest,
                            cookieRequest: cookieRequest, confirmation: confirmation, context: context)
    }

    /// Prosi przewoźnika o wysłanie kodu SMS.
    public func requestCode(_ pending: PendingLogin) async throws {
        guard let provider = providerFor(pending.carrier) as? SMSLoginProvider else {
            throw CarrierError.unsupported(L("Ten przewoźnik nie loguje kodem SMS"))
        }
        try await provider.requestCode(pending.context)
    }

    /// Potwierdza kod SMS i zapisuje sesję.
    public func confirmCode(_ code: String, _ pending: PendingLogin) async throws {
        guard let provider = providerFor(pending.carrier) as? SMSLoginProvider else {
            throw CarrierError.unsupported(L("Ten przewoźnik nie loguje kodem SMS"))
        }
        let digits = code.filter(\.isNumber)
        guard !digits.isEmpty else {
            throw CarrierError.loginRejected(L("Wpisz kod z SMS-a"))
        }
        try await provider.confirmCode(digits, pending.context)
        await persist(pending)
    }

    /// Kończy logowanie w przeglądarce. Zwraca identyfikator konta odczytany z tokenu (np. numer telefonu).
    @discardableResult
    public func completeWebLogin(_ pending: PendingLogin, callbackURL: URL) async throws -> String? {
        guard let provider = providerFor(pending.carrier) as? WebLoginProvider, let request = pending.webRequest else {
            throw CarrierError.unsupported(L("Ten przewoźnik nie loguje się przez stronę"))
        }
        let identity = try await provider.completeWebLogin(request, callbackURL: callbackURL, pending.context)
        await persist(pending)
        return identity
    }

    /// Sprawdza ciasteczko sesji odczytane z przeglądarki. Zwraca nazwę konta, gdy użytkownik jest już zalogowany
    /// (sesja jest wtedy zapisana), albo `nil`, gdy logowanie jeszcze trwa.
    public func completeCookieLogin(_ pending: PendingLogin, cookie: String, allegroBusiness: Bool = false) async throws -> String? {
        guard let provider = providerFor(pending.carrier) as? CookieLoginProvider else {
            throw CarrierError.unsupported(L("Ten serwis nie loguje się sesją strony"))
        }
        try Task.checkCancellation()
        if pending.carrier == .allegro {
            // Kontekst próby jest lokalny aż do potwierdzenia tożsamości przez Allegro.
            await pending.context.secrets.update { $0.isAllegroBusiness = allegroBusiness }
        }
        guard let identity = try await provider.completeCookieLogin(cookie: cookie, pending.context) else { return nil }
        try Task.checkCancellation()
        await persist(pending)
        return identity
    }

    private func persist(_ pending: PendingLogin) async {
        let secrets = await pending.context.secrets.value
        revisions.write(pending.accountID) { secretStore.save(secrets, for: pending.accountID) }
    }

    func replaceSession(_ id: String, with secrets: AccountSecrets) {
        revisions.write(id) { secretStore.save(secrets, for: id) }
    }

    func removeSession(_ id: String) {
        revisions.write(id) { secretStore.removeSecrets(for: id) }
    }
}
