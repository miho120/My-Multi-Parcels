import Foundation

/// Konto Pocztex (Załącznik A4).
///
/// Logowanie odbywa się na stronie Keycloak otwartej w przeglądarce aplikacji — formularza nie parsujemy.
/// Aplikacja przechwytuje przekierowanie `pocztex://auth/redirect`, a dostawca wymienia kod na tokeny.
/// Backend śledzenia bywa bardzo wolny (30 s i więcej), stąd wydłużony limit czasu wywołań API.
public struct PocztexProvider: WebLoginProvider {
    public var carrier: Carrier { .pocztex }

    public init() {}

    // MARK: Stałe

    /// Punkt autoryzacji Keycloak, realm `ppsa` (stała — stąd bezpieczne wymuszenie).
    static let authorizeEndpoint = URL(string: "https://idm.pocztex.pl/realms/ppsa/protocol/openid-connect/auth")!
    static let tokenURL = "https://idm.pocztex.pl/realms/ppsa/protocol/openid-connect/token"
    static let clientID = "mobile"
    static let redirectURI = "pocztex://auth/redirect"
    static let scope = "offline_access"

    static let apiBaseURL = "https://aplikacja.pocztex.pl/api/customer"
    static let appVersion = "1.0.12"
    static let language = "PL"
    static let apiTimeout: TimeInterval = 60
    static let refreshMargin: TimeInterval = 60
    /// Domyślny czas życia tokenu dostępu w Keycloak, gdy odpowiedź nie podaje `expires_in`.
    static let defaultTokenLifetime: TimeInterval = 300
    static let detailConcurrency = 5

    // MARK: Logowanie

    public func makeWebLogin(random: RandomSource) -> WebLoginRequest {
        let state = Hex.encode(random.bytes(8))
        let startURL = FormEncoding.url(Self.authorizeEndpoint.absoluteString, query: [
            ("client_id", Self.clientID),
            ("response_type", "code"),
            ("redirect_uri", Self.redirectURI),
            ("scope", Self.scope),
            ("state", state),
        ]) ?? Self.authorizeEndpoint
        // Klient `mobile` nie używa PKCE — pole jest wymagane przez `WebLoginRequest`, ale pozostaje nieużyte.
        return WebLoginRequest(startURL: startURL, callbackPrefix: Self.redirectURI, state: state, pkce: PKCE(random: random))
    }

    @discardableResult
    public func completeWebLogin(_ request: WebLoginRequest, callbackURL: URL, _ context: ProviderContext) async throws -> String? {
        let code = try OAuthSupport.authorizationCode(from: callbackURL, expectedState: request.state)
        let response = try await context.http.send(try Self.tokenRequest([
            ("grant_type", "authorization_code"),
            ("client_id", Self.clientID),
            ("code", code),
            ("redirect_uri", Self.redirectURI),
        ]))
        switch response.status {
        case 429:
            throw CarrierError.rateLimited
        case 400, 401, 403:
            throw CarrierError.loginRejected(L("Pocztex odrzucił logowanie (\(Self.errorCode(response))) — spróbuj ponownie"))
        default:
            try response.requireSuccess()
        }
        let json = try response.json()
        try await storeTokens(json, context)

        let claims = JWT.claims(json["access_token"].text ?? "")
        return claims["email"].text ?? claims["preferred_username"].text
    }

    // MARK: Tokeny

    private static func tokenRequest(_ fields: [(String, String)]) throws -> HTTPRequest {
        guard let url = URL(string: tokenURL) else {
            throw CarrierError.unexpectedResponse(L("nieprawidłowy adres logowania Pocztex"))
        }
        return .form("POST", url, fields: fields, headers: ["Accept": "application/json"])
    }

    private func storeTokens(_ json: JSONValue, _ context: ProviderContext) async throws {
        try await OAuthSupport.storeTokens(json, in: context, defaultLifetime: Self.defaultTokenLifetime)
        // Token „offline” nie wygasa (`refresh_expires_in` = 0) — stary termin nie może wtedy zostać w sekretach.
        if (json["refresh_expires_in"].double ?? 0) <= 0 {
            await context.secrets.update { $0.refreshExpiresAt = nil }
        }
    }

    private static func errorCode(_ response: HTTPResponse) -> String {
        response.jsonOrNull["error"].text ?? "HTTP \(response.status)"
    }

    /// Odświeża token 60 s przed wygaśnięciem — pojedynczym lotem, bo szczegóły paczek idą równolegle.
    private func refreshIfNeeded(_ context: ProviderContext) async throws {
        guard OAuthSupport.needsRefresh(await context.secrets.value, now: context.now(), margin: Self.refreshMargin) else { return }
        try await context.secrets.singleFlight {
            // Poprzedni lot mógł już odświeżyć token.
            guard OAuthSupport.needsRefresh(await context.secrets.value, now: context.now(), margin: Self.refreshMargin) else { return }
            try await self.refreshTokens(context)
        }
    }

    /// Wymusza odświeżenie po HTTP 401, chyba że inne wywołanie już wymieniło ten token.
    private func forceRefresh(_ context: ProviderContext, staleToken: String) async throws {
        for _ in 0..<2 {
            guard await context.secrets.value.accessToken == staleToken else { return }
            try await context.secrets.singleFlight {
                guard await context.secrets.value.accessToken == staleToken else { return }
                try await self.refreshTokens(context)
            }
        }
    }

    private func refreshTokens(_ context: ProviderContext) async throws {
        let secrets = await context.secrets.value
        guard let refreshToken = secrets.refreshToken?.nilIfBlank else {
            throw CarrierError.needsLogin(L("Zaloguj się do Pocztex ponownie"))
        }
        if let deadline = secrets.refreshExpiresAt, context.now() >= deadline {
            throw CarrierError.needsLogin(L("Sesja Pocztex wygasła — zaloguj się ponownie"))
        }
        let response = try await context.http.send(try Self.tokenRequest([
            ("grant_type", "refresh_token"),
            ("client_id", Self.clientID),
            ("refresh_token", refreshToken),
        ]))
        switch response.status {
        case 429:
            throw CarrierError.rateLimited
        case 400, 401, 403:
            throw CarrierError.needsLogin(L("Sesja Pocztex wygasła — zaloguj się ponownie"))
        default:
            try response.requireSuccess()
        }
        try await storeTokens(try response.json(), context)
    }

    // MARK: Wywołania API

    private static func apiRequest(_ path: String, token: String) throws -> HTTPRequest {
        guard let url = FormEncoding.url("\(apiBaseURL)\(path)", query: [("language", language)]) else {
            throw CarrierError.unexpectedResponse(L("nieprawidłowy adres Pocztex"))
        }
        let headers: HTTPHeaders = [
            "Accept": "application/json",
            "X-App-Version": appVersion,
            "Language": language,
            "Authorization": "Bearer \(token)",
        ]
        return .get(url, headers: headers, timeout: apiTimeout)
    }

    /// Wywołanie API; po HTTP 401 jedno odświeżenie tokenu i jedna ponowna próba.
    private func get(_ path: String, _ context: ProviderContext) async throws -> HTTPResponse {
        try await refreshIfNeeded(context)
        guard let token = await context.secrets.value.accessToken?.nilIfBlank else {
            throw CarrierError.needsLogin(L("Zaloguj się do Pocztex ponownie"))
        }
        let response = try await context.http.send(try Self.apiRequest(path, token: token))
        guard response.status == 401 else { return response }

        try await forceRefresh(context, staleToken: token)
        guard let fresh = await context.secrets.value.accessToken?.nilIfBlank else {
            throw CarrierError.needsLogin(L("Sesja Pocztex wygasła — zaloguj się ponownie"))
        }
        let retried = try await context.http.send(try Self.apiRequest(path, token: fresh))
        if retried.status == 401 {
            throw CarrierError.needsLogin(L("Sesja Pocztex wygasła — zaloguj się ponownie"))
        }
        return retried
    }

    private static func requireSuccess(_ response: HTTPResponse) throws {
        if response.status == 429 {
            throw CarrierError.rateLimited
        }
        try response.requireSuccess()
    }

    // MARK: Paczki

    public func fetchParcels(_ context: ProviderContext) async throws -> [Parcel] {
        let response = try await get("/tracking", context)
        try Self.requireSuccess(response)
        let json = try response.json()
        // Lista niesie też paczki nadane z konta — pole `direction` mówi, które.
        let items = json.list(under: ["packages", "items", "tracking", "data", "content"])
            .filter { $0.object != nil }

        let results = await Concurrency.map(items, limit: Self.detailConcurrency) { item -> Result<JSONValue, CarrierError> in
            do {
                return .success(try await self.withDetails(item, context))
            } catch let error as CarrierError where error.requiresLogin {
                return .failure(error)
            } catch {
                // Nieudany szczegół nie psuje całości — zostaje wpis z listy.
                return .success(item)
            }
        }
        try Task.checkCancellation()

        var seen = Set<String>()
        return try results.compactMap { result -> Parcel? in
            let merged = try result.get()
            guard let parcel = Self.parcel(from: merged), seen.insert(parcel.id).inserted else {
                return nil
            }
            return parcel
        }
    }

    /// Szczegóły nałożone na wpis z listy. Paczek zarchiwizowanych nie dopytujemy — zostaje sam znacznik archiwum.
    private func withDetails(_ item: JSONValue, _ context: ProviderContext) async throws -> JSONValue {
        guard item["archived"].bool != true, let id = Self.text(item, "id", "trackingId", "trackingID") else { return item }
        let response = try await get("/tracking/\(FormEncoding.escape(id))/details", context)
        guard response.isSuccess else { return item }
        let detail = response.jsonOrNull
        return detail.object == nil ? item : item.merging(detail)
    }

    /// Paczka nadana z tego konta (a nie do niego adresowana) — tylko gdy pole `direction` mówi to wprost.
    static func isOutgoing(_ json: JSONValue) -> Bool {
        guard let direction = json["direction"].text?.uppercased() else { return false }
        return ["OUT", "SENT", "NADAN"].contains { direction.contains($0) }
    }

    // MARK: Mapowanie

    static func parcel(from json: JSONValue) -> Parcel? {
        guard let number = text(json, "trackingId", "trackingNumber", "trackingNo", "parcelNumber", "consignmentNumber",
                                "shipmentNumber", "number", "id") else { return nil }
        let candidates = statusCandidates(json)
        let status = normalize(candidates)

        var parcel = Parcel(carrier: .pocztex, trackingNumber: number, status: status)
        parcel.rawStatus = candidates.first
        // `state` to gotowy polski opis od przewoźnika; kod (`stateCode`) tłumaczymy etykietą statusu.
        parcel.statusText = text(json, "state", "status.name", "status.label", "statusName", "statusText", "statusLabel")
            ?? StatusNormalizer.displayText(raw: candidates.first, carrier: .pocztex, status: status)
        parcel.sender = json["senderName"].text
        parcel.recipient = json.recipientName("recipientName", "recipient")
        if isOutgoing(json) {
            parcel.direction = .outgoing
        }
        parcel.statusChangedAt = json["stateDate"].date
        parcel.archivedByCarrier = json["archived"].bool == true

        if let point = pickupPoint(json["pickupLocation"]) {
            parcel.pickupPoint = point
            parcel.deliveryMethod = .pickupPoint
            parcel.destinationPlace = point.city
        }
        // `pickupDate` przy paczce czekającej na odbiór to termin odbioru — o ile jest późniejszy niż awizo.
        if status == .readyForPickup, let pickupDate = json["pickupDate"].date,
           pickupDate > parcel.statusChangedAt ?? .distantPast {
            parcel.pickupDeadline = pickupDate
        }
        parcel.codAmount = moneyText(json.first("amount", "paymentAmount"), currency: json["currency"].text)

        // API podaje historię od najstarszego zdarzenia; `finalize()` odwraca kolejność.
        parcel.events = json["history"].array.compactMap(event)
        parcel.finalize()
        return parcel
    }

    /// Kandydaci na surowy status w kolejności ważności: `status`, `state`, `stateCode`,
    /// pola obiektu `status`, a na końcu rzadsze aliasy.
    static func statusCandidates(_ json: JSONValue) -> [String] {
        var result: [String] = []
        let values = [json["status"], json["state"], json["stateCode"]]
            + ["name", "label", "description", "code"].map { json["status"][$0] }
            + ["statusName", "statusText", "statusLabel", "statusDescription", "statusCode"].map { json[$0] }
        for value in values {
            if let text = value.text, !result.contains(text) {
                result.append(text)
            }
        }
        return result
    }

    /// Pierwszy kandydat, który daje znany status (opis słowny bywa spoza tabeli, kod — w tabeli, i odwrotnie).
    static func normalize(_ candidates: [String]) -> ParcelStatus {
        candidates.lazy
            .map { StatusNormalizer.normalize($0, carrier: .pocztex) }
            .first { $0 != .unknown } ?? .unknown
    }

    static func event(_ entry: JSONValue) -> TrackingEvent? {
        let state = entry["state"].text
        let code = entry["stateCode"].text
        guard let title = state ?? code else { return nil }
        let status = normalize([state, code].compactMap { $0 })
        return TrackingEvent(date: entry["date"].date, code: code, title: title, status: status == .unknown ? nil : status)
    }

    /// `pickupLocation` bywa samym napisem albo obiektem `{name, address, street, city}`.
    static func pickupPoint(_ value: JSONValue) -> PickupPoint? {
        if value.object == nil {
            return value.text.map { PickupPoint(name: $0) }
        }
        let point = PickupPoint(
            name: value["name"].text,
            street: text(value, "street", "address", "address.street"),
            postalCode: text(value, "postalCode", "postCode", "zipCode", "address.postalCode"),
            city: text(value, "city", "address.city")
        )
        return point.isEmpty ? nil : point
    }

    /// Kwota pobrania w polskim zapisie, np. „49,99 zł”.
    static func moneyText(_ amount: JSONValue, currency: String?) -> String? {
        guard let raw = amount.text else { return nil }
        guard let value = amount.double, value.isFinite, abs(value) < 1e12 else { return raw }
        guard value > 0 else { return nil }
        let cents = Int((value * 100).rounded())
        let unit = currency.flatMap(\.nilIfBlank).map { $0.uppercased() == "PLN" ? L("zł") : $0 } ?? L("zł")
        let fraction = cents % 100
        return "\(cents / 100),\(fraction < 10 ? "0" : "")\(fraction) \(unit)"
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
