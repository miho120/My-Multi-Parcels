import Foundation

// Śledzenie po numerze bez żadnego klucza użytkownika.
//
// Endpointy InPost (ShipX) i Poczty Polskiej są publiczne; DPD, ORLEN Paczka i FedEx (krajowy) to zaplecza
// stron śledzenia przewoźników — te same, z których korzysta otwarty projekt alufers/paczkobot.

// MARK: - InPost

/// InPost — publiczne API ShipX (`/v1/tracking/{numer}`), JSON bez klucza.
public struct InPostNumberTracker: NumberTracker {
    public var carrier: Carrier { .inpost }

    public init() {}

    public func track(number: String, keys: APIKeys, http: HTTPSession) async throws -> Parcel? {
        let cleaned = CarrierDetector.clean(number)
        guard !cleaned.isEmpty else { return nil }
        let url = try TrackerSupport.url("https://api-shipx-pl.easypack24.net/v1/tracking/" + FormEncoding.escape(cleaned))
        let response = try await http.send(.get(url, headers: [
            "Accept": "application/json",
            "User-Agent": TrackerSupport.browserUserAgent,
        ]))
        // Nieznany numer: 404 z JSON-em `{"trackingNumber": …, "message": "… has not been found."}`.
        if response.status == 404 { return nil }
        try TrackerSupport.requireSuccess(response)
        return try Self.parcel(from: response.json(), number: cleaned)
    }

    static func parcel(from json: JSONValue, number: String) throws -> Parcel? {
        guard json.object != nil else {
            throw CarrierError.unexpectedResponse(L("odpowiedź InPost nie jest obiektem JSON"))
        }
        let rawStatus = json["status"].text
        let events = json["tracking_details"].array.compactMap { item -> TrackingEvent? in
            guard let raw = item["status"].text ?? item["origin_status"].text else { return nil }
            return TrackingEvent(
                date: item["datetime"].date,
                code: raw,
                title: StatusNormalizer.rawLabel(raw, carrier: .inpost) ?? raw,
                place: item["agency"].text,
                status: TrackerSupport.known(StatusNormalizer.normalize(raw, carrier: .inpost))
            )
        }
        guard rawStatus != nil || !events.isEmpty else { return nil }

        var parcel = Parcel(carrier: .inpost, trackingNumber: number)
        parcel.status = StatusNormalizer.normalize(rawStatus, carrier: .inpost)
        TrackerSupport.applyHistory(events, to: &parcel)
        parcel.rawStatus = rawStatus ?? TrackerSupport.currentEvent(of: parcel.events)?.code
        // ShipX podaje same kody — opis po polsku bierzemy ze słownika statusów (albo wcale).
        parcel.statusText = StatusNormalizer.rawLabel(parcel.rawStatus, carrier: .inpost)

        let attributes = json["custom_attributes"]
        let machine = attributes["target_machine_detail"]
        let machineID = attributes["target_machine_id"].text
        let (postalCode, city) = TrackerSupport.splitPostalLine(machine.at("address.line2").text)
        var point = PickupPoint(
            name: machine["name"].text ?? machineID,
            street: machine.at("address.line1").text,
            postalCode: postalCode,
            city: city,
            hint: machine["location_description"].text
        )
        if let latitude = machine.at("location.latitude").double, let longitude = machine.at("location.longitude").double {
            let location = GeoPoint(latitude: latitude, longitude: longitude)
            if location.isValid { point.location = location }
        }
        let service = (json["service"].text ?? json["type"].text ?? "").lowercased()
        if !point.isEmpty {
            parcel.pickupPoint = point
            let types = machine["type"].array.compactMap { $0.text?.lowercased() }
            // PaczkoPunkt („pop”) to punkt partnerski; wszystko inne z identyfikatorem maszyny to automat.
            parcel.deliveryMethod = types.contains("pop") && !types.contains("parcel_locker") ? .pickupPoint : .locker
        } else if service.contains("locker") {
            parcel.deliveryMethod = .locker
        } else if service.contains("courier") || service.contains("letter") {
            parcel.deliveryMethod = .door
        }

        parcel.finalize()
        if parcel.shippedAt == nil {
            parcel.shippedAt = json["created_at"].date
        }
        if parcel.statusChangedAt == nil {
            parcel.statusChangedAt = json["updated_at"].date
        }
        return parcel
    }
}

// MARK: - DPD

/// DPD Polska — strona śledzenia `tracktrace.dpd.com.pl` (formularz → fragment HTML z tabelą historii).
///
/// Kruche z natury: gdy DPD zmieni znaczniki, tabela zniknie i numer będzie wyglądał na nieznany.
public struct DPDNumberTracker: NumberTracker {
    public var carrier: Carrier { .dpd }

    public init() {}

    public func track(number: String, keys: APIKeys, http: HTTPSession) async throws -> Parcel? {
        let cleaned = CarrierDetector.clean(number)
        guard !cleaned.isEmpty else { return nil }
        let url = try TrackerSupport.url("https://tracktrace.dpd.com.pl/findPackage")
        let request = HTTPRequest.form("POST", url, fields: [("q", cleaned), ("typ", "1")], headers: [
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            "Accept-Language": "pl-PL,pl;q=0.9",
            "User-Agent": TrackerSupport.browserUserAgent,
        ])
        let response = try await http.send(request)
        try TrackerSupport.requireSuccess(response)
        return Self.parcel(fromHTML: response.text, number: cleaned)
    }

    /// Wiersze `table.table-track`: data, godzina, opis, miejsce. Strona bez tabeli („Wprowadzono błędny numer
    /// przesyłki”) albo z pustą tabelą oznacza nieznany numer.
    static func parcel(fromHTML html: String, number: String) -> Parcel? {
        guard let rows = MarkupScanner.tableRows(in: html, tableClass: "table-track") else { return nil }
        let events = rows.compactMap { cells -> TrackingEvent? in
            guard cells.count >= 3, let title = cells[2].nilIfBlank else { return nil }
            return TrackingEvent(
                date: TolerantDate.parse("\(cells[0]) \(cells[1])") ?? TolerantDate.parse(cells[0]),
                title: title,
                place: cells.count > 3 ? cells[3].nilIfBlank : nil,
                status: TrackerSupport.describedStatus(title)
            )
        }
        guard !events.isEmpty else { return nil }
        var parcel = Parcel(carrier: .dpd, trackingNumber: number)
        TrackerSupport.applyHistory(events, to: &parcel)
        parcel.finalize()
        return parcel
    }
}

// MARK: - Poczta Polska / Pocztex

/// Poczta Polska i Pocztex — publiczna usługa SOAP „Śledzenie” (`sprawdzPrzesylke`) z ogólnodostępnym kontem.
public struct PocztaPolskaNumberTracker: NumberTracker {
    public var carrier: Carrier { .pocztex }

    public init() {}

    public func track(number: String, keys: APIKeys, http: HTTPSession) async throws -> Parcel? {
        let cleaned = CarrierDetector.clean(number)
        guard !cleaned.isEmpty else { return nil }
        let url = try TrackerSupport.url("https://tt.poczta-polska.pl/Sledzenie/services/Sledzenie")
        let request = HTTPRequest(method: "POST", url: url, headers: [
            "Content-Type": "text/xml; charset=utf-8",
            "SOAPAction": "\"\"",
            "User-Agent": TrackerSupport.browserUserAgent,
        ], body: Data(Self.envelope(number: cleaned).utf8))
        let response = try await http.send(request)
        try TrackerSupport.requireSuccess(response)
        return try Self.parcel(fromXML: response.text, number: cleaned)
    }

    /// Koperta SOAP z nagłówkiem WS-Security (UsernameToken) — konto `sledzeniepp` / `PPSA` jest publiczne,
    /// podane w dokumentacji usługi. `Nonce` i `Created` są stałe: serwer ich nie weryfikuje.
    static func envelope(number: String) -> String {
        let oasis = "http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss"
        return """
        <soapenv:Envelope xmlns:sled="http://sledzenie.pocztapolska.pl" xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/">
            <soapenv:Header>
                <wsse:Security soapenv:mustUnderstand="1" xmlns:wsse="\(oasis)-wssecurity-secext-1.0.xsd">
                    <wsse:UsernameToken wsu:Id="UsernameToken-2" xmlns:wsu="\(oasis)-wssecurity-utility-1.0.xsd">
                        <wsse:Username>sledzeniepp</wsse:Username>
                        <wsse:Password Type="\(oasis)-username-token-profile-1.0#PasswordText">PPSA</wsse:Password>
                        <wsse:Nonce EncodingType="\(oasis)-soap-message-security-1.0#Base64Binary">X41PkdzntfgpowZsKegMFg==</wsse:Nonce>
                        <wsu:Created>2011-12-08T07:59:28.656Z</wsu:Created>
                    </wsse:UsernameToken>
                </wsse:Security>
            </soapenv:Header>
            <soapenv:Body>
                <sled:sprawdzPrzesylke>
                    <sled:numer>\(escapeXML(number))</sled:numer>
                </sled:sprawdzPrzesylke>
            </soapenv:Body>
        </soapenv:Envelope>
        """
    }

    static func escapeXML(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for char in text {
            switch char {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "'": result += "&apos;"
            default: result.append(char)
            }
        }
        return result
    }

    /// Czyta `sprawdzPrzesylkeResponse/return`. Status ujemny (-1 brak przesyłki, -2 błędny numer, -99 błąd usługi)
    /// albo brak zdarzeń (status 2: numer jest w systemie, ale nic się jeszcze nie wydarzyło) → `nil`.
    static func parcel(fromXML xml: String, number: String) throws -> Parcel? {
        let root = MarkupNode.parse(xml)
        guard let result = root.descendant("return") else {
            if let fault = root.descendant("faultstring")?.value {
                throw CarrierError.unexpectedResponse(L("Poczta Polska: \(fault)"))
            }
            throw CarrierError.unexpectedResponse(L("brak wyniku w odpowiedzi Poczty Polskiej"))
        }
        if let status = result.value(at: "status").flatMap({ Int($0) }), status < 0 {
            return nil
        }
        guard let data = result.child("danePrzesylki"), !data.isNil else { return nil }

        let events = (data.child("zdarzenia")?.children(named: "zdarzenie") ?? []).compactMap { node -> TrackingEvent? in
            let code = node.value(at: "kod")
            let name = node.value(at: "nazwa")
            guard let title = name ?? code else { return nil }
            return TrackingEvent(
                date: node.value(at: "czas").flatMap(TolerantDate.parse),
                code: code,
                title: title,
                detail: node.value(at: "przyczyna.nazwa"),
                place: node.value(at: "jednostka.nazwa"),
                status: TrackerSupport.tableStatus(code, carrier: .pocztex) ?? TrackerSupport.describedStatus(name)
            )
        }
        guard !events.isEmpty else { return nil }

        var parcel = Parcel(carrier: .pocztex, trackingNumber: number)
        TrackerSupport.applyHistory(events, to: &parcel)
        parcel.rawStatus = TrackerSupport.currentEvent(of: parcel.events)?.code
        // Rodzaj przesyłki („Pocztex Kurier 48”, „Przesyłka polecona”) — jedyny opis, jaki Poczta podaje.
        parcel.carrierTitle = data.value(at: "rodzPrzes")
        parcel.isInternational = TrackerSupport.international(from: data.value(at: "krajNadania"),
                                                             to: data.value(at: "krajPrzezn"))
        parcel.originPlace = data.value(at: "urzadNadania.nazwa") ?? Self.foreignCountry(data.value(at: "krajNadania"))
        parcel.destinationPlace = data.value(at: "urzadPrzezn.nazwa") ?? Self.foreignCountry(data.value(at: "krajPrzezn"))
        parcel.finalize()
        if parcel.shippedAt == nil {
            parcel.shippedAt = data.value(at: "dataNadania").flatMap(TolerantDate.parse)
        }
        return parcel
    }

    /// Nazwa kraju jako miejsce — tylko dla zagranicy; „Polska” nic użytkownikowi nie mówi.
    private static func foreignCountry(_ name: String?) -> String? {
        guard let name = name?.nilIfBlank, StatusNormalizer.fold(name) != "polska" else { return nil }
        return name
    }
}

// MARK: - ORLEN Paczka

/// ORLEN Paczka — endpoint JSONP strony nadawania (`nadaj.orlenpaczka.pl/parcel/api-status`).
public struct OrlenNumberTracker: NumberTracker {
    public var carrier: Carrier { .orlen }
    private let now: @Sendable () -> Date

    public init() {
        self.init(now: { Date() })
    }

    init(now: @escaping @Sendable () -> Date) {
        self.now = now
    }

    public func track(number: String, keys: APIKeys, http: HTTPSession) async throws -> Parcel? {
        let cleaned = CarrierDetector.clean(number)
        guard !cleaned.isEmpty else { return nil }
        // Parametr `_` to znacznik czasu przeciw pamięci podręcznej — tak jak robi to jQuery na stronie.
        let query = [("id", cleaned), ("jsonp", "callback"), ("_", String(Int(now().timeIntervalSince1970)))]
        guard let url = FormEncoding.url("https://nadaj.orlenpaczka.pl/parcel/api-status", query: query) else {
            throw CarrierError.unexpectedResponse(L("nie udało się zbudować adresu zapytania"))
        }
        let response = try await http.send(.get(url, headers: [
            "Accept": "*/*",
            "User-Agent": TrackerSupport.browserUserAgent,
        ]))
        if response.status == 204 || response.status == 404 { return nil }
        try TrackerSupport.requireSuccess(response)
        return try Self.parcel(fromJSONP: response.text, number: cleaned)
    }

    /// `callback({...});` → `{...}`. Tekst, który nie jest wywołaniem funkcji, wraca bez zmian.
    static func unwrapJSONP(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let open = trimmed.firstIndex(of: "("), let close = trimmed.lastIndex(of: ")"), open < close else {
            return trimmed
        }
        let functionName = trimmed[..<open]
        guard !functionName.isEmpty, functionName.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "$" || $0 == "." }) else {
            return trimmed
        }
        return String(trimmed[trimmed.index(after: open)..<close])
    }

    /// Nieznany numer to `callback({"err":1003});`; poprawna odpowiedź ma `status: "OK"` i `history[]`.
    static func parcel(fromJSONP text: String, number: String) throws -> Parcel? {
        guard let json = try? JSONValue.parse(unwrapJSONP(text)), json.object != nil else {
            throw CarrierError.unexpectedResponse(L("odpowiedź ORLEN Paczki nie jest poprawnym JSONP"))
        }
        guard json["err"].isNull else { return nil }
        if let status = json["status"].text, status.uppercased() != "OK" { return nil }

        let events = json["history"].array.compactMap { item -> TrackingEvent? in
            let label = item["label"].text
            let short = item["labelShort"].text
            let code = item["code"].text
            guard let title = short ?? label ?? code else { return nil }
            return TrackingEvent(
                date: item["date"].date,
                code: code,
                title: title,
                detail: label == title ? nil : label,
                // Krótka etykieta jest pewniejsza: długa bywa zdaniem z pobocznymi informacjami („…potem zwrot”).
                status: TrackerSupport.tableStatus(code, carrier: .orlen)
                    ?? TrackerSupport.describedStatus(short) ?? TrackerSupport.describedStatus(label)
            )
        }
        guard !events.isEmpty else { return nil }

        var parcel = Parcel(carrier: .orlen, trackingNumber: number)
        parcel.statusText = json["label"].text
        TrackerSupport.applyHistory(events, to: &parcel)
        parcel.rawStatus = TrackerSupport.currentEvent(of: parcel.events)?.code
        parcel.finalize()
        return parcel
    }
}

// MARK: - FedEx (krajowy)

/// FedEx Polska — krajowy endpoint strony śledzenia ze stałym, publicznym kluczem `apikey`.
///
/// Zna tylko przesyłki krajowe; międzynarodowe wymagają `FedExNumberTracker` z danymi dewelopera.
public struct FedExPolandNumberTracker: NumberTracker {
    public var carrier: Carrier { .fedex }

    /// Klucz osadzony w publicznej stronie śledzenia krajowego FedEx — nie jest tajny ani przypisany do użytkownika.
    static let publicAPIKey = "l7xx492b4e2b8682483c979222bdd33216cf"

    public init() {}

    public func track(number: String, keys: APIKeys, http: HTTPSession) async throws -> Parcel? {
        let cleaned = CarrierDetector.clean(number)
        guard !cleaned.isEmpty else { return nil }
        guard let url = FormEncoding.url("https://api1.emea.fedex.com/fds2-tracking/trck-v1/info", query: [("trackingKey", cleaned)]) else {
            throw CarrierError.unexpectedResponse(L("nie udało się zbudować adresu zapytania"))
        }
        let response = try await http.send(.get(url, headers: [
            "Accept": "application/json",
            "apikey": Self.publicAPIKey,
            "User-Agent": TrackerSupport.browserUserAgent,
        ]))
        // Nieznany numer: 204 bez treści.
        if response.status == 204 || response.status == 404 { return nil }
        try TrackerSupport.requireSuccess(response)
        guard response.text.nilIfBlank != nil else { return nil }
        return try Self.parcel(from: response.json(), number: cleaned)
    }

    static func parcel(from json: JSONValue, number: String) throws -> Parcel? {
        guard json.object != nil else {
            throw CarrierError.unexpectedResponse(L("odpowiedź FedEx nie jest obiektem JSON"))
        }
        // Pola przychodzą w camelCase (`events`, `eventDate`); wariant z wielkiej litery tolerujemy na zapas.
        let events = json.first("events", "Events").array.compactMap { item -> TrackingEvent? in
            guard let name = item.first("eventName", "EventName").text else { return nil }
            return TrackingEvent(
                date: item.first("eventDate", "EventDate").date,
                code: item.first("eventCode", "EventCode").text,
                title: name,
                place: item.first("depot", "Depot").text,
                status: TrackerSupport.describedStatus(name)
            )
        }
        guard !events.isEmpty else { return nil }

        var parcel = Parcel(carrier: .fedex, trackingNumber: number)
        TrackerSupport.applyHistory(events, to: &parcel)
        parcel.rawStatus = TrackerSupport.currentEvent(of: parcel.events)?.code
        parcel.originPlace = json.first("shipmentDepot", "ShipmentDepot").text
        parcel.destinationPlace = json.first("deliveryDepot", "DeliveryDepot").text
        parcel.finalize()
        if parcel.shippedAt == nil {
            parcel.shippedAt = json.first("shipmentDate", "ShipmentDate").date
        }
        return parcel
    }
}
