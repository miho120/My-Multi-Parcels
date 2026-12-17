import Foundation

// Śledzenie po numerze przez publiczne strony przewoźników (UPS, DHL, FedEx) — bez kluczy API.
//
// Każdy klient otwiera w przeglądarce aplikacji (`WebPageCapture`) tę samą stronę, do której prowadzi przycisk
// „Otwórz stronę przewoźnika”, i czyta odpowiedź, którą strona pobiera, żeby pokazać status. Kształty tych
// odpowiedzi nie są udokumentowane i mogą się zmienić bez zapowiedzi, dlatego parsery szukają danych także poza
// spodziewanym miejscem, a ich błędy opisują, co przyszło — to trafia do dziennika w aplikacji.

/// Wspólne drobiazgi parserów odpowiedzi przechwyconych ze stron.
enum WebTracking {
    /// JSON z przechwyconej odpowiedzi. Kod spoza 2xx albo treść inna niż JSON to błąd z opisem do dziennika.
    static func json(_ result: WebCaptureResult, carrierName: String) throws -> JSONValue {
        guard (200..<300).contains(result.status) else {
            if result.status == 429 { throw CarrierError.rateLimited }
            throw HTTPError.status(result.status, prefix: Redactor.text(String(result.text.prefix(160))))
        }
        do {
            return try JSONValue.parse(result.body)
        } catch {
            let prefix = Redactor.text(String(result.text.prefix(120)))
            throw CarrierError.unexpectedResponse(L("strona \(carrierName) zwróciła treść inną niż dane śledzenia: \(prefix)"))
        }
    }

    /// Pierwszy obiekt (w głąb), który ma któreś z podanych pól — gdy dane nie leżą tam, gdzie zwykle.
    static func firstObject(in json: JSONValue, withAnyKey keys: [String], maxDepth: Int = 6) -> JSONValue? {
        guard maxDepth >= 0 else { return nil }
        switch json {
        case .object(let fields):
            if keys.contains(where: { fields[$0] != nil }) { return json }
            for name in fields.keys.sorted() {
                if let value = fields[name], let found = firstObject(in: value, withAnyKey: keys, maxDepth: maxDepth - 1) {
                    return found
                }
            }
            return nil
        case .array(let items):
            for item in items {
                if let found = firstObject(in: item, withAnyKey: keys, maxDepth: maxDepth - 1) { return found }
            }
            return nil
        default:
            return nil
        }
    }

    /// Kształt odpowiedzi do komunikatu o błędzie: same nazwy pól, bez wartości.
    static func shape(_ json: JSONValue) -> String {
        guard let fields = json.object else { return L("odpowiedź nie jest obiektem") }
        let names = fields.keys.sorted().prefix(12).joined(separator: ", ")
        return names.isEmpty ? L("pusty obiekt") : "pola: \(names)"
    }

    /// Szkielet danych: nazwy pól z zagnieżdżeniem, bez żadnych wartości. `klucz?` to pole puste (null),
    /// `klucz:[…]` lista — opisana pierwszym elementem.
    static func outline(_ json: JSONValue, depth: Int = 5) -> String {
        switch json {
        case .object(let fields):
            guard depth > 0 else { return "{…}" }
            let parts = fields.keys.sorted().map { name -> String in
                switch fields[name] ?? .null {
                case .null: return "\(name)?"
                case .object(let inner): return "\(name):\(outline(.object(inner), depth: depth - 1))"
                case .array(let items): return "\(name):\(outline(.array(items), depth: depth - 1))"
                default: return name
                }
            }
            return "{\(parts.joined(separator: ","))}"
        case .array(let items):
            guard let first = items.first else { return "[]" }
            switch first {
            case .object, .array: return depth > 0 ? "[\(outline(first, depth: depth - 1))]" : "[…]"
            default: return "[…]"
            }
        default:
            return "…"
        }
    }
}

extension WebCaptureResult {
    /// Szkielet odpowiedzi JSON (nazwy pól bez wartości), przycięty do `limit` znaków — do diagnostyki, gdy strona
    /// przewoźnika zmieni kształt danych. `nil`, gdy treść nie jest obiektem ani listą JSON.
    public func outline(limit: Int = 700) -> String? {
        guard let json = try? JSONValue.parse(body) else { return nil }
        switch json {
        case .object, .array: break
        default: return nil
        }
        let text = WebTracking.outline(json)
        return text.count > limit ? String(text.prefix(limit)) + "…" : text
    }
}

// MARK: - UPS

/// UPS — strona `ups.com/track`. Strona pobiera status zapytaniem `…/track/api/Track/GetStatus`.
public struct UPSWebNumberTracker: NumberTracker {
    public var carrier: Carrier { .ups }
    public var usesBrowser: Bool { true }
    private let browser: any WebPageCapture

    static let responseMarker = "/track/api/Track/GetStatus"

    public init(browser: any WebPageCapture) {
        self.browser = browser
    }

    public func track(number: String, keys: APIKeys, http: HTTPSession) async throws -> Parcel? {
        let cleaned = CarrierDetector.clean(number)
        guard !cleaned.isEmpty, let page = Carrier.ups.trackingPageURL(for: cleaned) else { return nil }
        let result = try await browser.capture(WebCaptureRequest(pageURL: page, responseMarker: Self.responseMarker))
        return try Self.parcel(from: WebTracking.json(result, carrierName: "UPS"), number: cleaned)
    }

    static func parcel(from json: JSONValue, number: String) throws -> Parcel? {
        let listed = json["trackDetails"][0]
        let found = listed.object != nil
            ? listed
            : WebTracking.firstObject(in: json, withAnyKey: ["shipmentProgressActivities", "packageStatusType"])
        guard let detail = found else {
            // Poprawna odpowiedź bez szczegółów to nieznany numer; inny `statusCode` to odmowa albo awaria strony.
            let code = json["statusCode"].text
            if code == "200" { return nil }
            throw CarrierError.unexpectedResponse(
                L("strona UPS nie zwróciła danych paczki (statusCode \(code ?? "?"); \(WebTracking.shape(json)))")
            )
        }

        let dayFirst = isDayFirst(detail)
        var scans = detail["shipmentProgressActivities"].array.map { item in
            (item: item, date: date(of: item, dayFirst: dayFirst))
        }
        // Od najstarszego: etap (kamień milowy) bywa podany tylko przy zdarzeniu, które go zaczyna.
        let dates = scans.compactMap(\.date)
        if let first = dates.first, let last = dates.last, first > last {
            scans.reverse()
        }
        var stage: ParcelStatus?
        var events: [TrackingEvent] = []
        for scan in scans {
            let item = scan.item
            let milestone = item.at("milestone.name").text ?? item["milestoneName"].text ?? item["milestone"].text
            if let own = milestoneStatus(milestone) {
                stage = own
            }
            guard let title = item["activityScan"].text.map(MarkupEntities.decodeLabel)?.nilIfBlank else { continue }
            let code = item["actCode"].text?.nilIfBlank
            let described = textStatus(title)
            let status: ParcelStatus?
            if UPSTracking.confirmsTransit(title) {
                status = .inTransit
            } else if let described, described == .exception || described == .returned || described == .readyForPickup {
                // Problem albo oczekiwanie w punkcie widać tylko w opisie — etap mówi wtedy „w drodze” albo „doręczono”.
                status = described
            } else {
                status = stage ?? activityStatus(code) ?? described
            }
            events.append(TrackingEvent(date: scan.date, code: code, title: title,
                                        place: item["location"].text.map(MarkupEntities.decodeLabel)?.nilIfBlank, status: status))
        }

        let statusText = detail["packageStatus"].text.map(MarkupEntities.decodeLabel)?.nilIfBlank
        let type = detail["packageStatusType"].text?.nilIfBlank
        guard !events.isEmpty || statusText != nil || type != nil else {
            // Nieznany numer: wpis z kodem błędu i bez danych. Wpis bez jednego i drugiego to zmieniony kształt.
            if detail["errorCode"].text?.nilIfBlank != nil || detail["errorText"].text?.nilIfBlank != nil { return nil }
            throw CarrierError.unexpectedResponse(L("strona UPS zwróciła dane w nieznanym kształcie: \(WebTracking.outline(detail, depth: 3))"))
        }

        var parcel = Parcel(carrier: .ups, trackingNumber: number)
        parcel.statusText = statusText
        parcel.rawStatus = type ?? detail["packageStatusCode"].text

        let atAccessPoint = accessPointStatus(statusText)
        let described = textStatus(statusText)
        let current = detail["milestones"].array.last { $0["isCurrent"].bool == true }
        let milestone = milestoneStatus(current?["name"].text)
        var status = TrackerSupport.tableStatus(type, carrier: .ups) ?? milestone ?? described ?? .unknown
        // Typ statusu jest zgrubny: „w drodze” obejmuje też wydanie do doręczenia i oczekiwanie w punkcie.
        if status == .inTransit {
            if milestone == .outForDelivery || described == .outForDelivery {
                status = .outForDelivery
            } else if described == .readyForPickup {
                status = .readyForPickup
            }
        }
        if status == .delivered, atAccessPoint == .readyForPickup {
            status = .readyForPickup
        }
        parcel.status = status
        UPSTracking.applyHistory(events, to: &parcel)

        if parcel.status == .delivered {
            if events.isEmpty {
                parcel.deliveredAt = localDate(detail["deliveredDate"].text, time: detail["deliveredTime"].text,
                                               offset: nil, dayFirst: dayFirst)
            }
        } else if !parcel.status.isTerminal, parcel.status != .readyForPickup {
            let reference = localDate(json["trackedDateTime"].text, time: nil, offset: nil, dayFirst: dayFirst)
                ?? parcel.events.first?.date ?? Date()
            applySchedule(detail, reference: reference, dayFirst: dayFirst, to: &parcel)
        }
        UPSTracking.applyRoute(from: detail["shipFromAddress"], to: detail["shipToAddress"], parcel: &parcel)
        parcel.finalize()
        return parcel
    }

    /// Nowsza wersja strony potrafi zwrócić tylko nazwę miesiąca i dzień bez roku.
    /// Wybieramy rok najbliższy zapytaniu (w grudniu styczniowa dostawa jest w następnym roku).
    private static func scheduledDay(_ detail: JSONValue, reference: Date, dayFirst: Bool) -> Date? {
        let date = detail["scheduledDeliveryDate"].text
        let parts = detail["scheduledDeliveryDateDetail"]
        let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        guard let key = parts["monthCMSKey"].text?.lowercased().split(separator: ".").last,
              let index = months.firstIndex(of: String(key)), let day = parts["dayNum"].int,
              (1...31).contains(day) else { return localDate(date, time: nil, offset: nil, dayFirst: dayFirst) }
        let calendar = TolerantDate.warsawCalendar
        let month = index + 1
        // Jednoznaczny miesiąc rozstrzyga też, czy „04/05” to 4 maja czy 5 kwietnia.
        if let pair = leadingPair(date), (pair.first == month && pair.second == day) || (pair.first == day && pair.second == month) {
            return localDate(date, time: nil, offset: nil, dayFirst: pair.first == day)
        }
        if let full = localDate(date, time: nil, offset: nil, dayFirst: dayFirst) { return full }
        let delta = month - calendar.component(.month, from: reference)
        let yearOffset = delta < -6 ? 1 : delta > 6 ? -1 : 0
        let year = parts["year"].int ?? (calendar.component(.year, from: reference) + yearOffset)
        let components = DateComponents(year: year, month: month, day: day)
        guard (2000...9999).contains(year), components.isValidDate(in: calendar) else { return nil }
        return calendar.date(from: components)
    }

    private static func applySchedule(_ detail: JSONValue, reference: Date, dayFirst: Bool, to parcel: inout Parcel) {
        guard let day = scheduledDay(detail, reference: reference, dayFirst: dayFirst) else { return }
        parcel.etaFrom = day
        let offset = zoneOffset(detail.at("shipmentGMTInfo.shipToGMTOffset").text)
        var calendar = TolerantDate.warsawCalendar
        if let offset, let zone = TimeZone(secondsFromGMT: offset) { calendar.timeZone = zone }
        func at(_ text: Substring) -> Date? {
            guard let seconds = clock(String(text)) else { return nil }
            var components = TolerantDate.warsawCalendar.dateComponents([.year, .month, .day], from: day)
            components.hour = seconds / 3600
            components.minute = seconds % 3600 / 60
            components.second = seconds % 60
            return calendar.date(from: components)
        }
        for field in ["packageStatusTime", "scheduledDeliveryTime"] {
            guard let raw = detail[field].text else { continue }
            // „08:30–12:30”, „Between 8:30 A.M. and 12:30 P.M.” i wersje lokalizowane.
            let text = MarkupEntities.decodeLabel(raw).lowercased().replacingOccurrences(of: ".", with: "")
                .replacingOccurrences(of: " am", with: "am").replacingOccurrences(of: " pm", with: "pm")
            let range = text.split { !$0.isLetter && !$0.isNumber && $0 != ":" }.filter { $0.contains(":") }
            guard let first = range.first, let from = at(first) else { continue }
            if range.count == 2, let to = at(range[1]), from < to {
                parcel.etaFrom = from
                parcel.etaTo = to
                return
            } else if range.count == 1 {
                parcel.etaFrom = from
            }
        }
    }

    /// Etap z nazwy kamienia milowego: klucza strony („cms.stapp.outForDelivery”) albo nazwy po angielsku / po polsku.
    static func milestoneStatus(_ name: String?) -> ParcelStatus? {
        guard let name = name?.nilIfBlank else { return nil }
        let text = StatusNormalizer.fold(MarkupEntities.decodeLabel(name)).filter { !$0.isWhitespace }
        func has(_ fragments: String...) -> Bool {
            fragments.contains { text.contains($0) }
        }
        if has("outfordelivery", "wdoreczeniu", "dodoreczenia") { return .outForDelivery }
        if has("delivered", "doreczon", "dostarczon") { return .delivered }
        if has("label", "orderreceived", "etykiet", "manifest") { return .created }
        if has("shipped", "ontheway", "haveyourpackage", "transit", "wdrodze", "mamytwoja", "wyslan", "nadan") { return .inTransit }
        return nil
    }

    /// Etap z kodu zdarzenia — tylko kody o jednym, pewnym znaczeniu.
    static func activityStatus(_ code: String?) -> ParcelStatus? {
        switch code?.uppercased() {
        case "MP": return .created
        case "OR", "AR", "DP", "EP", "IP": return .inTransit
        default: return nil
        }
    }

    /// Status z opisu słownego. Ogólne reguły mylą się na słownictwie UPS („Pickup Scan”, „Shipment Ready for UPS”
    /// to początek drogi), więc oczekiwanie na odbiór rozpoznajemy wyłącznie dla punktów Access Point.
    static func textStatus(_ text: String?) -> ParcelStatus? {
        if let atPoint = accessPointStatus(text) { return atPoint }
        guard let text = text?.nilIfBlank, let status = TrackerSupport.describedStatus(text) else { return nil }
        guard status == .readyForPickup else { return status }
        let folded = StatusNormalizer.fold(text)
        return folded.contains("ready for ups") || folded.contains("label") ? .created : .inTransit
    }

    /// Punkt UPS Access Point: paczka „doręczona do punktu” czeka na odbiorcę, a nie jest doręczona.
    static func accessPointStatus(_ text: String?) -> ParcelStatus? {
        guard let text = text?.nilIfBlank else { return nil }
        let folded = StatusNormalizer.fold(text)
        guard folded.contains("access point") else { return nil }
        func has(_ fragments: String...) -> Bool {
            fragments.contains { folded.contains($0) }
        }
        if has("picked up", "collected", "odebran", "odebrano") { return .delivered }
        if has("ready", "available", "awaiting", "delivered to", "gotow", "oczekuje", "czeka", "dostarczono do", "doreczono do") {
            return .readyForPickup
        }
        return nil
    }

    // MARK: Daty

    /// Czas zdarzenia: najpierw jednoznaczny zapis GMT, potem data i godzina w zapisie strony.
    static func date(of item: JSONValue, dayFirst: Bool) -> Date? {
        if let day = UPSTracking.compactDay(item["gmtDate"].text) {
            let days = TolerantDate.daysFromCivil(year: day.year, month: day.month, day: day.day)
            return Date(timeIntervalSince1970: Double(days) * 86_400 + Double(clock(item["gmtTime"].text) ?? 0))
        }
        return localDate(item["date"].text, time: item["time"].text, offset: item["gmtOffset"].text, dayFirst: dayFirst)
    }

    /// Kolejność dnia i miesiąca w datach „a/b/rrrr”. UPS formatuje je według języka strony, więc ustalamy ją z danych.
    static func isDayFirst(_ detail: JSONValue) -> Bool {
        let activities = detail["shipmentProgressActivities"].array
        // 1. Zdarzenie niesie też jednoznaczną datę GMT: pasuje do niej tylko jedna kolejność.
        for item in activities {
            guard let pair = leadingPair(item["date"].text), pair.first != pair.second,
                  let gmt = UPSTracking.compactDay(item["gmtDate"].text) else { continue }
            let gmtDays = TolerantDate.daysFromCivil(year: gmt.year, month: gmt.month, day: gmt.day)
            func near(month: Int, day: Int) -> Bool {
                guard (1...12).contains(month), (1...31).contains(day) else { return false }
                return abs(TolerantDate.daysFromCivil(year: pair.year, month: month, day: day) - gmtDays) <= 1
            }
            let asDayFirst = near(month: pair.second, day: pair.first)
            let asMonthFirst = near(month: pair.first, day: pair.second)
            if asDayFirst != asMonthFirst { return asDayFirst }
        }
        // 2. Zapis, w którym jedna z liczb nie może być miesiącem.
        let samples = activities.map { $0["date"].text } + [detail["deliveredDate"].text, detail["scheduledDeliveryDate"].text]
        for sample in samples {
            guard let pair = leadingPair(sample) else { continue }
            if pair.first > 12 { return true }
            if pair.second > 12 { return false }
        }
        // 3. Stronę otwieramy po polsku.
        return true
    }

    /// Dwie pierwsze liczby i rok z zapisu „a/b/rrrr”; `nil` dla innych zapisów (np. z rokiem na początku).
    static func leadingPair(_ text: String?) -> (first: Int, second: Int, year: Int)? {
        let parts = numbers(text)
        guard parts.count >= 3, parts[0].count <= 2, parts[1].count <= 2, parts[2].count == 4,
              let first = Int(parts[0]), let second = Int(parts[1]), let year = Int(parts[2]) else { return nil }
        return (first, second, year)
    }

    /// „10:25 A.M.”, „22:15”, „14:25:00” → sekundy od północy.
    static func clock(_ text: String?) -> Int? {
        let parts = numbers(text)
        guard parts.count >= 2, var hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
        let second = parts.count >= 3 ? (Int(parts[2]) ?? 0) : 0
        let marker = (text ?? "").lowercased().filter { $0.isLetter }
        if marker.hasPrefix("pm") {
            if hour < 12 { hour += 12 }
        } else if marker.hasPrefix("am"), hour == 12 {
            hour = 0
        }
        guard (0...23).contains(hour), (0...59).contains(minute), (0...59).contains(second) else { return nil }
        return hour * 3600 + minute * 60 + second
    }

    /// Data w zapisie strony („04/14/2026”, „14.04.2026”, „2026-04-14”) z opcjonalną godziną i przesunięciem strefy.
    /// Bez przesunięcia czas jest traktowany jako polski.
    static func localDate(_ date: String?, time: String?, offset: String?, dayFirst: Bool) -> Date? {
        var parts = numbers(date)
        if parts.count == 1, let compact = UPSTracking.compactDay(parts[0]) {
            parts = [String(compact.year), String(compact.month), String(compact.day)]
        }
        guard parts.count >= 3, let a = Int(parts[0]), let b = Int(parts[1]), let c = Int(parts[2]) else { return nil }
        var year = c, month = dayFirst ? b : a, day = dayFirst ? a : b
        if parts[0].count == 4 {
            year = a
            month = b
            day = c
        } else if parts[2].count != 4 {
            return nil
        } else if month > 12, day <= 12 {
            // Zapis sprzeczny z przyjętą kolejnością czytamy odwrotnie.
            swap(&month, &day)
        }
        guard (1...12).contains(month), (1...31).contains(day), year >= 2000,
              DateComponents(year: year, month: month, day: day).isValidDate(in: TolerantDate.warsawCalendar) else { return nil }

        let seconds = clock(time)
        if let seconds, let shift = zoneOffset(offset) {
            let days = TolerantDate.daysFromCivil(year: year, month: month, day: day)
            return Date(timeIntervalSince1970: Double(days) * 86_400 + Double(seconds - shift))
        }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        if let seconds {
            components.hour = seconds / 3600
            components.minute = (seconds % 3600) / 60
            components.second = seconds % 60
        }
        return TolerantDate.warsawCalendar.date(from: components)
    }

    /// „+08:00”, „-04:00” → sekundy na wschód od GMT.
    static func zoneOffset(_ text: String?) -> Int? {
        guard let text = text?.nilIfBlank, let sign = text.first, sign == "+" || sign == "-" else { return nil }
        let parts = numbers(text)
        guard let hours = parts.first.flatMap({ Int($0) }), hours <= 14 else { return nil }
        let minutes = parts.count >= 2 ? (Int(parts[1]) ?? 0) : 0
        guard minutes < 60 else { return nil }
        let total = hours * 3600 + minutes * 60
        return sign == "-" ? -total : total
    }

    /// Kolejne ciągi cyfr z napisu.
    private static func numbers(_ text: String?) -> [String] {
        (text ?? "").split(whereSeparator: { !($0.isASCII && $0.isNumber) }).map(String.init)
    }
}

// MARK: - DHL

/// DHL — strona `dhl.com/…/tracking.html`. Strona pobiera status zapytaniem `/utapi`, które odpowiada w tym samym
/// kształcie co oficjalne „Shipment Tracking – Unified API”, więc dane czyta parser klienta z kluczem.
public struct DHLWebNumberTracker: NumberTracker {
    public var carrier: Carrier { .dhl }
    public var usesBrowser: Bool { true }
    private let browser: any WebPageCapture

    static let responseMarker = "/utapi"

    public init(browser: any WebPageCapture) {
        self.browser = browser
    }

    /// Adres strony z parametrem, który od razu uruchamia wyszukiwanie.
    static func pageURL(for number: String) -> URL? {
        guard let base = Carrier.dhl.trackingPageURL(for: number) else { return nil }
        return URL(string: base.absoluteString + "&submit=1")
    }

    public func track(number: String, keys: APIKeys, http: HTTPSession) async throws -> Parcel? {
        let cleaned = CarrierDetector.clean(number)
        guard !cleaned.isEmpty, let page = Self.pageURL(for: cleaned) else { return nil }
        let result = try await browser.capture(WebCaptureRequest(pageURL: page, responseMarker: Self.responseMarker))
        // Nieznany numer: 404 z opisem „No result found”.
        if result.status == 404 { return nil }
        return try Self.parcel(from: WebTracking.json(result, carrierName: "DHL"), number: cleaned)
    }

    static func parcel(from json: JSONValue, number: String) throws -> Parcel? {
        let root = json["shipments"].array.isEmpty
            ? (WebTracking.firstObject(in: json, withAnyKey: ["shipments"]) ?? json)
            : json
        guard !root["shipments"].array.isEmpty else {
            // Nieznany numer: opis błędu ze `status: 404` albo pusta lista przesyłek.
            if json["status"].int == 404 || json.object?["shipments"] != nil { return nil }
            throw CarrierError.unexpectedResponse(L("strona DHL nie zwróciła danych paczki (\(WebTracking.shape(json)))"))
        }
        guard let parcel = DHLUnifiedNumberTracker.parcel(from: root, number: number) else {
            let shipment = root["shipments"][0]
            throw CarrierError.unexpectedResponse(L("strona DHL zwróciła dane w nieznanym kształcie: \(WebTracking.outline(shipment, depth: 3))"))
        }
        return parcel
    }
}

// MARK: - FedEx

/// FedEx — strona `fedex.com/fedextrack`. Strona pobiera status zapytaniem `…/track/v2/shipments`.
public struct FedExWebNumberTracker: NumberTracker {
    public var carrier: Carrier { .fedex }
    public var usesBrowser: Bool { true }
    private let browser: any WebPageCapture

    static let responseMarker = "/track/v2/shipments"

    public init(browser: any WebPageCapture) {
        self.browser = browser
    }

    public func track(number: String, keys: APIKeys, http: HTTPSession) async throws -> Parcel? {
        let cleaned = CarrierDetector.clean(number)
        guard !cleaned.isEmpty, let page = Carrier.fedex.trackingPageURL(for: cleaned) else { return nil }
        let result = try await browser.capture(WebCaptureRequest(pageURL: page, responseMarker: Self.responseMarker))
        if result.status == 404 { return nil }
        // Błędny numer: 400 z `errors[]` o kodach TRACKING.TRACKINGNUMBER.*.
        if result.status == 400, let json = try? JSONValue.parse(result.body) {
            let codes = json["errors"].array.compactMap { $0["code"].text?.uppercased() }
            if codes.contains(where: { $0.contains("TRACKINGNUMBER") || $0.contains("NOTFOUND") }) { return nil }
        }
        return try Self.parcel(from: WebTracking.json(result, carrierName: "FedEx"), number: cleaned)
    }

    static func parcel(from json: JSONValue, number: String) throws -> Parcel? {
        let listed = json.at("output.packages")[0]
        let found = listed.object != nil
            ? listed
            : WebTracking.firstObject(in: json, withAnyKey: ["scanEventList", "keyStatusCD"])
        guard let package = found else {
            // Nieznany numer: pusta lista paczek.
            if json["output"].object?["packages"] != nil { return nil }
            throw CarrierError.unexpectedResponse(L("strona FedEx nie zwróciła danych paczki (\(WebTracking.shape(json)))"))
        }

        let events = package["scanEventList"].array.compactMap { item -> TrackingEvent? in
            let code = item["statusCD"].text?.nilIfBlank
            let description = item["status"].text?.nilIfBlank
            guard let title = description ?? code else { return nil }
            return TrackingEvent(
                date: scanDate(item),
                code: code,
                title: title,
                detail: item["scanDetails"].text?.nilIfBlank,
                place: item["scanLocation"].text?.nilIfBlank,
                status: TrackerSupport.tableStatus(code, carrier: .fedex) ?? TrackerSupport.describedStatus(description)
            )
        }
        let keyCode = package["keyStatusCD"].text?.nilIfBlank
        let keyText = package.first("keyStatus", "mainStatus", "shortStatus").text?.nilIfBlank
        if package["isNotFound"].bool == true, events.isEmpty { return nil }
        guard !events.isEmpty || keyCode != nil || keyText != nil else {
            // Nieznany numer: wpis bez statusu i bez historii, z kodem błędu. Bez kodu błędu to zmieniony kształt.
            if package["errorList"].array.contains(where: { $0["code"].text?.nilIfBlank != nil }) { return nil }
            throw CarrierError.unexpectedResponse(L("strona FedEx zwróciła dane w nieznanym kształcie: \(WebTracking.outline(package, depth: 3))"))
        }

        var parcel = Parcel(carrier: .fedex, trackingNumber: number)
        parcel.rawStatus = keyCode
        parcel.statusText = keyText
        parcel.status = TrackerSupport.tableStatus(keyCode, carrier: .fedex)
            ?? TrackerSupport.tableStatus(package["statusBarCD"].text, carrier: .fedex)
            ?? TrackerSupport.describedStatus(keyText)
            ?? .unknown
        TrackerSupport.applyHistory(events, to: &parcel)

        parcel.deliveredAt = dateTime(package["actDeliveryDt"])
        if parcel.status != .delivered {
            let window = package["estDelTimeWindow"]
            if let begins = dateTime(window["estDelTmWindowStart"]) {
                parcel.etaFrom = begins
                parcel.etaTo = dateTime(window["estDelTmWindowEnd"])
            } else {
                parcel.etaFrom = dateTime(package["estDeliveryDt"])
            }
        }
        parcel.collectedFromSenderAt = dateTime(package["pickupDt"])
        parcel.shippedAt = parcel.collectedFromSenderAt ?? dateTime(package["shipDt"])
        parcel.originPlace = package.first("shipperCity", "originCity").text?.nilIfBlank
        parcel.destinationPlace = package.first("recipientCity", "destCity").text?.nilIfBlank
        parcel.finalize()
        return parcel
    }

    /// Data w zapisie ISO; puste pole strony („”) to brak daty.
    static func dateTime(_ value: JSONValue) -> Date? {
        guard let text = value.text?.nilIfBlank else { return nil }
        return TolerantDate.parse(text)
    }

    /// Zdarzenie niesie datę, godzinę i przesunięcie strefy w osobnych polach.
    static func scanDate(_ item: JSONValue) -> Date? {
        guard let day = item["date"].text?.nilIfBlank else { return nil }
        // Pełny znacznik czasu w polu daty („2026-12-08T14:01:00-05:00”) nie wymaga składania.
        if day.contains("T") { return TolerantDate.parse(day) }
        guard let time = item["time"].text?.nilIfBlank else { return TolerantDate.parse(day) }
        return TolerantDate.parse("\(day)T\(time)\(item["gmtOffset"].text?.nilIfBlank ?? "")")
    }
}
