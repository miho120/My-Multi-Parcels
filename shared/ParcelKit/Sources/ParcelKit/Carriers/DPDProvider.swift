import Foundation

/// Paczki z konta DPD Mobile.
///
/// Logowanie: numer telefonu + kod SMS zamieniany w SSO (Keycloak) na parę tokenów. Token dostępu żyje
/// ok. 5 minut, więc jest odświeżany przed prawie każdym pobraniem; token odświeżania rotuje.
public struct DPDProvider: SMSLoginProvider, SentParcelsProvider {
    public init() {}

    public var carrier: Carrier { .dpd }

    // MARK: Stałe aplikacji DPD Mobile

    static let ssoBase = "https://dpdsso.dpd.com.pl"
    static let apiBase = "https://mobapp.dpd.com.pl"
    static let clientID = "DPDClientMDU"
    static let registrationRedirectURI = "https://dpdsso.dpd.com.pl/landing-page?messageType=activeAccount"
    static let tokenURL = ssoBase + "/auth/realms/DPD/protocol/openid-connect/token"
    static let packagesURL = apiBase + "/mdupackageservices/api/v1/packages"
    static let userAgent = "DPD Mobile"
    static let mobilePlatform = "android"
    static let mobileVersion = "2.10.2"
    /// Token dostępu żyje domyślnie 300 s; odświeżamy go 60 s przed końcem.
    static let tokenLifetime: TimeInterval = 300
    static let refreshMargin: TimeInterval = 60
    static let detailConcurrency = 5

    private static var sessionExpired: String { L("Sesja DPD wygasła — zaloguj się ponownie") }

    // MARK: Logowanie

    public func requestCode(_ context: ProviderContext) async throws {
        let phone = try Self.accountPhone(context)
        let url = try Self.endpoint("\(Self.ssoBase)/api/phone-verifications/\(FormEncoding.escape(phone))")
        let response = try await context.http.send(HTTPRequest(method: "PUT", url: url, headers: Self.baseHeaders))
        try Self.checkLoginStep(response, rejection: L("DPD nie przyjął prośby o kod SMS — sprawdź numer telefonu"))
    }

    public func confirmCode(_ code: String, _ context: ProviderContext) async throws {
        let phone = try Self.accountPhone(context)
        guard let smsCode = code.nilIfBlank else {
            throw CarrierError.loginRejected(L("Wpisz kod z SMS-a"))
        }
        guard let url = FormEncoding.url("\(Self.ssoBase)/api/users", query: [
            ("redirect_uri", Self.registrationRedirectURI),
            ("client_id", Self.clientID),
        ]) else {
            throw CarrierError.unexpectedResponse(L("niepoprawny adres żądania DPD"))
        }
        let body: JSONValue = [
            "emailRegistration": .null,
            "phoneRegistration": ["phone": .string(phone), "code": .string(smsCode)],
            "type": "PhoneBasedUserRegistrationModel",
        ]
        let registration = try await context.http.send(.json("POST", url, body: body, headers: Self.baseHeaders))
        try Self.checkLoginStep(registration, rejection: L("Niepoprawny kod SMS"))
        guard let authorizationCode = registration.jsonOrNull["code"].text else {
            throw CarrierError.unexpectedResponse(L("brak kodu autoryzacji DPD"))
        }

        let exchange = try await context.http.send(.form("POST", try Self.endpoint(Self.tokenURL), fields: [
            ("code", authorizationCode),
            ("grant_type", "authorization_code"),
            ("client_id", Self.clientID),
        ], headers: Self.baseHeaders))
        try Self.checkLoginStep(exchange, rejection: L("DPD odrzucił logowanie — poproś o nowy kod SMS"))
        try await OAuthSupport.storeTokens(try exchange.json(), in: context, defaultLifetime: Self.tokenLifetime)
    }

    /// 9-cyfrowy numer konta; bez niego nie ma jak poprosić o kod.
    private static func accountPhone(_ context: ProviderContext) throws -> String {
        let phone = PhoneNumber.normalize(context.login)
        guard PhoneNumber.isValid(phone) else {
            throw CarrierError.loginRejected(L("Niepoprawny numer telefonu"))
        }
        return phone
    }

    /// Krok logowania: 429 → `rateLimited`, inne 4xx → odmowa z podanym opisem, reszta → `HTTPError.status`.
    private static func checkLoginStep(_ response: HTTPResponse, rejection: String) throws {
        if response.status == 429 {
            throw CarrierError.rateLimited
        }
        if (400..<500).contains(response.status) {
            throw CarrierError.loginRejected(rejection)
        }
        try response.requireSuccess()
    }

    // MARK: Paczki

    public func fetchParcels(_ context: ProviderContext) async throws -> [Parcel] {
        try await fetchPackages(userContext: Self.receiverContext, context)
    }

    /// Paczki nadane z konta: ta sama lista w kontekście nadawcy.
    ///
    /// Aplikacja DPD ma zakładkę „Wysłane”; wartość `SENDER` jest odpowiednikiem znanego `RECEIVER`
    /// i nie została potwierdzona na żywym koncie — dlatego to zapytanie jest tylko dodatkiem.
    public func fetchSentParcels(_ context: ProviderContext) async throws -> [Parcel] {
        try await fetchPackages(userContext: Self.senderContext, context)
    }

    static let receiverContext = "RECEIVER"
    static let senderContext = "SENDER"

    private func fetchPackages(userContext: String, _ context: ProviderContext) async throws -> [Parcel] {
        let (response, token) = try await fetchList(userContext: userContext, context)
        let items = try response.json().list(under: ["packages", "parcelList", "shipments"])
        return try await context.fetchingDetails(items, limit: Self.detailConcurrency, parse: { json in
            userContext == Self.senderContext ? Self.sentParcel(from: json) : Self.parcel(from: json)
        }) { item in
            try await self.mergingDetail(into: item, token: token, context)
        }
    }

    /// Lista paczek odbiorcy; po 401 jedno odświeżenie tokenu i jedna ponowna próba.
    /// Zwraca też token, który zadziałał — szczegóły paczek pobieramy już nim.
    private func fetchList(userContext: String, _ context: ProviderContext) async throws -> (HTTPResponse, String) {
        let url = try Self.endpoint("\(Self.packagesURL)?userContext=\(userContext)")
        func send(token: String) async throws -> HTTPResponse {
            let body: JSONValue = ["alias": .null, "sent": .null]
            return try await context.http.send(.json("POST", url, body: body, headers: Self.parcelHeaders(token: token)))
        }
        let secrets = await context.secrets.value
        let refreshed = OAuthSupport.needsRefresh(secrets, now: context.now(), margin: Self.refreshMargin)
        if refreshed { try await refreshTokens(context, rejectedToken: nil) }
        var token = try await accessToken(context)
        var response = try await send(token: token)
        if response.status == 401 {
            guard !refreshed else { throw CarrierError.needsLogin(Self.sessionExpired) }
            try await refreshTokens(context, rejectedToken: token)
            let renewed = try await accessToken(context)
            guard renewed != token else { throw CarrierError.needsLogin(Self.sessionExpired) }
            token = renewed
            response = try await send(token: token)
            if response.status == 401 {
                throw CarrierError.needsLogin(Self.sessionExpired)
            }
        }
        if response.status == 429 {
            throw CarrierError.rateLimited
        }
        return (try response.requireSuccess(), token)
    }

    /// Limit dotyczy całego konta, a zwykły błąd szczegółów zostawia samą pozycję z listy.
    private func mergingDetail(into item: JSONValue, token: String, _ context: ProviderContext) async throws -> JSONValue? {
        guard let waybill = item["waybill"].text,
              let url = URL(string: "\(Self.packagesURL)/\(FormEncoding.escape(waybill))") else { return nil }
        let response = try await context.http.send(.get(url, headers: Self.parcelHeaders(token: token)))
        if response.status == 429 { throw CarrierError.rateLimited }
        // DPD czasem pozostawia na liście zakończoną paczkę, której szczegóły już zniknęły.
        // Zapamiętaj taki wpis tylko do zmiany listy albo kolejnej pełnej synchronizacji.
        if response.status == 404,
           response.jsonOrNull["errors"].array.contains(where: { $0["subcode"].text == "PACKAGE_NOT_FOUND" }),
           Self.parcel(from: item)?.status.isTerminal == true {
            return item
        }
        guard response.isSuccess,
              let detail = Self.detailObject(in: response.jsonOrNull, waybill: waybill),
              detail.object?.isEmpty == false else { return nil }
        return item.merging(Self.preservingSpelling(detail, listed: item))
    }

    /// Obiekt paczki z odpowiedzi szczegółów: sama odpowiedź albo obiekt zagnieżdżony pod jednym ze znanych kluczy.
    private static func detailObject(in json: JSONValue, waybill: String) -> JSONValue? {
        var candidates = json.array
        if json.object != nil {
            candidates.append(json)
            for key in ["parcel", "shipment", "package", "data", "item"] {
                let nested = json[key]
                candidates += nested.object != nil ? [nested] : nested.array
            }
        }
        if let match = candidates.first(where: { $0["waybill"].text == waybill }) {
            return match
        }
        return json.object != nil && json["waybill"].text == nil ? json : nil
    }

    // MARK: Tokeny

    private func accessToken(_ context: ProviderContext) async throws -> String {
        guard let token = await context.secrets.value.accessToken?.nilIfBlank else {
            throw CarrierError.needsLogin(Self.sessionExpired)
        }
        return token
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
            // Keycloak oczekuje tu samego formularza — bez nagłówków aplikacji.
            let response = try await context.http.send(.form("POST", try Self.endpoint(Self.tokenURL), fields: [
                ("refresh_token", refreshToken),
                ("grant_type", "refresh_token"),
                ("client_id", Self.clientID),
            ]))
            if response.status == 429 {
                throw CarrierError.rateLimited
            }
            guard response.isSuccess else {
                // Kod HTTP sam w sobie nie potwierdza odwołania sesji. Np. 403 z bramy
                // ma podlegać zwykłemu ponowieniu, bez wyłączania konta i bez SMS-a.
                if [400, 401, 403].contains(response.status),
                   let code = response.jsonOrNull["error"].text,
                   code == "invalid_grant" || code == "invalid_token" {
                    throw CarrierError.needsLogin(Self.sessionExpired)
                }
                // Odpowiedź SSO może zawierać dane sesji. Do dziennika wystarczy status.
                throw HTTPError.status(response.status, prefix: "DPD")
            }
            guard let tokens = try? response.json() else { throw HTTPError.invalidResponse }
            try await OAuthSupport.storeTokens(tokens, in: context, defaultLifetime: Self.tokenLifetime)
        }
    }

    // MARK: Żądania

    private static let baseHeaders: HTTPHeaders = [
        "Accept": "application/json",
        "User-Agent": userAgent,
    ]

    private static func parcelHeaders(token: String) -> HTTPHeaders {
        var headers = baseHeaders
        headers["Authorization"] = "Bearer \(token)"
        headers["X-Mobile-Platform"] = mobilePlatform
        headers["X-Mobile-Version"] = mobileVersion
        return headers
    }

    private static func endpoint(_ address: String) throws -> URL {
        guard let url = URL(string: address) else {
            throw CarrierError.unexpectedResponse(L("niepoprawny adres żądania DPD"))
        }
        return url
    }

    // MARK: Mapowanie

    /// Paczka nadana: odbiorca zamiast nadawcy, bez kodu odbioru (ten jest dla odbiorcy).
    static func sentParcel(from json: JSONValue) -> Parcel? {
        guard var parcel = parcel(from: json) else { return nil }
        parcel.direction = .outgoing
        parcel.pickupCode = nil
        parcel.qrCode = nil
        return parcel
    }

    static func parcel(from json: JSONValue) -> Parcel? {
        guard let waybill = json["waybill"].text else { return nil }
        let rawStatus = text(json, "main_status.status", "status")
        let status = StatusNormalizer.normalize(rawStatus, carrier: .dpd)

        var parcel = Parcel(carrier: .dpd, trackingNumber: json["display_waybill"].text ?? waybill, status: status)
        // Tożsamość paczki zawsze z `waybill` — `display_waybill` bywa sformatowany inaczej.
        parcel.id = Parcel.makeID(carrier: .dpd, number: waybill)
        parcel.rawStatus = rawStatus
        parcel.statusText = StatusNormalizer.displayText(raw: rawStatus, carrier: .dpd, status: status)
        parcel.sender = json.at("sender.name").text
        let names = ["receiver", "recipient", "delivery.receiver", "receiver_name"].compactMap { json.recipientName($0) }
        parcel.recipient = names.first
        if let name = names.first, isDamaged(name) {
            parcel.recipient = names.first { !isDamaged($0) && matchesSpelling(name, $0) } ?? name
        }
        parcel.pickupCode = text(json, "pick_up_pin", "delivery.pick_up_pin")
        parcel.courierName = json.at("delivery.courier_name").text
        parcel.courierPhone = json.courierPhone("delivery.courier_phone")
        parcel.etaFrom = json.first("delivery.planned_delivery_date", "planned_delivery_date").date

        let pointJSON = json.first("delivery.point", "delivery_point")
        let destination = pickupPoint(from: pointJSON)
        if let point = destination {
            let group = pointJSON["pudo_type_group"].text?.uppercased()
            let locker = isLocker(group: group, rawStatus: rawStatus)
            // Pole point bywa adresem osoby. Nazwiska nie wolno pokazywać jako nazwy punktu
            // (również na mapie i w powiadomieniach), gdy użytkownik ukrywa dane odbiorcy.
            let person = matchesSpelling(point.name, parcel.recipient)
            let pickup = status == .readyForPickup || rawStatus?.uppercased() == "HANDED_OVER_FOR_DELIVERY_PUDO"
            if !locker && !pickup && (group == "ADDRESS" || group == "HOME" || (group == nil && person)) {
                parcel.deliveryMethod = .door
            } else {
                parcel.pickupPoint = point
                parcel.deliveryMethod = locker ? .locker : .pickupPoint
            }
            parcel.destinationPlace = point.city
        } else if json["delivery"].object != nil {
            // Szczegóły doręczenia bez punktu odbioru — paczkę wiezie kurier pod adres.
            parcel.deliveryMethod = .door
        }

        parcel.events = json["statuses"].array.compactMap { entry -> TrackingEvent? in
            guard let code = entry["status"].text else { return nil }
            return TrackingEvent(
                date: entry["date"].date,
                code: code,
                title: StatusNormalizer.rawLabel(code, carrier: .dpd) ?? code,
                status: StatusNormalizer.normalize(code, carrier: .dpd)
            )
        }
        cleanLabels(&parcel, destinationLocation: destination?.location)
        parcel.finalize()
        return parcel
    }

    /// Odczytane wcześniej paczki, również te, których DPD nie zwraca już na liście.
    package static func normalizeStoredParcel(_ parcel: inout Parcel) {
        guard parcel.carrier == .dpd else { return }
        let code = "HANDED_OVER_TO_PUDO"
        let label = StatusNormalizer.rawLabel(code, carrier: .dpd) ?? StatusNormalizer.sourceLabel(for: .inTransit)
        if parcel.rawStatus?.uppercased() == code, parcel.status == .unknown {
            parcel.status = .inTransit
            parcel.statusText = label
        }
        for i in parcel.events.indices where parcel.events[i].code?.uppercased() == code {
            parcel.events[i].status = .inTransit
            parcel.events[i].title = label
        }
        cleanLabels(&parcel)
    }

    private static func cleanLabels(_ parcel: inout Parcel, destinationLocation: GeoPoint? = nil) {
        func name(_ value: String?) -> String? {
            guard let text = value.map(MarkupEntities.decodeLabel), !isDamaged(text) else { return nil }
            return text
        }
        let location = destinationLocation ?? parcel.pickupPoint?.location
        let destination = parcel.destinationPlace
        parcel.destinationPlace = cityName(parcel.destinationPlace, near: location)
        if var point = parcel.pickupPoint {
            point.name = matchesSpelling(point.name, parcel.recipient) ? nil : name(point.name)
            point.street = point.street.map(MarkupEntities.decodeLabel)?
                .split(separator: ",").compactMap { String($0).nilIfBlank }.joined(separator: ", ").nilIfBlank
            point.city = point.city == destination ? parcel.destinationPlace : cityName(point.city, near: location)
            if let postal = point.postalCode, postal.count == 5, postal.allSatisfy(\.isNumber) {
                point.postalCode = "\(postal.prefix(2))-\(postal.suffix(3))"
            }
            parcel.pickupPoint = point.isEmpty ? nil : point
        }
        parcel.sender = name(parcel.sender)
        parcel.recipient = name(parcel.recipient)
        parcel.courierName = name(parcel.courierName)
    }

    /// Lista i szczegóły tego samego listu przewozowego mogą różnić się kodowaniem.
    /// Podmieniamy wyłącznie uszkodzony tekst w tym samym polu. Kody i numery pozostają bez zmian.
    private static func preservingSpelling(_ detail: JSONValue, listed: JSONValue) -> JSONValue {
        guard var fields = detail.object, listed.object != nil else { return detail }
        for (key, value) in fields where !listed[key].isNull {
            if value.object != nil,
               ["delivery", "point", "delivery_point", "sender", "receiver", "recipient", "address"].contains(key) {
                fields[key] = preservingSpelling(value, listed: listed[key])
            } else if let damaged = value.text, isDamaged(damaged),
                      ["name", "city", "address", "courier_name", "receiver", "recipient", "receiver_name", "fullName",
                       "first_name", "last_name", "firstName", "lastName"].contains(key),
                      let intact = listed[key].text, !isDamaged(intact), matchesSpelling(damaged, intact) {
                fields[key] = listed[key]
            }
        }
        return .object(fields)
    }

    private static func isDamaged(_ text: String) -> Bool {
        text.contains("?") || text.contains("\u{FFFD}")
    }

    private static func matchesSpelling(_ first: String?, _ second: String?) -> Bool {
        guard let a = first.map(MarkupEntities.decodeLabel)?.lowercased(), let b = second.map(MarkupEntities.decodeLabel)?.lowercased(),
              a.count == b.count, a.contains(where: \.isLetter), b.contains(where: \.isLetter) else { return false }
        for (x, y) in zip(a, b) where x != y {
            if missingLetter(x) && y.isLetter { continue }
            if missingLetter(y) && x.isLetter { continue }
            return false
        }
        return true
    }

    private static func missingLetter(_ character: Character) -> Bool {
        character == "?" || character == "\u{FFFD}"
    }

    private static func matchesCity(_ pattern: String, _ city: String) -> Bool {
        guard pattern.count == city.count else { return false }
        for (x, y) in zip(pattern, city.lowercased()) where x != y {
            guard missingLetter(x), "ąćęłńóśźż".contains(y) else { return false }
        }
        return true
    }

    /// Gdy DPD zamieniło polską literę w nazwie miasta na „?”, wymagamy jednej zgodnej
    /// miejscowości z lokalnego słownika. Współrzędne punktu muszą pasować, jeśli je podano.
    private static func cityName(_ raw: String?, near location: GeoPoint?) -> String? {
        guard let city = raw.map(MarkupEntities.decodeLabel) else { return nil }
        guard isDamaged(city), city.filter(\.isLetter).count >= 3 else { return city }
        let pattern = city.lowercased()
        var match: String?
        for entry in PlaceResolver.index.byName.values {
            guard matchesCity(pattern, entry.name) else { continue }
            if let location, PlaceResolver.distanceKm(location, entry.location) > 30 { continue }
            guard match == nil else { return city }
            match = entry.name
        }
        return match ?? city
    }

    private static func pickupPoint(from json: JSONValue) -> PickupPoint? {
        guard json.object != nil else { return nil }
        let address = json["address"]
        var location: GeoPoint?
        if let latitude = json["latitude"].double, let longitude = json["longitude"].double {
            let candidate = GeoPoint(latitude: latitude, longitude: longitude)
            location = candidate.isValid ? candidate : nil
        }
        let point = PickupPoint(
            name: json["name"].text,
            street: address["address"].text,
            postalCode: address["postal_code"].text,
            city: address["city"].text,
            location: location
        )
        return point.isEmpty ? nil : point
    }

    /// Automat paczkowy („SP”) czy punkt partnerski — z grupy punktu albo z końcówki statusu.
    private static func isLocker(group: String?, rawStatus: String?) -> Bool {
        let group = group?.uppercased() ?? ""
        if group == "SP" || group.contains("LOCKER") || group.contains("AUTOMAT") || group.contains("APM") {
            return true
        }
        return rawStatus?.uppercased().hasSuffix("_SP") ?? false
    }

    /// Pierwszy niepusty tekst spośród podanych ścieżek.
    private static func text(_ json: JSONValue, _ paths: String...) -> String? {
        for path in paths {
            if let value = json.at(path).text {
                return value
            }
        }
        return nil
    }
}
