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
    static let appVersion = "1.0.15"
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

    /// Po 401 odświeżamy tylko raz. Równoległy odczyt mógł już odnowić ważność tego samego tokenu.
    private func forceRefresh(_ context: ProviderContext, sent: AccountSecrets) async throws {
        try await context.secrets.singleFlight {
            let current = await context.secrets.value
            guard current.accessToken == sent.accessToken, current.refreshToken == sent.refreshToken,
                  current.expiresAt == sent.expiresAt else { return }
            try await self.refreshTokens(context)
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
        guard let url = URL(string: "\(apiBaseURL)\(path)") else {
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
        let sent = await context.secrets.value
        guard let token = sent.accessToken?.nilIfBlank else {
            throw CarrierError.needsLogin(L("Zaloguj się do Pocztex ponownie"))
        }
        let response = try await context.http.send(try Self.apiRequest(path, token: token))
        guard response.status == 401 else { return response }

        try await forceRefresh(context, sent: sent)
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

        let results = try await context.fetchingDetails(items, limit: Self.detailConcurrency, parse: {
            Self.parcel(from: $0)
        }) { item in
            try await self.withDetails(item, context)
        }
        var seen = Set<String>()
        return results.filter { seen.insert($0.id).inserted }
    }

    /// Szczegóły nałożone na wpis z listy. Paczek zarchiwizowanych nie dopytujemy — zostaje sam znacznik archiwum.
    private func withDetails(_ item: JSONValue, _ context: ProviderContext) async throws -> JSONValue? {
        guard item["archived"].bool != true, let id = Self.text(item, "id", "trackingId", "trackingID") else { return nil }
        let response = try await get("/tracking/\(FormEncoding.escape(id))/details", context)
        if response.status == 429 { throw CarrierError.rateLimited }
        guard response.isSuccess else { return nil }
        let detail = response.jsonOrNull
        guard detail.object?.isEmpty == false else { return nil }
        if let listed = item["id"].text, let detailed = detail["id"].text, listed != detailed { return nil }
        if let listed = Self.trackingNumber(item), let detailed = Self.trackingNumber(detail),
           Parcel.normalizeNumber(listed) != Parcel.normalizeNumber(detailed) { return nil }

        // Lista i szczegóły potrafią odświeżać się w różnym czasie.
        // Starszy odczyt nie powinien cofać aktywnego awiza ani przywracać starego PIN-u.
        let before = Self.normalize(Self.statusCandidates(item))
        let after = Self.normalize(Self.statusCandidates(detail))
        let listNewer = !after.isTerminal && before == .readyForPickup
            && (detail["stateDate"].date.map { $0 < (item["stateDate"].date ?? .distantPast) } ?? false)
        if listNewer, detail["archived"].bool != true, !Self.isOutgoing(detail) { return nil }
        var merged = item.merging(detail).object ?? [:]
        // Sam kod stanu w szczegółach musi zastąpić poprzedni opis z listy. Po odbiorze
        // spóźniona odpowiedź o oczekiwaniu nie może ponownie pokazać PIN-u.
        if after != .unknown, after != before {
            let source = before.isTerminal ? item : detail
            for key in ["status", "state", "stateCode", "statusName", "statusText", "statusLabel", "statusDescription", "statusCode"] {
                merged[key] = source.object?[key]
            }
        }
        if Self.isOutgoing(item) { merged["direction"] = item["direction"] }
        if Self.isOutgoing(detail) { merged["direction"] = detail["direction"] }
        if detail["archived"].bool == true { merged["archived"] = true }
        Self.mergePickup(into: &merged, first: item, last: detail)
        return .object(merged)
    }

    private static func mergePickup(into merged: inout [String: JSONValue], first: JSONValue, last: JSONValue) {
        let id = pickupID(first)
        let updatedID = pickupID(last)
        if let id, let updatedID, id != updatedID {
            // Przekierowanie do innego punktu unieważnia stary adres i kod.
            for key in ["pni", "poiData", "code", "codeType", "barcode",
                        "pickupLocation", "pickupPoint", "pickup", "pickupCode", "pickUpCode", "pickupPin", "pin",
                        "pickupAddress", "pickupLocationAddress", "pickupPointAddress", "pickupStreet", "pickupCity",
                        "pickupPostalCode", "pickupLocationName", "pickupPointName", "pickupDate"] {
                merged[key] = last.object?[key]
            }
            return
        }
        // Po płytkim połączeniu obiektów nowszy PIN może przegrać ze starszym
        // z innego pola. Zachowaj też kod z listy, gdy szczegóły podają sam adres.
        if first["pickup"].object != nil, last["pickup"].object != nil {
            merged["pickup"] = first["pickup"].merging(last["pickup"])
        }
        // Pola PIN-u i kodu kreskowego muszą pochodzić z tej samej odpowiedzi.
        let code = pickupCode(last)
        if code != nil || last["code"].text != nil || last["barcode"].text != nil {
            for key in ["code", "codeType", "barcode"] { merged[key] = last.object?[key] }
        }
        if let code { merged["pickupCode"] = .string(code) }
        // Na liście bywa nazwa lub adres, a w szczegółach tylko identyfikator punktu.
        for key in ["pickupLocation", "pickupPoint"] {
            if first[key].object != nil, last[key].object != nil {
                var location = first[key].merging(last[key]).object ?? [:]
                if first[key]["address"].object != nil, last[key]["address"].object != nil {
                    location["address"] = first[key]["address"].merging(last[key]["address"])
                }
                merged[key] = .object(location)
            } else if pointID(last[key]) != nil, first[key].object != nil, id == updatedID {
                merged[key] = first[key]
            }
        }
    }

    /// Paczka nadana z tego konta (a nie do niego adresowana) — tylko gdy pole `direction` mówi to wprost.
    static func isOutgoing(_ json: JSONValue) -> Bool {
        guard let direction = json["direction"].text?.uppercased() else { return false }
        return ["OUT", "SENT", "SENDER", "NADAN", "WYSŁAN", "WYSLAN"].contains { direction.contains($0) }
    }

    // MARK: Mapowanie

    private static func trackingNumber(_ json: JSONValue) -> String? {
        text(json, "trackingId", "trackingID", "trackingNumber", "trackingNo", "parcelNumber", "consignmentNumber", "shipmentNumber", "number")
    }

    static func parcel(from json: JSONValue) -> Parcel? {
        guard let number = trackingNumber(json) ?? json["id"].text else { return nil }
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

        if status == .readyForPickup, !parcel.isOutgoing, !parcel.archivedByCarrier {
            parcel.pickupCode = pickupCode(json)
            if let pin = parcel.pickupCode, json["codeType"].text == "1", json["code"].text == pin,
               let barcode = json["barcode"].text, barcode == "PP" + pin {
                parcel.pickupBarcode = barcode
            }
        }
        if let point = pickupPoint(json) {
            parcel.pickupPoint = point
            parcel.deliveryMethod = .pickupPoint
            parcel.destinationPlace = point.city
        } else if pickupID(json) != nil {
            // Samo ID określa sposób dostawy, ale nie wystarczy do nawigacji.
            parcel.deliveryMethod = .pickupPoint
        }
        // `pickupDate` przy paczce czekającej na odbiór to termin odbioru — o ile jest późniejszy niż awizo.
        if status == .readyForPickup, let pickupDate = json["pickupDate"].date {
            // P_PWP podaje datę włącznie, zakodowaną jako polska północ.
            let calendar = TolerantDate.warsawCalendar
            let dayOnly = json["stateCode"].text == "P_PWP" && calendar.startOfDay(for: pickupDate) == pickupDate
            let end = dayOnly ? calendar.dateInterval(of: .day, for: pickupDate)?.end : pickupDate
            if let end, end > parcel.statusChangedAt ?? .distantPast {
                parcel.pickupDeadline = end
                parcel.pickupDeadlineIsDay = dayOnly ? true : nil
            }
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

    /// Odczytujemy wyłącznie jawne pola kodu odbioru z konta. Sześciocyfrowy
    /// identyfikator punktu może wyglądać tak samo jak PIN.
    private static func pickupCode(_ json: JSONValue) -> String? {
        // Samo pole „code” jest niejednoznaczne. Typ 1 oznacza PIN odbiorcy.
        if json["codeType"].text == "1", let pin = json["code"].text,
           pin.utf8.count == 6, pin.utf8.allSatisfy({ (48...57).contains($0) }) { return pin }
        for key in ["pickupCode", "pickupCode.code", "pickupCode.pin", "pickupPin", "pickUpCode", "pickup.pin", "pickup.code",
                    "pickupLocation.pickupCode", "pickupLocation.pickupPin", "pickupPoint.pickupCode", "pickupPoint.pickupPin", "pin"] {
            guard let raw = json.at(key).text else { continue }
            let value = raw.filter { !$0.isWhitespace }
            if value.utf8.count == 6, value.utf8.allSatisfy({ (48...57).contains($0) }) { return value }
        }
        return nil
    }

    private static func pickupID(_ json: JSONValue) -> String? {
        pointID(json["pickupLocation"]) ?? pointID(json["pickupPoint"]) ?? text(json, "pni", "poiData.pni")
    }

    private static func pointID(_ value: JSONValue) -> String? {
        if let id = text(value, "id", "code") { return id }
        guard let number = value.text ?? value["name"].text, number.allSatisfy(\.isNumber) else { return nil }
        return number
    }

    /// `pickupLocation` może być identyfikatorem, napisem lub obiektem z adresem.
    private static func pickupPoint(_ json: JSONValue) -> PickupPoint? {
        func readable(_ value: JSONValue) -> String? {
            guard case .string(let label) = value, label.contains(where: \.isLetter) else { return nil }
            return label.nilIfBlank
        }
        var locations = [json["pickupLocation"], json["pickupPoint"]]
        let poi = json["poiData"]
        if poi["pni"].text == nil || poi["pni"].text == pickupID(json) {
            locations.insert(poi, at: 0)
        }
        let names = locations.flatMap { [$0["name"], $0] } + [json["pickupLocationName"], json["pickupPointName"]]
        var point = PickupPoint(name: names.compactMap(readable).first)
        let extraAddresses = [json["pickupAddress"], json["pickupLocationAddress"], json["pickupPointAddress"]]
        let addresses = locations.flatMap { [$0, $0["address"]] } + extraAddresses
        for address in addresses {
            if point.street == nil, var street = readable(address["street"]) {
                if let number = text(address, "houseNumber", "buildingNumber", "streetNumber"), !street.hasSuffix(" " + number) {
                    street += " " + number
                }
                point.street = street
            } else if point.street == nil {
                // W poiData streetNumber zawiera również nazwę ulicy.
                point.street = readable(address["streetNumber"])
            }
            point.postalCode = point.postalCode ?? text(address, "postalCode", "postCode", "zipCode")
            point.city = point.city ?? readable(address["city"])
            if point.location == nil, let latitude = address.first("latitude", "location.latitude").double,
               let longitude = address.first("longitude", "location.longitude").double {
                let coordinate = GeoPoint(latitude: latitude, longitude: longitude)
                if coordinate.isValid { point.location = coordinate }
            }
        }
        if point.street == nil {
            let lines = locations.map { $0["address"] } + extraAddresses + [json["pickupStreet"]]
            point.street = lines.compactMap(readable).first
        }
        point.city = point.city ?? readable(json["pickupCity"])
        point.postalCode = point.postalCode ?? json["pickupPostalCode"].text
        if let zip = point.postalCode, zip.utf8.count == 5, zip.utf8.allSatisfy({ (48...57).contains($0) }) {
            point.postalCode = zip.prefix(2) + "-" + zip.suffix(3)
        }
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
