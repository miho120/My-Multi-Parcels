import Foundation
import Testing
@testable import ParcelKit

private let now = Date(timeIntervalSince1970: 1_800_000_000) // 2027-01-15 08:00 UTC
private let tokenURL = "https://idm.pocztex.pl/realms/ppsa/protocol/openid-connect/token"
private let listURL = "https://aplikacja.pocztex.pl/api/customer/tracking"
private let redirectURI = "pocztex://auth/redirect"

private func detailURL(_ id: String) -> String {
    "https://aplikacja.pocztex.pl/api/customer/tracking/\(id)/details"
}

private func isTokenRequest(_ request: HTTPRequest) -> Bool {
    request.method == "POST" && request.url.absoluteString == tokenURL
}

private func tokenBody(access: String, refresh: String? = "refresh-2", expiresIn: Int? = 300,
                       refreshExpiresIn: Int? = 1800) -> String {
    var json: [String: JSONValue] = ["access_token": .string(access), "token_type": "Bearer"]
    if let refresh { json["refresh_token"] = .string(refresh) }
    if let expiresIn { json["expires_in"] = .int(Int64(expiresIn)) }
    if let refreshExpiresIn { json["refresh_expires_in"] = .int(Int64(refreshExpiresIn)) }
    return JSONValue.object(json).serializedString
}

/// Sekrety konta z tokenem ważnym jeszcze cztery minuty.
private func validSecrets(token: String = "access-1") -> AccountSecrets {
    AccountSecrets(accessToken: token, refreshToken: "refresh-1", expiresAt: now.addingTimeInterval(240),
                   refreshExpiresAt: now.addingTimeInterval(1800))
}

private func response(_ request: HTTPRequest, status: Int = 200, _ body: String = "") -> HTTPResponse {
    HTTPResponse(status: status, url: request.url, body: Data(body.utf8))
}

@Suite struct PocztexLoginTests {
    let provider = PocztexProvider()

    @Test func carrierIsPocztex() {
        #expect(provider.carrier == .pocztex)
    }

    @Test func authURLHasNoPKCEAndSixteenHexState() {
        let request = provider.makeWebLogin(random: SequenceRandom())

        #expect(request.startURL.absoluteString == "https://idm.pocztex.pl/realms/ppsa/protocol/openid-connect/auth"
            + "?client_id=mobile&response_type=code&redirect_uri=pocztex%3A%2F%2Fauth%2Fredirect"
            + "&scope=offline_access&state=0001020304050607")
        #expect(request.callbackPrefix == "pocztex://auth/redirect")
        #expect(request.state == "0001020304050607")
        #expect(request.state.count == 16)
        #expect(request.state.allSatisfy { $0.isHexDigit })

        // Klient `mobile` nie używa PKCE — w adresie nie ma żadnego z jego parametrów.
        let items = FormEncoding.queryItems(of: request.startURL)
        #expect(items.keys.sorted() == ["client_id", "redirect_uri", "response_type", "scope", "state"])
        #expect(items["redirect_uri"] == redirectURI)
    }

    @Test func callbackMatchesRedirectPrefix() throws {
        let request = provider.makeWebLogin(random: SequenceRandom())
        let callback = try #require(URL(string: "pocztex://auth/redirect?state=\(request.state)&code=abc"))
        let loginPage = try #require(URL(string: "https://idm.pocztex.pl/realms/ppsa/login-actions/authenticate"))

        #expect(request.matchesCallback(callback))
        #expect(!request.matchesCallback(loginPage))
    }

    @Test func exchangesCodeForTokens() async throws {
        let transport = FakeTransport()
        let access = makeJWT(["exp": 1_800_000_300, "email": "jan@example.com", "preferred_username": "jan"])
        transport.on("POST", "/openid-connect/token",
                     body: tokenBody(access: access, refresh: "refresh-1", expiresIn: 300, refreshExpiresIn: 1800))
        let context = makeContext(transport, now: now)
        let login = provider.makeWebLogin(random: SequenceRandom())
        let callback = try #require(URL(string: "\(redirectURI)?state=\(login.state)&session_state=s1&code=auth-code-1"))

        let account = try await provider.completeWebLogin(login, callbackURL: callback, context)

        #expect(account == "jan@example.com")
        #expect(transport.requests.count == 1)
        let request = try #require(transport.requests.first)
        #expect(request.method == "POST")
        #expect(request.url.absoluteString == tokenURL)
        #expect(request.headers["Content-Type"] == "application/x-www-form-urlencoded")
        #expect(request.headers["Accept"] == "application/json")
        #expect(request.headers["Authorization"] == nil)
        // Dokładnie cztery pola — bez `code_verifier`.
        #expect(request.formFields == [
            "grant_type": "authorization_code",
            "client_id": "mobile",
            "code": "auth-code-1",
            "redirect_uri": redirectURI,
        ])

        let secrets = await context.secrets.value
        #expect(secrets.accessToken == access)
        #expect(secrets.refreshToken == "refresh-1")
        #expect(secrets.expiresAt == now.addingTimeInterval(300))
        #expect(secrets.refreshExpiresAt == now.addingTimeInterval(1800))
    }

    @Test func offlineTokenHasNoRefreshDeadline() async throws {
        let transport = FakeTransport()
        // Bez `exp` i bez `expires_in` — obowiązuje domyślne 300 s; `refresh_expires_in` = 0 oznacza token bezterminowy.
        let access = makeJWT(["preferred_username": "jan.kowalski"])
        transport.on("POST", "/openid-connect/token",
                     body: tokenBody(access: access, refresh: "offline-1", expiresIn: nil, refreshExpiresIn: 0))
        let stale = AccountSecrets(accessToken: "old", refreshToken: "old-refresh", expiresAt: now.addingTimeInterval(-600),
                                   refreshExpiresAt: now.addingTimeInterval(-10))
        let context = makeContext(transport, secrets: stale, now: now)
        let login = provider.makeWebLogin(random: SequenceRandom())
        let callback = try #require(URL(string: "\(redirectURI)?code=c&state=\(login.state)"))

        let account = try await provider.completeWebLogin(login, callbackURL: callback, context)

        #expect(account == "jan.kowalski")
        let secrets = await context.secrets.value
        #expect(secrets.accessToken == access)
        #expect(secrets.refreshToken == "offline-1")
        #expect(secrets.expiresAt == now.addingTimeInterval(300))
        #expect(secrets.refreshExpiresAt == nil)
    }

    @Test func rejectedCodeIsLoginRejected() async throws {
        for status in [400, 401, 403] {
            let transport = FakeTransport()
            transport.on("POST", "/openid-connect/token", status: status,
                         body: #"{"error":"invalid_grant","error_description":"Code not valid"}"#)
            let context = makeContext(transport, now: now)
            let login = provider.makeWebLogin(random: SequenceRandom())
            let callback = try #require(URL(string: "\(redirectURI)?code=c&state=\(login.state)"))

            let error = await #expect(throws: CarrierError.self) {
                try await provider.completeWebLogin(login, callbackURL: callback, context)
            }

            guard case .loginRejected(let message) = error else {
                Issue.record("HTTP \(status): oczekiwano loginRejected, jest \(String(describing: error))")
                continue
            }
            #expect(message.contains("invalid_grant"))
            #expect(transport.requests.count == 1)
            let secrets = await context.secrets.value
            #expect(secrets.isEmpty)
        }
    }

    @Test func rejectionWithoutJSONNamesHTTPStatus() async throws {
        let transport = FakeTransport()
        transport.on("POST", "/openid-connect/token", status: 400, body: "<html>Bad Request</html>")
        let context = makeContext(transport, now: now)
        let login = provider.makeWebLogin(random: SequenceRandom())
        let callback = try #require(URL(string: "\(redirectURI)?code=c&state=\(login.state)"))

        let error = await #expect(throws: CarrierError.self) {
            try await provider.completeWebLogin(login, callbackURL: callback, context)
        }

        guard case .loginRejected(let message) = error else {
            Issue.record("oczekiwano loginRejected, jest \(String(describing: error))")
            return
        }
        #expect(message.contains("HTTP 400"))
    }

    @Test func tokenEndpointFailuresAreNotLoginRejections() async throws {
        let login = provider.makeWebLogin(random: SequenceRandom())
        let callback = try #require(URL(string: "\(redirectURI)?code=c&state=\(login.state)"))

        let limited = FakeTransport()
        limited.on("POST", "/openid-connect/token", status: 429)
        let limitedContext = makeContext(limited, now: now)
        let rateError = await #expect(throws: CarrierError.self) {
            try await provider.completeWebLogin(login, callbackURL: callback, limitedContext)
        }
        #expect(rateError == .rateLimited)

        let broken = FakeTransport()
        broken.on("POST", "/openid-connect/token", status: 503, body: "Service Unavailable")
        let brokenContext = makeContext(broken, now: now)
        let serverError = await #expect(throws: HTTPError.self) {
            try await provider.completeWebLogin(login, callbackURL: callback, brokenContext)
        }
        guard case .status(503, _) = serverError else {
            Issue.record("oczekiwano HTTP 503, jest \(String(describing: serverError))")
            return
        }

        let empty = FakeTransport()
        empty.on("POST", "/openid-connect/token", body: #"{"token_type":"Bearer"}"#)
        let emptyContext = makeContext(empty, now: now)
        let shapeError = await #expect(throws: CarrierError.self) {
            try await provider.completeWebLogin(login, callbackURL: callback, emptyContext)
        }
        guard case .unexpectedResponse = shapeError else {
            Issue.record("oczekiwano unexpectedResponse, jest \(String(describing: shapeError))")
            return
        }
    }

    @Test func callbackProblemsRejectLoginWithoutNetwork() async throws {
        let transport = FakeTransport()
        let context = makeContext(transport, now: now)
        let login = provider.makeWebLogin(random: SequenceRandom())
        let callbacks = [
            "\(redirectURI)?state=ffffffffffffffff&code=c",
            "\(redirectURI)?error=access_denied&error_description=anulowano&state=\(login.state)",
            "\(redirectURI)?state=\(login.state)",
        ]
        for address in callbacks {
            let callback = try #require(URL(string: address))
            let error = await #expect(throws: CarrierError.self) {
                try await provider.completeWebLogin(login, callbackURL: callback, context)
            }
            guard case .loginRejected = error else {
                Issue.record("oczekiwano loginRejected, jest \(String(describing: error))")
                continue
            }
        }
        #expect(transport.requests.isEmpty)
    }
}

@Suite struct PocztexTokenTests {
    let provider = PocztexProvider()

    @Test func refreshesSixtySecondsBeforeExpiry() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/api/customer/tracking", body: "[]")
        transport.on("POST", "/openid-connect/token",
                     body: tokenBody(access: "access-2", refresh: "refresh-2", expiresIn: 300, refreshExpiresIn: 3600))
        // Dokładnie 60 s do wygaśnięcia — to już pora na odświeżenie.
        let secrets = AccountSecrets(accessToken: "access-1", refreshToken: "refresh-1", expiresAt: now.addingTimeInterval(60),
                                     refreshExpiresAt: now.addingTimeInterval(600))
        let context = makeContext(transport, secrets: secrets, now: now)

        let parcels = try await provider.fetchParcels(context)

        #expect(parcels.isEmpty)
        let requests = transport.requests
        try #require(requests.count == 2)
        #expect(requests[0].method == "POST")
        #expect(requests[0].url.absoluteString == tokenURL)
        #expect(requests[0].headers["Accept"] == "application/json")
        #expect(requests[0].formFields == [
            "grant_type": "refresh_token",
            "client_id": "mobile",
            "refresh_token": "refresh-1",
        ])
        #expect(requests[1].method == "GET")
        #expect(requests[1].url.absoluteString == listURL)
        #expect(requests[1].headers["Authorization"] == "Bearer access-2")

        let stored = await context.secrets.value
        #expect(stored.accessToken == "access-2")
        #expect(stored.refreshToken == "refresh-2")
        #expect(stored.expiresAt == now.addingTimeInterval(300))
        #expect(stored.refreshExpiresAt == now.addingTimeInterval(3600))
    }

    @Test func refreshWithoutNewRefreshTokenKeepsTheOldOne() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/api/customer/tracking", body: "[]")
        transport.on("POST", "/openid-connect/token",
                     body: tokenBody(access: "access-2", refresh: nil, expiresIn: 120, refreshExpiresIn: nil))
        let secrets = AccountSecrets(accessToken: "access-1", refreshToken: "refresh-1", expiresAt: now.addingTimeInterval(-5))
        let context = makeContext(transport, secrets: secrets, now: now)

        _ = try await provider.fetchParcels(context)

        let stored = await context.secrets.value
        #expect(stored.accessToken == "access-2")
        #expect(stored.refreshToken == "refresh-1")
        #expect(stored.expiresAt == now.addingTimeInterval(120))
        #expect(stored.refreshExpiresAt == nil)
    }

    @Test func tokenValidForMoreThanAMinuteIsNotRefreshed() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/api/customer/tracking", body: "[]")
        let secrets = AccountSecrets(accessToken: "access-1", refreshToken: "refresh-1", expiresAt: now.addingTimeInterval(61),
                                     refreshExpiresAt: now.addingTimeInterval(600))
        let context = makeContext(transport, secrets: secrets, now: now)

        _ = try await provider.fetchParcels(context)

        let requests = transport.requests
        #expect(requests.map(\.method) == ["GET"])
        #expect(requests.first?.headers["Authorization"] == "Bearer access-1")
        #expect(await context.secrets.value == secrets)
    }

    @Test func expiredRefreshTokenNeedsLoginWithoutNetwork() async throws {
        // Termin równy „teraz” też jest już po czasie.
        for deadline in [now, now.addingTimeInterval(-3600)] {
            let transport = FakeTransport()
            transport.on("GET", "/api/customer/tracking", body: "[]")
            transport.on("POST", "/openid-connect/token", body: tokenBody(access: "access-2"))
            let secrets = AccountSecrets(accessToken: "access-1", refreshToken: "refresh-1", expiresAt: now.addingTimeInterval(-1),
                                         refreshExpiresAt: deadline)
            let context = makeContext(transport, secrets: secrets, now: now)

            let error = await #expect(throws: CarrierError.self) {
                try await provider.fetchParcels(context)
            }

            #expect(error?.requiresLogin == true)
            #expect(transport.requests.isEmpty)
        }
    }

    @Test func rejectedRefreshNeedsLogin() async throws {
        for status in [400, 401, 403] {
            let transport = FakeTransport()
            transport.on("GET", "/api/customer/tracking", body: "[]")
            transport.on("POST", "/openid-connect/token", status: status, body: #"{"error":"invalid_grant"}"#)
            let secrets = AccountSecrets(accessToken: "access-1", refreshToken: "refresh-1", expiresAt: now.addingTimeInterval(-1),
                                         refreshExpiresAt: now.addingTimeInterval(600))
            let context = makeContext(transport, secrets: secrets, now: now)

            let error = await #expect(throws: CarrierError.self) {
                try await provider.fetchParcels(context)
            }

            #expect(error?.requiresLogin == true, "HTTP \(status)")
            // Po odmowie nie ma już żadnego wywołania API.
            #expect(transport.requests.map(\.method) == ["POST"])
        }
    }

    @Test func transientRefreshFailuresDoNotLogOut() async throws {
        let secrets = AccountSecrets(accessToken: "access-1", refreshToken: "refresh-1", expiresAt: now.addingTimeInterval(-1))

        let broken = FakeTransport()
        broken.on("POST", "/openid-connect/token", status: 502, body: "Bad Gateway")
        let brokenContext = makeContext(broken, secrets: secrets, now: now)
        await #expect(throws: HTTPError.self) {
            try await provider.fetchParcels(brokenContext)
        }
        #expect(await brokenContext.secrets.value == secrets)

        let limited = FakeTransport()
        limited.on("POST", "/openid-connect/token", status: 429)
        let limitedContext = makeContext(limited, secrets: secrets, now: now)
        let error = await #expect(throws: CarrierError.self) {
            try await provider.fetchParcels(limitedContext)
        }
        #expect(error == .rateLimited)
    }

    @Test func missingTokensNeedLogin() async throws {
        let cases = [
            AccountSecrets(),
            AccountSecrets(refreshToken: "  "),
            AccountSecrets(accessToken: "access-1", expiresAt: now.addingTimeInterval(-1)),
        ]
        for secrets in cases {
            let transport = FakeTransport()
            let context = makeContext(transport, secrets: secrets, now: now)

            let error = await #expect(throws: CarrierError.self) {
                try await provider.fetchParcels(context)
            }

            #expect(error?.requiresLogin == true)
            #expect(transport.requests.isEmpty)
        }
    }

    @Test func unauthorizedRefreshesOnceAndRetries() async throws {
        let transport = FakeTransport()
        transport.add { request in
            guard request.method == "GET" else { return nil }
            let fresh = request.headers["Authorization"] == "Bearer access-2"
            return response(request, status: fresh ? 200 : 401, fresh ? "[]" : "")
        }
        transport.on("POST", "/openid-connect/token", body: tokenBody(access: "access-2"))
        let context = makeContext(transport, secrets: validSecrets(), now: now)

        let parcels = try await provider.fetchParcels(context)

        #expect(parcels.isEmpty)
        let requests = transport.requests
        #expect(requests.map(\.method) == ["GET", "POST", "GET"])
        #expect(requests.first?.headers["Authorization"] == "Bearer access-1")
        #expect(requests.last?.headers["Authorization"] == "Bearer access-2")
        #expect(requests.dropFirst().first?.formFields["refresh_token"] == "refresh-1")
        #expect(await context.secrets.value.accessToken == "access-2")
    }

    @Test func stillUnauthorizedAfterRefreshNeedsLogin() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/api/customer/tracking", status: 401)
        transport.on("POST", "/openid-connect/token", body: tokenBody(access: "access-2"))
        let context = makeContext(transport, secrets: validSecrets(), now: now)

        let error = await #expect(throws: CarrierError.self) {
            try await provider.fetchParcels(context)
        }

        #expect(error?.requiresLogin == true)
        #expect(transport.requests.map(\.method) == ["GET", "POST", "GET"])
    }

    @Test func unchangedAccessTokenDoesNotCauseAnotherRefresh() async {
        let transport = FakeTransport()
        transport.on("GET", listURL, status: 401)
        transport.on("POST", tokenURL, body: tokenBody(access: "access-1"))
        let context = makeContext(transport, secrets: validSecrets(), now: now)

        let error = await #expect(throws: CarrierError.self) {
            try await provider.fetchParcels(context)
        }

        #expect(error?.requiresLogin == true)
        #expect(transport.requests.map(\.url.absoluteString) == [listURL, tokenURL, listURL])
        #expect(await context.secrets.value.refreshToken == "refresh-2")
    }

    @Test func parallelDetailsShareOneRefresh() async throws {
        let transport = FakeTransport()
        let list = #"[{"id":"1","trackingId":"PX1"},{"id":"2","trackingId":"PX2"},{"id":"3","trackingId":"PX3"},{"id":"4","trackingId":"PX4"}]"#
        transport.add { request in
            guard request.method == "GET" else { return nil }
            if request.url.absoluteString == listURL {
                return response(request, list)
            }
            // Szczegóły odrzucają stary token — każde z równoległych wywołań dostaje 401.
            let fresh = request.headers["Authorization"] == "Bearer access-2"
            return response(request, status: fresh ? 200 : 401, fresh ? #"{"stateCode":"P_D"}"# : "")
        }
        transport.on("POST", "/openid-connect/token", body: tokenBody(access: "access-2"))
        let context = makeContext(transport, secrets: validSecrets(), now: now)

        let parcels = try await provider.fetchParcels(context)

        #expect(parcels.map(\.trackingNumber) == ["PX1", "PX2", "PX3", "PX4"])
        #expect(parcels.allSatisfy { $0.status == .delivered })
        #expect(transport.requests.filter(isTokenRequest).count == 1)
    }
}

@Suite struct PocztexFetchTests {
    let provider = PocztexProvider()

    @Test func apiRequestsCarryHeadersLanguageAndTimeout() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/api/customer/tracking", body: #"[{"id":"PX1","trackingId":"PX1","stateCode":"P_NAD"}]"#)
        transport.on("GET", "/tracking/PX1/details", body: #"{"stateCode":"P_WD"}"#)
        let context = makeContext(transport, secrets: validSecrets(), now: now)

        let parcels = try await provider.fetchParcels(context)

        #expect(parcels.count == 1)
        let requests = transport.requests
        #expect(requests.map(\.url.absoluteString) == [listURL, detailURL("PX1")])
        for request in requests {
            #expect(request.method == "GET")
            #expect(request.headers["Accept"] == "application/json")
            #expect(request.headers["X-App-Version"] == "1.0.15")
            #expect(request.headers["Language"] == "PL")
            #expect(request.headers["Authorization"] == "Bearer access-1")
            // Backend śledzenia bywa bardzo wolny.
            #expect(request.timeout == 60)
        }
    }

    @Test func detailPathUsesEscapedInternalID() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/api/customer/tracking", body: #"[{"id":"ab/12 3","trackingId":"PX0000000009","stateCode":"P_NAD"}]"#)
        transport.on("GET", "/details", body: #"{"stateCode":"P_KWD"}"#)
        let context = makeContext(transport, secrets: validSecrets(), now: now)

        let parcels = try await provider.fetchParcels(context)

        #expect(transport.requests.last?.url.absoluteString == detailURL("ab%2F12%203"))
        // Numerem przesyłki jest `trackingId`, a nie wewnętrzne `id`.
        #expect(parcels.map(\.trackingNumber) == ["PX0000000009"])
        #expect(parcels.first?.status == .readyForPickup)
    }

    @Test func recipientDetailsSupplyThePINBarcodeAndPointMissingFromTheList() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/api/customer/tracking", body: """
        [{"id":42,"consignmentNumber":"PX0000000001","direction":"RECIPIENT","stateCode":"P_PWP",
          "state":"Oczekuje na odbiór do 17.01.2027","stateDate":"2027-01-15T12:00:00.000+00:00",
          "pni":"543210","facilityType":"ZABKA","pickupDate":null,"archived":false}]
        """)
        transport.on("GET", "/tracking/42/details", body: """
        {"id":42,"consignmentNumber":"PX0000000001","direction":"RECIPIENT","stateCode":"P_PWP",
         "stateDate":"2027-01-15T12:00:00.000+00:00","pickupDate":"2027-01-16T23:00:00.000+00:00",
         "pickupLocation":"543210","code":"001234","barcode":"PP001234","codeType":1,
         "poiData":{"name":"Sklep Test","pni":"543210","streetNumber":"Zielona 1A","zipCode":"00001","city":"Warszawa",
                    "latitude":"52.23060","longitude":"21.01180"}}
        """)
        let parcels = try await provider.fetchParcels(makeContext(transport, secrets: validSecrets(), now: now))
        #expect(transport.requests.count == 2)
        let parcel = try #require(parcels.first)
        #expect(parcel.status == .readyForPickup)
        #expect(parcel.pickupCode == "001234")
        #expect(parcel.pickupBarcode == "PP001234")
        #expect(parcel.qrCode == nil)
        #expect(parcel.pickupPoint == PickupPoint(name: "Sklep Test", street: "Zielona 1A", postalCode: "00-001",
            city: "Warszawa", location: GeoPoint(latitude: 52.2306, longitude: 21.0118)))
        #expect(parcel.pickupDeadline == TolerantDate.parse("2027-01-17T23:00:00Z"))
        #expect(parcel.pickupDeadlineIsDay == true)
    }

    @Test func aStaleOrUnrelatedDetailCannotAttachPickupCredentials() async throws {
        let transport = FakeTransport()
        let list = (1...4).map { id in
            #"{"id":\#(id),"consignmentNumber":"PX\#(id)","stateCode":"P_PWP","direction":"RECIPIENT","pni":"222222","stateDate":"2027-01-15T12:00:00Z"}"#
        }
        transport.on("GET", "/api/customer/tracking", body: "[" + list.joined(separator: ",") + "]")
        let data = #""code":"001234","codeType":1,"barcode":"PP001234","stateCode":"P_PWP""#
        transport.on("GET", "/tracking/1/details", body: #"{"id":99,\#(data)}"#)
        transport.on("GET", "/tracking/2/details", body: #"{"consignmentNumber":"PX9",\#(data)}"#)
        transport.on("GET", "/tracking/3/details", body: #"{"stateDate":"2027-01-14T12:00:00Z",\#(data)}"#)
        transport.on("GET", "/tracking/4/details", body: #"{"pickupLocation":"333333","stateDate":"2027-01-14T12:00:00Z",\#(data)}"#)
        let parcels = try await provider.fetchParcels(makeContext(transport, secrets: validSecrets(), now: now))
        #expect(parcels.count == 4)
        #expect(parcels.allSatisfy { $0.pickupCode == nil && $0.pickupBarcode == nil })
    }

    @Test func pickupDetailsKeepMatchingPointAndNeverCrossShipments() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/api/customer/tracking", body: """
        [
          {"id":"1","trackingId":"PX1","direction":"IN","state":"W drodze",
           "pickupLocation":{"id":123456,"name":"Punkt A","street":"Polna 8","city":"Gdańsk"}},
          {"id":"2","trackingId":"PX2","stateCode":"P_KWD"},
          {"id":"3","trackingId":"PX3","state":"Oczekuje na odbiór","pickupCode":"111111"},
          {"id":"4","trackingId":"PX4","stateCode":"P_D"},
          {"id":"5","trackingId":"PX5","direction":"OUT","stateCode":"P_KWD"}
        ]
        """)
        transport.on("GET", "/tracking/1/details", body: #"{"stateCode":"P_KWD","pickupLocation":"123456","pickupCode":"001122"}"#)
        transport.on("GET", "/tracking/2/details", body: #"{"trackingId":"PX1","pickupCode":"001122"}"#)
        transport.on("GET", "/tracking/3/details", body: #"{"stateCode":"P_OWU"}"#)
        transport.on("GET", "/tracking/4/details", body: #"{"stateCode":"P_KWD","pickupCode":"222222"}"#)
        transport.on("GET", "/tracking/5/details", body: #"{"direction":"IN","pickupCode":"333333"}"#)
        let parcels = try await provider.fetchParcels(makeContext(transport, secrets: validSecrets(), now: now))

        #expect(transport.requests.count == 6)
        #expect(parcels.map(\.trackingNumber) == ["PX1", "PX2", "PX3", "PX4", "PX5"])
        #expect(parcels.map(\.status) == [.readyForPickup, .readyForPickup, .delivered, .delivered, .readyForPickup])
        #expect(parcels.map(\.pickupCode) == ["001122", nil, nil, nil, nil])
        #expect(parcels.first?.pickupPoint == PickupPoint(name: "Punkt A", street: "Polna 8", city: "Gdańsk"))
        #expect(parcels.last?.isOutgoing == true)
    }

    @Test func pickupPINSurvivesPartialDetailsButNotARedirectOrDelivery() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/api/customer/tracking", body: """
        [
          {"id":"1","trackingId":"PX1","state":"Oczekuje na odbiór","pickup":{"pin":"001 122"},
           "pickupLocation":{"id":123456,"name":"Punkt A","address":{"street":"Polna 8"}}},
          {"id":"2","trackingId":"PX2","stateCode":"P_KWD","pickupCode":"001122"},
          {"id":"3","trackingId":"PX3","stateCode":"P_KWD","pickupLocation":{"id":123456,"name":"Punkt A"},"pickupCode":"001122"},
          {"id":"4","trackingId":"PX4","stateCode":"P_KWD","stateDate":"2027-01-14T08:00:00Z","pickupPin":"001122"},
          {"id":"5","trackingId":"PX5","stateCode":"P_KWD","stateDate":"2027-01-14T08:00:00Z","pickupPin":"001122"}
        ]
        """)
        transport.on("GET", "/tracking/1/details", body: """
        {"pickup":{"date":"2027-01-15"},"pickupLocation":{"id":123456,"address":{"city":"Miasto"}}}
        """)
        transport.on("GET", "/tracking/2/details", body: #"{"pickupPin":"004455"}"#)
        transport.on("GET", "/tracking/3/details", body: #"{"pickupPoint":{"id":654321,"name":"Punkt B"}}"#)
        transport.on("GET", "/tracking/4/details", body: """
        {"state":"W doręczeniu","stateDate":"2027-01-14T07:00:00Z"}
        """)
        transport.on("GET", "/tracking/5/details", body: """
        {"state":"Odebrana w punkcie","stateDate":"2027-01-14T07:00:00Z"}
        """)
        let parcels = try await provider.fetchParcels(makeContext(transport, secrets: validSecrets(), now: now))
        #expect(parcels.map(\.pickupCode) == ["001122", "004455", nil, "001122", nil])
        #expect(parcels.map(\.status) == [.readyForPickup, .readyForPickup, .readyForPickup, .readyForPickup, .delivered])
        #expect(parcels.first?.pickupPoint == PickupPoint(name: "Punkt A", street: "Polna 8", city: "Miasto"))
        #expect(parcels.first(where: { $0.trackingNumber == "PX3" })?.pickupPoint == PickupPoint(name: "Punkt B"))
    }

    @Test func mergesDetailsSkipsArchivedAndMarksOutgoing() async throws {
        let transport = FakeTransport()
        let list = """
        {"packages":[
          {"id":"1","trackingId":"PX0000000001","stateCode":"P_NAD","state":"Nadana","senderName":"Sklep A","direction":"IN"},
          {"id":"2","trackingId":"PX0000000002","stateCode":"P_D","state":"Doręczona","archived":true},
          {"id":"3","trackingId":"PX0000000003","stateCode":"P_NAD","direction":"OUTGOING","recipientName":"Jan Odbiorca"},
          {"id":"4","trackingId":"PX0000000004","stateCode":"P_WD","state":"W drodze"},
          {"id":"5","trackingId":"PX0000000005","stateCode":"P_NAD","state":"Nadana"},
          {"id":"6","trackingId":"PX0000000006","stateCode":"P_NAD","state":"Nadana"},
          "śmieć"
        ]}
        """
        let detail1 = """
        {"stateCode":"P_KWD","state":"Awizowana","stateDate":"2027-01-14T08:00:00Z","senderName":null,
         "pickupLocation":{"name":"UP Warszawa 1","address":"Polna 5","postalCode":"00-001","city":"Warszawa"},
         "history":[
           {"date":"2027-01-12T08:00:00Z","stateCode":"P_NAD","state":"Nadana"},
           {"date":"2027-01-14T08:00:00Z","stateCode":"P_KWD","state":"Awizowana"}
         ]}
        """
        transport.on("GET", "/api/customer/tracking", body: list)
        transport.on("GET", "/tracking/1/details", body: detail1)
        transport.on("GET", "/tracking/4/details", status: 500, body: "Internal Server Error")
        transport.on("GET", "/tracking/5/details", body: "<html>przerwa techniczna</html>")
        // Dopiero szczegóły zdradzają, że paczka 6 jest nadana z tego konta.
        transport.on("GET", "/tracking/6/details", body: #"{"direction":"SENT"}"#)
        let context = makeContext(transport, secrets: validSecrets(), now: now)

        let parcels = try await provider.fetchParcels(context)

        #expect(parcels.map(\.trackingNumber) == ["PX0000000001", "PX0000000002", "PX0000000003", "PX0000000004",
                                                  "PX0000000005", "PX0000000006"])
        // Paczki nadane z konta zostają na liście, oznaczone kierunkiem (także gdy mówią o nim dopiero szczegóły).
        #expect(parcels.map(\.direction) == [.incoming, .incoming, .outgoing, .incoming, .incoming, .outgoing])
        #expect(parcels[2].recipient == "Jan Odbiorca")
        // Paczek zarchiwizowanych nie dopytujemy o szczegóły.
        let detailed = transport.requests(containing: "/details").map(\.url.absoluteString).sorted()
        #expect(detailed == ["1", "3", "4", "5", "6"].map(detailURL))

        let merged = try #require(parcels.first)
        #expect(merged.id == "pocztex:PX0000000001")
        #expect(merged.status == .readyForPickup)
        #expect(merged.rawStatus == "Awizowana")
        #expect(merged.statusText == "Awizowana")
        #expect(merged.sender == "Sklep A")
        #expect(merged.statusChangedAt == now.addingTimeInterval(-86_400))
        #expect(merged.pickupPoint == PickupPoint(name: "UP Warszawa 1", street: "Polna 5", postalCode: "00-001", city: "Warszawa"))
        #expect(merged.deliveryMethod == .pickupPoint)
        #expect(merged.destinationPlace == "Warszawa")
        #expect(merged.events.map(\.code) == ["P_KWD", "P_NAD"])
        #expect(merged.shippedAt == now.addingTimeInterval(-3 * 86_400))
        #expect(!merged.archivedByCarrier)

        let archived = parcels[1]
        #expect(archived.archivedByCarrier)
        #expect(archived.status == .delivered)

        // Nieudane szczegóły (HTTP 500, treść spoza JSON) zostawiają wpis z listy.
        #expect(parcels[3].status == .inTransit)
        #expect(parcels[3].statusText == "W drodze")
        #expect(parcels[4].status == .inTransit)
        #expect(parcels[4].statusText == "Nadana")
    }

    @Test func listIsFoundUnderAnyKnownKey() async throws {
        let item = #"{"trackingId":"PX0000000001","stateCode":"P_D","archived":true}"#
        let bodies = [
            "[\(item)]",
            #"{"packages":[\#(item)]}"#,
            #"{"items":[\#(item)]}"#,
            #"{"tracking":[\#(item)]}"#,
            #"{"data":[\#(item)]}"#,
            #"{"content":[\#(item)]}"#,
        ]
        for body in bodies {
            let transport = FakeTransport()
            transport.on("GET", "/api/customer/tracking", body: body)
            let context = makeContext(transport, secrets: validSecrets(), now: now)

            let parcels = try await provider.fetchParcels(context)

            #expect(parcels.map(\.id) == ["pocztex:PX0000000001"], "\(body.prefix(14))")
        }
    }

    @Test func emptyAndDuplicateListsAreHandled() async throws {
        let empty = FakeTransport()
        empty.on("GET", "/api/customer/tracking", body: "{}")
        let none = try await provider.fetchParcels(makeContext(empty, secrets: validSecrets(), now: now))
        #expect(none.isEmpty)

        let doubled = FakeTransport()
        doubled.on("GET", "/api/customer/tracking", body: """
        [{"trackingId":"PX 0000 0001","stateCode":"P_NAD","archived":true},
         {"trackingId":"px00000001","stateCode":"P_D","archived":true},
         {"stateCode":"P_D","archived":true}]
        """)
        let parcels = try await provider.fetchParcels(makeContext(doubled, secrets: validSecrets(), now: now))
        // Ten sam numer w innym zapisie to ta sama paczka; wpis bez numeru odpada.
        #expect(parcels.map(\.trackingNumber) == ["PX 0000 0001"])
    }

    @Test func listFailuresAreReported() async throws {
        let limited = FakeTransport()
        limited.on("GET", "/api/customer/tracking", status: 429)
        let limitedContext = makeContext(limited, secrets: validSecrets(), now: now)
        let rateError = await #expect(throws: CarrierError.self) {
            try await provider.fetchParcels(limitedContext)
        }
        #expect(rateError == .rateLimited)

        let broken = FakeTransport()
        broken.on("GET", "/api/customer/tracking", status: 504, body: "Gateway Timeout")
        let brokenContext = makeContext(broken, secrets: validSecrets(), now: now)
        let serverError = await #expect(throws: HTTPError.self) {
            try await provider.fetchParcels(brokenContext)
        }
        guard case .status(504, _) = serverError else {
            Issue.record("oczekiwano HTTP 504, jest \(String(describing: serverError))")
            return
        }

        let garbled = FakeTransport()
        garbled.on("GET", "/api/customer/tracking", body: "<html>przerwa techniczna</html>")
        let garbledContext = makeContext(garbled, secrets: validSecrets(), now: now)
        await #expect(throws: HTTPError.self) {
            try await provider.fetchParcels(garbledContext)
        }
    }

    @Test func rateLimitOnDetailsStopsFurtherBatches() async {
        let transport = FakeTransport()
        let items = (1...15).map { #"{"id":"\#($0)","trackingId":"PX\#($0)"}"# }.joined(separator: ",")
        transport.on("GET", listURL, body: "[\(items)]")
        transport.on("GET", "/details", status: 429)
        let context = makeContext(transport, secrets: validSecrets(), now: now)

        await #expect(throws: CarrierError.rateLimited) {
            try await provider.fetchParcels(context)
        }

        let count = transport.requests(containing: "/details").count
        #expect(count > 0 && count <= PocztexProvider.detailConcurrency)
        #expect(transport.requests.filter(isTokenRequest).isEmpty)
    }

    @Test func sessionLostDuringDetailsNeedsLogin() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/api/customer/tracking", body: #"[{"id":"1","trackingId":"PX1"},{"id":"2","trackingId":"PX2"}]"#)
        transport.on("GET", "/details", status: 401)
        transport.on("POST", "/openid-connect/token", status: 400, body: #"{"error":"invalid_grant"}"#)
        let context = makeContext(transport, secrets: validSecrets(), now: now)

        let error = await #expect(throws: CarrierError.self) {
            try await provider.fetchParcels(context)
        }

        // Wygasła sesja to nie „nieudany szczegół” — nie wolno jej przemilczeć.
        #expect(error?.requiresLogin == true)
    }
}

@Suite struct PocztexMappingTests {
    private func mapped(_ json: JSONValue) -> Parcel? {
        PocztexProvider.parcel(from: json)
    }

    /// Podane pola nałożone na wpis z samym numerem przesyłki.
    private func numbered(_ fields: JSONValue) -> JSONValue {
        let base: JSONValue = ["trackingId": "PX1"]
        return base.merging(fields)
    }

    @Test func identifierFallbacks() throws {
        let keys = ["trackingId", "trackingID", "trackingNumber", "trackingNo", "parcelNumber", "consignmentNumber", "shipmentNumber", "number", "id"]
        for key in keys {
            let parcel = try #require(mapped(.object([key: "PX1234567890"])), "\(key)")
            #expect(parcel.trackingNumber == "PX1234567890")
            #expect(parcel.id == "pocztex:PX1234567890")
            #expect(parcel.carrier == .pocztex)
        }

        // Numer przesyłki ma pierwszeństwo przed wewnętrznym identyfikatorem; liczba też jest numerem.
        #expect(mapped(["id": "77", "number": "PX2", "trackingId": "PX1"])?.trackingNumber == "PX1")
        #expect(mapped(["id": "77", "number": "PX2"])?.trackingNumber == "PX2")
        #expect(mapped(["id": 4711])?.trackingNumber == "4711")

        #expect(mapped(["stateCode": "P_D"]) == nil)
        #expect(mapped(["trackingId": "   "]) == nil)
        #expect(mapped("PX1") == nil)
    }

    @Test func statusFallbacks() throws {
        let cases: [(JSONValue, ParcelStatus, String?)] = [
            (["status": "P_KWD"], .readyForPickup, "P_KWD"),
            (["state": "Doręczona"], .delivered, "Doręczona"),
            (["stateCode": "P_D"], .delivered, "P_D"),
            (["status": ["name": "W doręczeniu"]], .outForDelivery, "W doręczeniu"),
            (["status": ["label": "Awizowana"]], .readyForPickup, "Awizowana"),
            (["status": ["description": "Nadana"]], .inTransit, "Nadana"),
            (["status": ["code": "P_OWU"]], .delivered, "P_OWU"),
            (["statusName": "Przygotowana"], .created, "Przygotowana"),
            (["statusText": "W transporcie"], .inTransit, "W transporcie"),
            (["statusLabel": "Odebrana w punkcie"], .delivered, "Odebrana w punkcie"),
            (["statusDescription": "Zwrot do nadawcy"], .returned, "Zwrot do nadawcy"),
            (["statusCode": "P_WZL"], .inTransit, "P_WZL"),
            ([:], .unknown, nil),
        ]
        for (fields, status, raw) in cases {
            let parcel = try #require(mapped(numbered(fields)))
            #expect(parcel.status == status, "\(fields.serializedString)")
            #expect(parcel.rawStatus == raw, "\(fields.serializedString)")
        }
    }

    @Test func firstRecognisedCandidateDecidesStatus() throws {
        // Opis spoza tabeli nie przesłania znanego kodu.
        let described = try #require(mapped(["trackingId": "PX1", "state": "Operacja 17", "stateCode": "P_KWD"]))
        #expect(described.status == .readyForPickup)
        #expect(described.rawStatus == "Operacja 17")
        #expect(described.statusText == "Operacja 17")

        // `status` jest ważniejszy niż `state`, a ten niż `stateCode`.
        let ordered = try #require(mapped(["trackingId": "PX1", "status": "P_D", "state": "Nadana", "stateCode": "P_NAD"]))
        #expect(ordered.status == .delivered)
        #expect(ordered.rawStatus == "P_D")

        // Bez słownego opisu pokazujemy polską etykietę statusu.
        let coded = try #require(mapped(["trackingId": "PX1", "stateCode": "P_KWD"]))
        #expect(coded.statusText == "Gotowa do odbioru")
        let unknown = try #require(mapped(["trackingId": "PX1"]))
        #expect(unknown.statusText == "Status nieznany")
        let named = try #require(mapped(["trackingId": "PX1", "status": ["code": "P_NAD", "name": "Przesyłka nadana"]]))
        #expect(named.statusText == "Przesyłka nadana")
        #expect(named.status == .inTransit)
    }

    @Test func senderDatesAndArchiveFlag() throws {
        let parcel = try #require(mapped([
            "trackingId": "PX1", "stateCode": "P_D", "senderName": "  Księgarnia  ", "stateDate": "2027-01-14T09:00:00+01:00",
            "archived": true,
        ]))
        #expect(parcel.sender == "Księgarnia")
        #expect(parcel.statusChangedAt == now.addingTimeInterval(-86_400))
        #expect(parcel.deliveredAt == now.addingTimeInterval(-86_400))
        #expect(parcel.archivedByCarrier)

        // Data bez strefy to czas polski (zimą UTC+1).
        let local = try #require(mapped(["trackingId": "PX1", "stateDate": "2027-01-14 09:00:00"]))
        #expect(local.statusChangedAt == now.addingTimeInterval(-86_400))

        let plain = try #require(mapped(["trackingId": "PX1", "archived": false, "senderName": ""]))
        #expect(!plain.archivedByCarrier)
        #expect(plain.sender == nil)
        #expect(plain.statusChangedAt == nil)
        #expect(!(try #require(mapped(["trackingId": "PX1"]))).archivedByCarrier)
    }

    @Test func pickupLocationStringOrObject() throws {
        let named = try #require(mapped(["trackingId": "PX1", "pickupLocation": "UP Kraków 12, ul. Długa 3"]))
        #expect(named.pickupPoint == PickupPoint(name: "UP Kraków 12, ul. Długa 3"))
        #expect(named.deliveryMethod == .pickupPoint)
        #expect(named.destinationPlace == nil)

        let flat = try #require(mapped([
            "trackingId": "PX1",
            "pickupLocation": ["name": "Żabka Z1234", "address": "Polna 5", "postalCode": "00-001", "city": "Warszawa"],
        ]))
        #expect(flat.pickupPoint == PickupPoint(name: "Żabka Z1234", street: "Polna 5", postalCode: "00-001", city: "Warszawa"))
        #expect(flat.pickupPoint?.addressLine == "Polna 5, 00-001 Warszawa")
        #expect(flat.destinationPlace == "Warszawa")

        let street = try #require(mapped([
            "trackingId": "PX1",
            "pickupLocation": ["name": "Automat", "street": "Leśna 1", "address": "ignorowane", "zipCode": "30-002", "city": "Kraków"],
        ]))
        #expect(street.pickupPoint == PickupPoint(name: "Automat", street: "Leśna 1", postalCode: "30-002", city: "Kraków"))

        let nested = try #require(mapped([
            "trackingId": "PX1",
            "pickupLocation": ["name": "UP Gdańsk 1", "address": ["street": "Długa 22", "postalCode": "80-801", "city": "Gdańsk"]],
        ]))
        #expect(nested.pickupPoint == PickupPoint(name: "UP Gdańsk 1", street: "Długa 22", postalCode: "80-801", city: "Gdańsk"))
        #expect(nested.destinationPlace == "Gdańsk")

        for empty: JSONValue in [nil, "", "   ", false, [:], ["name": ""], []] {
            let parcel = try #require(mapped(numbered(["pickupLocation": empty])))
            #expect(parcel.pickupPoint == nil)
            #expect(parcel.deliveryMethod == nil)
        }
    }

    @Test func barcodeMustMatchTheActiveRecipientPIN() throws {
        let item: JSONValue = ["stateCode": "P_PWP", "direction": "RECIPIENT", "code": "001234",
                               "barcode": "PP001234", "codeType": 1]
        for extra: JSONValue in [["direction": "SENDER"], ["archived": true], ["stateCode": "P_D"],
                                 ["stateCode": "P_WD"], ["code": "12345"], ["code": "00A234"],
                                 ["codeType": 2], ["code": ""]] {
            let parcel = try #require(mapped(numbered(item.merging(extra))))
            #expect(parcel.pickupCode == nil)
            #expect(parcel.pickupBarcode == nil)
        }
        for invalid in ["", "PP000000", "001234", "pp001234", "https://example.test/"] {
            let parcel = try #require(mapped(numbered(item.merging(["barcode": .string(invalid)]))))
            #expect(parcel.pickupCode == "001234")
            #expect(parcel.pickupBarcode == nil)
        }
        let noBarcode = try #require(mapped(numbered(["stateCode": "P_PWP", "codeType": 1, "code": "001234"])))
        #expect(noBarcode.pickupCode == "001234" && noBarcode.pickupBarcode == nil)
    }

    @Test func pointIDIsNeitherAnAddressNorAPickupCode() throws {
        for location: JSONValue in [123456, " 123456 ", ["name": "123456"], ["id": 123456, "address": 123456], ["code": "123456"]] {
            let parcel = try #require(mapped(numbered([
                "stateCode": "P_KWD", "pickupLocation": location, "code": "123456",
            ])))
            #expect(parcel.deliveryMethod == .pickupPoint)
            #expect(parcel.pickupPoint == nil)
            #expect(parcel.pickupCode == nil)
        }
        let parcel = try #require(mapped(numbered([
            "stateCode": "P_KWD", "pickupLocation": 123456,
            "pickupPoint": ["name": "Punkt A", "address": ["street": "Polna", "buildingNumber": 5, "city": "Gdańsk"],
                            "location": ["latitude": 54.35, "longitude": 18.65]],
            "pickupCode": ["code": "012345"],
        ])))
        #expect(parcel.pickupPoint == PickupPoint(name: "Punkt A", street: "Polna 5", city: "Gdańsk",
                                                location: GeoPoint(latitude: 54.35, longitude: 18.65)))
        #expect(parcel.destinationPlace == "Gdańsk")
        #expect(parcel.pickupCode == "012345")
    }

    @Test func onlyExplicitReadyRecipientPINs() throws {
        let ready: JSONValue = ["stateCode": "P_KWD", "direction": "IN"]
        for fields: JSONValue in [["pin": 123456], ["pickupLocation": ["pickupPin": "123456"]], ["pickup": ["code": "123456"]],
                                  ["pickupCode": ["pin": "123 456"]]] {
            let parcel = try #require(mapped(numbered(ready.merging(fields))))
            #expect(parcel.pickupCode == "123456")
        }
        let withCode = ready.merging(["pickupCode": "123456"])
        for fields: JSONValue in [
            ["stateCode": "P_D"], ["stateCode": "P_WD"], ["direction": "OUT"], ["direction": "SENDER"], ["archived": true],
            ["pickupCode": "••••••"], ["pickupCode": "12345"], ["pickupCode": "1234567"], ["pickupCode": "A23456"],
        ] {
            let parcel = try #require(mapped(numbered(withCode.merging(fields))))
            #expect(parcel.pickupCode == nil)
        }
    }

    @Test func cashOnDeliveryFromAmountOrPaymentAmount() throws {
        let cases: [(JSONValue, String?)] = [
            (["amount": 49.99], "49,99 zł"),
            (["paymentAmount": "120"], "120,00 zł"),
            (["amount": "15,5", "currency": "PLN"], "15,50 zł"),
            (["paymentAmount": 12.5, "currency": "EUR"], "12,50 EUR"),
            (["amount": 7, "paymentAmount": 99], "7,00 zł"),
            (["amount": nil, "paymentAmount": 99.05], "99,05 zł"),
            (["amount": 0], nil),
            (["amount": "0.00"], nil),
            (["amount": "do ustalenia"], "do ustalenia"),
            ([:], nil),
        ]
        for (fields, expected) in cases {
            let parcel = try #require(mapped(numbered(fields)))
            #expect(parcel.codAmount == expected, "\(fields.serializedString)")
        }
    }

    @Test func recognisesOutgoingDirection() {
        for direction in ["OUT", "OUTGOING", "outgoing", "SENT", "sent", "NADANA", "Nadane", "PACZKI_NADANE"] {
            #expect(PocztexProvider.isOutgoing(["direction": .string(direction)]), "\(direction)")
        }
        for direction in ["IN", "INCOMING", "RECEIVED", "ODBIERANE", "DO_MNIE", ""] {
            #expect(!PocztexProvider.isOutgoing(["direction": .string(direction)]), "\(direction)")
        }
        #expect(!PocztexProvider.isOutgoing(["trackingId": "PX1"]))
        #expect(!PocztexProvider.isOutgoing(["direction": nil]))
        // Sam status „nadana” nie czyni paczki nadaną z tego konta.
        #expect(!PocztexProvider.isOutgoing(["state": "Nadana", "stateCode": "P_NAD"]))
    }

    @Test func pickupDateIsDeadlineOnlyWhileWaiting() throws {
        let waiting = try #require(mapped([
            "trackingId": "PX1", "stateCode": "P_KWD", "stateDate": "2027-01-14T08:00:00Z", "pickupDate": "2027-01-21T08:00:00Z",
        ]))
        #expect(waiting.pickupDeadline == now.addingTimeInterval(6 * 86_400))

        // Po odbiorze `pickupDate` to data odbioru, nie termin.
        let collected = try #require(mapped([
            "trackingId": "PX1", "stateCode": "P_OWU", "stateDate": "2027-01-14T08:00:00Z", "pickupDate": "2027-01-21T08:00:00Z",
        ]))
        #expect(collected.pickupDeadline == nil)

        // Data nie późniejsza niż awizo nie może być terminem odbioru.
        let same = try #require(mapped([
            "trackingId": "PX1", "stateCode": "P_KWD", "stateDate": "2027-01-14T08:00:00Z", "pickupDate": "2027-01-14T08:00:00Z",
        ]))
        #expect(same.pickupDeadline == nil)

        let undated = try #require(mapped(["trackingId": "PX1", "stateCode": "P_KWD", "pickupDate": "2027-01-21T08:00:00Z"]))
        #expect(undated.pickupDeadline == now.addingTimeInterval(6 * 86_400))
    }

    @Test func historyIsNewestFirst() throws {
        let parcel = try #require(mapped([
            "trackingId": "PX1",
            "stateCode": "P_KWD",
            "history": [
                ["date": "2027-01-11T08:00:00Z", "stateCode": "P_PRZYG", "state": "Przygotowana"],
                ["date": "2027-01-12T08:00:00Z", "stateCode": "P_NAD", "state": "Nadana"],
                ["date": "2027-01-13T08:00:00Z", "stateCode": "P_WD"],
                ["date": "2027-01-13T20:00:00Z", "state": "Operacja 17"],
                ["date": "2027-01-14T08:00:00Z", "stateCode": "P_KWD", "state": "Awizowana"],
                ["date": "2027-01-14T09:00:00Z"],
                "śmieć",
            ],
        ]))

        // API podaje historię od najstarszego zdarzenia — w paczce najnowsze jest pierwsze.
        #expect(parcel.events.map(\.title) == ["Awizowana", "Operacja 17", "P_WD", "Nadana", "Przygotowana"])
        #expect(parcel.events.map(\.code) == ["P_KWD", nil, "P_WD", "P_NAD", "P_PRZYG"])
        #expect(parcel.events.map(\.status) == [.readyForPickup, nil, .inTransit, .inTransit, .created])
        #expect(parcel.events.first?.date == now.addingTimeInterval(-86_400))
        #expect(parcel.events.last?.date == now.addingTimeInterval(-4 * 86_400))

        // Daty pochodne: ostatnia zmiana z historii, nadanie od pierwszego zdarzenia innego niż „przygotowana”.
        #expect(parcel.statusChangedAt == now.addingTimeInterval(-86_400))
        #expect(parcel.shippedAt == now.addingTimeInterval(-3 * 86_400))
        #expect(parcel.deliveredAt == nil)

        let plain = try #require(mapped(["trackingId": "PX1", "history": "brak"]))
        #expect(plain.events.isEmpty)
    }
}
