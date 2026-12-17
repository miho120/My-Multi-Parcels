import Foundation

// Śledzenie po numerze przez oficjalne API przewoźników — wymaga własnych, darmowych danych dostępowych
// użytkownika (`APIKeys`, wpisywane w Ustawieniach). Bez nich `isAvailable(keys:)` zwraca `false`,
// a `track` rzuca `CarrierError.unsupported` z komunikatem dla użytkownika.

// MARK: - DHL

/// DHL — „Shipment Tracking – Unified API” (`api-eu.dhl.com/track/shipments`) z kluczem `DHL-API-Key`.
public struct DHLUnifiedNumberTracker: NumberTracker {
    public var carrier: Carrier { .dhl }

    public init() {}

    public func isAvailable(keys: APIKeys) -> Bool {
        keys.hasDHL
    }

    public func track(number: String, keys: APIKeys, http: HTTPSession) async throws -> Parcel? {
        guard let apiKey = keys.dhlAPIKey.nilIfBlank else {
            throw CarrierError.unsupported(L("Śledzenie DHL po numerze wymaga własnego klucza API DHL — dodaj go w Ustawieniach"))
        }
        let cleaned = CarrierDetector.clean(number)
        guard !cleaned.isEmpty else { return nil }
        // `language=pl` to tylko preferencja: DHL odpowiada po polsku tam, gdzie ma tłumaczenie.
        let query = [("trackingNumber", cleaned), ("language", "pl")]
        guard let url = FormEncoding.url("https://api-eu.dhl.com/track/shipments", query: query) else {
            throw CarrierError.unexpectedResponse(L("nie udało się zbudować adresu zapytania"))
        }
        let response = try await http.send(.get(url, headers: ["Accept": "application/json", "DHL-API-Key": apiKey]))
        switch response.status {
        case 404: return nil
        case 401, 403: throw CarrierError.unsupported(L("Klucz API DHL został odrzucony"))
        default: try TrackerSupport.requireSuccess(response)
        }
        return try Self.parcel(from: response.json(), number: cleaned)
    }

    static func parcel(from json: JSONValue, number: String) -> Parcel? {
        let shipment = json["shipments"][0]
        let current = shipment["status"]
        var events = shipment["events"].array.compactMap(Self.event)
        if events.isEmpty, let only = Self.event(current) {
            events = [only]
        }
        guard !events.isEmpty else { return nil }

        var parcel = Parcel(carrier: .dhl, trackingNumber: number)
        let description = current["description"].text ?? current["status"].text
        parcel.rawStatus = current["statusCode"].text
        parcel.status = Self.status(code: current["statusCode"].text, description: description)
        parcel.statusText = description
        parcel.statusChangedAt = current["timestamp"].date
        TrackerSupport.applyHistory(events, to: &parcel)
        parcel.originPlace = shipment.at("origin.address.addressLocality").text
        parcel.destinationPlace = shipment.at("destination.address.addressLocality").text
        parcel.isInternational = TrackerSupport.international(from: shipment.at("origin.address.countryCode").text,
                                                             to: shipment.at("destination.address.countryCode").text)

        // `estimatedTimeOfDelivery` bywa napisem (sam termin) albo obiektem z przedziałem.
        let eta = shipment["estimatedTimeOfDelivery"]
        parcel.etaFrom = eta.date ?? eta.first("estimatedFrom", "from", "timestamp", "date").date
        parcel.etaTo = eta.first("estimatedThrough", "to").date
        // Osobne `estimatedDeliveryTimeFrame` (okno godzinowe) jest dokładniejsze niż sam termin.
        let frame = shipment["estimatedDeliveryTimeFrame"]
        if let from = frame["estimatedFrom"].date {
            parcel.etaFrom = from
            parcel.etaTo = frame["estimatedThrough"].date
        } else if parcel.etaFrom == nil {
            parcel.etaFrom = frame["estimatedThrough"].date
        }
        parcel.finalize()
        return parcel
    }

    private static func event(_ item: JSONValue) -> TrackingEvent? {
        let code = item["statusCode"].text
        guard let title = item["description"].text ?? item["status"].text ?? code else { return nil }
        return TrackingEvent(
            date: item["timestamp"].date,
            code: code,
            title: title,
            place: TrackerSupport.place(city: item.at("location.address.addressLocality").text,
                                        countryCode: item.at("location.address.countryCode").text),
            status: TrackerSupport.known(status(code: code, description: title))
        )
    }

    /// `statusCode` DHL jest zgrubny — „transit” obejmuje też wydanie kurierowi i oczekiwanie w punkcie,
    /// więc te dwa stany rozpoznajemy po opisie.
    static func status(code: String?, description: String?) -> ParcelStatus {
        let described = TrackerSupport.describedStatus(description)
        switch code?.lowercased() {
        case "pre-transit": return .created
        case "transit":
            if let described, described == .outForDelivery || described == .readyForPickup { return described }
            return .inTransit
        case "delivered": return .delivered
        case "failure": return .exception
        default: return described ?? .unknown
        }
    }
}

// MARK: - UPS

/// Wspólne reguły dla oficjalnego API i strony UPS.
enum UPSTracking {
    /// „20260414” → rok, miesiąc, dzień. Calendar bez walidacji przesuwa 31 lutego na marzec.
    static func compactDay(_ text: String?) -> (year: Int, month: Int, day: Int)? {
        let digits = Array((text ?? "").filter { $0.isASCII && $0.isNumber })
        guard digits.count == 8,
              let year = Int(String(digits[0..<4])), let month = Int(String(digits[4..<6])), let day = Int(String(digits[6..<8])),
              year >= 2000, DateComponents(year: year, month: month, day: day).isValidDate(in: TolerantDate.warsawCalendar)
        else { return nil }
        return (year, month, day)
    }

    /// UPS podaje kraje w adresach, a niekoniecznie przy skanach (np. paczka jeszcze nie opuściła kraju).
    static func applyRoute(from origin: JSONValue, to destination: JSONValue, parcel: inout Parcel) {
        func country(_ address: JSONValue) -> String? {
            let value = address["countryCode"].text ?? address.at("address.countryCode").text
                ?? address["country"].text ?? address.at("address.country").text
            guard let code = value?.uppercased(), code.count == 2,
                  Locale.Region.isoRegions.contains(where: { $0.identifier == code }) else { return nil }
            return code
        }
        parcel.originPlace = (origin["city"].text ?? origin.at("address.city").text).map(MarkupEntities.decodeLabel)
        parcel.destinationPlace = (destination["city"].text ?? destination.at("address.city").text).map(MarkupEntities.decodeLabel)
        if let from = country(origin), let to = country(destination) {
            parcel.isInternational = from != to
        }
    }

    /// UPS potrafi zwrócić typ X także po zakończeniu odprawy. Sprawdzamy całe komunikaty,
    /// bo zdanie o opóźnieniu też może zawierać słowa „w drodze”.
    static func confirmsTransit(_ text: String?) -> Bool {
        guard let text = text?.nilIfBlank else { return false }
        switch StatusNormalizer.fold(text).trimmingCharacters(in: CharacterSet(charactersIn: ".")) {
        case "przesylka przeszla odprawe celna", "paczka przeszla odprawe celna",
             "twoja paczka jest w drodze", "twoja przesylka jest w drodze", "w drodze",
             "your package has cleared customs", "your package is on the way", "on the way":
            return true
        default:
            return false
        }
    }

    static func applyHistory(_ events: [TrackingEvent], to parcel: inout Parcel) {
        let summary = parcel.statusText
        TrackerSupport.applyHistory(events, to: &parcel)
        guard parcel.status == .exception || parcel.status == .unknown else { return }
        let confirmed = confirmsTransit(summary)
        guard confirmed || ["", "x", "exception", "wyjatek"].contains(StatusNormalizer.fold(summary ?? "")) else { return }
        // Etap w historii bywa odziedziczony. Sam etap albo starszy skan nie kasuje nowego problemu.
        let latest = parcel.events.first
        guard confirmsTransit(latest?.title ?? summary) else {
            if confirmed && latest?.status == .exception { parcel.statusText = latest?.title }
            return
        }
        parcel.status = .inTransit
        parcel.statusText = latest?.title ?? summary
    }
}

/// UPS — oficjalne Tracking API (OAuth 2 client credentials → `/api/track/v1/details/{numer}`).
///
/// Token jest pobierany przy każdym wywołaniu: paczek UPS dodanych ręcznie jest mało, a brak pamięci podręcznej
/// oznacza brak stanu do unieważniania po zmianie danych w Ustawieniach.
public struct UPSNumberTracker: NumberTracker {
    public var carrier: Carrier { .ups }
    private let transactionID: @Sendable () -> String

    public init() {
        self.init(transactionID: { UUID().uuidString })
    }

    init(transactionID: @escaping @Sendable () -> String) {
        self.transactionID = transactionID
    }

    public func isAvailable(keys: APIKeys) -> Bool {
        keys.hasUPS
    }

    /// Starsze, zwłaszcza zakończone paczki mogą nie dostać kolejnego odczytu z UPS.
    package static func normalizeStoredParcel(_ parcel: inout Parcel) {
        guard parcel.carrier == .ups else { return }
        parcel.statusText = parcel.statusText.map(MarkupEntities.decodeLabel)
        parcel.originPlace = parcel.originPlace.map(MarkupEntities.decodeLabel)
        parcel.destinationPlace = parcel.destinationPlace.map(MarkupEntities.decodeLabel)
        for index in parcel.events.indices {
            parcel.events[index].title = MarkupEntities.decodeLabel(parcel.events[index].title)
            parcel.events[index].detail = parcel.events[index].detail.map(MarkupEntities.decodeLabel)
            parcel.events[index].place = parcel.events[index].place.map(MarkupEntities.decodeLabel)
        }
    }

    public func track(number: String, keys: APIKeys, http: HTTPSession) async throws -> Parcel? {
        guard let clientID = keys.upsClientID.nilIfBlank, let clientSecret = keys.upsClientSecret.nilIfBlank else {
            throw CarrierError.unsupported(
                L("Śledzenie UPS po numerze wymaga własnych danych dewelopera UPS (Client ID i Client Secret) — dodaj je w Ustawieniach")
            )
        }
        let cleaned = CarrierDetector.clean(number)
        guard !cleaned.isEmpty else { return nil }

        let tokenURL = try TrackerSupport.url("https://onlinetools.ups.com/security/v1/oauth/token")
        let basic = Data("\(clientID):\(clientSecret)".utf8).base64EncodedString()
        let tokenResponse = try await http.send(.form("POST", tokenURL, fields: [("grant_type", "client_credentials")], headers: [
            "Accept": "application/json",
            "Authorization": "Basic \(basic)",
        ]))
        let token = try ClientCredentials.accessToken(from: tokenResponse, carrierName: "UPS")

        let url = try TrackerSupport.url(
            "https://onlinetools.ups.com/api/track/v1/details/\(FormEncoding.escape(cleaned))?locale=pl_PL&returnSignature=false"
        )
        let response = try await http.send(.get(url, headers: [
            "Accept": "application/json",
            "Authorization": "Bearer \(token)",
            "transId": transactionID(),
            "transactionSrc": "MyMultiParcels",
        ]))
        switch response.status {
        case 404: return nil
        case 401, 403: throw CarrierError.unsupported(ClientCredentials.rejectedMessage(carrierName: "UPS"))
        // Nieznany albo błędny numer: `response.errors[]` (np. TW0001 „Tracking Information Not Found”).
        // Inne kody (429, 5xx) też niosą listę błędów, ale znaczą co innego niż „nie znaleziono”.
        case 200, 400, 422:
            if !response.jsonOrNull.at("response.errors").array.isEmpty { return nil }
        default: break
        }
        try TrackerSupport.requireSuccess(response)
        return try Self.parcel(from: response.json(), number: cleaned)
    }

    static func parcel(from json: JSONValue, number: String) -> Parcel? {
        let package = json.at("trackResponse.shipment")[0]["package"][0]
        guard package.object != nil else { return nil }

        // Typ statusu (D, I, X…) jest kluczem tabeli statusów; `status.code` to szczegółowy kod zdarzenia.
        var typeByEvent: [TrackingEvent: String] = [:]
        let events = package["activity"].array.compactMap { item -> TrackingEvent? in
            let type = item.at("status.type").text
            let description = item.at("status.description").text.map(MarkupEntities.decodeLabel)
            guard let title = description ?? type else { return nil }
            var status = TrackerSupport.tableStatus(type, carrier: .ups) ?? TrackerSupport.describedStatus(description)
            if (status == nil || status == .exception) && UPSTracking.confirmsTransit(title) { status = .inTransit }
            let event = TrackingEvent(
                date: item["date"].string.flatMap { TolerantDate.parseCompact($0, time: item["time"].string) },
                code: item.at("status.code").text ?? type,
                title: title,
                place: TrackerSupport.place(city: item.at("location.address.city").text.map(MarkupEntities.decodeLabel),
                                            countryCode: item.at("location.address.countryCode").text),
                status: status
            )
            if let type { typeByEvent[event] = type }
            return event
        }
        let current = package["currentStatus"]
        guard !events.isEmpty || current.object != nil else { return nil }

        var parcel = Parcel(carrier: .ups, trackingNumber: number)
        parcel.statusText = current["description"].text.map(MarkupEntities.decodeLabel)
        parcel.status = TrackerSupport.tableStatus(current["type"].text, carrier: .ups) ?? .unknown
        UPSTracking.applyHistory(events, to: &parcel)
        if parcel.status == .unknown {
            parcel.status = TrackerSupport.describedStatus(parcel.statusText) ?? .unknown
        }
        parcel.rawStatus = current["type"].text
            ?? TrackerSupport.currentEvent(of: parcel.events).flatMap { typeByEvent[$0] }
            ?? current["code"].text

        applySchedule(package, to: &parcel)
        let addresses = package["packageAddress"].array
        let origin = addresses.first { $0["type"].text?.uppercased() == "ORIGIN" } ?? .null
        let destination = addresses.first { $0["type"].text?.uppercased() == "DESTINATION" } ?? .null
        UPSTracking.applyRoute(from: origin, to: destination, parcel: &parcel)
        parcel.finalize()
        return parcel
    }

    private static func applySchedule(_ package: JSONValue, to parcel: inout Parcel) {
        let dates = package["deliveryDate"].array
        func deliveryDate(_ type: String) -> String? {
            dates.first { entry in
                entry["type"].text?.uppercased() == type && UPSTracking.compactDay(entry["date"].text) != nil
            }?["date"].text
        }
        let deliveryTime = package["deliveryTime"]
        let type = deliveryTime["type"].text?.uppercased()
        func time(_ key: String) -> String? {
            guard let value = deliveryTime[key].text, [4, 6].contains(value.count), value.allSatisfy(\.isNumber),
                  let hour = Int(value.prefix(2)), let minute = Int(value.dropFirst(2).prefix(2)),
                  let second = value.count == 6 ? Int(value.suffix(2)) : 0,
                  hour < 24, minute < 60, second < 60 else { return nil }
            return value
        }
        if let day = deliveryDate("DEL") {
            parcel.deliveredAt = TolerantDate.parseCompact(day, time: type == "DEL" ? time("endTime") : nil)
            return
        }
        // Po zmianie planu RDD zastępuje SDD niezależnie od kolejności w odpowiedzi.
        guard !parcel.status.isTerminal, parcel.status != .readyForPickup,
              let day = deliveryDate("RDD") ?? deliveryDate("SDD") else { return }
        // EOD oznacza tylko dzień. Nie twórz przedziału od północy do podanej godziny.
        parcel.etaFrom = TolerantDate.parseCompact(day, time: type == "CMT" ? time("endTime") : nil)
        if type != "DEL", type != "EOD", type != "CMT", let start = time("startTime"), let end = time("endTime"),
           let from = TolerantDate.parseCompact(day, time: start),
           let to = TolerantDate.parseCompact(day, time: end), from < to {
            parcel.etaFrom = from
            parcel.etaTo = to
        }
    }
}

// MARK: - FedEx (oficjalne API)

/// FedEx — oficjalne Track API (OAuth 2 client credentials → `POST /track/v1/trackingnumbers`).
public struct FedExNumberTracker: NumberTracker {
    public var carrier: Carrier { .fedex }

    public init() {}

    public func isAvailable(keys: APIKeys) -> Bool {
        keys.hasFedEx
    }

    public func track(number: String, keys: APIKeys, http: HTTPSession) async throws -> Parcel? {
        guard let clientID = keys.fedexClientID.nilIfBlank, let clientSecret = keys.fedexClientSecret.nilIfBlank else {
            throw CarrierError.unsupported(
                L("Śledzenie FedEx przez oficjalne API wymaga własnych danych dewelopera FedEx (Client ID i Client Secret) — dodaj je w Ustawieniach")
            )
        }
        let cleaned = CarrierDetector.clean(number)
        guard !cleaned.isEmpty else { return nil }

        let tokenURL = try TrackerSupport.url("https://apis.fedex.com/oauth/token")
        let tokenResponse = try await http.send(.form("POST", tokenURL, fields: [
            ("grant_type", "client_credentials"),
            ("client_id", clientID),
            ("client_secret", clientSecret),
        ], headers: ["Accept": "application/json"]))
        let token = try ClientCredentials.accessToken(from: tokenResponse, carrierName: "FedEx")

        let url = try TrackerSupport.url("https://apis.fedex.com/track/v1/trackingnumbers")
        let body: JSONValue = [
            "includeDetailedScans": true,
            "trackingInfo": [["trackingNumberInfo": ["trackingNumber": .string(cleaned)]]],
        ]
        let response = try await http.send(.json("POST", url, body: body, headers: [
            "Accept": "application/json",
            "Authorization": "Bearer \(token)",
            "X-locale": "pl_PL",
        ]))
        switch response.status {
        case 404: return nil
        case 401, 403: throw CarrierError.unsupported(ClientCredentials.rejectedMessage(carrierName: "FedEx"))
        default: break
        }
        // Błędny numer: 400 z `errors[]` o kodach TRACKING.TRACKINGNUMBER.*.
        if response.status == 400 {
            let codes = response.jsonOrNull["errors"].array.compactMap { $0["code"].text?.uppercased() }
            if codes.contains(where: { $0.contains("TRACKINGNUMBER") }) { return nil }
        }
        try TrackerSupport.requireSuccess(response)
        return try Self.parcel(from: response.json(), number: cleaned)
    }

    static func parcel(from json: JSONValue, number: String) -> Parcel? {
        let result = json.at("output.completeTrackResults")[0]["trackResults"][0]
        // Nieznany numer: 200 z `error` (TRACKING.TRACKINGNUMBER.NOTFOUND) zamiast danych.
        guard result.object != nil, result["error"].isNull else { return nil }

        let events = result["scanEvents"].array.compactMap { item -> TrackingEvent? in
            let code = item["derivedStatusCode"].text ?? item["eventType"].text
            let description = item["eventDescription"].text
            guard let title = description ?? item["derivedStatus"].text ?? code else { return nil }
            return TrackingEvent(
                date: item["date"].date,
                code: code,
                title: title,
                detail: item["exceptionDescription"].text,
                place: TrackerSupport.place(city: item.at("scanLocation.city").text,
                                            countryCode: item.at("scanLocation.countryCode").text),
                status: TrackerSupport.tableStatus(item["derivedStatusCode"].text, carrier: .fedex)
                    ?? TrackerSupport.tableStatus(item["eventType"].text, carrier: .fedex)
                    ?? TrackerSupport.describedStatus(description)
            )
        }
        let latest = result["latestStatusDetail"]
        guard !events.isEmpty || latest.object != nil else { return nil }

        var parcel = Parcel(carrier: .fedex, trackingNumber: number)
        let description = latest["statusByLocale"].text ?? latest["description"].text
        parcel.rawStatus = latest["derivedCode"].text ?? latest["code"].text
        parcel.status = TrackerSupport.tableStatus(latest["derivedCode"].text, carrier: .fedex)
            ?? TrackerSupport.tableStatus(latest["code"].text, carrier: .fedex)
            ?? TrackerSupport.describedStatus(description)
            ?? .unknown
        parcel.statusText = description
        TrackerSupport.applyHistory(events, to: &parcel)

        var pickedUpAt: Date?
        for entry in result["dateAndTimes"].array {
            guard let date = entry["dateTime"].date else { continue }
            switch entry["type"].text?.uppercased() {
            case "ESTIMATED_DELIVERY": parcel.etaFrom = date
            case "ACTUAL_DELIVERY": parcel.deliveredAt = date
            case "ACTUAL_PICKUP": pickedUpAt = date
            case "SHIP": parcel.shippedAt = parcel.shippedAt ?? date
            default: break
            }
        }
        // Faktyczny odbiór od nadawcy jest dokładniejszy niż deklarowana data nadania.
        if let pickedUpAt {
            parcel.shippedAt = pickedUpAt
            parcel.collectedFromSenderAt = pickedUpAt
        }
        // Okno doręczenia (jeśli jest) jest dokładniejsze niż pojedynczy termin ESTIMATED_DELIVERY.
        let window = result.at("estimatedDeliveryTimeWindow.window")
        if let begins = window["begins"].date {
            parcel.etaFrom = begins
            parcel.etaTo = window["ends"].date
        } else if parcel.etaFrom == nil {
            parcel.etaFrom = window["ends"].date
        }

        parcel.originPlace = result.at("shipperInformation.address.city").text
        parcel.destinationPlace = result.at("recipientInformation.address.city").text
        parcel.isInternational = TrackerSupport.international(from: result.at("shipperInformation.address.countryCode").text,
                                                             to: result.at("recipientInformation.address.countryCode").text)
        parcel.finalize()
        return parcel
    }
}

// MARK: - Wspólne

/// Odpowiedź tokenowa OAuth 2 „client credentials” (UPS, FedEx).
enum ClientCredentials {
    static func rejectedMessage(carrierName: String) -> String {
        L("Dane dostępowe API \(carrierName) zostały odrzucone")
    }

    /// Wyciąga `access_token`. Odmowa (400/401/403 — `invalid_client` i podobne) to błędne dane użytkownika,
    /// nie awaria: zgłaszamy ją jako `unsupported`, żeby aplikacja skierowała do Ustawień.
    static func accessToken(from response: HTTPResponse, carrierName: String) throws -> String {
        switch response.status {
        case 400, 401, 403: throw CarrierError.unsupported(rejectedMessage(carrierName: carrierName))
        default: try TrackerSupport.requireSuccess(response)
        }
        guard let token = try response.json()["access_token"].text else {
            throw CarrierError.unexpectedResponse(L("brak access_token w odpowiedzi \(carrierName)"))
        }
        return token
    }
}
