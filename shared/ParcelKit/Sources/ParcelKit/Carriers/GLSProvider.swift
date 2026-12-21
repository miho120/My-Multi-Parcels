import Foundation

/// Konto myGLS (Załącznik A5).
///
/// Logowanie odbywa się na stronie Azure AD B2C otwartej w przeglądarce aplikacji — strony logowania nie
/// parsujemy. Aplikacja przechwytuje przekierowanie `msauth://…`, a dostawca wymienia kod na tokeny
/// (z PKCE) i od razu zamienia token odświeżania na token o zakresie API.
/// Każde wywołanie API jest podpisane HMAC-SHA256 i niesie `SessionId` zarejestrowany w backendzie myGLS.
public struct GLSProvider: WebLoginProvider {
    public var carrier: Carrier { .gls }

    /// Pauza między ponowieniami żądania tokenu — w testach podmieniana, żeby nie czekać naprawdę.
    let pause: @Sendable (TimeInterval) async -> Void

    public init() {
        self.init(pause: { seconds in
            try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
        })
    }

    init(pause: @escaping @Sendable (TimeInterval) async -> Void) {
        self.pause = pause
    }

    // MARK: Stałe

    static let authBaseURL = "https://login.gls-group.net"
    static let tenant = "glsgroup.onmicrosoft.com"
    /// Punkt autoryzacji B2C (stała — stąd bezpieczne wymuszenie).
    static let authorizeEndpoint = URL(string: "https://login.gls-group.net/glsgroup.onmicrosoft.com/oauth2/v2.0/authorize")!
    static let clientID = "79ba7504-1b19-4145-8251-09e4fca2ec31"
    /// Adres zwrotny jest JUŻ zakodowany procentowo i przy wstawianiu do zapytania koduje się go ponownie.
    static let redirectURI = "msauth://pl.gls.mygls/9H%2B2MXEWxpwphWNe%2Bd%2Fxmm9CpFw%3D"
    static let callbackPrefix = "msauth://pl.gls.mygls/"
    static let signInPolicy = "B2C_1A_PL_LOCAL_PHONE_SI"
    static let resource = "https://glsgroup.onmicrosoft.com/\(clientID)/default"
    static let loginScopes = "openid offline_access \(resource)"
    static let apiScopes = "\(resource) offline_access"

    static let apiBaseURL = "https://mygls.gls-poland.com.pl/api/v1"
    static let trackingShipmentURL = "\(apiBaseURL)/mygls-tracking/tracking/shipment"
    static let sessionURL = "\(apiBaseURL)/mygls-user/user/session"
    static let apiKey = "dev_mobile_E7TW5Kd04e1xUcGvLf3TFPN8csa15oMdXCMQGqqLKs="
    static let hmacSecret = "Qhb7YyatnA60UoKGiTgdhn1fU0BvD"
    #if os(iOS)
    static let deviceType = "IOS"
    static let userAgent = "MultiParcels (iOS)"
    #else
    // Testy po stronie hosta korzystają z wariantu Androida (JNI).
    static let deviceType = "ANDROID"
    static let userAgent = "MultiParcels (Android)"
    #endif
    static let deviceName = "MyMultiParcels"

    /// Klucz w `secrets.extra`: identyfikator sesji, który backend myGLS już zna.
    static let sessionRegisteredKey = "sessionRegistered"
    private static let sessionAttemptKey = "glsSessionAttemptAt"
    private static let recoveryInterval: TimeInterval = 6 * 3600
    static let refreshMargin: TimeInterval = 60
    static let defaultTokenLifetime: TimeInterval = 3600
    static let tokenAttempts = 3
    static let pageSize = 100
    static let maxPages = 5
    static let detailConcurrency = 5

    // MARK: Logowanie

    public func makeWebLogin(random: RandomSource) -> WebLoginRequest {
        let pkce = PKCE(verifier: random.urlSafeToken(byteCount: 32))
        let state = random.urlSafeToken(byteCount: 24)
        let nonce = random.urlSafeToken(byteCount: 24)
        let startURL = FormEncoding.url(Self.authorizeEndpoint.absoluteString, query: [
            ("state", state),
            ("is_dark", "true"),
            ("p", Self.signInPolicy),
            ("prompt", "login"),
            ("response_type", "code"),
            ("ui_locales", "pl"),
            ("nonce", nonce),
            ("code_challenge_method", "S256"),
            ("scope", Self.loginScopes),
            ("code_challenge", pkce.challenge),
            // Stała jest już zakodowana; koder zapytania koduje ją drugi raz — tak ma być.
            ("redirect_uri", Self.redirectURI),
            ("client_id", Self.clientID),
        ]) ?? Self.authorizeEndpoint
        return WebLoginRequest(startURL: startURL, callbackPrefix: Self.callbackPrefix, state: state, pkce: pkce)
    }

    @discardableResult
    public func completeWebLogin(_ request: WebLoginRequest, callbackURL: URL, _ context: ProviderContext) async throws -> String? {
        let code = try OAuthSupport.authorizationCode(from: callbackURL, expectedState: request.state)

        // Zakres uprawnień jest związany z kodem. Nie zawężaj go przy wymianie kodu.
        let idTokens = try await loginTokens([
            ("grant_type", "authorization_code"),
            ("client_id", Self.clientID),
            ("redirect_uri", Self.redirectURI),
            ("code", code),
            ("code_verifier", request.pkce.verifier),
        ], context)
        guard let firstRefreshToken = idTokens["refresh_token"].text else {
            throw CarrierError.unexpectedResponse(L("brak refresh_token w odpowiedzi logowania GLS"))
        }

        // Krok 2: od razu wymiana tokenu odświeżania na token o zakresie API.
        var apiTokens = try await loginTokens(Self.refreshFields(firstRefreshToken), context)
        if apiTokens["refresh_token"].text == nil {
            apiTokens = apiTokens.merging(["refresh_token": .string(firstRefreshToken)])
        }
        try await OAuthSupport.storeTokens(apiTokens, in: context, defaultLifetime: Self.defaultTokenLifetime)
        // Jawne logowanie może dotyczyć innego użytkownika myGLS.
        await context.secrets.update {
            $0.extra[Self.sessionRegisteredKey] = nil
            $0.extra[Self.sessionAttemptKey] = nil
        }

        return Self.accountPhone(in: [idTokens["id_token"], apiTokens["id_token"], apiTokens["access_token"]])
    }

    /// Żądanie tokenu w trakcie logowania: odmowa serwera to odrzucone logowanie.
    private func loginTokens(_ fields: [(String, String)], _ context: ProviderContext) async throws -> JSONValue {
        switch try await requestTokens(fields, context) {
        case .tokens(let json):
            return json
        case .rejected(let status, let code):
            if status == 429 {
                throw CarrierError.rateLimited
            }
            throw CarrierError.loginRejected(L("GLS odrzucił logowanie (\(code ?? "HTTP \(status)")) — spróbuj ponownie"))
        }
    }

    /// Numer telefonu konta z claimów tokenu, jeśli B2C go tam umieszcza.
    static func accountPhone(in tokens: [JSONValue]) -> String? {
        let keys = ["phone", "phone_number", "phoneNumber", "signInName", "extension_PhoneNumber", "mobile", "name"]
        for token in tokens {
            guard let raw = token.text else { continue }
            let claims = JWT.claims(raw)
            for key in keys {
                if let value = claims[key].text, PhoneNumber.isValid(value) {
                    return PhoneNumber.normalize(value)
                }
            }
        }
        return nil
    }

    // MARK: Tokeny

    private static func refreshFields(_ token: String) -> [(String, String)] {
        [
            ("grant_type", "refresh_token"),
            ("client_id", clientID),
            ("redirect_uri", redirectURI),
            ("refresh_token", token),
            ("scope", apiScopes),
        ]
    }

    /// Odrzucenie przez bramę nie oznacza wygaśnięcia tokenu. Zachowaj HTTP 403
    /// dla harmonogramu ponowień, bez treści odpowiedzi i danych użytkownika.
    private static func checkAccess(_ response: HTTPResponse) throws {
        if response.status == 429 { throw CarrierError.rateLimited }
        if response.status == 403 || (response.isSuccess && isHTML(response) &&
            response.text.lowercased().contains("request forbidden by administrative rules")) {
            throw HTTPError.status(403, prefix: L("GLS odmówił dostępu. Spróbuj ponownie później."))
        }
    }

    private enum TokenOutcome: Sendable {
        case tokens(JSONValue)
        /// Ostateczna odmowa serwera (4xx z JSON-em) — ponawianie nic nie da.
        case rejected(status: Int, code: String?)
    }

    /// Żądanie do punktu tokenowego B2C. Odpowiedzi 5xx i nie-JSON to zwykle chwilowe strony bramy
    /// albo przerwy technicznej — ponawiamy do 3 razy z przerwami 2 s i 4 s.
    private func requestTokens(_ fields: [(String, String)], _ context: ProviderContext) async throws -> TokenOutcome {
        let address = "\(Self.authBaseURL)/\(Self.tenant)/oauth2/v2.0/token?p=\(FormEncoding.escape(Self.signInPolicy))"
        guard let url = URL(string: address) else {
            throw CarrierError.unexpectedResponse(L("nieprawidłowy adres logowania GLS"))
        }
        var lastError: Error = CarrierError.unexpectedResponse(L("brak odpowiedzi serwera logowania GLS"))
        for attempt in 0..<Self.tokenAttempts {
            if attempt > 0 {
                await pause(TimeInterval(2 * attempt))
            }
            try Task.checkCancellation()
            let response: HTTPResponse
            do {
                response = try await context.http.send(.form("POST", url, fields: fields,
                    headers: ["Accept": "application/json", "User-Agent": Self.userAgent]))
            } catch let error as HTTPError {
                lastError = error
                continue
            }
            let json = response.jsonOrNull
            // Tylko jednoznaczna odmowa OAuth uzasadnia ponowne logowanie po 403.
            if [400, 401, 403].contains(response.status), json["error"].text == "invalid_grant" {
                return .rejected(status: response.status, code: "invalid_grant")
            }
            try Self.checkAccess(response)
            if json.object != nil {
                if response.isSuccess {
                    return .tokens(json)
                }
                if (400..<500).contains(response.status) {
                    return .rejected(status: response.status, code: nil)
                }
            }
            let prefix = L("Nieprawidłowa odpowiedź serwera")
            lastError = response.status >= 400
                ? HTTPError.status(response.status, prefix: prefix)
                : HTTPError.invalidBody(status: response.status, prefix: prefix)
        }
        throw lastError
    }

    /// Odnowienie tokenu OAuth zachowuje rejestrację urządzenia w myGLS.
    private func refreshTokens(_ context: ProviderContext) async throws {
        guard let refreshToken = await context.secrets.value.refreshToken?.nilIfBlank else {
            throw CarrierError.needsLogin(L("Zaloguj się do GLS ponownie"))
        }
        let outcome = try await requestTokens(Self.refreshFields(refreshToken), context)
        switch outcome {
        case .tokens(let json):
            try await OAuthSupport.storeTokens(json, in: context, defaultLifetime: Self.defaultTokenLifetime)
        case .rejected(let status, let code):
            switch status {
            case 400, 401, 403:
                throw CarrierError.needsLogin(L("Sesja GLS wygasła — zaloguj się ponownie"))
            case 429:
                throw CarrierError.rateLimited
            default:
                throw HTTPError.status(status, prefix: code ?? "")
            }
        }
    }

    /// Wymusza odświeżenie po HTTP 401, chyba że inne wywołanie już wymieniło ten token.
    private func forceRefresh(_ context: ProviderContext, staleToken: String) async throws {
        try await context.secrets.singleFlight {
            guard await context.secrets.value.accessToken == staleToken else { return }
            try await self.refreshTokens(context)
        }
    }

    // MARK: Sesja

    /// Czy można od razu wołać API: token nie wygasa w ciągu minuty, a bieżąca sesja jest zarejestrowana.
    static func isReady(_ secrets: AccountSecrets, now: Date) -> Bool {
        guard !OAuthSupport.needsRefresh(secrets, now: now, margin: refreshMargin) else { return false }
        guard let sessionID = secrets.sessionID?.nilIfBlank else { return false }
        return secrets.extra[sessionRegisteredKey] == sessionID
    }

    /// Odświeża token i rejestruje sesję, jeśli trzeba — pojedynczym lotem, bo szczegóły paczek idą równolegle.
    private func prepare(_ context: ProviderContext) async throws {
        // Lot, do którego dołączyliśmy, mógł robić coś innego (wymuszone odświeżenie) — stąd ponowne sprawdzenie.
        for _ in 0..<3 {
            if Self.isReady(await context.secrets.value, now: context.now()) { return }
            try await context.secrets.singleFlight {
                try await self.prepareExclusive(context)
            }
        }
    }

    private func prepareExclusive(_ context: ProviderContext) async throws {
        if OAuthSupport.needsRefresh(await context.secrets.value, now: context.now(), margin: Self.refreshMargin) {
            try await refreshTokens(context)
        }
        let session = await sessionID(context)
        if await context.secrets.value.extra[Self.sessionRegisteredKey] != session {
            try await registerSession(session, context, mayRefresh: true)
        }
    }

    /// Identyfikator sesji konta (UUID z myślnikami); tworzony przy pierwszym użyciu.
    private func sessionID(_ context: ProviderContext) async -> String {
        if let existing = await context.secrets.value.sessionID?.nilIfBlank {
            return existing
        }
        let fresh = context.random.uuidString()
        await context.secrets.update { secrets in
            if secrets.sessionID?.nilIfBlank == nil {
                secrets.sessionID = fresh
            }
        }
        return await context.secrets.value.sessionID ?? fresh
    }

    /// Tylko przy pierwszym połączeniu konta i po utracie rejestracji po stronie GLS.
    private func registerSession(_ session: String, _ context: ProviderContext, mayRefresh: Bool) async throws {
        let secrets = await context.secrets.value
        guard let token = secrets.accessToken?.nilIfBlank else {
            throw CarrierError.needsLogin(L("Zaloguj się do GLS ponownie"))
        }
        guard let url = URL(string: Self.sessionURL) else {
            throw CarrierError.unexpectedResponse(L("nieprawidłowy adres GLS"))
        }
        let body: JSONValue = [
            "deviceName": .string(Self.deviceName),
            "deviceType": .string(Self.deviceType),
            "sessionId": .string(session),
        ]
        let request = Self.signedRequest("POST", url, body: body, token: token, sessionID: session,
                                         timestamp: context.now(), nonce: context.random.uuidString())
        let response = try await context.http.send(request)
        if response.status == 401 {
            guard mayRefresh else {
                throw CarrierError.needsLogin(L("Sesja GLS wygasła — zaloguj się ponownie"))
            }
            try await refreshTokens(context)
            return try await registerSession(session, context, mayRefresh: false)
        }
        try Self.requireSuccess(response)
        guard !Self.isHTML(response), !Self.hasError(response.jsonOrNull) else {
            throw HTTPError.invalidBody(status: response.status, prefix: L("Nieprawidłowa odpowiedź serwera"))
        }
        let timestamp = String(context.now().timeIntervalSince1970)
        await context.secrets.update {
            $0.extra[Self.sessionRegisteredKey] = session
            $0.extra[Self.sessionAttemptKey] = timestamp
        }
    }

    /// Odtworzenie tej samej rejestracji ograniczamy per konto, także po restarcie i po nieudanej odpowiedzi.
    private func recoverSession(_ session: String, _ context: ProviderContext) async throws {
        try await context.secrets.singleFlight {
            let secrets = await context.secrets.value
            guard secrets.sessionID == session else { return }
            let now = context.now().timeIntervalSince1970
            if let raw = secrets.extra[Self.sessionAttemptKey], let last = Double(raw),
               now >= last, now - last < Self.recoveryInterval {
                throw HTTPError.status(500, prefix: L("Nieprawidłowa odpowiedź serwera"))
            }
            // Zachowaj znacznik rejestracji. Kolejna synchronizacja ma najpierw sprawdzić listę.
            await context.secrets.update { $0.extra[Self.sessionAttemptKey] = String(now) }
            try await self.registerSession(session, context, mayRefresh: true)
        }
    }

    // MARK: Wywołania API

    /// Podpisane żądanie API: `METODA\nPEŁNY_URL\nznacznik_czasu\nnonce` → HMAC-SHA256 → base64.
    /// Podpisywany jest dokładnie ten adres, który trafia do transportu.
    static func signedRequest(_ method: String, _ url: URL, body: JSONValue?, token: String, sessionID: String,
                              timestamp: Date, nonce: String) -> HTTPRequest {
        let method = method.uppercased()
        let stamp = String(Int(timestamp.timeIntervalSince1970))
        let preimage = [method, url.absoluteString, stamp, nonce].joined(separator: "\n")
        var headers: HTTPHeaders = [
            "Accept": "application/json",
            "Accept-Language": "pl",
            "User-Agent": userAgent,
            "Authorization": "Bearer \(token)",
            "SessionId": sessionID,
            "X-Api-Key": apiKey,
            "X-Timestamp": stamp,
            "X-Nonce": nonce,
            "X-Signature": HMACSHA256.base64(key: hmacSecret, message: preimage),
        ]
        if body != nil { headers["Content-Type"] = "application/json" }
        return HTTPRequest(method: method, url: url, headers: headers, body: body?.serialized())
    }

    /// Utrata sesji: backend odpowiada HTTP 500 z treścią `404 page not found` (np. po zalogowaniu w aplikacji GLS).
    static func isSessionLost(_ response: HTTPResponse) -> Bool {
        response.status == 500 && response.text.trimmingCharacters(in: .whitespacesAndNewlines) == "404 page not found"
    }

    /// Wysyła żądanie z bieżącym tokenem i sesją; zwraca też to, czym je podpisano.
    private func sendSigned(_ method: String, _ url: URL, _ context: ProviderContext) async throws
        -> (response: HTTPResponse, token: String, sessionID: String) {
        let session = await sessionID(context)
        guard let token = await context.secrets.value.accessToken?.nilIfBlank else {
            throw CarrierError.needsLogin(L("Zaloguj się do GLS ponownie"))
        }
        let request = Self.signedRequest(method, url, body: nil, token: token, sessionID: session,
                                         timestamp: context.now(), nonce: context.random.uuidString())
        let response = try await context.http.send(request)
        return (response, token, session)
    }

    /// Wywołanie API z obsługą utraconej sesji (ten sam UUID, jedna ponowna próba)
    /// oraz HTTP 401 (jedno odświeżenie tokenu i jedna ponowna próba).
    private func call(_ method: String, _ address: String, _ context: ProviderContext,
                      mayRecoverSession: Bool = false) async throws -> HTTPResponse {
        guard let url = URL(string: address) else {
            throw CarrierError.unexpectedResponse(L("nieprawidłowy adres GLS"))
        }
        try await prepare(context)
        let first = try await sendSigned(method, url, context)

        if mayRecoverSession, Self.isSessionLost(first.response) {
            try await recoverSession(first.sessionID, context)
            return try await sendSigned(method, url, context).response
        }

        if first.response.status == 401 {
            try await forceRefresh(context, staleToken: first.token)
            try await prepare(context)
            let retried = try await sendSigned(method, url, context).response
            if retried.status == 401 {
                throw CarrierError.needsLogin(L("Sesja GLS wygasła — zaloguj się ponownie"))
            }
            return retried
        }
        return first.response
    }

    private static func isHTML(_ response: HTTPResponse) -> Bool {
        String(decoding: response.body.prefix(128), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<")
    }

    private static func hasError(_ json: JSONValue) -> Bool {
        let error = json["error"]
        return (!error.isNull && error != .bool(false)) || !json["errors"].array.isEmpty || json["success"] == .bool(false)
    }

    private static func requireSuccess(_ response: HTTPResponse) throws {
        try checkAccess(response)
        guard response.isSuccess else {
            throw HTTPError.status(response.status, prefix: L("Nieprawidłowa odpowiedź serwera"))
        }
    }

    // MARK: Paczki

    public func fetchParcels(_ context: ProviderContext) async throws -> [Parcel] {
        var items: [JSONValue] = []
        for page in 0..<Self.maxPages {
            let address = "\(Self.trackingShipmentURL)/paged?size=\(Self.pageSize)&page=\(page)&archive=false"
            let response = try await call("GET", address, context, mayRecoverSession: page == 0)
            try Self.requireSuccess(response)
            let json = response.jsonOrNull
            let keys = ["items", "shipments", "data", "content", "packages", "parcels"]
            let list = keys.lazy.map { json[$0] }.first {
                if case .array = $0 { return true }
                return false
            }
            // Błąd w kopercie HTTP 200 nie może odłączyć zapisanych paczek jak pusta lista.
            guard case .array(let pageItems) = list ?? json, !Self.hasError(json),
                  pageItems.allSatisfy({ Self.number($0) != nil }) else {
                throw HTTPError.invalidBody(status: response.status, prefix: L("Nieprawidłowa odpowiedź serwera"))
            }
            items.append(contentsOf: pageItems)
            guard Self.hasMorePages(json, page: page, itemCount: pageItems.count) else { break }
        }

        let results = try await context.fetchingDetails(items, limit: Self.detailConcurrency, parse: {
            Self.parcel(from: $0)
        }) { item in
            try await self.withDetails(item, context)
        }
        var seen = Set<String>()
        return results.filter { seen.insert($0.id).inserted }
    }

    /// Jedna strona zwykle wystarcza; kolejne tylko wtedy, gdy odpowiedź wprost mówi, że są.
    static func hasMorePages(_ json: JSONValue, page: Int, itemCount: Int) -> Bool {
        guard itemCount > 0 else { return false }
        if let last = json.first("last", "page.last").bool {
            return !last
        }
        if let total = json.first("totalPages", "page.totalPages").int {
            return page + 1 < total
        }
        return false
    }

    /// Szczegóły przesyłki (`trackingShipment` i pola obok niego) nałożone na wpis z listy.
    private func withDetails(_ item: JSONValue, _ context: ProviderContext) async throws -> JSONValue? {
        guard let uid = item["trackingUid"].text else { return nil }
        let response = try await call("GET", "\(Self.trackingShipmentURL)/details/\(FormEncoding.escape(uid))?archive=false", context)
        try Self.checkAccess(response)
        guard response.isSuccess else { return nil }
        let detail = response.jsonOrNull
        guard detail.object?.isEmpty == false else { return nil }
        return Self.merge(item: item, detail: detail)
    }

    static func merge(item: JSONValue, detail: JSONValue) -> JSONValue {
        guard detail.object != nil else { return item }
        var merged = item.merging(detail)
        let shipment = detail["trackingShipment"]
        if shipment.object != nil {
            merged = merged.merging(shipment)
        }
        // Lista i oba poziomy szczegółów mogą zawierać różne fragmenty historii.
        // Zwykłe nałożenie pól zastąpiłoby całą tablicę ostatnim fragmentem.
        for key in ["trackingShipmentPackages", "shipmentPackages", "packageStatuses"] {
            let entries = [shipment, detail, item].flatMap { $0[key].array }
            if !entries.isEmpty {
                merged = merged.merging([key: .array(entries)])
            }
        }
        return merged
    }

    // MARK: Mapowanie

    private static func number(_ json: JSONValue) -> String? {
        text(json, "shipmentNo", "trackingId", "trackingUid", "packageNo", "packageUid")
    }

    static func parcel(from json: JSONValue) -> Parcel? {
        guard let number = number(json) else { return nil }
        let history = events(json)
        let raw = rawStatus(json, history: history)
        let status = StatusNormalizer.normalize(raw, carrier: .gls)

        var parcel = Parcel(carrier: .gls, trackingNumber: number, status: status)
        parcel.rawStatus = raw
        parcel.statusText = StatusNormalizer.displayText(raw: raw, carrier: .gls, status: status)
        parcel.statusChangedAt = json["stateDate"].date
        parcel.pickupCode = json["pin"].text
        parcel.courierPhone = json["courierPhoneNumber"].text
        parcel.sender = text(json, "sender.shipmentName", "senderName", "sender")
        parcel.recipient = json.recipientName("receiver.shipmentName", "receiver", "receiverName",
                                              "recipient.shipmentName", "recipient", "recipientName")

        switch json["deliveryMethod"].text?.uppercased() {
        case "PUDO": parcel.deliveryMethod = .pickupPoint
        case "APM": parcel.deliveryMethod = .locker
        case "TO_DOOR": parcel.deliveryMethod = .door
        default: break
        }

        let shop = json["parcelShop"]
        if shop.object != nil {
            parcel.pickupPoint = PickupPoint(
                name: shop["shipmentName"].text,
                street: shop["street"].text,
                postalCode: shop["postalCode"].text,
                city: shop["city"].text
            )
            parcel.destinationPlace = shop["city"].text
        }

        parcel.events = history
        parcel.finalize()
        return parcel
    }

    /// `progressBarIdent` to zawsze angielski kod maszynowy; `state` bywa zlokalizowanym napisem.
    static func rawStatus(_ json: JSONValue, history: [TrackingEvent]? = nil) -> String? {
        if let raw = text(json, "progressBarIdent", "state", "status") { return raw }
        let latest = (history ?? events(json)).max { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
        return latest?.code ?? latest?.title ?? text(json["packageStatuses"][0], "state", "status", "packageStatusCode", "code")
    }

    /// Historia całej przesyłki i jej poszczególnych paczek, bez powtórzeń.
    static func events(_ json: JSONValue) -> [TrackingEvent] {
        let packages = json["trackingShipmentPackages"].array + json["shipmentPackages"].array
        let entries = packages.flatMap { $0["packageStatuses"].array } + json["packageStatuses"].array
        var events: [TrackingEvent] = []
        var indices: [Date?: [Int]] = [:]
        for entry in entries {
            let name = text(entry, "packageStatusName", "name")
            let description = text(entry, "packageStatusDescription", "description")
            let code = text(entry, "packageStatusCode", "code", "state", "status")
            guard let title = name ?? description ?? StatusNormalizer.rawLabel(code, carrier: .gls) else { continue }
            let status = [code, title].compactMap { $0 }
                .map { StatusNormalizer.normalize($0, carrier: .gls) }
                .first { $0 != .unknown }
            let event = TrackingEvent(
                date: entry.first("packageStatusDate", "date").date,
                code: code,
                title: title,
                detail: description == title ? nil : description,
                place: text(entry, "packageStatusPlace", "place"),
                status: status
            )
            if let index = indices[event.date]?.first(where: { sameScan(events[$0], event) }) {
                let existing = events[index]
                events[index].code = existing.code ?? event.code
                events[index].detail = existing.detail ?? event.detail
                events[index].place = existing.place ?? event.place
                events[index].status = existing.status ?? event.status
            } else {
                indices[event.date, default: []].append(events.count)
                events.append(event)
            }
        }
        return events
    }

    /// Przy tej samej godzinie wpis z listy może być skrótem skanu ze szczegółów.
    /// Różne miejsca, opisy lub kody to oddzielne zdarzenia, także w przesyłce wielopaczkowej.
    private static func sameScan(_ a: TrackingEvent, _ b: TrackingEvent) -> Bool {
        guard a.date != nil else { return a == b }
        func compatible(_ lhs: String?, _ rhs: String?) -> Bool {
            lhs == nil || rhs == nil || lhs == rhs
        }
        return a.title == b.title && compatible(a.code, b.code)
            && compatible(a.detail, b.detail) && compatible(a.place, b.place)
    }

    /// Pierwszy niepusty napis spośród podanych ścieżek.
    private static func text(_ json: JSONValue, _ paths: String...) -> String? {
        for path in paths {
            if let value = json.at(path).text {
                return value
            }
        }
        return nil
    }
}
