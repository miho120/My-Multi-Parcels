import Foundation

/// Wynik jednego kierunku synchronizacji. Znacznik może przesunąć wyłącznie ostatnia strona serwera.
public struct InPostPageResult: Sendable {
    public let parcels: [Parcel]
    public let updatedUntil: String?
    /// Tylko kompletny odczyt od początku pozwala ocenić, czy paczka zniknęła z konta.
    public let isFull: Bool
    /// Osobna lista odbieranych oraz osobny indeks dla każdej wersji listy nadanych.
    public let endpoint: String
}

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

    private static var sessionExpired: String { L("Sesja InPost wygasła — zaloguj się ponownie") }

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
            throw CarrierError.loginRejected(L("InPost odrzucił logowanie — spróbuj zalogować się ponownie"))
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
        try await fetchList(context, outgoing: false, allowPartial: true).parcels
    }

    public func fetchSentParcels(_ context: ProviderContext) async throws -> [Parcel] {
        try await fetchList(context, outgoing: true, allowPartial: true).parcels
    }

    /// Brak znacznika lub zmiana wersji listy wymaga pobrania jej od początku. Niedokończonego odczytu
    /// nie można zapisać jako nowej podstawy synchronizacji ani uznać za pustą listę paczek.
    public func fetchChanges(_ context: ProviderContext, outgoing: Bool, updatedAfter: String?,
                             endpoint: String?) async throws -> InPostPageResult {
        try await fetchList(context, outgoing: outgoing, updatedAfter: updatedAfter, endpoint: endpoint, allowPartial: false)
    }

    private func fetchList(_ context: ProviderContext, outgoing: Bool, updatedAfter: String? = nil,
                           endpoint: String? = nil, allowPartial: Bool) async throws -> InPostPageResult {
        let originalToken = try await prepareList(context)
        var sources = outgoing
            ? Self.sentURLs.enumerated().map { (String($0.offset), $0.element) }
            : [("incoming", Self.parcelsURL)]
        // Pamiętamy działającą wersję, żeby nie powtarzać nieudanego zapytania przy każdym odświeżeniu.
        if let preferred = sources.firstIndex(where: { $0.0 == endpoint }) {
            sources.swapAt(0, preferred)
        }
        var failure: Error = CarrierError.unexpectedResponse(L("brak listy paczek nadanych"))
        for (source, address) in sources {
            let cursor = source == endpoint ? Self.cursor(updatedAfter) : nil
            do {
                let result = try await fetchPages(address, context, updatedAfter: cursor, allowPartial: allowPartial,
                                                  originalToken: originalToken)
                let parcels = result.items.compactMap(outgoing ? Self.sentParcel(from:) : Self.parcel(from:))
                return InPostPageResult(parcels: parcels, updatedUntil: result.updatedUntil,
                                        isFull: result.isFull, endpoint: source)
            } catch let error as HTTPError where outgoing && error.statusCode == 404 {
                failure = error
            }
        }
        throw failure
    }

    private static func cursor(_ raw: String?) -> String? {
        guard let value = raw?.nilIfBlank, value.utf8.count <= 256,
              value.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return value
    }

    /// Wszystkie strony listy paczek spod `base`, bez powtórzeń, w kolejności od przewoźnika.
    private func fetchPages(_ base: String, _ context: ProviderContext, updatedAfter: String?, allowPartial: Bool,
                            originalToken: String?)
        async throws -> (items: [JSONValue], updatedUntil: String?, isFull: Bool) {
        var order: [String] = []
        var latest: [String: JSONValue] = [:]
        var cursor = updatedAfter
        var seen = Set<String>()
        var full = cursor == nil
        var complete = false
        for index in 0..<Self.maxPages {
            try Task.checkCancellation()
            if let cursor { seen.insert(cursor) }
            let address = base + (cursor.map { "?updatedAfter=" + FormEncoding.escape($0) } ?? "")
            let response: HTTPResponse
            do {
                response = try await authorizedGET(address, context, originalToken: originalToken)
            } catch HTTPError.status(let code, _) where index == 0 && cursor != nil && [400, 410, 422].contains(code) {
                // Nieaktualny zapisany znacznik. Tylko jedna ponowna próba, bez parametru.
                try Task.checkCancellation()
                response = try await authorizedGET(base, context, originalToken: originalToken)
                full = true
                seen.removeAll()
            }
            let page = try response.json()
            if !allowPartial {
                let list = page.object == nil ? page : page["parcels"]
                guard case .array = list, response.status != 206,
                      page.object?["more"] == nil || page["more"].bool != nil else { throw HTTPError.invalidResponse }
            }
            let items = page.list(under: ["parcels"])
            for item in items {
                let shipment = item["shipmentNumber"]
                guard let number = shipment.text, !Parcel.normalizeNumber(number).isEmpty else {
                    if allowPartial { continue }
                    throw HTTPError.invalidResponse
                }
                if !allowPartial {
                    switch shipment {
                    case .string, .int: break
                    default: throw HTTPError.invalidResponse
                    }
                }
                // Kolejne strony niosą paczki zmienione później — wygrywa ostatnia wersja.
                if latest.updateValue(item, forKey: number) == nil {
                    order.append(number)
                }
            }
            switch page["updatedUntil"] {
            case .string, .int: cursor = Self.cursor(page["updatedUntil"].text)
            default: cursor = nil
            }
            if !allowPartial, !page["updatedUntil"].isNull, cursor == nil { throw HTTPError.invalidResponse }
            if page["more"].bool != true {
                complete = true
                break
            }
            guard !items.isEmpty, let cursor, !seen.contains(cursor) else { break }
        }
        // Stare wywołania zwracają tylko znalezione paczki. Synchronizacja wymaga ostatniej strony.
        guard complete || allowPartial else { throw HTTPError.invalidResponse }
        try Task.checkCancellation()
        // Brak zmian czasem nie niesie nowego znacznika. Stary pozostaje wtedy poprawny, co pozwala
        // uniknąć naprzemiennego pobierania pustej odpowiedzi i pełnej historii.
        if !full, order.isEmpty, cursor == nil { cursor = updatedAfter }
        return (order.compactMap { latest[$0] }, complete ? cursor : nil, full && complete)
    }

    /// GET z tokenem konta; po 401 jedno odświeżenie tokenu i jedna ponowna próba.
    private func authorizedGET(_ address: String, _ context: ProviderContext, originalToken: String?) async throws -> HTTPResponse {
        let url = try Self.endpoint(address)
        let token = try await accessToken(context)
        var response = try await get(url, token: token, context)
        if response.status == 401 {
            guard token == originalToken else { throw CarrierError.needsLogin(Self.sessionExpired) }
            let renewed = try await renewRejectedToken(token, context)
            response = try await get(url, token: renewed, context)
            if response.status == 401 {
                throw CarrierError.needsLogin(Self.sessionExpired)
            }
        }
        return try Self.checked(response)
    }

    private func get(_ url: URL, token: String, _ context: ProviderContext) async throws -> HTTPResponse {
        var headers = Self.baseHeaders(deviceID: await deviceID(context))
        headers["Authorization"] = "Bearer \(token)"
        headers["Accept-Language"] = L10n.language.localeIdentifier.replacingOccurrences(of: "_", with: "-")
        return try await context.http.send(.get(url, headers: headers))
    }

    // MARK: Tokeny

    private func accessToken(_ context: ProviderContext) async throws -> String {
        guard let token = await context.secrets.value.accessToken?.nilIfBlank else {
            throw CarrierError.needsLogin(Self.sessionExpired)
        }
        return token
    }

    /// Dla całej listy (również kolejnych stron i starszych wersji API) odnawiamy token tylko raz.
    /// Po odnowieniu z wyprzedzeniem nie próbujemy od razu kolejnej wymiany po 401.
    private func prepareList(_ context: ProviderContext) async throws -> String? {
        let secrets = await context.secrets.value
        guard OAuthSupport.needsRefresh(secrets, now: context.now(), margin: Self.refreshMargin) else {
            return secrets.accessToken?.nilIfBlank
        }
        try await refreshTokens(context, rejectedToken: nil)
        return nil
    }

    private func renewRejectedToken(_ token: String, _ context: ProviderContext) async throws -> String {
        try await refreshTokens(context, rejectedToken: token)
        let renewed = try await accessToken(context)
        guard renewed != token else { throw CarrierError.needsLogin(Self.sessionExpired) }
        return renewed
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
            throw CarrierError.unexpectedResponse(L("niepoprawny adres żądania InPost"))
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
        parcel.recipient = json.recipientName("receiver", "receiverName")
        parcel.recipientPhone = json.at("receiver.phoneNumber.value").text.map(PhoneNumber.normalize)?.nilIfBlank
        parcel.pickupCode = json["openCode"].text
        parcel.qrCode = json["qrCode"].text
        // `operations.collect` — InPost pozwala odebrać tę paczkę zdalnie (ma sens tylko razem z kodem odbioru).
        if parcel.pickupCode?.nilIfBlank != nil {
            parcel.canOpenRemotely = json.at("operations.collect").bool
        }
        parcel.storedAt = json["storedDate"].date
        parcel.pickupDeadline = json["expiryDate"].date
        parcel.sizeLabel = sizeLabel(json["parcelSize"].text)
        if status == .delivered {
            parcel.deliveredAt = json["pickUpDate"].date
        }

        let point = pickupPoint(from: json["pickUpPoint"])
        parcel.pickupPoint = point
        let dropOffAddress = json.at("dropOffPoint.addressDetails")
        parcel.originPlace = city(dropOffAddress["city"])
        parcel.originPostalCode = InPostCutoff.normalizedPostalCode(dropOffAddress["postCode"].text)
        parcel.destinationPlace = point?.city
        if let point {
            let type = json.at("pickUpPoint.type")
            let types = (type.array + [type]).compactMap { $0.text?.lowercased() }
            let pop = types.contains("pop") || point.name?.uppercased().hasPrefix("POP-") == true
            parcel.deliveryMethod = pop && !types.contains("parcel_locker") ? .pickupPoint : .locker
            if parcel.deliveryMethod == .pickupPoint { parcel.canOpenRemotely = nil }
        } else if json["shipmentType"].text?.lowercased() == "courier" {
            parcel.deliveryMethod = .door
            if parcel.allowsCourierDetails {
                parcel.courierPhone = json.courierPhone("courier.phoneNumber", "courierPhoneNumber", "courierPhone")
            }
        }

        if status == .readyForPickup, parcel.deliveryMethod == .locker {
            parcel.multiCompartment = MultiCompartment(shipmentNumber: number,
                shipmentNumbers: json.at("multiCompartment.shipmentNumbers").array.compactMap(\.text))
        }
        parcel.events = events(from: json)
        parcel.finalize()
        return parcel
    }

    /// Paczka nadana z konta: te same pola co odbierana, plus kod nadania.
    static func sentParcel(from json: JSONValue) -> Parcel? {
        guard var parcel = parcel(from: json) else { return nil }
        parcel.direction = .outgoing
        parcel.courierPhone = nil
        // W starszej wersji listy numer odbiorcy jest napisem, w nowszej obiektem `{prefix, value}`.
        let phone = json.at("receiver.phoneNumber.value").text ?? json.at("receiver.phoneNumber").text
        parcel.recipientPhone = phone.map(PhoneNumber.normalize)?.nilIfBlank
        // Kod odbioru należy do odbiorcy. Nadawca ma kod nadania — do skrytki, zanim paczka ruszy w drogę.
        parcel.pickupCode = json["quickSendCode"].text
        parcel.canOpenRemotely = nil
        parcel.multiCompartment = nil
        // `expiryDate` paczki nadanej to ważność etykiety, a nie termin odbioru.
        parcel.pickupDeadline = nil
        if parcel.pickupPoint == nil, let point = pickupPoint(from: json["deliveryPoint"]) {
            parcel.pickupPoint = point
            parcel.destinationPlace = point.city
            parcel.deliveryMethod = .locker
        }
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

    private static func city(_ field: JSONValue) -> String? {
        guard case let .string(value) = field else { return nil }
        return value.nilIfBlank
    }

    /// Tylko miejscowość przypisana do zdarzenia. Adres nadawcy nie potwierdza miejsca nadania.
    private static func eventCity(_ entry: JSONValue) -> String? {
        city(entry.at("addressDetails.city")) ?? city(entry.at("location.addressDetails.city"))
            ?? city(entry.at("location.city")) ?? city(entry["city"])
    }

    private static func isStatusScan(_ entry: JSONValue) -> Bool {
        guard let type = entry["type"].text else { return true }
        return type.uppercased() == "PARCEL_STATUS"
    }

    /// Historia z `events[]` (opisy od InPost), a gdy jej brak — z `eventLog[]` (kody statusów).
    private static func events(from json: JSONValue) -> [TrackingEvent] {
        let log = json["eventLog"].array
        var logByDate: [Date: [JSONValue]] = [:]
        for entry in log where isStatusScan(entry) {
            if let date = entry["date"].date, statusCode(of: entry) != nil {
                logByDate[date, default: []].append(entry)
            }
        }
        let described = json["events"].array.compactMap { entry -> TrackingEvent? in
            let date = entry["date"].date
            // Kilka skanów może mieć ten sam czas. Uzupełniamy dane tylko przy jednoznacznym dopasowaniu.
            let ownCode = statusCode(of: entry)
            let matches = (date.flatMap { logByDate[$0] } ?? []).filter {
                ownCode == nil || statusCode(of: $0)?.uppercased() == ownCode?.uppercased()
            }
            let matched = matches.count == 1 ? matches.first : nil
            let code = ownCode ?? matched.flatMap(statusCode(of:))
            guard let title = entry["eventTitle"].text ?? code.map(title(forCode:)) else { return nil }
            return event(date: date, code: code, title: title, detail: entry["eventDescription"].text,
                         place: eventCity(entry) ?? matched.flatMap(eventCity))
        }
        if !described.isEmpty {
            return described
        }
        return log.compactMap { entry -> TrackingEvent? in
            guard let code = statusCode(of: entry) else { return nil }
            return event(date: entry["date"].date, code: code, title: title(forCode: code), detail: nil,
                         place: isStatusScan(entry) ? eventCity(entry) : nil)
        }
    }

    private static func statusCode(of entry: JSONValue) -> String? {
        entry["name"].text ?? entry["status"].text
    }

    private static func title(forCode code: String) -> String {
        StatusNormalizer.rawLabel(code, carrier: .inpost) ?? code
    }

    private static func event(date: Date?, code: String?, title: String, detail: String?, place: String?) -> TrackingEvent {
        TrackingEvent(
            date: date,
            code: code,
            title: title,
            detail: detail,
            place: place,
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

// MARK: - Zdalne otwieranie skrytki

/// Odbiór zdalny: wyłącznie wywołania z publicznie opisanego przebiegu odbioru w API InPost Mobile.
///
/// Przebieg: `collect/validate` (paczka + pozycja telefonu) daje sesję, `compartment/open` wysyła polecenie do automatu,
/// `compartment/status` mówi, czy drzwiczki są już otwarte albo zamknięte, a `collect/terminate` zamyka sesję.
/// Telefon nie rozmawia z automatem — wszystko idzie przez serwer InPost.
///
/// Lista adresów jest zamknięta celowo. Każde z tych wywołań ma skutek przy prawdziwym automacie, więc nowe wolno dodać
/// dopiero wtedy, gdy jego działanie jest potwierdzone, a nie odgadnięte z nazwy. `compartment/claim` to reklamacja
/// paczki przy automacie (skrytka otwiera się ponownie, paczka dostaje status „zareklamowana”), a nie potwierdzenie
/// odbioru — aplikacja nigdy go nie wysyła.
extension InPostProvider: RemoteOpenProvider {
    /// Sprawdzenie paczki ma dwie wersje; gdy nowsza zniknie (404 bez kodu błędu), próbujemy starszej.
    static let collectValidatePaths = ["/v2/collect/validate", "/v1/collect/validate"]
    static let collectOpenPath = "/v1/collect/compartment/open"
    static let collectReopenPath = "/v1/collect/compartment/reopen"
    static let collectStatusPath = "/v1/collect/compartment/status"
    static let collectTerminatePath = "/v1/collect/terminate"
    /// Wszystkie adresy odbioru zdalnego, jakie aplikacja kiedykolwiek wywołuje (pilnuje tego test).
    static let collectPaths = collectValidatePaths + [collectOpenPath, collectReopenPath, collectStatusPath, collectTerminatePath]
    /// Zapytanie o drzwiczki potrafi czekać po stronie serwera, aż stan się zmieni.
    static let doorStatusTimeout: TimeInterval = 40
    /// Okna czasowe na wypadek, gdyby odpowiedź ich nie podała.
    static let defaultOpenWait: TimeInterval = 30
    static let defaultActionWindow: TimeInterval = 120
    static let doorPollInterval: TimeInterval = 1.5

    public func openCompartment(number: String, fix: DeviceFix, _ context: ProviderContext) async throws -> RemoteOpening {
        // Kod odbioru i zgoda na odbiór zdalny są czytane tuż przed poleceniem — zapis w aplikacji mógł się zestarzeć.
        let item = try await collectableItem(number, context)
        guard let shipment = item["shipmentNumber"].text, let code = item["openCode"].text else {
            throw RemoteOpenError.notAvailable(L("InPost nie podał kodu odbioru tej paczki, więc nie da się jej otworzyć zdalnie."))
        }
        guard item.at("operations.collect").bool != false else {
            throw RemoteOpenError.notAvailable(
                L("InPost nie pozwala teraz otworzyć tej skrytki zdalnie. Użyj kodu odbioru na ekranie automatu."))
        }
        var parcel: [String: JSONValue] = ["shipmentNumber": .string(shipment), "openCode": .string(code)]
        // Numer odbiorcy wraca do InPost w takim kształcie, w jakim przyszedł (`{prefix, value}`).
        let phone = item.at("receiver.phoneNumber")
        if !phone.isNull {
            parcel["receiverPhoneNumber"] = phone
        }
        let body: JSONValue = [
            "parcel": .object(parcel),
            "geoPoint": [
                "latitude": .double(fix.location.latitude),
                "longitude": .double(fix.location.longitude),
                "accuracy": .double(fix.accuracy),
            ],
        ]
        let validated = try await validateCollect(body, context)
        guard let session = validated["sessionUuid"].text else {
            throw CarrierError.unexpectedResponse(L("brak sesji odbioru InPost"))
        }
        var opening = RemoteOpening(
            carrier: .inpost,
            shipmentNumber: shipment,
            sessionID: session,
            shipmentNumbers: item.at("multiCompartment.shipmentNumbers").array.compactMap(\.text),
            canReopen: true,
            pollInterval: Self.doorPollInterval
        )
        opening.hasCompartmentList = item.object?["multiCompartment"] != nil
        do {
            let opened = try await collect(Self.collectOpenPath, ["sessionUuid": .string(session)], context)
            Self.apply(opened, to: &opening, now: context.now(), sessionExpiry: validated["sessionExpirationTime"].date)
            return opening
        } catch {
            // Sesja bez otwartej skrytki tylko blokowałaby następną próbę.
            await abandon(opening, context)
            throw error
        }
    }

    public func doorState(of opening: RemoteOpening, awaiting wanted: DoorState,
                          _ context: ProviderContext) async throws -> DoorReading {
        let session = try Self.session(of: opening)
        let body: JSONValue = [
            "sessionUuid": .string(session),
            "expectedStatus": .string(wanted == .closed ? "CLOSED" : "OPENED"),
        ]
        let json = try await collect(Self.collectStatusPath, body, timeout: Self.doorStatusTimeout, context)
        return DoorReading(state: Self.doorState(json["status"].text), compartment: Self.compartment(json["compartment"]))
    }

    public func confirmClosed(_ opening: RemoteOpening, _ context: ProviderContext) async throws -> Bool {
        // Odbiór kończy sam automat, gdy drzwiczki się zamkną — aplikacja niczego nie „potwierdza”. Tu tylko czytamy
        // stan drzwiczek, a po zamknięciu zwalniamy sesję; żadne wywołanie nie zmienia już losu paczki.
        guard try await doorState(of: opening, awaiting: .closed, context).state == .closed else { return false }
        await endSession(opening, context)
        return true
    }

    public func reopenCompartment(_ opening: RemoteOpening, fix: DeviceFix,
                                  _ context: ProviderContext) async throws -> RemoteOpening {
        let session = try Self.session(of: opening)
        let reopened = try await collect(Self.collectReopenPath, ["sessionUuid": .string(session)], context)
        var result = opening
        result.door = .pending
        Self.apply(reopened, to: &result, now: context.now(), sessionExpiry: nil)
        return result
    }

    public func abandon(_ opening: RemoteOpening, _ context: ProviderContext) async {
        await endSession(opening, context)
    }

    /// Zwalnia sesję odbioru. Niepowodzenie niczego nie zmienia — sesja i tak wygasa sama.
    private func endSession(_ opening: RemoteOpening, _ context: ProviderContext) async {
        guard let session = opening.sessionID?.nilIfBlank else { return }
        _ = try? await collect(Self.collectTerminatePath, ["sessionUuid": .string(session)], context)
    }

    // MARK: Wywołania

    /// Świeży zapis paczki: najpierw pojedyncza paczka, a gdy tego adresu nie ma — cała lista.
    private func collectableItem(_ number: String, _ context: ProviderContext) async throws -> JSONValue {
        let originalToken = try await prepareList(context)
        let wanted = Parcel.normalizeNumber(number)
        do {
            let single = try await authorizedGET(Self.parcelsURL + "/" + FormEncoding.escape(number), context,
                                                 originalToken: originalToken).json()
            let candidate = single["parcel"].object != nil ? single["parcel"] : single
            if candidate["shipmentNumber"].text.map(Parcel.normalizeNumber) == wanted {
                return candidate
            }
        } catch let error as HTTPError where error.statusCode == 404 || error.statusCode == 405 {
            // Starsze wydania API nie mają adresu pojedynczej paczki.
        }
        let items = try await fetchPages(Self.parcelsURL, context, updatedAfter: nil, allowPartial: true,
                                         originalToken: originalToken).items
        guard let item = items.first(where: { $0["shipmentNumber"].text.map(Parcel.normalizeNumber) == wanted }) else {
            throw RemoteOpenError.notAvailable(L("InPost nie pokazuje już tej paczki na koncie — odśwież listę paczek."))
        }
        return item
    }

    private func validateCollect(_ body: JSONValue, _ context: ProviderContext) async throws -> JSONValue {
        var missing: Error = CarrierError.unexpectedResponse(L("brak adresu odbioru zdalnego InPost"))
        for path in Self.collectValidatePaths {
            let response = try await authorizedPOST(path, body: body, timeout: 30, context)
            // 404 bez kodu błędu InPost to brak adresu w tej wersji API, a nie odpowiedź w sprawie paczki.
            if response.status == 404, response.jsonOrNull["error"].text == nil {
                missing = HTTPError.status(404, prefix: Redactor.text(String(response.text.prefix(200))))
                continue
            }
            return try Self.collectResult(response)
        }
        throw missing
    }

    private func collect(_ path: String, _ body: JSONValue, timeout: TimeInterval = 30,
                         _ context: ProviderContext) async throws -> JSONValue {
        try Self.collectResult(try await authorizedPOST(path, body: body, timeout: timeout, context))
    }

    /// POST z tokenem konta; po 401 jedno odświeżenie tokenu i jedna ponowna próba. Odpowiedź wraca niesprawdzona.
    private func authorizedPOST(_ path: String, body: JSONValue, timeout: TimeInterval,
                                _ context: ProviderContext) async throws -> HTTPResponse {
        let url = try Self.endpoint(Self.apiBase + path)
        let token = try await accessToken(context)
        var response = try await post(url, body: body, token: token, timeout: timeout, context)
        if response.status == 401 {
            let renewed = try await renewRejectedToken(token, context)
            response = try await post(url, body: body, token: renewed, timeout: timeout, context)
            if response.status == 401 {
                throw CarrierError.needsLogin(Self.sessionExpired)
            }
        }
        return response
    }

    private func post(_ url: URL, body: JSONValue, token: String, timeout: TimeInterval,
                      _ context: ProviderContext) async throws -> HTTPResponse {
        var headers = Self.baseHeaders(deviceID: await deviceID(context))
        headers["Authorization"] = "Bearer \(token)"
        return try await context.http.send(.json("POST", url, body: body, headers: headers, timeout: timeout))
    }

    // MARK: Odpowiedzi

    /// Treść udanej odpowiedzi albo błąd odbioru zdalnego z kodu `error` w odpowiedzi InPost.
    static func collectResult(_ response: HTTPResponse) throws -> JSONValue {
        if response.isSuccess {
            return response.jsonOrNull
        }
        if response.status == 429 {
            throw CarrierError.rateLimited
        }
        let json = response.jsonOrNull
        guard let code = json["error"].text else {
            throw HTTPError.status(response.status, prefix: Redactor.text(String(response.text.prefix(200))))
        }
        throw collectError(code: code, description: json["description"].text ?? json["message"].text)
    }

    static func collectError(code: String, description: String?) -> RemoteOpenError {
        let key = code.lowercased()
        switch key {
        case "sessionexpired", "invalidsession", "invalidsessionstate":
            return .sessionExpired
        case "sessionalreadyexists":
            return .failed(L("InPost ma już otwartą sesję odbioru tej paczki. Odczekaj chwilę i spróbuj ponownie."))
        case "invalidparcelstate":
            return .notAvailable(L("InPost nie pozwala teraz odebrać tej paczki zdalnie. Użyj kodu odbioru na ekranie automatu."))
        case "boxmachinenotfound", "invalidboxmachineconfiguration":
            return .notAvailable(L("Ten automat nie obsługuje zdalnego otwierania. Użyj kodu odbioru na ekranie automatu."))
        case "cannotfindcompartment", "invalidcompartmentstate":
            return .failed(L("Automat nie znalazł skrytki z tą paczką. Użyj kodu odbioru na ekranie automatu."))
        case "servicecutoff", "internalcommunicationerror":
            return .lockerOffline
        default:
            break
        }
        // Odmowa z powodu odległości nie ma jednego ustalonego kodu.
        if ["location", "distance", "geo", "toofar"].contains(where: { key.contains($0) }) {
            return .tooFar
        }
        let detail = description.map { Redactor.text($0) } ?? code
        return .failed(L("InPost odmówił otwarcia skrytki: \(detail)"))
    }

    private static func session(of opening: RemoteOpening) throws -> String {
        guard let session = opening.sessionID?.nilIfBlank else {
            throw RemoteOpenError.sessionExpired
        }
        return session
    }

    /// Nakłada odpowiedź `open` / `reopen` na trwające otwarcie: skrytka i okna czasowe (milisekundy od teraz).
    static func apply(_ json: JSONValue, to opening: inout RemoteOpening, now: Date, sessionExpiry: Date?) {
        if let compartment = compartment(json["compartment"]) {
            opening.compartment = compartment
        }
        let openWait = window(json["openCompartmentWaitingTime"]) ?? defaultOpenWait
        let action = window(json["actionTime"]) ?? defaultActionWindow
        let confirm = window(json["confirmActionTime"]) ?? 0
        opening.openDeadline = now.addingTimeInterval(openWait)
        var closeDeadline = now.addingTimeInterval(openWait + action + confirm)
        // Sesja kończy się u InPost niezależnie od okien — po jej końcu pytanie o drzwiczki nie ma sensu.
        if let sessionExpiry, sessionExpiry > now.addingTimeInterval(openWait), sessionExpiry < closeDeadline {
            closeDeadline = sessionExpiry
        }
        opening.closeDeadline = closeDeadline
    }

    /// Okno czasowe z odpowiedzi (milisekundy) w sekundach; wartości zerowe i absurdalne są pomijane.
    private static func window(_ value: JSONValue) -> TimeInterval? {
        guard let milliseconds = value.double, milliseconds > 0, milliseconds <= 3_600_000 else { return nil }
        return milliseconds / 1000
    }

    static func compartment(_ json: JSONValue) -> Compartment? {
        guard json.object != nil else { return nil }
        let location = json["location"]
        let compartment = Compartment(name: json["name"].text, side: location["side"].text,
                                      column: location["column"].text, row: location["row"].text)
        return compartment.isEmpty ? nil : compartment
    }

    static func doorState(_ status: String?) -> DoorState {
        switch status?.uppercased() {
        case "SCHEDULED": return .pending
        case "OPENED": return .open
        case "CLOSED": return .closed
        case "FAILED": return .failed
        case "TIMEOUT": return .timedOut
        default: return .unknown
        }
    }
}
