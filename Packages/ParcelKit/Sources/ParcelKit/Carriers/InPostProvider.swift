import Foundation

/// Paczki z konta InPost Mobile.
///
/// Logowanie odbywa się na stronie InPost (OAuth 2 + PKCE): aplikacja otwiera adres z `makeWebLogin`,
/// przechwytuje adres zwrotny i sama wymienia kod na tokeny. Token odświeżania rotuje, więc każda
/// nowa para jest utrwalana, zanim zostanie użyta.
public struct InPostProvider: WebLoginProvider, SentParcelsProvider {
    public init() {}

    public var carrier: Carrier { .inpost }

    // MARK: Stałe aplikacji InPost Mobile

    static let apiBase = "https://api-inmobile-pl.easypack24.net"
    static let authorizeURL = "https://account.inpost-group.com/oauth2/authorize"
    static let redirectURI = "https://account.inpost-group.com/callback"
    static let tokenURL = apiBase + "/global/oauth2/token"
    static let parcelsURL = apiBase + "/v4/parcels/tracked"
    /// Paczki nadane. Aplikacja InPost podbija wersje adresów niezależnie od siebie, więc gdy znana wersja
    /// zniknie (404), próbujemy tej, którą ma dziś lista paczek odbieranych.
    static let sentURLs = [apiBase + "/v2/parcels/sent", apiBase + "/v4/parcels/sent"]
    static let clientID = "inpost-mobile"
    static let appID = "pl.inpost.inmobile"
    static let userAgent = "InPost-Mobile"
    /// Token dostępu żyje ok. 2 godzin; odświeżamy go 10 minut przed końcem.
    static let tokenLifetime: TimeInterval = 7200
    static let refreshMargin: TimeInterval = 600
    static let maxPages = 20

    private static let sessionExpired = "Sesja InPost wygasła — zaloguj się ponownie"

    // MARK: Logowanie

    public func makeWebLogin(random: RandomSource) -> WebLoginRequest {
        let pkce = PKCE(random: random, byteCount: 48)
        let state = random.urlSafeToken(byteCount: 24)
        let nonce = random.urlSafeToken(byteCount: 24)
        let query: [(String, String)] = [
            ("response_type", "code"),
            ("client_id", Self.clientID),
            ("redirect_uri", Self.redirectURI),
            ("scope", "openid"),
            ("code_challenge", pkce.challenge),
            ("code_challenge_method", "S256"),
            ("state", state),
            ("nonce", nonce),
            ("response_mode", "query"),
            ("lang", "pl-PL"),
            ("prompt", "login"),
            ("supported_markets", "PL"),
        ]
        guard let startURL = FormEncoding.url(Self.authorizeURL, query: query) else {
            preconditionFailure("Adres logowania InPost składa się ze stałych i wartości zakodowanych procentowo")
        }
        return WebLoginRequest(startURL: startURL, callbackPrefix: Self.redirectURI, state: state, pkce: pkce)
    }

    @discardableResult
    public func completeWebLogin(_ request: WebLoginRequest, callbackURL: URL,
                                 _ context: ProviderContext) async throws -> String? {
        let code = try OAuthSupport.authorizationCode(from: callbackURL, expectedState: request.state)
        let response = try await sendTokenRequest([
            ("client_id", Self.clientID),
            ("grant_type", "authorization_code"),
            ("redirect_uri", Self.redirectURI),
            ("code_verifier", request.pkce.verifier),
            ("code", code),
        ], context)
        if Self.isTokenRejection(response) {
            throw CarrierError.loginRejected("InPost odrzucił logowanie — spróbuj zalogować się ponownie")
        }
        let tokens = try Self.checked(response).json()
        try await OAuthSupport.storeTokens(tokens, in: context, defaultLifetime: Self.tokenLifetime)
        return Self.phone(fromAccessToken: tokens["access_token"].text)
    }

    /// 9-cyfrowy numer konta z claimu `phone` tokenu dostępu.
    private static func phone(fromAccessToken token: String?) -> String? {
        guard let token, let claim = JWT.claims(token)["phone"].text else { return nil }
        let phone = PhoneNumber.normalize(claim)
        return PhoneNumber.isValid(phone) ? phone : nil
    }

    // MARK: Paczki

    public func fetchParcels(_ context: ProviderContext) async throws -> [Parcel] {
        try await refreshIfNeeded(context)
        return try await fetchPages(Self.parcelsURL, context).compactMap(Self.parcel(from:))
    }

    public func fetchSentParcels(_ context: ProviderContext) async throws -> [Parcel] {
        try await refreshIfNeeded(context)
        var failure: Error = CarrierError.unexpectedResponse("brak listy paczek nadanych")
        for address in Self.sentURLs {
            do {
                return try await fetchPages(address, context).compactMap(Self.sentParcel(from:))
            } catch let error as HTTPError where error.statusCode == 404 {
                failure = error
            }
        }
        throw failure
    }

    /// Wszystkie strony listy paczek spod `base`, bez powtórzeń, w kolejności od przewoźnika.
    private func fetchPages(_ base: String, _ context: ProviderContext) async throws -> [JSONValue] {
        var order: [String] = []
        var latest: [String: JSONValue] = [:]
        var cursor: String?
        for _ in 0..<Self.maxPages {
            var address = base
            if let cursor {
                address += "?updatedAfter=" + FormEncoding.escape(cursor)
            }
            let page = try await authorizedGET(address, context).json()
            let items = page.list(under: ["parcels"])
            for item in items {
                guard let number = item["shipmentNumber"].text else { continue }
                // Kolejne strony niosą paczki zmienione później — wygrywa ostatnia wersja.
                if latest.updateValue(item, forKey: number) == nil {
                    order.append(number)
                }
            }
            guard page["more"].bool == true, !items.isEmpty,
                  let next = page["updatedUntil"].text, next != cursor else { break }
            cursor = next
        }
        return order.compactMap { latest[$0] }
    }

    /// GET z tokenem konta; po 401 jedno odświeżenie tokenu i jedna ponowna próba.
    private func authorizedGET(_ address: String, _ context: ProviderContext) async throws -> HTTPResponse {
        let url = try Self.endpoint(address)
        let token = try await accessToken(context)
        var response = try await get(url, token: token, context)
        if response.status == 401 {
            try await refreshTokens(context, rejectedToken: token)
            response = try await get(url, token: try await accessToken(context), context)
            if response.status == 401 {
                throw CarrierError.needsLogin(Self.sessionExpired)
            }
        }
        return try Self.checked(response)
    }

    private func get(_ url: URL, token: String, _ context: ProviderContext) async throws -> HTTPResponse {
        var headers = Self.baseHeaders(deviceID: await deviceID(context))
        headers["Authorization"] = "Bearer \(token)"
        return try await context.http.send(.get(url, headers: headers))
    }

    // MARK: Tokeny

    private func accessToken(_ context: ProviderContext) async throws -> String {
        guard let token = await context.secrets.value.accessToken?.nilIfBlank else {
            throw CarrierError.needsLogin(Self.sessionExpired)
        }
        return token
    }

    private func refreshIfNeeded(_ context: ProviderContext) async throws {
        let secrets = await context.secrets.value
        guard OAuthSupport.needsRefresh(secrets, now: context.now(), margin: Self.refreshMargin) else { return }
        try await refreshTokens(context, rejectedToken: nil)
    }

    /// Odświeża parę tokenów „pojedynczym lotem”.
    ///
    /// `rejectedToken` to token, który API właśnie odrzuciło (401); `nil` oznacza odświeżenie z wyprzedzeniem.
    private func refreshTokens(_ context: ProviderContext, rejectedToken: String?) async throws {
        try await context.secrets.singleFlight {
            let secrets = await context.secrets.value
            // Inne zadanie mogło odświeżyć token, zanim to doszło do głosu — wtedy nie zużywamy kolejnego.
            if let rejectedToken {
                if let current = secrets.accessToken, current != rejectedToken { return }
            } else if !OAuthSupport.needsRefresh(secrets, now: context.now(), margin: Self.refreshMargin) {
                return
            }
            guard let refreshToken = secrets.refreshToken?.nilIfBlank else {
                throw CarrierError.needsLogin(Self.sessionExpired)
            }
            let response = try await self.sendTokenRequest([
                ("client_id", Self.clientID),
                ("grant_type", "refresh_token"),
                ("refresh_token", refreshToken),
            ], context)
            if Self.isTokenRejection(response) {
                throw CarrierError.needsLogin(Self.sessionExpired)
            }
            let tokens = try Self.checked(response).json()
            try await OAuthSupport.storeTokens(tokens, in: context, defaultLifetime: Self.tokenLifetime)
        }
    }

    private func sendTokenRequest(_ fields: [(String, String)], _ context: ProviderContext) async throws -> HTTPResponse {
        let headers = Self.baseHeaders(deviceID: await deviceID(context))
        return try await context.http.send(.form("POST", try Self.endpoint(Self.tokenURL), fields: fields, headers: headers))
    }

    /// Odpowiedzi, którymi punkt tokenowy odrzuca kod albo token odświeżania.
    private static func isTokenRejection(_ response: HTTPResponse) -> Bool {
        [400, 401, 403].contains(response.status)
    }

    // MARK: Żądania

    /// Stały identyfikator urządzenia konta (`device-uid`) — tworzony raz i utrwalany.
    private func deviceID(_ context: ProviderContext) async -> String {
        if let existing = await context.secrets.value.deviceID?.nilIfBlank {
            return existing
        }
        let fresh = context.random.hexID()
        await context.secrets.update { secrets in
            if secrets.deviceID?.nilIfBlank == nil {
                secrets.deviceID = fresh
            }
        }
        return await context.secrets.value.deviceID ?? fresh
    }

    private static func baseHeaders(deviceID: String) -> HTTPHeaders {
        [
            "User-Agent": userAgent,
            "Accept": "application/json",
            "X-App-Id": appID,
            "device-uid": deviceID,
        ]
    }

    private static func endpoint(_ address: String) throws -> URL {
        guard let url = URL(string: address) else {
            throw CarrierError.unexpectedResponse("niepoprawny adres żądania InPost")
        }
        return url
    }

    /// 429 → `rateLimited`; pozostałe odpowiedzi spoza 2xx → `HTTPError.status`.
    private static func checked(_ response: HTTPResponse) throws -> HTTPResponse {
        if response.status == 429 {
            throw CarrierError.rateLimited
        }
        return try response.requireSuccess()
    }

    // MARK: Mapowanie

    static func parcel(from json: JSONValue) -> Parcel? {
        guard let number = json["shipmentNumber"].text else { return nil }
        let rawStatus = json["status"].text ?? json["statusGroup"].text
        var status = StatusNormalizer.normalize(json["status"].text, carrier: .inpost)
        if status == .unknown {
            status = StatusNormalizer.normalize(json["statusGroup"].text, carrier: .inpost)
        }

        var parcel = Parcel(carrier: .inpost, trackingNumber: number, status: status)
        parcel.rawStatus = rawStatus
        parcel.statusText = StatusNormalizer.displayText(raw: rawStatus, carrier: .inpost, status: status)
        parcel.sender = json.at("sender.name").text
        parcel.recipientPhone = json.at("receiver.phoneNumber.value").text.map(PhoneNumber.normalize)?.nilIfBlank
        parcel.pickupCode = json["openCode"].text
        parcel.qrCode = json["qrCode"].text
        parcel.storedAt = json["storedDate"].date
        parcel.pickupDeadline = json["expiryDate"].date
        parcel.sizeLabel = sizeLabel(json["parcelSize"].text)
        if status == .delivered {
            parcel.deliveredAt = json["pickUpDate"].date
        }

        let point = pickupPoint(from: json["pickUpPoint"])
        parcel.pickupPoint = point
        parcel.destinationPlace = point?.city
        if point != nil {
            parcel.deliveryMethod = .locker
        } else if json["shipmentType"].text?.lowercased() == "courier" {
            parcel.deliveryMethod = .door
        }

        parcel.events = events(from: json)
        parcel.finalize()
        return parcel
    }

    /// Paczka nadana z konta: te same pola co odbierana, plus odbiorca i kod nadania.
    static func sentParcel(from json: JSONValue) -> Parcel? {
        guard var parcel = parcel(from: json) else { return nil }
        parcel.direction = .outgoing
        parcel.recipient = json.at("receiver.name").text
        // W starszej wersji listy numer odbiorcy jest napisem, w nowszej obiektem `{prefix, value}`.
        let phone = json.at("receiver.phoneNumber.value").text ?? json.at("receiver.phoneNumber").text
        parcel.recipientPhone = phone.map(PhoneNumber.normalize)?.nilIfBlank
        // Kod odbioru należy do odbiorcy. Nadawca ma kod nadania — do skrytki, zanim paczka ruszy w drogę.
        parcel.pickupCode = json["quickSendCode"].text
        // `expiryDate` paczki nadanej to ważność etykiety, a nie termin odbioru.
        parcel.pickupDeadline = nil
        if parcel.pickupPoint == nil, let point = pickupPoint(from: json["deliveryPoint"]) {
            parcel.pickupPoint = point
            parcel.destinationPlace = point.city
            parcel.deliveryMethod = .locker
        }
        parcel.originPlace = json.at("dropOffPoint.addressDetails.city").text
        if parcel.status != .delivered {
            parcel.deliveredAt = nil
        }
        return parcel
    }

    private static func pickupPoint(from json: JSONValue) -> PickupPoint? {
        guard json.object != nil else { return nil }
        let address = json["addressDetails"]
        let street = [address["street"].text, address["buildingNumber"].text].compactMap { $0 }.joined(separator: " ")
        var location: GeoPoint?
        if let latitude = json.at("location.latitude").double, let longitude = json.at("location.longitude").double {
            let candidate = GeoPoint(latitude: latitude, longitude: longitude)
            location = candidate.isValid ? candidate : nil
        }
        let point = PickupPoint(
            name: json["name"].text,
            street: street.nilIfBlank,
            postalCode: address["postCode"].text,
            city: address["city"].text,
            hint: json["locationDescription"].text,
            location: location
        )
        return point.isEmpty ? nil : point
    }

    /// Historia z `events[]` (opisy od InPost), a gdy jej brak — z `eventLog[]` (same kody statusów).
    private static func events(from json: JSONValue) -> [TrackingEvent] {
        let log = json["eventLog"].array
        // `events[]` nie niesie kodu statusu — dobieramy go z `eventLog[]` po dacie zdarzenia.
        var codeByDate: [Date: String] = [:]
        for entry in log {
            if let date = entry["date"].date, let code = statusCode(of: entry), codeByDate[date] == nil {
                codeByDate[date] = code
            }
        }
        let described = json["events"].array.compactMap { entry -> TrackingEvent? in
            let date = entry["date"].date
            let code = statusCode(of: entry) ?? date.flatMap { codeByDate[$0] }
            guard let title = entry["eventTitle"].text ?? code.map(title(forCode:)) else { return nil }
            return event(date: date, code: code, title: title, detail: entry["eventDescription"].text)
        }
        if !described.isEmpty {
            return described
        }
        return log.compactMap { entry -> TrackingEvent? in
            guard let code = statusCode(of: entry) else { return nil }
            return event(date: entry["date"].date, code: code, title: title(forCode: code), detail: nil)
        }
    }

    private static func statusCode(of entry: JSONValue) -> String? {
        entry["name"].text ?? entry["status"].text
    }

    private static func title(forCode code: String) -> String {
        StatusNormalizer.rawLabel(code, carrier: .inpost) ?? code
    }

    private static func event(date: Date?, code: String?, title: String, detail: String?) -> TrackingEvent {
        TrackingEvent(
            date: date,
            code: code,
            title: title,
            detail: detail,
            status: code.map { StatusNormalizer.normalize($0, carrier: .inpost) }
        )
    }

    /// Gabaryt z kodu rozmiaru skrytki: D → XS, A/E/H → S, B/F/I → M, C/G/J → L.
    private static func sizeLabel(_ raw: String?) -> String? {
        switch raw?.uppercased() {
        case "D": return "XS"
        case "A", "E", "H": return "S"
        case "B", "F", "I": return "M"
        case "C", "G", "J": return "L"
        default: return nil
        }
    }
}
