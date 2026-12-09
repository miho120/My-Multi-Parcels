import Foundation

/// Sprawdzenia „na żywo” publicznych kroków integracji z przewoźnikami.
///
/// Sondy wykonują wyłącznie żądania, które nie wymagają konta użytkownika: strona logowania, wyzwanie
/// proof-of-work, token aplikacji, śledzenie nieistniejącego numeru i wywołanie API bez tokenu (oczekiwane 401/403).
/// Nigdy nie wywołują endpointów wysyłających kod SMS ani niczego, co dotyczy czyjegokolwiek numeru telefonu.
/// Służą do szybkiego sprawdzenia, czy nieoficjalne API nie zmieniło adresów albo formatu.
public enum LiveProbe {
    public struct Result: Sendable, Equatable {
        public var id: String
        public var title: String
        public var isOK: Bool
        public var detail: String
        public var durationMs: Int

        public init(id: String, title: String, isOK: Bool, detail: String, durationMs: Int) {
            self.id = id
            self.title = title
            self.isOK = isOK
            self.detail = detail
            self.durationMs = durationMs
        }
    }

    public struct Check: Sendable {
        public let id: String
        public let carrier: Carrier
        public let title: String
        let body: @Sendable (HTTPTransport) async throws -> String

        public func run(transport: HTTPTransport) async -> Result {
            let started = Date()
            var isOK = true
            var detail: String
            do {
                detail = try await body(transport)
            } catch {
                isOK = false
                detail = Redactor.text(error.userMessage)
            }
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            return Result(id: id, title: title, isOK: isOK, detail: detail, durationMs: elapsed)
        }
    }

    struct Failure: Error, CustomStringConvertible {
        let description: String

        init(_ description: String) {
            self.description = description
        }
    }

    static let browserUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    public static var checks: [Check] {
        [
            Check(id: "inpost.login", carrier: .inpost, title: "InPost — \(L("strona logowania"))") { transport in
                try await loginPage(InPostProvider().makeWebLogin(random: SystemRandomSource()), transport: transport, markers: ["<html"])
            },
            Check(id: "inpost.api", carrier: .inpost, title: "InPost — \(L("API paczek bez tokenu"))") { transport in
                let headers: HTTPHeaders = ["User-Agent": InPostProvider.userAgent, "Accept": "application/json", "X-App-Id": InPostProvider.appID]
                return try await expectUnauthorized(.get(try url(InPostProvider.parcelsURL), headers: headers), transport: transport)
            },
            Check(id: "inpost.track", carrier: .inpost, title: "InPost — \(L("śledzenie po numerze"))") { transport in
                try await unknownNumber(.inpost, "520000000000000000000000", transport: transport)
            },
            Check(id: "dpd.sso", carrier: .dpd, title: "DPD — \(L("serwer logowania"))") { transport in
                let http = HTTPSession(transport: transport)
                let response = try await http.send(.get(try url(DPDProvider.ssoBase + "/auth/realms/DPD/.well-known/openid-configuration")))
                let json = try response.requireSuccess().json()
                guard json["token_endpoint"].text == DPDProvider.tokenURL else {
                    throw Failure(L("inny adres tokenów: \(json["token_endpoint"].text ?? L("brak"))"))
                }
                return L("realm DPD odpowiada, adres tokenów bez zmian")
            },
            Check(id: "dpd.api", carrier: .dpd, title: "DPD — \(L("API paczek bez tokenu"))") { transport in
                let headers: HTTPHeaders = ["Accept": "application/json", "User-Agent": DPDProvider.userAgent,
                                            "X-Mobile-Platform": DPDProvider.mobilePlatform, "X-Mobile-Version": DPDProvider.mobileVersion]
                let request = HTTPRequest.json("POST", try url(DPDProvider.packagesURL + "?userContext=RECEIVER"),
                                               body: ["alias": .null, "sent": .null], headers: headers)
                return try await expectUnauthorized(request, transport: transport)
            },
            Check(id: "dpd.track", carrier: .dpd, title: "DPD — \(L("śledzenie po numerze"))") { transport in
                try await unknownNumber(.dpd, "0000000000000U", transport: transport)
            },
            Check(id: "dhl.captcha", carrier: .dhl, title: "DHL — \(L("wyzwanie Altcha (proof-of-work)"))") { transport in
                let http = HTTPSession(transport: transport)
                let headers: HTTPHeaders = ["User-Agent": DHLProvider.userAgent, "Accept-Language": DHLProvider.acceptLanguage,
                                            "Origin": DHLProvider.origin]
                let response = try await http.send(.get(try url(DHLProvider.baseURL + "/auth/captcha/challenge"), headers: headers))
                guard let challenge = AltchaSolver.Challenge(json: try response.requireSuccess().json()) else {
                    throw Failure(L("odpowiedź bez wyzwania Altcha"))
                }
                guard let number = AltchaSolver.solve(challenge) else {
                    throw Failure(L("nie znaleziono rozwiązania (maxnumber \(challenge.maxNumber))"))
                }
                return L("rozwiązane: n = \(number) z \(challenge.maxNumber)")
            },
            Check(id: "dhl.api", carrier: .dhl, title: "DHL — \(L("API paczek bez tokenu"))") { transport in
                let headers: HTTPHeaders = ["User-Agent": DHLProvider.userAgent, "Accept-Language": DHLProvider.acceptLanguage,
                                            "Origin": DHLProvider.origin]
                let body: JSONValue = ["shipmentFilterTypes": .array([]), "shipmentFilterStatuses": .array([]), "page": 1]
                let request = HTTPRequest.json("POST", try url(DHLProvider.baseURL + "/user/shipment/v2.1/list/incoming/active/1"),
                                               body: body, headers: headers)
                return try await expectUnauthorized(request, transport: transport)
            },
            Check(id: "orlen.token", carrier: .orlen, title: "ORLEN Paczka — \(L("token aplikacji"))") { transport in
                let token = try await OrlenProvider.requestAppToken(http: HTTPSession(transport: transport))
                return L("token aplikacji wydany, ważny \(Int(token.expiresIn)) s")
            },
            Check(id: "orlen.track", carrier: .orlen, title: "ORLEN Paczka — \(L("śledzenie po numerze"))") { transport in
                try await unknownNumber(.orlen, "0000000000000", transport: transport)
            },
            Check(id: "allegro.api", carrier: .allegro, title: L("Allegro — \(L("API zamówień bez sesji"))")) { transport in
                let http = HTTPSession(transport: transport)
                let response = try await http.send(try AllegroProvider.request("/users", version: 2, cookie: "probe"))
                if AllegroProvider.isBotChallenge(response) {
                    throw Failure(L("zapora antybotowa (captcha) zamiast odpowiedzi API"))
                }
                guard response.status == 401 else {
                    throw Failure("HTTP \(response.status) zamiast 401: \(snippet(response))")
                }
                return L("API odpowiada 401 bez sesji — adres i nagłówki bez zmian")
            },
            Check(id: "gls.login", carrier: .gls, title: "GLS — \(L("strona logowania myGLS"))") { transport in
                try await loginPage(GLSProvider().makeWebLogin(random: SystemRandomSource()), transport: transport, markers: ["var SETTINGS"])
            },
            Check(id: "pocztex.login", carrier: .pocztex, title: L("Pocztex — \(L("strona logowania"))")) { transport in
                try await loginPage(PocztexProvider().makeWebLogin(random: SystemRandomSource()), transport: transport,
                                    markers: ["kc-form-login", "name=\"username\""])
            },
            Check(id: "pocztex.api", carrier: .pocztex, title: L("Pocztex — \(L("API paczek bez tokenu"))")) { transport in
                let headers: HTTPHeaders = ["Accept": "application/json", "X-App-Version": PocztexProvider.appVersion,
                                            "Language": PocztexProvider.language]
                let address = PocztexProvider.apiBaseURL + "/tracking?language=" + PocztexProvider.language
                return try await expectUnauthorized(.get(try url(address), headers: headers, timeout: 60), transport: transport)
            },
            Check(id: "pocztex.track", carrier: .pocztex, title: L("Poczta Polska — \(L("śledzenie po numerze"))")) { transport in
                try await unknownNumber(.pocztex, "PX0000000000", transport: transport)
            },
            Check(id: "fedex.track", carrier: .fedex, title: "FedEx (krajowy) — \(L("śledzenie po numerze"))") { transport in
                try await unknownNumber(.fedex, "000000000000", transport: transport)
            },
        ]
    }

    /// Uruchamia sondy po kolei (grzecznie wobec serwerów) i oddaje wyniki w kolejności listy.
    public static func runAll(transport: HTTPTransport, only carriers: Set<Carrier>? = nil,
                              onResult: (@Sendable (Result) -> Void)? = nil) async -> [Result] {
        var results: [Result] = []
        for check in checks where carriers?.contains(check.carrier) ?? true {
            let result = await check.run(transport: transport)
            onResult?(result)
            results.append(result)
        }
        return results
    }

    // MARK: Wspólne kroki

    static func url(_ address: String) throws -> URL {
        guard let url = URL(string: address) else {
            throw Failure(L("niepoprawny adres: \(address)"))
        }
        return url
    }

    /// Strona logowania otwierana w aplikacji w przeglądarce: ma się załadować (HTTP 200) i wyglądać jak formularz.
    static func loginPage(_ login: WebLoginRequest, transport: HTTPTransport, markers: [String]) async throws -> String {
        let headers: HTTPHeaders = ["User-Agent": browserUserAgent, "Accept": "text/html,application/xhtml+xml,*/*;q=0.8",
                                    "Accept-Language": "pl-PL,pl;q=0.9"]
        let http = HTTPSession(transport: transport, defaultHeaders: headers, usesCookies: true)
        let response = try await http.send(.get(login.startURL), redirects: .follow(max: 8))
        let host = response.url.host ?? "?"
        guard response.status == 200 else {
            throw Failure("HTTP \(response.status) z \(host): \(snippet(response))")
        }
        let page = response.text.lowercased()
        guard markers.contains(where: { page.contains($0.lowercased()) }) else {
            throw Failure(L("strona z \(host) nie wygląda jak formularz logowania: \(snippet(response))"))
        }
        return L("strona logowania działa (\(host), \(response.body.count / 1024) kB)")
    }

    /// Wywołanie API bez tokenu: 401/403 znaczy, że adres istnieje i wymaga logowania.
    static func expectUnauthorized(_ request: HTTPRequest, transport: HTTPTransport) async throws -> String {
        let response = try await HTTPSession(transport: transport).send(request)
        guard response.status == 401 || response.status == 403 else {
            throw Failure("oczekiwano 401/403, jest HTTP \(response.status): \(snippet(response))")
        }
        return L("adres istnieje, wymaga logowania (HTTP \(response.status))")
    }

    /// Śledzenie numeru, którego przewoźnik nie zna: poprawna odpowiedź to „brak przesyłki”, nie błąd.
    static func unknownNumber(_ carrier: Carrier, _ number: String, transport: HTTPTransport) async throws -> String {
        let keys = APIKeys()
        guard let tracker = NumberTrackers.tracker(for: carrier, number: number, keys: keys) else {
            throw Failure(L("brak trackera dla \(carrier.displayName)"))
        }
        let parcel = try await tracker.track(number: number, keys: keys, http: HTTPSession(transport: transport))
        if let parcel {
            return L("serwer odpowiada (nieoczekiwanie znalazł przesyłkę: \(parcel.status.rawValue))")
        }
        return L("serwer odpowiada: nieznany numer → brak przesyłki")
    }

    static func snippet(_ response: HTTPResponse) -> String {
        let text = response.text.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        return Redactor.text(String(text.prefix(140)))
    }
}
