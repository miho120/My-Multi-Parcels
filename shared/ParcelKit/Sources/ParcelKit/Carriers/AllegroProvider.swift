import Foundation

extension AccountSecrets {
    /// Widok wybrany przy łączeniu tego konta. Starsze sesje pozostają w widoku prywatnym.
    public var isAllegroBusiness: Bool {
        get { extra["allegroBusiness"] == "1" }
        set { extra["allegroBusiness"] = newValue ? "1" : nil }
    }
}

/// Allegro — zamówienia kupującego (eksperymentalnie).
///
/// Allegro nie ma publicznego API dla kupujących, więc — tak jak integracja Home Assistant
/// (stirante/polish_shipment_tracking) — aplikacja używa ciasteczka sesji strony (`QXLSESSID`)
/// i tych samych adresów, z których korzysta zakładka „Kupione”. Użytkownik loguje się na stronie Allegro
/// we wbudowanej przeglądarce; ciasteczko trafia do pęku kluczy.
///
/// Każda przesyłka zamówienia staje się paczką u właściwego przewoźnika (InPost, DPD…), więc gdy ten sam numer
/// zwraca też konto przewoźnika, wpis z Allegro tylko uzupełnia go o nazwę przedmiotu (patrz `ParcelMerger`).
public struct AllegroProvider: CookieLoginProvider {
    public let carrier: Carrier = .allegro

    static let apiBase = "https://api.allegro.pl"
    static let loginPage = "https://allegro.pl/logowanie"
    public static let businessPage = URL(string: "https://business.allegro.pl/")!
    static let ordersPage = "https://allegro.pl/moje-allegro/zakupy/kupione"
    static let cookieName = "QXLSESSID"
    static let ordersLimit = 25
    static let detailConcurrency = 5
    /// Zakończone zamówienia starsze niż tyle dni nie trafiają na listę (Allegro zwraca 25 ostatnich, także sprzed miesięcy).
    static let finishedCutoffDays: Double = 28
    /// Zamówienie wysłane w kilku paczkach Allegro potrafi oznaczyć jako doręczone po pierwszej z nich —
    /// przez tyle dni dopytujemy o status każdej paczki osobno.
    static let splitRecheckDays: Double = 30

    public init() {}

    // MARK: Logowanie

    public func makeCookieLogin() -> CookieLoginRequest {
        // Adres jest stałą — wymuszone rozpakowanie nie może zawieść.
        CookieLoginRequest(startURL: URL(string: Self.loginPage)!, cookieName: Self.cookieName, cookieDomain: "allegro.pl")
    }

    public func completeCookieLogin(cookie: String, _ context: ProviderContext) async throws -> String? {
        let value = Self.cleanCookie(cookie)
        guard !value.isEmpty else { return nil }
        let business = await context.secrets.value.isAllegroBusiness
        let response = try await context.http.send(try Self.request("/users", version: 2, cookie: value, business: business))
        // Ciasteczko istnieje także przed zalogowaniem — wtedy API odpowiada 401.
        if response.status == 401 || response.status == 403 {
            return nil
        }
        try Self.requireSuccess(response)
        let profile = response.jsonOrNull.at("accounts.allegro")
        guard profile.object != nil else { return nil }
        let login = profile["login"].text
        await context.secrets.update { secrets in
            secrets.cookies = [Self.cookieName: value]
        }
        // Konta bez nazwy logują się jako „client:<id>” — taki identyfikator nic użytkownikowi nie mówi.
        guard let login, !login.lowercased().hasPrefix("client:") else { return "Allegro" }
        return login
    }

    /// Przyjmuje samą wartość albo parę `QXLSESSID=…` (także z dalszymi atrybutami po średniku).
    static func cleanCookie(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.uppercased().hasPrefix(cookieName + "=") {
            value = String(value.dropFirst(cookieName.count + 1))
        }
        if let end = value.firstIndex(of: ";") {
            value = String(value[..<end])
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Żądania

    static func request(_ path: String, version: Int, query: [(String, String)] = [], cookie: String,
                        business: Bool = false) throws -> HTTPRequest {
        guard let url = FormEncoding.url(apiBase + path, query: query) else {
            throw CarrierError.unexpectedResponse(L("niepoprawny adres Allegro"))
        }
        return .get(url, headers: headers(cookie: cookie, accept: "application/vnd.allegro.public.v\(version)+json",
                                          business: business))
    }

    static func headers(cookie: String, accept: String, business: Bool) -> HTTPHeaders {
        var headers = HTTPHeaders()
        headers.add("Cookie", "\(cookieName)=\(cookie)")
        headers.add("Accept", accept)
        headers.add("Accept-Language", "pl-PL")
        headers.add("Referer", business ? businessPage.absoluteString : "https://allegro.pl/")
        if business { headers.add("Origin", "https://business.allegro.pl") }
        headers.add("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36")
        return headers
    }

    private static func requireSuccess(_ response: HTTPResponse) throws {
        if response.status == 429 {
            throw CarrierError.rateLimited
        }
        try response.requireSuccess()
    }

    /// Odpowiedź z zaporą antybotową (captcha) to nie wygasła sesja — ponowne logowanie nic by nie dało.
    static func isBotChallenge(_ response: HTTPResponse) -> Bool {
        guard response.status == 403 else { return false }
        let body = String(decoding: response.body.prefix(2_000), as: UTF8.self).lowercased()
        return body.contains("captcha")
    }

    private func get(_ path: String, version: Int, query: [(String, String)] = [], cookie: String,
                     _ context: ProviderContext) async throws -> HTTPResponse {
        let business = await context.secrets.value.isAllegroBusiness
        let response = try await context.http.send(try Self.request(path, version: version, query: query,
                                                                   cookie: cookie, business: business))
        if Self.isBotChallenge(response) {
            throw CarrierError.rateLimited
        }
        if response.status == 401 || response.status == 403 {
            throw CarrierError.needsLogin(L("Sesja Allegro wygasła — zaloguj się ponownie"))
        }
        return response
    }

    // MARK: Paczki

    public func fetchParcels(_ context: ProviderContext) async throws -> [Parcel] {
        try await fetchOrderPage(context).parcels
    }

    private struct MissingOrderList: Error {
        let counts: String
    }

    public func fetchOrderPage(_ context: ProviderContext) async throws -> (parcels: [Parcel], isPartial: Bool) {
        let secrets = await context.secrets.value
        guard let cookie = secrets.cookies[Self.cookieName]?.nilIfBlank else {
            throw CarrierError.needsLogin(L("Zaloguj się do Allegro ponownie"))
        }
        let response = try await get("/myorder-api/myorders", version: 3, query: [
            ("filter", "all"), ("limit", String(Self.ordersLimit)), ("offset", "0"), ("sort", "orderdate"), ("order", "DESC"),
        ], cookie: cookie, context)
        try Self.requireSuccess(response)
        let payload = response.jsonOrNull
        let page: (orders: [Order], isPartial: Bool)
        do {
            page = try Self.orders(from: payload)
        } catch let missing as MissingOrderList {
            // „Moje przesyłki” obejmują tylko aktywne paczki. Nie potwierdzają usunięcia zamówień.
            let parcels = try await activePackages(context, cookie: cookie, orders: payload, counts: missing.counts)
            return (parcels, true)
        }
        let now = context.now()
        let orders = page.orders.filter { !Self.isStale($0, now: now) }
        // Różne grupy mogą zawierać ten sam identyfikator zamówienia z różnymi listami paczek.
        // Pobieramy szczegóły raz na identyfikator, ale zachowujemy wszystkie przesyłki z listy.
        let groupsByID = Dictionary(grouping: orders, by: \.id)
        var verified: [String: [Parcel]] = [:]
        var requested = Set<String>()
        let ids = orders.compactMap { order -> String? in
            guard Self.needsDetails(order, now: now), requested.insert(order.id).inserted else { return nil }
            if groupsByID[order.id]?.count == 1, let digest = order.splitDigest {
                let matches = order.waybills.compactMap { bill in
                    context.previousParcels[Parcel.makeID(carrier: Self.carrier(for: bill), number: bill.number)]
                }
                if matches.count == order.waybills.count, matches.allSatisfy({
                    $0.status == .delivered && !$0.isOutgoing && !$0.archivedByCarrier && $0.terminalListDigest == digest
                }) {
                    verified[order.id] = matches
                    return nil
                }
            }
            return order.id
        }
        let details = try await fetchDetails(ids, cookie: cookie, context)
        try Task.checkCancellation()

        var seen = Set<String>()
        var parcels: [Parcel] = []
        for order in orders {
            let merged = details[order.id].map { Self.merging(order, details: $0) } ?? order
            let shipments = verified[order.id] ?? Self.parcels(from: merged)
            for var parcel in shipments where seen.insert(parcel.id).inserted {
                if secrets.isAllegroBusiness, parcel.manageURL?.absoluteString == Self.ordersPage {
                    parcel.manageURL = Self.businessPage.appendingPathComponent("moje-allegro/zakupy/kupione")
                }
                parcels.append(parcel)
            }
        }
        return (parcels, page.isPartial)
    }

    /// Odmowa dostępu albo limit żądań zatrzymuje kolejkę. Następną próbę zaplanuje aplikacja.
    private func fetchDetails(_ ids: [String], cookie: String, _ context: ProviderContext) async throws -> [String: JSONValue] {
        try await withThrowingTaskGroup(of: (String, JSONValue).self) { group in
            var results: [String: JSONValue] = [:]
            for (index, id) in ids.enumerated() {
                if index >= Self.detailConcurrency, let (key, value) = try await group.next() {
                    results[key] = value
                }
                try Task.checkCancellation()
                group.addTask {
                    do {
                        let response = try await self.get("/myorder-api/myorders/\(FormEncoding.escape(id))", version: 3,
                                                          cookie: cookie, context)
                        if response.status == 429 { throw CarrierError.rateLimited }
                        return (id, response.isSuccess ? response.jsonOrNull : .null)
                    } catch let error as CarrierError where error.requiresLogin || error == .rateLimited {
                        throw error
                    } catch {
                        // Awaria pojedynczego szczegółu nie pozbawia użytkownika wpisu z listy.
                        return (id, .null)
                    }
                }
            }
            for try await (key, value) in group { results[key] = value }
            return results
        }
    }

    // MARK: Model pośredni

    struct Waybill: Equatable, Sendable {
        var number: String
        var carrierID: String?
        var carrierName: String?
        var url: String?
        var pickupCode: String?
        var qrCode: String?
        var status: String?
        var label: String?
        var estimate: String?
    }

    struct Order: Equatable, Sendable {
        var id: String
        var status: String?
        var statusLabel: String?
        var orderDate: Date?
        var statusDate: Date?
        var seller: String?
        var titles: [String]
        var deliveryName: String?
        var pickupPoint: PickupPoint?
        var waybills: [Waybill]
        var estimate: String?
        var recipient: String?
        var recipientPhone: String?
        var destinationCity: String?
        var splitDigest: String?

        var isCancelled: Bool { status == "ORDER_CANCELLED" }

        var normalizedStatus: ParcelStatus {
            AllegroProvider.normalize(status)
        }
    }

    /// Statusy spoza tabeli to u Allegro etapy sprzed wysyłki (opłacone, pakowane…) — nadal „utworzona”.
    static func normalize(_ raw: String?) -> ParcelStatus {
        guard let raw = raw?.nilIfBlank else { return .unknown }
        let status = StatusNormalizer.normalize(raw, carrier: .allegro)
        return status == .unknown ? .created : status
    }

    /// Spłaszcza odpowiedź `myorders`: grupa to jeden koszyk, a każde zamówienie w niej ma własnego sprzedawcę,
    /// dostawę i status.
    private static func orders(from payload: JSONValue) throws -> (orders: [Order], isPartial: Bool) {
        // Allegro może zwrócić widok gościa z HTTP 200, nawet z pustą tablicą zamówień.
        if payload["viewMode"].text?.uppercased() == "ANONYMOUS" {
            throw CarrierError.needsLogin(L("Sesja Allegro wygasła — zaloguj się ponownie"))
        }
        var result: [Order] = []
        var groups: [JSONValue] = []
        var invalidLists = 0, invalidGroups = 0, invalidItems = 0
        // Rozpoznajemy tylko listy zamówień, nigdy dowolne obiekty z polem id.
        // Osobne sekcje profili mogą zawierać pustą listę obok wypełnionej.
        var sections = ["private", "business"].compactMap { payload.object?[$0] }
        for key in ["data", "result"] {
            let wrapper = payload[key]
            if !wrapper.first("orderGroups", "myorders", "myOrders").isNull {
                sections.append(wrapper)
            }
        }
        if case .array(let rows) = payload["orders"] {
            let purchases = rows.filter { $0["delivery"].object != nil || !$0["offers"].array.isEmpty }
            if !purchases.isEmpty {
                groups.append(.object(["myorders": .array(purchases)]))
                invalidItems += rows.count - purchases.count
            }
        }
        if sections.isEmpty || payload.object?["orderGroups"] != nil || !payload.first("myorders", "myOrders").isNull {
            sections.append(payload)
        }
        for section in sections {
            if section["viewMode"].text?.uppercased() == "ANONYMOUS" {
                throw CarrierError.needsLogin(L("Sesja Allegro wygasła — zaloguj się ponownie"))
            }
            let flat = section.first("myorders", "myOrders")
            if !flat.isNull { groups.append(section) }
            if case .array(let entries) = section["orderGroups"] {
                groups.append(contentsOf: entries)
            } else if flat.isNull || section.object?["orderGroups"] != nil {
                invalidLists += 1
            }
        }
        for group in groups {
            guard case .array(let items) = group.first("myorders", "myOrders", "orders") else {
                invalidGroups += 1
                continue
            }
            for item in items {
                if item["hiddenInMyOrders"].bool == true { continue }
                let id: String
                switch item["id"] {
                case .string(let value) where value.nilIfBlank != nil: id = value.trimmingCharacters(in: .whitespacesAndNewlines)
                case .int(let value): id = String(value)
                default:
                    invalidItems += 1
                    continue
                }
                let delivery = item["delivery"]
                var waybills: [Waybill] = []
                for entry in delivery.at("waybillsData.waybills").array {
                    guard let number = entry["waybillId"].text else { continue }
                    waybills.append(Waybill(
                        number: number,
                        carrierID: entry.at("carrier.id").text,
                        carrierName: entry.at("carrier.name").text,
                        url: entry.at("carrier.url").text,
                        pickupCode: entry.at("pickupCode.code").text,
                        qrCode: entry.at("pickupCode.qrCode").text
                    ))
                }
                var status = item.at("status.primary.status").text ?? delivery["status"].text
                if item["cancelled"].bool == true {
                    status = "ORDER_CANCELLED"
                }
                let point = delivery["generalDelivery"]
                var pickupPoint: PickupPoint?
                if point.object != nil {
                    let candidate = PickupPoint(name: point["name"].text, street: point.at("address.street").text,
                                                postalCode: point.at("address.code").text, city: point.at("address.city").text)
                    pickupPoint = candidate.isEmpty ? nil : candidate
                }
                let split = status?.uppercased() == "DELIVERED" && waybills.count >= 2 &&
                    waybills.count == delivery.at("waybillsData.waybills").array.count
                result.append(Order(
                    id: id,
                    status: status?.uppercased(),
                    statusLabel: item.at("status.primaryCustom.label").text,
                    orderDate: item["orderDate"].date,
                    statusDate: delivery["timestamp"].date,
                    seller: item.at("seller.login").text,
                    titles: item["offers"].array.compactMap { $0["title"].text?.nilIfBlank },
                    deliveryName: delivery["name"].text,
                    pickupPoint: pickupPoint,
                    waybills: waybills,
                    recipient: delivery["address"].recipientNameParts,
                    splitDigest: split ? Hex.encode(SHA256.hash(item.serialized())) : nil
                ))
            }
        }
        if groups.isEmpty, Self.orderTotal(payload) == .positive, invalidLists == 0 { invalidLists = 1 }
        let isPartial = invalidLists + invalidGroups + invalidItems > 0
        if isPartial && result.isEmpty {
            // Tylko liczniki. Nazwy pól spoza schematu i wartości mogą zawierać dane użytkownika.
            let counts = " [lists=\(invalidLists), groups=\(invalidGroups), items=\(invalidItems)]"
            if invalidLists > 0 { throw MissingOrderList(counts: counts) }
            throw CarrierError.unexpectedResponse(L("lista zamówień Allegro ma nieznany kształt") + counts)
        }
        return (result, isPartial)
    }

    /// Zakończone dawno temu zamówienie nie wraca na listę przy każdym odświeżeniu.
    static func isStale(_ order: Order, now: Date) -> Bool {
        guard order.normalizedStatus.isTerminal, let date = order.statusDate ?? order.orderDate else { return false }
        return now.timeIntervalSince(date) > finishedCutoffDays * 86_400
    }

    /// Szczegóły (status każdej paczki, współrzędne punktu, telefon odbiorcy) są potrzebne dla zamówień w toku
    /// oraz dla świeżych zamówień wysłanych w kilku paczkach.
    static func needsDetails(_ order: Order, now: Date) -> Bool {
        if !order.normalizedStatus.isTerminal { return true }
        guard order.waybills.count >= 2, !order.isCancelled, let ordered = order.orderDate else { return false }
        return now.timeIntervalSince(ordered) <= splitRecheckDays * 86_400
    }

    /// Nakłada odpowiedź szczegółów zamówienia: osobny status i opis każdej paczki, punkt odbioru, odbiorca.
    static func merging(_ order: Order, details: JSONValue) -> Order {
        guard let item = details.first("myorders", "myOrders").array.first(where: { $0["id"].text == order.id }) else { return order }
        var merged = order
        let address = item.at("delivery.address")
        merged.recipient = address.recipientNameParts ?? order.recipient
        merged.recipientPhone = address["phoneNumber"].text.flatMap(localPhone)
        merged.destinationCity = address["city"].text?.nilIfBlank

        let timelines = item["timelines"].array.filter { $0.object != nil }
        if item["timelines"].array.count != order.waybills.count { merged.splitDigest = nil }
        guard let first = timelines.first else { return merged }
        merged.estimate = estimate(first)

        for timeline in timelines {
            guard let number = timeline["waybillId"].text else { continue }
            var waybill = merged.waybills.first { $0.number == number }
                // Lista zamówień bywa spóźniona względem szczegółów — świeży numer jest tylko tutaj.
                ?? Waybill(number: number, carrierID: timeline.at("carrier.id").text, carrierName: timeline.at("carrier.name").text,
                           url: timeline.at("carrier.url").text)
            waybill.status = timeline["status"].text?.uppercased()
            waybill.label = timeline["label"].text
            waybill.estimate = estimate(timeline)
            if let index = merged.waybills.firstIndex(where: { $0.number == number }) {
                merged.waybills[index] = waybill
            } else {
                merged.waybills.append(waybill)
            }
        }

        if let point = timelines.lazy.map({ $0.at("pickup.point") }).first(where: { $0.object != nil }) {
            if let latitude = point.at("coordinates.lat").double, let longitude = point.at("coordinates.lon").double {
                let location = GeoPoint(latitude: latitude, longitude: longitude)
                if location.isValid {
                    var pickup = merged.pickupPoint ?? PickupPoint(name: point["name"].text)
                    pickup.location = location
                    merged.pickupPoint = pickup
                }
            }
            let hours = point["openingTimes"].array.compactMap { $0["value"].text?.nilIfBlank }
            if !hours.isEmpty, var pickup = merged.pickupPoint {
                pickup.hint = hours.joined(separator: ", ")
                merged.pickupPoint = pickup
            }
        }
        return merged
    }

    /// Tekstowa zapowiedź dostawy z osi czasu (np. „Przewidywana dostawa: jutro”).
    static func estimate(_ timeline: JSONValue) -> String? {
        let parts = timeline["details"].array.compactMap { detail -> String? in
            guard detail["type"].text == "TEXT" else { return nil }
            return detail["value"].text?.nilIfBlank
        }
        return parts.joined(separator: " ").nilIfBlank
    }

    /// Dziewięć cyfr polskiego numeru albo `nil`.
    static func localPhone(_ raw: String) -> String? {
        var digits = raw.filter(\.isNumber)
        if digits.hasPrefix("0048") { digits.removeFirst(4) }
        if digits.count == 11, digits.hasPrefix("48") { digits.removeFirst(2) }
        return digits.count == 9 ? digits : nil
    }

    // MARK: Mapowanie

    /// Jedna paczka na każdy numer przesyłki; zamówienie jeszcze bez numeru jest pojedynczym wpisem Allegro.
    static func parcels(from order: Order) -> [Parcel] {
        guard !order.waybills.isEmpty else {
            var parcel = Parcel(carrier: .allegro, trackingNumber: order.id, status: order.normalizedStatus)
            // Osobna przestrzeń identyfikatorów: numer zamówienia nie może zderzyć się z numerem przesyłki.
            parcel.id = Parcel.orderPrefix + Parcel.normalizeNumber(order.id)
            fill(&parcel, order: order, waybill: nil)
            return [parcel]
        }
        let single = order.waybills.count == 1
        // Sam status zamówienia bywa mylący. Potwierdzenie musi pochodzić z osi czasu każdego numeru.
        let digest = order.waybills.allSatisfy { $0.status == "DELIVERED" } ? order.splitDigest : nil
        return order.waybills.enumerated().map { index, waybill in
            let raw = order.isCancelled ? order.status : (waybill.status ?? order.status)
            let carrier = Self.carrier(for: waybill)
            var parcel = Parcel(carrier: carrier, trackingNumber: waybill.number, status: normalize(raw))
            fill(&parcel, order: order, waybill: waybill)
            parcel.terminalListDigest = digest
            if !single, let title = parcel.carrierTitle {
                parcel.carrierTitle = L("\(title) (paczka \(index + 1) z \(order.waybills.count))")
            }
            return parcel
        }
    }

    private static func fill(_ parcel: inout Parcel, order: Order, waybill: Waybill?) {
        let raw = order.isCancelled ? order.status : (waybill?.status ?? order.status)
        parcel.rawStatus = raw
        let label = order.isCancelled ? order.statusLabel : (waybill?.label ?? order.statusLabel)
        parcel.statusText = label?.nilIfBlank ?? StatusNormalizer.sourceLabel(for: parcel.status)
        parcel.sender = order.seller
        parcel.carrierTitle = title(order.titles)
        parcel.recipient = order.recipient
        parcel.recipientPhone = order.recipientPhone
        parcel.statusChangedAt = order.statusDate
        parcel.pickupCode = waybill?.pickupCode
        parcel.qrCode = waybill?.qrCode
        parcel.destinationPlace = order.pickupPoint?.city ?? order.destinationCity
        if let point = order.pickupPoint {
            parcel.pickupPoint = point
            parcel.deliveryMethod = isLocker(order.deliveryName, point.name) ? .locker : .pickupPoint
        } else if order.deliveryName != nil {
            parcel.deliveryMethod = .door
        }
        // Dla wpisu Allegro (zamówienie bez numeru albo dostawa Allegro) strona zamówień jest lepszym celem niż śledzenie.
        if parcel.carrier == .allegro {
            parcel.manageURL = waybill?.url.flatMap { URL(string: $0) } ?? URL(string: ordersPage)
        }

        var events: [TrackingEvent] = []
        if parcel.status != .created || order.orderDate == nil {
            events.append(TrackingEvent(date: order.statusDate, code: raw, title: parcel.statusText ?? "",
                                        detail: waybill?.estimate ?? order.estimate, status: parcel.status))
        }
        if let ordered = order.orderDate {
            let detail = parcel.status == .created ? (waybill?.estimate ?? order.estimate ?? label?.nilIfBlank) : nil
            events.append(TrackingEvent(date: ordered, code: "ORDERED", title: LS("Zamówienie złożone"), detail: detail,
                                        place: order.seller.map { "Sprzedawca: \($0)" }, status: .created))
        }
        parcel.events = events
        parcel.finalize()
        // Allegro nie podaje daty nadania; data zamówienia ani data statusu nią nie są.
        parcel.shippedAt = nil
    }

    /// Nazwa przedmiotu jako tytuł paczki; przy kilku przedmiotach z dopiskiem, ile ich jest jeszcze.
    static func title(_ titles: [String]) -> String? {
        guard let first = titles.first else { return nil }
        return titles.count > 1 ? "\(first) (+\(titles.count - 1))" : first
    }

    static func isLocker(_ texts: String?...) -> Bool {
        let folded = StatusNormalizer.fold(texts.compactMap { $0 }.joined(separator: " "))
        return ["paczkomat", "automat", "box", "locker"].contains { folded.contains($0) }
    }

    /// Przewoźnik przesyłki: najpierw adres śledzenia, potem identyfikator i nazwa, na końcu kształt numeru.
    static func carrier(for waybill: Waybill) -> Carrier {
        if let host = waybill.url.flatMap({ URL(string: $0)?.host?.lowercased() }), let match = carrier(inHost: host) {
            return match
        }
        let tokens = StatusNormalizer.fold("\(waybill.carrierID ?? "") \(waybill.carrierName ?? "")")
            .split(whereSeparator: { !($0.isLetter || $0.isNumber) })
            .map(String.init)
        if let match = carrier(inTokens: tokens) {
            return match
        }
        let candidates = CarrierDetector.candidates(for: waybill.number)
        return candidates.count == 1 ? candidates[0] : .allegro
    }

    private static func carrier(inHost host: String) -> Carrier? {
        let table: [(String, Carrier)] = [
            ("allegro", .allegro), ("inpost", .inpost), ("dpd", .dpd), ("dhl", .dhl), ("orlenpaczka", .orlen),
            ("gls", .gls), ("poczta-polska", .pocztex), ("pocztex", .pocztex), ("ups.com", .ups), ("fedex", .fedex),
        ]
        return table.first { host.contains($0.0) }?.1
    }

    private static func carrier(inTokens tokens: [String]) -> Carrier? {
        func has(_ prefixes: String...) -> Bool {
            tokens.contains { token in prefixes.contains { token.hasPrefix($0) } }
        }
        // Dostawy własne Allegro (One Box, One Kurier, Allegro Delivery) mają numery Allegro, kto by ich nie wiózł.
        if has("allegro") { return .allegro }
        if has("inpost", "paczkomat") { return .inpost }
        if has("dpd") { return .dpd }
        if has("dhl") { return .dhl }
        if has("orlen") { return .orlen }
        if has("gls") { return .gls }
        if has("pocztex", "poczta") { return .pocztex }
        if tokens.contains("ups") { return .ups }
        if has("fedex") { return .fedex }
        return nil
    }
}
