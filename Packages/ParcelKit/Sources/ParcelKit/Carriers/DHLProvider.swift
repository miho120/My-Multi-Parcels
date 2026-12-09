import Foundation

/// Konto DHL przez API strony mojdhl.pl (Załącznik A3).
///
/// Logowanie numerem telefonu i kodem SMS. Każde wywołanie `auth/generate-code` i `auth/validate-code`
/// wymaga świeżego, jednorazowego rozwiązania proof-of-work Altcha. Sesja opiera się na tokenie JWT
/// oraz ciasteczkach: słoik sesji HTTP jest per konto, a jego zawartość trafia do `secrets.cookies`,
/// żeby przetrwać ponowne uruchomienie aplikacji.
public struct DHLProvider: SMSLoginProvider, SentParcelsProvider {
    public var carrier: Carrier { .dhl }

    public init() {}

    // MARK: Stałe

    static let baseURL = "https://mojdhl.pl/api/dhl/public"
    static let cookieDomain = "mojdhl.pl"
    static let origin = "https://mojdhl.pl"
    static let userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36"
    static let acceptLanguage = "pl-PL"
    static let deviceName = "MyMultiParcels"
    static let phonePrefix = "48"
    /// Ciasteczko, z którego `auth/recover` odczytuje wygasły token.
    static let accessTokenCookie = "access-token"
    /// Bezpiecznik na serwer, który nigdy nie wyłącza `hasNextPage`.
    static let maxPages = 50
    static let detailConcurrency = 5

    // MARK: Logowanie

    public func requestCode(_ context: ProviderContext) async throws {
        let phone = try Self.phoneNumber(context)
        // Nowe logowanie zaczyna od pustego słoika: ciasteczka wygasłej sesji mogłyby je tylko zepsuć.
        await context.http.clearCookies()
        _ = await deviceID(context)
        let captcha = try await solveCaptcha(context)
        let body: JSONValue = [
            "phoneNumber": .string(phone),
            "prefix": .string(Self.phonePrefix),
            "isMobileDevice": false,
            "captcha-payload": .string(captcha),
        ]
        let response = try await context.http.send(try Self.request("POST", "auth/generate-code", body: body))
        await persistCookies(context)
        guard response.isSuccess else {
            throw Self.authFailure(response, fallback: "DHL nie wysłał kodu SMS — spróbuj ponownie")
        }
    }

    public func confirmCode(_ code: String, _ context: ProviderContext) async throws {
        let phone = try Self.phoneNumber(context)
        await restoreCookies(context)
        let device = await deviceID(context)
        let captcha = try await solveCaptcha(context)
        let body: JSONValue = [
            "phoneNumber": .string(phone),
            "prefix": .string(Self.phonePrefix),
            "smsCode": .string(code.trimmingCharacters(in: .whitespacesAndNewlines)),
            "deviceId": .string(device),
            "deviceName": .string(Self.deviceName),
            "rememberMe": true,
            "captcha-payload": .string(captcha),
        ]
        let response = try await context.http.send(try Self.request("POST", "auth/validate-code", body: body))
        await persistCookies(context)
        guard response.isSuccess else {
            throw Self.authFailure(response, fallback: "Nieprawidłowy kod SMS")
        }
        guard await storeToken(from: response.jsonOrNull, context) else {
            throw CarrierError.loginRejected(Self.serverMessage(response) ?? "DHL nie zwrócił tokenu — spróbuj ponownie")
        }
    }

    /// Pobiera świeże wyzwanie Altcha i zwraca gotowy `captcha-payload`. Wyzwanie jest jednorazowe.
    private func solveCaptcha(_ context: ProviderContext) async throws -> String {
        let response = try await context.http.send(try Self.request("GET", "auth/captcha/challenge"))
        try Self.requireSuccess(response)
        guard let challenge = AltchaSolver.Challenge(json: response.jsonOrNull) else {
            throw CarrierError.unexpectedResponse("brak wyzwania Altcha w odpowiedzi DHL")
        }
        guard let number = AltchaSolver.solve(challenge) else {
            try Task.checkCancellation()
            throw CarrierError.unexpectedResponse("nie udało się rozwiązać wyzwania Altcha DHL")
        }
        return AltchaSolver.payload(for: challenge, number: number)
    }

    /// Stały identyfikator urządzenia konta (32 znaki szesnastkowe) — tworzony raz i nigdy nie zmieniany.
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

    /// Zapisuje token z odpowiedzi logowania / odnowienia razem z bieżącymi ciasteczkami.
    private func storeToken(from json: JSONValue, _ context: ProviderContext) async -> Bool {
        guard let token = Self.accessToken(in: json) else { return false }
        let expiry = JWT.expiry(token)
        let cookies = await context.http.cookies.flat
        await context.secrets.update { secrets in
            secrets.accessToken = token
            secrets.expiresAt = expiry
            secrets.cookies = cookies
        }
        return true
    }

    /// JWT z odpowiedzi: obecnie `token.token`, w starszych schematach `accessToken` / `data.accessToken`.
    static func accessToken(in json: JSONValue) -> String? {
        json.at("token.token").text ?? json["accessToken"].text ?? json.at("data.accessToken").text
    }

    // MARK: Ciasteczka

    private func restoreCookies(_ context: ProviderContext) async {
        let cookies = await context.secrets.value.cookies
        guard !cookies.isEmpty else { return }
        await context.http.restoreCookies(cookies, domain: Self.cookieDomain)
    }

    private func persistCookies(_ context: ProviderContext) async {
        let cookies = await context.http.cookies.flat
        await context.secrets.update { $0.cookies = cookies }
    }

    // MARK: Wywołania API

    /// Wywołanie z tokenem; po HTTP 401 jedno odnowienie sesji (`auth/recover`) i jedna ponowna próba.
    private func authorized(_ context: ProviderContext,
                            _ make: @Sendable (String) throws -> HTTPRequest) async throws -> HTTPResponse {
        guard let token = await context.secrets.value.accessToken?.nilIfBlank else {
            throw CarrierError.needsLogin("Zaloguj się do DHL ponownie")
        }
        let response = try await context.http.send(try make(token))
        guard response.status == 401 else { return response }

        try await recover(context, staleToken: token)
        guard let fresh = await context.secrets.value.accessToken?.nilIfBlank else {
            throw CarrierError.needsLogin("Sesja DHL wygasła — zaloguj się ponownie")
        }
        let retried = try await context.http.send(try make(fresh))
        if retried.status == 401 {
            throw CarrierError.needsLogin("Sesja DHL wygasła — zaloguj się ponownie")
        }
        return retried
    }

    /// Odnawia token pojedynczym lotem: równoległe wywołania, które dostały 401, czekają na to samo zadanie.
    private func recover(_ context: ProviderContext, staleToken: String) async throws {
        for _ in 0..<2 {
            guard await context.secrets.value.accessToken == staleToken else { return }
            try await context.secrets.singleFlight {
                // Ktoś mógł odnowić token, zanim to zadanie ruszyło.
                guard await context.secrets.value.accessToken == staleToken else { return }
                try await self.performRecover(context, staleToken: staleToken)
            }
        }
    }

    private func performRecover(_ context: ProviderContext, staleToken: String) async throws {
        await context.http.setCookie(name: Self.accessTokenCookie, value: staleToken, domain: Self.cookieDomain)
        let device = await deviceID(context)
        let body: JSONValue = ["deviceName": .string(Self.deviceName), "deviceId": .string(device)]
        let response = try await context.http.send(try Self.request("POST", "auth/recover", body: body, token: staleToken))
        if response.status == 429 {
            throw CarrierError.rateLimited
        }
        guard response.isSuccess, await storeToken(from: response.jsonOrNull, context) else {
            throw CarrierError.needsLogin("Sesja DHL wygasła — zaloguj się ponownie")
        }
    }

    // MARK: Paczki

    public func fetchParcels(_ context: ProviderContext) async throws -> [Parcel] {
        try await fetchList(tab: Self.incomingTab, context)
    }

    /// Paczki nadane: ta sama lista co odbierane, tylko z zakładki „wysłane przeze mnie”.
    public func fetchSentParcels(_ context: ProviderContext) async throws -> [Parcel] {
        try await fetchList(tab: Self.sentTab, context).map { parcel in
            var copy = parcel
            copy.direction = .outgoing
            return copy
        }
    }

    /// Zakładki listy przesyłek w mojdhl.pl: `incoming` („do mnie”) i `send` („ode mnie”).
    static let incomingTab = "incoming"
    static let sentTab = "send"

    private func fetchList(tab: String, _ context: ProviderContext) async throws -> [Parcel] {
        await restoreCookies(context)

        var shipments: [JSONValue] = []
        var seen = Set<String>()
        for page in 1...Self.maxPages {
            let body: JSONValue = [
                "shipmentFilterTypes": [],
                "shipmentFilterStatuses": [],
                "page": .int(Int64(page)),
            ]
            let response = try await authorized(context) { token in
                try Self.request("POST", "user/shipment/v2.1/list/\(tab)/active/\(page)", body: body, token: token)
            }
            try Self.requireSuccess(response)
            let json = try response.json()
            let items = json.list(under: ["shipments"])
            for item in items {
                guard let number = item["shipmentNumber"].text, seen.insert(Parcel.normalizeNumber(number)).inserted else {
                    continue
                }
                shipments.append(item)
            }
            guard !items.isEmpty, json["hasNextPage"].bool == true else { break }
        }

        // Lista nie zawiera punktu odbioru ani kodu — bez szczegółów karta paczki byłaby prawie pusta.
        let results = await Concurrency.map(shipments, limit: Self.detailConcurrency) { item -> Result<JSONValue, CarrierError> in
            do {
                return .success(try await self.withDetails(item, tab: tab, context))
            } catch let error as CarrierError where error.requiresLogin {
                return .failure(error)
            } catch {
                // Nieudany szczegół nie psuje całości — zostaje wpis z listy.
                return .success(item)
            }
        }
        try Task.checkCancellation()
        await persistCookies(context)

        let now = context.now()
        let outgoing = tab == Self.sentTab
        return try results.compactMap { Self.parcel(from: try $0.get(), now: now, outgoing: outgoing) }
    }

    /// Szczegóły przesyłki nałożone na wpis z listy. Punkt końcowy przyjmuje tylko POST (GET → 405).
    private func withDetails(_ item: JSONValue, tab: String, _ context: ProviderContext) async throws -> JSONValue {
        guard let number = item["shipmentNumber"].text else { return item }
        // Strona dopisuje zakładkę także dla odbieranych; tam zostaje sprawdzony adres bez parametru.
        let suffix = tab == Self.incomingTab ? "" : "?tab=\(tab)"
        let response = try await authorized(context) { token in
            try Self.request("POST", "user/shipment/v2/details/\(FormEncoding.escape(number))\(suffix)", body: [:], token: token)
        }
        guard response.isSuccess else { return item }
        guard let detail = Self.detailObject(in: response.jsonOrNull, number: number) else { return item }
        return item.merging(detail)
    }

    /// Obiekt przesyłki w odpowiedzi szczegółów: sama odpowiedź albo zagnieżdżony pod typowym kluczem.
    static func detailObject(in json: JSONValue, number: String) -> JSONValue? {
        guard json.object != nil else { return nil }
        var candidates = [json]
        for key in ["parcel", "shipment", "package", "data", "item"] {
            let nested = json[key]
            if nested.object != nil {
                candidates.append(nested)
            } else {
                candidates.append(contentsOf: nested.array.filter { $0.object != nil })
            }
        }
        let wanted = Parcel.normalizeNumber(number)
        return candidates.first { candidate in
            candidate["shipmentNumber"].text.map(Parcel.normalizeNumber) == wanted
        } ?? json
    }

    // MARK: Mapowanie

    static func parcel(from json: JSONValue, now: Date, outgoing: Bool = false) -> Parcel? {
        guard let number = json["shipmentNumber"].text else { return nil }
        let selection = selectStatus(primary: json["status"].text, timeline: json.at("menuTimelineLabel.status").text)
        let status = selection.status

        var parcel = Parcel(carrier: .dhl, trackingNumber: number, status: status)
        parcel.rawStatus = selection.raw
        parcel.statusText = StatusNormalizer.displayText(raw: selection.raw, carrier: .dhl, status: status)
        parcel.sender = json["sender"].text ?? json.at("sender.name").text
        parcel.recipient = json["receiver"].text ?? json.at("receiver.name").text
        parcel.carrierTitle = json["customTitle"].text
        if outgoing {
            parcel.direction = .outgoing
        }

        switch json["packageType"].text?.uppercased() {
        case "LOCKER": parcel.deliveryMethod = .locker
        case "POP": parcel.deliveryMethod = .pickupPoint
        default: parcel.deliveryMethod = .door
        }
        parcel.pickupPoint = pickupPoint(json["lockerInfo"]) ?? pickupPoint(json["dhlPointInfo"])
        parcel.destinationPlace = parcel.pickupPoint?.city ?? json.at("courierDeliveryShipmentInfo.city").text

        // DHL zwraca PIN od chwili rejestracji przesyłki; ma sens dopiero, gdy paczkę da się odebrać.
        // Dla paczki nadanej to kod odbiorcy — nadawcy go nie pokazujemy.
        if !outgoing, status == .outForDelivery || status == .readyForPickup {
            parcel.pickupCode = json["pin"].text
            parcel.qrCode = json["qrCode"].text
        }
        parcel.pickupDeadline = json["parcelExpirationDate"].date

        let delivery = utcDate(json["deliveryDateUtc"])
        parcel.shippedAt = utcDate(json["dateOfPostingUtc"]) ?? utcDate(json["shipmentDateUtc"])
        if status == .delivered {
            parcel.deliveredAt = delivery ?? utcDate(json["receiptDateUtc"])
        } else if status == .readyForPickup {
            // Paczka czeka w punkcie: data doręczenia to chwila, od której leży w automacie / punkcie.
            parcel.storedAt = delivery
        }

        let label = json["menuTimelineLabel"]
        parcel.etaFrom = utcDate(json["planOfDeliveryFromUtc"]) ?? utcDate(label["dateUtc"])
        parcel.etaTo = utcDate(json["planOfDeliveryToUtc"]) ?? utcDate(label["dateToUtc"]) ?? utcDate(json["deliveryUpToUtc"])

        let cod = json["cod"]
        if cod["codService"].bool == true {
            parcel.codAmount = moneyText(cod["paymentValue"], currency: cod["currency"].text)
        }

        parcel.events = timeline(json: json, status: status, shippedAt: parcel.shippedAt, deliveredAt: parcel.deliveredAt, now: now)
        parcel.finalize()
        return parcel
    }

    /// Wybór statusu z dwóch sygnałów DHL: zgrubnego kodu `TT_*` i etykiety osi czasu.
    ///
    /// Stan problemowy wygrywa (najpierw kod `TT_*`, bo etykieta problemów zwykle nie pokazuje);
    /// w pozostałych przypadkach wygrywa ten sygnał, który jest dalej — żaden nie cofa drugiego.
    static func selectStatus(primary: String?, timeline: String?) -> (status: ParcelStatus, raw: String?) {
        let primaryStatus = StatusNormalizer.normalize(primary, carrier: .dhl)
        let timelineStatus = StatusNormalizer.normalize(timeline, carrier: .dhl)
        if primaryStatus.isProblem {
            return (primaryStatus, primary)
        }
        if timelineStatus.isProblem {
            return (timelineStatus, timeline)
        }
        if timelineStatus.progressRank > primaryStatus.progressRank {
            return (timelineStatus, timeline)
        }
        return (primaryStatus, primary ?? timeline)
    }

    static func pickupPoint(_ info: JSONValue) -> PickupPoint? {
        guard info.object != nil else { return nil }
        let street = [info["street"].text, text(info, "houseNumber", "streetNumber")]
            .compactMap { $0 }
            .joined(separator: " ")
        var point = PickupPoint(
            name: info["name"].text,
            street: street.nilIfBlank,
            postalCode: info["zipCode"].text,
            city: info["city"].text
        )
        if let latitude = info["latitude"].double, let longitude = info["longitude"].double {
            let location = GeoPoint(latitude: latitude, longitude: longitude)
            if location.isValid {
                point.location = location
            }
        }
        return point.isEmpty ? nil : point
    }

    /// DHL nie udostępnia dziennika zdarzeń — tylko cztery kroki. Oś czasu składamy z dat, które API podaje,
    /// i tylko dla kroków, które datę mają:
    /// - „Nadana”: data nadania,
    /// - „W drodze”: druga, późniejsza data wysyłki (gdy API podaje obie),
    /// - „W doręczeniu”: początek planowanego okna doręczenia — plan staje się zdarzeniem dopiero wtedy,
    ///   gdy paczka faktycznie jest w doręczeniu (albo dalej) i ta chwila już minęła,
    /// - „Doręczona”: data doręczenia / odbioru.
    static func timeline(json: JSONValue, status: ParcelStatus, shippedAt: Date?, deliveredAt: Date?, now: Date) -> [TrackingEvent] {
        var events: [TrackingEvent] = []
        var latest = shippedAt
        if let shippedAt {
            events.append(TrackingEvent(date: shippedAt, code: "POSTED", title: "Nadana", status: .inTransit))
        }
        if let posted = utcDate(json["dateOfPostingUtc"]), let dispatched = utcDate(json["shipmentDateUtc"]),
           dispatched > posted, dispatched <= deliveredAt ?? dispatched {
            events.append(TrackingEvent(date: dispatched, code: "ONTHEROAD", title: "W drodze", status: .inTransit))
            latest = dispatched
        }
        if status.stage >= ParcelStatus.outForDelivery.stage, let planned = utcDate(json["planOfDeliveryFromUtc"]),
           planned <= now, planned >= latest ?? planned, planned <= deliveredAt ?? planned {
            events.append(TrackingEvent(date: planned, code: "DELIVERY", title: "W doręczeniu", status: .outForDelivery))
        }
        if status == .delivered, let deliveredAt {
            events.append(TrackingEvent(date: deliveredAt, code: "DELIVERED", title: "Doręczona", status: .delivered))
        }
        return events
    }

    /// Data z pola `…Utc`: zapis bez strefy czasowej oznacza UTC, a nie czas polski.
    static func utcDate(_ value: JSONValue) -> Date? {
        guard case .string(let raw) = value else { return value.date }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let separator = text.firstIndex(where: { $0 == "T" || $0 == "t" || $0 == " " }) else {
            return TolerantDate.parse(text)
        }
        let time = text[text.index(after: separator)...]
        let hasZone = time.contains { $0 == "Z" || $0 == "z" || $0 == "+" || $0 == "-" }
        return TolerantDate.parse(hasZone ? text : text + "Z")
    }

    /// Kwota pobrania w polskim zapisie, np. „49,99 zł”.
    static func moneyText(_ amount: JSONValue, currency: String?) -> String? {
        guard let raw = amount.text else { return nil }
        guard let value = amount.double, value.isFinite, abs(value) < 1e12 else { return raw }
        guard value > 0 else { return nil }
        let cents = Int((value * 100).rounded())
        let unit = currency.flatMap(\.nilIfBlank).map { $0.uppercased() == "PLN" ? "zł" : $0 } ?? "zł"
        let fraction = cents % 100
        return "\(cents / 100),\(fraction < 10 ? "0" : "")\(fraction) \(unit)"
    }

    // MARK: Pomocnicze

    private static func phoneNumber(_ context: ProviderContext) throws -> String {
        let phone = PhoneNumber.normalize(context.login)
        guard phone.count == 9 else {
            throw CarrierError.loginRejected("Nieprawidłowy numer telefonu — podaj 9 cyfr")
        }
        return phone
    }

    private static func headers(token: String?) -> HTTPHeaders {
        var headers: HTTPHeaders = [
            "Content-Type": "application/json",
            "User-Agent": userAgent,
            "Accept-Language": acceptLanguage,
            "Origin": origin,
        ]
        if let token {
            headers["Authorization"] = "Bearer \(token)"
        }
        return headers
    }

    private static func request(_ method: String, _ path: String, body: JSONValue? = nil, token: String? = nil) throws -> HTTPRequest {
        guard let url = URL(string: "\(baseURL)/\(path)") else {
            throw CarrierError.unexpectedResponse("nieprawidłowy adres DHL")
        }
        if let body {
            return .json(method, url, body: body, headers: headers(token: token))
        }
        return HTTPRequest(method: method, url: url, headers: headers(token: token))
    }

    private static func requireSuccess(_ response: HTTPResponse) throws {
        if response.status == 429 {
            throw CarrierError.rateLimited
        }
        try response.requireSuccess()
    }

    /// Błąd kroku logowania: odmowa (400/401/403/422) z komunikatem serwera, limit żądań albo błąd HTTP.
    private static func authFailure(_ response: HTTPResponse, fallback: String) -> Error {
        switch response.status {
        case 429:
            return CarrierError.rateLimited
        case 400, 401, 403, 422:
            return CarrierError.loginRejected(serverMessage(response) ?? fallback)
        default:
            return HTTPError.status(response.status, prefix: Redactor.text(String(response.text.prefix(200))))
        }
    }

    /// Komunikat błędu z odpowiedzi serwera, jeśli jest czytelny.
    static func serverMessage(_ response: HTTPResponse) -> String? {
        let json = response.jsonOrNull
        return text(json, "message", "error.message", "errorMessage", "detail", "title", "error")
            ?? text(json["errors"][0], "message", "description")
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
