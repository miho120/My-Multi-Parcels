import Foundation

/// Paczki z konta aplikacji ORLEN Paczka.
///
/// API nie ma tokenów użytkownika: każde żądanie niesie token aplikacji (client_credentials),
/// a konto wskazuje para numer telefonu + identyfikator urządzenia aktywowany kodem SMS.
/// Wiele urządzeń na jednym numerze jest dozwolone — oficjalna aplikacja działa dalej.
public struct OrlenProvider: SMSLoginProvider {
    public init() {}

    public var carrier: Carrier { .orlen }

    // MARK: Stałe aplikacji ORLEN Paczka

    static let tokenURL = "https://login.microsoftonline.com/65ea349c-0ecd-4648-96e0-9ff6f64b0880/oauth2/v2.0/token"
    static let clientID = "113ecb3c-caa8-44b7-a45f-abdcb72011d7"
    /// Sekret aplikacji mobilnej (stała publiczna, nie dane użytkownika) — dekodowany z base64 przy użyciu.
    static let encodedClientSecret = "ZC00OFF+VXVpUnMwNmR2ZXlwMGNfX2I3bDVTV3hkcV9KZ1owU2FHag=="
    static let scope = "api://9c103a1b-25d8-4aff-bf1c-2496bc00a1bf/.default"
    static let apiBase = "https://orlenapm.azure-api.net/CustomerAPP2026/v1"
    static let appVersion = "3.7.0"
    /// Token aplikacji jest ważny w pamięci podręcznej do 60 s przed wygaśnięciem.
    static let appTokenMargin: TimeInterval = 60
    static let detailConcurrency = 5
    static let appTokenKey = "appToken"
    static let activatedKey = "activated"

    // MARK: Logowanie

    public func requestCode(_ context: ProviderContext) async throws {
        let phone = try Self.accountPhone(context)
        let deviceID = await deviceID(context)
        let body: JSONValue = [
            "phone": .string(phone),
            "deviceid": .string(deviceID),
            "versionapp": .string(Self.appVersion),
            "ostype": "android",
            "pushtoken": "",
            "appconfiguration": [["type": "languages", "value": "pl-PL"]],
            "sms": 2,
        ]
        let response = try await send("POST", "customers", body: body, context)
        try Self.checkLoginStep(response, rejection: L("ORLEN Paczka nie przyjął prośby o kod SMS — sprawdź numer telefonu"))
    }

    public func confirmCode(_ code: String, _ context: ProviderContext) async throws {
        let phone = try Self.accountPhone(context)
        guard let smsCode = code.nilIfBlank else {
            throw CarrierError.loginRejected(L("Wpisz kod z SMS-a"))
        }
        guard let deviceID = await context.secrets.value.deviceID?.nilIfBlank else {
            throw CarrierError.loginRejected(L("Najpierw poproś o kod SMS"))
        }
        let body: JSONValue = ["validationtoken": .string(smsCode), "versionapp": .string(Self.appVersion)]
        let response = try await send("PATCH", Self.customerPath(phone: phone, deviceID: deviceID), body: body, context)
        try Self.checkLoginStep(response, rejection: L("Niepoprawny kod SMS"))
        await context.secrets.update { secrets in
            secrets.extra[Self.activatedKey] = "1"
        }
    }

    /// 9-cyfrowy numer konta; bez niego nie ma jak poprosić o kod.
    private static func accountPhone(_ context: ProviderContext) throws -> String {
        let phone = PhoneNumber.normalize(context.login)
        guard PhoneNumber.isValid(phone) else {
            throw CarrierError.loginRejected(L("Niepoprawny numer telefonu"))
        }
        return phone
    }

    /// Identyfikator urządzenia konta — tworzony raz, przy pierwszej prośbie o kod, i utrwalany.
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
        guard let deviceID = await context.secrets.value.deviceID?.nilIfBlank else {
            throw CarrierError.needsLogin(L("Zaloguj się do ORLEN Paczka kodem SMS"))
        }
        let phone = PhoneNumber.normalize(context.login)
        let shipmentsPath = Self.customerPath(phone: phone, deviceID: deviceID) + "/shipments"
        let response = try await send("GET", shipmentsPath, context)
        if response.status == 401 || response.status == 403 {
            throw CarrierError.needsLogin(L("Sesja ORLEN Paczka wygasła — zaloguj się ponownie"))
        }
        if response.status == 429 {
            throw CarrierError.rateLimited
        }
        // Jedna lista niesie paczki jadące do tego numeru i nadane z niego — kierunek rozstrzyga telefon odbiorcy.
        let items = try response.requireSuccess().json()
            .deepList(under: ["data", "shipments", "items"])

        return try await context.fetchingDetails(items, limit: Self.detailConcurrency, parse: {
            Self.parcel(from: $0, accountPhone: phone)
        }) { item in
            try await self.mergingDetail(into: item, shipmentsPath: shipmentsPath, context)
        }
    }

    /// Paczka jedzie do tego numeru (albo nie wiadomo do kogo — wtedy też traktujemy ją jak odbieraną).
    static func isAddressed(_ item: JSONValue, to phone: String) -> Bool {
        guard let receiver = item.at("receiver.phone").text else { return true }
        return PhoneNumber.normalize(receiver) == phone
    }

    /// Dociąga historię paczki: lista zostawia `events` puste, ma je dopiero odpowiedź szczegółów.
    /// Paczek z archiwum nie odpytujemy, a nieudane pobranie zostawia pozycję z listy.
    private func mergingDetail(into item: JSONValue, shipmentsPath: String,
                               _ context: ProviderContext) async throws -> JSONValue? {
        guard item["archiveshipment"].bool != true, let id = item["id"].int else { return nil }
        let response = try await send("GET", "\(shipmentsPath)/\(id)", context)
        if response.status == 429 { throw CarrierError.rateLimited }
        guard response.isSuccess,
              let detail = Self.shipmentObject(in: response.jsonOrNull),
              detail["barcode"].text == item["barcode"].text else { return nil }
        return item.merging(detail)
    }

    /// Obiekt przesyłki z odpowiedzi szczegółów: zwykle jednoelementowa lista w zagnieżdżonym `data`,
    /// czasem sam obiekt.
    private static func shipmentObject(in json: JSONValue) -> JSONValue? {
        var current = json
        for _ in 0...4 {
            if case .array(let items) = current {
                return items.first { $0.object != nil }
            }
            if !current["barcode"].isNull || !current["events"].isNull {
                return current
            }
            current = current.first("data", "shipments", "items")
        }
        return nil
    }

    // MARK: Token aplikacji

    /// Token aplikacji z pamięci podręcznej albo świeżo pobrany („pojedynczym lotem”).
    ///
    /// `rejectedToken` to token, który API właśnie odrzuciło (401) — wymusza pobranie nowego.
    private func appToken(_ context: ProviderContext, rejectedToken: String? = nil) async throws -> String {
        if rejectedToken == nil, let cached = Self.cachedAppToken(await context.secrets.value, now: context.now()) {
            return cached
        }
        try await context.secrets.singleFlight {
            // Inne zadanie mogło pobrać token, zanim to doszło do głosu.
            if let cached = Self.cachedAppToken(await context.secrets.value, now: context.now()), cached != rejectedToken {
                return
            }
            let fresh = try await Self.requestAppToken(http: context.http)
            // Bez `expires_in` token nie trafia do pamięci podręcznej na dłużej niż to jedno użycie.
            let expiry = context.now().addingTimeInterval(fresh.expiresIn)
            await context.secrets.update { secrets in
                secrets.extra[Self.appTokenKey] = fresh.token
                secrets.expiresAt = expiry
            }
        }
        guard let token = await context.secrets.value.extra[Self.appTokenKey]?.nilIfBlank else {
            throw CarrierError.unexpectedResponse(L("brak tokenu aplikacji ORLEN Paczka"))
        }
        return token
    }

    /// Pobiera token aplikacji (`client_credentials`). Nie dotyczy żadnego użytkownika, dlatego korzysta z niego
    /// także sonda diagnostyczna (`LiveProbe`).
    static func requestAppToken(http: HTTPSession) async throws -> (token: String, expiresIn: TimeInterval) {
        guard let secretData = Data(base64Encoded: encodedClientSecret) else {
            throw CarrierError.unexpectedResponse(L("niepoprawny sekret aplikacji ORLEN Paczka"))
        }
        let response = try await http.send(.form("POST", try endpoint(tokenURL), fields: [
            ("grant_type", "client_credentials"),
            ("client_id", clientID),
            ("client_secret", String(decoding: secretData, as: UTF8.self)),
            ("scope", scope),
        ]))
        if response.status == 429 { throw CarrierError.rateLimited }
        let json = try response.requireSuccess().json()
        guard let token = json["access_token"].text else {
            throw CarrierError.unexpectedResponse(L("brak tokenu aplikacji ORLEN Paczka"))
        }
        return (token, json["expires_in"].double ?? 0)
    }

    private static func cachedAppToken(_ secrets: AccountSecrets, now: Date) -> String? {
        guard let token = secrets.extra[appTokenKey]?.nilIfBlank, let expiresAt = secrets.expiresAt,
              now.addingTimeInterval(appTokenMargin) < expiresAt else { return nil }
        return token
    }

    // MARK: Żądania

    /// Żądanie do API z tokenem aplikacji; po 401 jedno pobranie nowego tokenu i jedna ponowna próba.
    private func send(_ method: String, _ path: String, body: JSONValue? = nil,
                      _ context: ProviderContext) async throws -> HTTPResponse {
        let url = try Self.endpoint("\(Self.apiBase)/\(path)")
        let token = try await appToken(context)
        let response = try await context.http.send(Self.request(method, url, body: body, token: token))
        guard response.status == 401 else { return response }
        let renewed = try await appToken(context, rejectedToken: token)
        return try await context.http.send(Self.request(method, url, body: body, token: renewed))
    }

    private static func request(_ method: String, _ url: URL, body: JSONValue?, token: String) -> HTTPRequest {
        let headers: HTTPHeaders = [
            "Authorization": "Bearer \(token)",
            "Cache-Control": "no-store",
        ]
        guard let body else {
            return HTTPRequest(method: method, url: url, headers: headers)
        }
        return .json(method, url, body: body, headers: headers)
    }

    private static func customerPath(phone: String, deviceID: String) -> String {
        "customers/\(FormEncoding.escape(phone))/\(FormEncoding.escape(deviceID))"
    }

    private static func endpoint(_ address: String) throws -> URL {
        guard let url = URL(string: address) else {
            throw CarrierError.unexpectedResponse(L("niepoprawny adres żądania ORLEN Paczka"))
        }
        return url
    }

    // MARK: Mapowanie

    /// `accountPhone` — numer konta; paczka z innym telefonem odbiorcy została z tego konta nadana.
    static func parcel(from json: JSONValue, accountPhone: String? = nil) -> Parcel? {
        guard let number = text(json, "barcode", "id") else { return nil }
        let outgoing = accountPhone.map { !isAddressed(json, to: $0) } ?? false
        // `statusid` to kod statusu, `statusname` — jego opis od przewoźnika.
        let code = json["statusid"].text
        let label = json["statusname"].text
        let status = normalizedStatus(code: code, label: label)

        var parcel = Parcel(carrier: .orlen, trackingNumber: number, status: status)
        parcel.rawStatus = code ?? label
        parcel.statusText = label ?? StatusNormalizer.displayText(raw: code, carrier: .orlen, status: status)
        parcel.sender = text(json, "sender.name", "sendercompany")
        parcel.recipient = json.recipientName("receiver", "receivercompany")
        parcel.recipientPhone = json.at("receiver.phone").text.map(PhoneNumber.normalize)?.nilIfBlank
        parcel.etaFrom = json["proposedDeliveryDate"].date
        parcel.archivedByCarrier = json["archiveshipment"].bool ?? false
        if outgoing {
            parcel.direction = .outgoing
            // Nadawca ma kod nadania (do włożenia paczki do automatu); kod odbioru jest dla odbiorcy.
            if status == .created {
                parcel.pickupCode = json.at("pindeposit.pin").text
            }
        } else if status == .readyForPickup {
            // Kod odbioru ma sens dopiero, gdy paczka czeka w automacie lub punkcie.
            parcel.pickupCode = text(json, "pincollection.pin", "pindeposit.pin")
        }

        let destination = json["apmdestination"]
        if let point = pickupPoint(from: destination) {
            parcel.pickupPoint = point
            parcel.destinationPlace = point.city
            parcel.deliveryMethod = deliveryMethod(type: destination["type"].text)
        }

        parcel.events = json["events"].array.compactMap(event(from:))
        parcel.finalize()
        return parcel
    }

    /// Status z kodu (`statusid` / `typeid`); kod spoza tabeli próbujemy rozpoznać po opisie od przewoźnika.
    private static func normalizedStatus(code: String?, label: String?) -> ParcelStatus {
        let status = StatusNormalizer.normalize(code, carrier: .orlen)
        return status == .unknown ? StatusNormalizer.normalize(label, carrier: .orlen) : status
    }

    private static func pickupPoint(from json: JSONValue) -> PickupPoint? {
        guard json.object != nil else { return nil }
        let address = json["address"]
        let point = PickupPoint(
            name: json["name"].text,
            street: address["addressLine"].text,
            postalCode: address["zipcode"].text,
            city: address["city"].text
        )
        return point.isEmpty ? nil : point
    }

    /// „APM” to automat paczkowy; pozostałe typy to punkty (kioski, stacje, sklepy).
    private static func deliveryMethod(type: String?) -> DeliveryMethod? {
        guard let type = type?.uppercased() else { return nil }
        return type.contains("APM") || type.contains("AUTOMAT") || type.contains("LOCKER") ? .locker : .pickupPoint
    }

    /// Zdarzenie historii: `typeid` to kod, `typename` — opis od przewoźnika, `comments` — dopisek.
    private static func event(from json: JSONValue) -> TrackingEvent? {
        let code = json["typeid"].text
        let label = json["typename"].text
        guard let title = label ?? code.map({ StatusNormalizer.rawLabel($0, carrier: .orlen) ?? $0 }) else { return nil }
        return TrackingEvent(
            date: json["time"].date,
            code: code,
            title: title,
            detail: json["comments"].text,
            status: normalizedStatus(code: code, label: label)
        )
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
