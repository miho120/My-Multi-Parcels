import Foundation
import Testing
@testable import ParcelKit

private let now = Date(timeIntervalSince1970: 1_800_000_000) // 2027-01-15 08:00 UTC
private let apiBase = "https://mygls.gls-poland.com.pl/api/v1"
private let pagedURL = "\(apiBase)/mygls-tracking/tracking/shipment/paged?size=100&page=0&archive=false"
private let sessionURL = "\(apiBase)/mygls-user/user/session"
private let tokenURL = "https://login.gls-group.net/glsgroup.onmicrosoft.com/oauth2/v2.0/token?p=B2C_1A_PL_LOCAL_PHONE_SI"
private let redirectURI = "msauth://pl.gls.mygls/9H%2B2MXEWxpwphWNe%2Bd%2Fxmm9CpFw%3D"
private let apiScopes = "https://glsgroup.onmicrosoft.com/79ba7504-1b19-4145-8251-09e4fca2ec31/default offline_access"
/// UUID, które `SequenceRandom` daje przy każdym wywołaniu.
private let sequenceUUID = "00010203-0405-4607-8809-0a0b0c0d0e0f"

/// Źródło losowości dające przy każdym wywołaniu inne bajty.
private final class CountingRandom: RandomSource, @unchecked Sendable {
    private let lock = NSLock()
    private var calls: UInt8 = 0

    func bytes(_ count: Int) -> [UInt8] {
        lock.lock()
        defer { lock.unlock() }
        calls &+= 1
        return (0..<count).map { UInt8(truncatingIfNeeded: $0) &+ calls &* 17 }
    }
}

/// Zapamiętuje pauzy, o które prosił dostawca — zamiast naprawdę czekać.
private final class PauseLog: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [TimeInterval] = []

    var all: [TimeInterval] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func record(_ seconds: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(seconds)
    }
}

/// Zwraca kolejne zaprogramowane odpowiedzi; ostatnia powtarza się bez końca.
private final class Script: @unchecked Sendable {
    private let lock = NSLock()
    private var remaining: [(Int, String)]

    init(_ responses: [(Int, String)]) {
        remaining = responses
    }

    func next(for request: HTTPRequest) -> HTTPResponse {
        lock.lock()
        defer { lock.unlock() }
        let (status, body) = remaining.count > 1 ? remaining.removeFirst() : remaining[0]
        return HTTPResponse(status: status, url: request.url, body: Data(body.utf8))
    }
}

private func isTokenRequest(_ request: HTTPRequest) -> Bool {
    request.method == "POST" && request.url.absoluteString.contains("/oauth2/v2.0/token")
}

private func tokenBody(access: String, refresh: String? = "refresh-2", expiresIn: Int? = 3600) -> String {
    var json: [String: JSONValue] = ["access_token": .string(access), "token_type": "Bearer"]
    if let refresh { json["refresh_token"] = .string(refresh) }
    if let expiresIn { json["expires_in"] = .int(Int64(expiresIn)) }
    return JSONValue.object(json).serializedString
}

/// Sekrety konta gotowego do pracy: ważny token i zarejestrowana sesja.
private func readySecrets(token: String = "api-token", session: String = "sess-1") -> AccountSecrets {
    AccountSecrets(accessToken: token, refreshToken: "refresh-1", expiresAt: now.addingTimeInterval(3600),
                   sessionID: session, extra: ["sessionRegistered": session])
}

/// Podpis policzony niezależnie od dostawcy: z zapisanego żądania i sekretu z dokumentacji.
private func recomputedSignature(_ request: HTTPRequest) -> String {
    let preimage = [
        request.method,
        request.url.absoluteString,
        request.headers["X-Timestamp"] ?? "",
        request.headers["X-Nonce"] ?? "",
    ].joined(separator: "\n")
    return HMACSHA256.base64(key: "Qhb7YyatnA60UoKGiTgdhn1fU0BvD", message: preimage)
}

@Suite struct GLSLoginTests {
    let provider = GLSProvider(pause: { _ in })

    @Test func authorizeURLDoubleEncodesRedirectURI() throws {
        let request = provider.makeWebLogin(random: SequenceRandom())
        let address = request.startURL.absoluteString

        #expect(address.hasPrefix("https://login.gls-group.net/glsgroup.onmicrosoft.com/oauth2/v2.0/authorize?"))
        // Stała jest już zakodowana, a w zapytaniu kodowana drugi raz: `%2B` → `%252B`.
        #expect(address.contains("&redirect_uri=msauth%3A%2F%2Fpl.gls.mygls%2F9H%252B2MXEWxpwphWNe%252Bd%252Fxmm9CpFw%253D&"))

        let query = String(address.split(separator: "?", maxSplits: 1)[1])
        let names = query.split(separator: "&").map { String($0.split(separator: "=")[0]) }
        #expect(names == [
            "state", "is_dark", "p", "prompt", "response_type", "ui_locales", "nonce", "code_challenge_method", "scope",
            "code_challenge", "redirect_uri", "client_id",
        ])

        let items = FormEncoding.queryItems(of: request.startURL)
        #expect(items["redirect_uri"] == redirectURI)
        #expect(items["client_id"] == "79ba7504-1b19-4145-8251-09e4fca2ec31")
        #expect(items["p"] == "B2C_1A_PL_LOCAL_PHONE_SI")
        #expect(items["scope"] == "openid offline_access https://glsgroup.onmicrosoft.com/79ba7504-1b19-4145-8251-09e4fca2ec31/default")
        #expect(items["response_type"] == "code")
        #expect(items["prompt"] == "login")
        #expect(items["ui_locales"] == "pl")
        #expect(items["is_dark"] == "true")
        #expect(items["code_challenge_method"] == "S256")
        #expect(items["state"] == request.state)
        #expect(items["code_challenge"] == request.pkce.challenge)

        let bytes32 = (0..<32).map { UInt8($0) }
        let bytes24 = (0..<24).map { UInt8($0) }
        #expect(request.pkce.verifier == Base64URL.encode(bytes32))
        #expect(request.pkce.challenge == Base64URL.encode(SHA256.hash(request.pkce.verifier)))
        #expect(request.state == Base64URL.encode(bytes24))
        #expect(items["nonce"] == Base64URL.encode(bytes24))

        #expect(request.callbackPrefix == "msauth://pl.gls.mygls/")
        let callback = try #require(URL(string: "\(redirectURI)?state=x&code=y"))
        #expect(request.matchesCallback(callback))
        #expect(!request.matchesCallback(request.startURL))
    }

    @Test func exchangesCodeThenSwapsRefreshTokenForAPIScope() async throws {
        let transport = FakeTransport()
        let apiToken = makeJWT(["exp": 1_800_003_000])
        let idToken = makeJWT(["phone_number": "+48 600 100 200"])
        transport.add { request in
            guard isTokenRequest(request) else { return nil }
            let body = request.formFields["grant_type"] == "authorization_code"
                ? #"{"id_token":"\#(idToken)","refresh_token":"id-refresh","expires_in":3600}"#
                : tokenBody(access: apiToken, refresh: "api-refresh")
            return HTTPResponse(status: 200, url: request.url, body: Data(body.utf8))
        }
        let context = makeContext(transport, secrets: AccountSecrets(extra: ["sessionRegistered": "old"]), now: now)
        let login = provider.makeWebLogin(random: SequenceRandom())
        let callback = try #require(URL(string: "\(redirectURI)?state=\(login.state)&code=AUTH-CODE_1.x"))

        let account = try await provider.completeWebLogin(login, callbackURL: callback, context)

        #expect(account == "600100200")
        #expect(transport.requests.count == 2)
        for request in transport.requests {
            #expect(request.method == "POST")
            #expect(request.url.absoluteString == tokenURL)
            #expect(request.headers["Content-Type"] == "application/x-www-form-urlencoded")
        }
        let exchange = transport.requests[0]
        #expect(exchange.formFields == [
            "grant_type": "authorization_code",
            "client_id": "79ba7504-1b19-4145-8251-09e4fca2ec31",
            "redirect_uri": redirectURI,
            "code": "AUTH-CODE_1.x",
            "code_verifier": login.pkce.verifier,
        ])
        #expect(exchange.bodyText.contains("redirect_uri=msauth%3A%2F%2Fpl.gls.mygls%2F9H%252B2MXEWxpwphWNe%252Bd%252Fxmm9CpFw%253D"))
        let swap = transport.requests[1]
        #expect(swap.formFields == [
            "grant_type": "refresh_token",
            "client_id": "79ba7504-1b19-4145-8251-09e4fca2ec31",
            "refresh_token": "id-refresh",
            "redirect_uri": redirectURI,
            "scope": apiScopes,
        ])

        let secrets = await context.secrets.value
        #expect(secrets.accessToken == apiToken)
        #expect(secrets.refreshToken == "api-refresh")
        // `exp` z JWT ma pierwszeństwo przed `expires_in`.
        #expect(secrets.expiresAt == Date(timeIntervalSince1970: 1_800_003_000))
        // Po pierwszym logowaniu urządzenie nie jest jeszcze zarejestrowane.
        #expect(secrets.extra["sessionRegistered"] == nil)
    }

    @Test func expiryFallsBackToExpiresInThenDefault() async throws {
        let cases: [(expiresIn: Int?, refresh: String?, lifetime: TimeInterval, storedRefresh: String)] = [
            (1200, "api-refresh", 1200, "api-refresh"),
            (nil, nil, 3600, "id-refresh"),
        ]
        for testCase in cases {
            let transport = FakeTransport()
            transport.add { request in
                guard isTokenRequest(request) else { return nil }
                let body = request.formFields["grant_type"] == "authorization_code"
                    ? #"{"refresh_token":"id-refresh"}"#
                    : tokenBody(access: "opaque-token", refresh: testCase.refresh, expiresIn: testCase.expiresIn)
                return HTTPResponse(status: 200, url: request.url, body: Data(body.utf8))
            }
            let context = makeContext(transport, now: now)
            let login = provider.makeWebLogin(random: SequenceRandom())
            let callback = try #require(URL(string: "\(redirectURI)?code=c&state=\(login.state)"))

            let account = try await provider.completeWebLogin(login, callbackURL: callback, context)

            #expect(account == nil)
            let secrets = await context.secrets.value
            #expect(secrets.accessToken == "opaque-token")
            #expect(secrets.expiresAt == now.addingTimeInterval(testCase.lifetime))
            #expect(secrets.refreshToken == testCase.storedRefresh)
        }
    }

    @Test func callbackProblemsRejectLoginWithoutNetwork() async throws {
        let transport = FakeTransport()
        let context = makeContext(transport, now: now)
        let login = provider.makeWebLogin(random: SequenceRandom())
        let callbacks = [
            "\(redirectURI)?state=someone-else&code=c",
            "\(redirectURI)?error=access_denied&error_description=AADB2C90091%3A+anulowano&state=\(login.state)",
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

    @Test func rejectedCodeIsNotRetried() async throws {
        let transport = FakeTransport()
        let pauses = PauseLog()
        transport.on("POST", "/oauth2/v2.0/token", status: 400, body: #"{"error":"invalid_grant","error_description":"AADB2C90080"}"#)
        let context = makeContext(transport, now: now)
        let provider = GLSProvider(pause: { pauses.record($0) })
        let login = provider.makeWebLogin(random: SequenceRandom())
        let callback = try #require(URL(string: "\(redirectURI)?code=c&state=\(login.state)"))

        let error = await #expect(throws: CarrierError.self) {
            try await provider.completeWebLogin(login, callbackURL: callback, context)
        }

        guard case .loginRejected(let message) = error else {
            Issue.record("oczekiwano loginRejected, jest \(String(describing: error))")
            return
        }
        #expect(message.contains("invalid_grant"))
        #expect(transport.requests.count == 1)
        #expect(pauses.all.isEmpty)
        let stored = await context.secrets.value
        #expect(stored.accessToken == nil)
    }
}

@Suite struct GLSTokenTests {
    @Test func retriesTransientTokenFailuresWithoutRealSleeping() async throws {
        let transport = FakeTransport()
        let pauses = PauseLog()
        let fresh = makeJWT(["exp": 1_800_005_000])
        let script = Script([
            (503, "upstream connect error"),
            (200, "<html>Przerwa techniczna</html>"),
            (200, tokenBody(access: fresh, refresh: "refresh-2")),
        ])
        transport.on("GET", "/paged", body: #"{"items":[]}"#)
        transport.add { request in isTokenRequest(request) ? script.next(for: request) : nil }
        var secrets = readySecrets(token: "expiring")
        secrets.expiresAt = now.addingTimeInterval(60)
        let context = makeContext(transport, secrets: secrets, now: now)
        let provider = GLSProvider(pause: { pauses.record($0) })

        let parcels = try await provider.fetchParcels(context)

        #expect(parcels.isEmpty)
        #expect(pauses.all == [2, 4])
        let tokenRequests = transport.requests.filter(isTokenRequest)
        #expect(tokenRequests.count == 3)
        #expect(tokenRequests.allSatisfy { $0.url.absoluteString == tokenURL })
        #expect(tokenRequests[0].formFields == [
            "grant_type": "refresh_token",
            "client_id": "79ba7504-1b19-4145-8251-09e4fca2ec31",
            "refresh_token": "refresh-1",
            "redirect_uri": redirectURI,
            "scope": apiScopes,
        ])
        #expect(transport.requests.map(\.url.absoluteString) == [tokenURL, tokenURL, tokenURL, pagedURL])
        #expect(transport.requests[3].headers["Authorization"] == "Bearer \(fresh)")
        #expect(transport.requests[3].headers["SessionId"] == "sess-1")

        let stored = await context.secrets.value
        #expect(stored.accessToken == fresh)
        #expect(stored.refreshToken == "refresh-2")
        #expect(stored.expiresAt == Date(timeIntervalSince1970: 1_800_005_000))
        #expect(stored.sessionID == "sess-1")
        #expect(stored.extra["sessionRegistered"] == "sess-1")
    }

    @Test func hourlyRefreshDoesNotCreateDeviceSessions() async throws {
        let session = "11111111-2222-4333-8444-555555555555"
        var stored = readySecrets(session: session)
        for hour in 1...3 {
            let transport = FakeTransport()
            transport.on("POST", "/oauth2/v2.0/token",
                         body: tokenBody(access: "access-\(hour)", refresh: "refresh-\(hour + 1)"))
            transport.on("GET", "/paged", body: "[]")
            let context = makeContext(transport, secrets: stored, now: now.addingTimeInterval(Double(hour) * 3600))
            _ = try await GLSProvider(pause: { _ in }).fetchParcels(context)

            #expect(transport.requests.map(\.url.absoluteString) == [tokenURL, pagedURL])
            #expect(transport.requests.first?.formFields["refresh_token"] == "refresh-\(hour)")
            #expect(transport.requests.last?.headers["Authorization"] == "Bearer access-\(hour)")
            #expect(transport.requests.last?.headers["SessionId"] == session)
            stored = await context.secrets.value
            #expect(stored.sessionID == session)
            #expect(stored.extra["sessionRegistered"] == session)
        }
    }

    @Test func givesUpAfterThreeAttempts() async throws {
        let transport = FakeTransport()
        let pauses = PauseLog()
        transport.on("POST", "/oauth2/v2.0/token", status: 503, body: "Service Unavailable")
        var secrets = readySecrets(token: "expired")
        secrets.expiresAt = now.addingTimeInterval(-10)
        let context = makeContext(transport, secrets: secrets, now: now)
        let provider = GLSProvider(pause: { pauses.record($0) })

        let error = await #expect(throws: HTTPError.self) {
            try await provider.fetchParcels(context)
        }

        #expect(error?.statusCode == 503)
        #expect(transport.requests.count == 3)
        #expect(pauses.all == [2, 4])
        // Chwilowa awaria nie wylogowuje konta.
        let stored = await context.secrets.value
        #expect(stored.accessToken == "expired")
        #expect(stored.refreshToken == "refresh-1")
    }

    @Test func rejectedRefreshNeedsLogin() async throws {
        for status in [400, 401, 403] {
            let transport = FakeTransport()
            let pauses = PauseLog()
            transport.on("POST", "/oauth2/v2.0/token", status: status, body: #"{"error":"invalid_grant"}"#)
            var secrets = readySecrets()
            secrets.expiresAt = now.addingTimeInterval(59)
            let context = makeContext(transport, secrets: secrets, now: now)
            let provider = GLSProvider(pause: { pauses.record($0) })

            let error = await #expect(throws: CarrierError.self) {
                try await provider.fetchParcels(context)
            }

            #expect(error?.requiresLogin == true)
            #expect(transport.requests.count == 1)
            #expect(pauses.all.isEmpty)
        }
    }

    @Test func tokenValidForMoreThanAMinuteIsNotRefreshed() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/paged", body: "[]")
        var secrets = readySecrets()
        secrets.expiresAt = now.addingTimeInterval(61)
        let context = makeContext(transport, secrets: secrets, now: now)

        _ = try await GLSProvider(pause: { _ in }).fetchParcels(context)

        #expect(transport.requests.map(\.url.absoluteString) == [pagedURL])
    }

    @Test func missingTokensNeedLogin() async throws {
        let transport = FakeTransport()
        let context = makeContext(transport, now: now)
        let error = await #expect(throws: CarrierError.self) {
            try await GLSProvider(pause: { _ in }).fetchParcels(context)
        }
        #expect(error?.requiresLogin == true)
        #expect(transport.requests.isEmpty)
    }
}

@Suite struct GLSRequestTests {
    let provider = GLSProvider(pause: { _ in })

    @Test func apiCallsAreSignedWithHMAC() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/paged", body: #"{"items":[]}"#)
        let context = makeContext(transport, secrets: readySecrets(), now: now)

        _ = try await provider.fetchParcels(context)

        #expect(transport.requests.count == 1)
        let request = try #require(transport.requests.first)
        #expect(request.method == "GET")
        #expect(request.url.absoluteString == pagedURL)
        #expect(request.headers["X-Api-Key"] == "dev_mobile_E7TW5Kd04e1xUcGvLf3TFPN8csa15oMdXCMQGqqLKs=")
        #expect(request.headers["X-Timestamp"] == "1800000000")
        #expect(request.headers["X-Nonce"] == sequenceUUID)
        #expect(request.headers["SessionId"] == "sess-1")
        #expect(request.headers["Authorization"] == "Bearer api-token")
        #expect(request.headers["User-Agent"] == GLSProvider.userAgent)
        #expect(request.headers["Content-Type"] == nil)
        #expect(request.headers["Accept-Language"] == "pl")
        #expect(request.headers["Accept"] == "application/json")

        // Podpis przeliczony z zapisanego żądania…
        #expect(request.headers["X-Signature"] == recomputedSignature(request))
        // …i wektor policzony niezależnie (Python `hmac`) dla tej samej metody, adresu, czasu i nonce.
        #expect(request.headers["X-Signature"] == "SvEX+Hw62h/MTWFw28TLkKMLZrXJ8Nne8U8JLLc+OiE=")
    }

    @Test func registersSessionOncePerSessionID() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/paged", body: #"{"items":[]}"#)
        transport.on("POST", "/user/session", body: "{}")
        let secrets = AccountSecrets(accessToken: "api-token", refreshToken: "refresh-1", expiresAt: now.addingTimeInterval(3600))
        let context = makeContext(transport, secrets: secrets, now: now)

        _ = try await provider.fetchParcels(context)
        _ = try await provider.fetchParcels(context)

        #expect(transport.requests.map(\.url.absoluteString) == [sessionURL, pagedURL, pagedURL])
        let register = try #require(transport.requests.first)
        #expect(register.method == "POST")
        #if os(iOS)
        #expect(register.bodyJSON["deviceType"] == "IOS")
        #expect(register.headers["User-Agent"] == "MultiParcels (iOS)")
        #else
        #expect(register.bodyJSON["deviceType"] == "ANDROID")
        #expect(register.headers["User-Agent"] == "MultiParcels (Android)")
        #endif
        #expect(register.bodyJSON["sessionId"] == .string(sequenceUUID))
        #expect(register.bodyJSON["deviceName"] == "MyMultiParcels")
        #expect(register.headers["SessionId"] == sequenceUUID)
        #expect(register.headers["Content-Type"] == "application/json")
        #expect(register.headers["X-Signature"] == recomputedSignature(register))
        #expect(register.headers["X-Signature"] == "paQ1VF0SmViZw8jjuYpGAooxpTDhLG1GrOvAp2UBUSE=")

        let stored = await context.secrets.value
        #expect(stored.sessionID == sequenceUUID)
        #expect(stored.extra["sessionRegistered"] == sequenceUUID)
    }

    @Test func blockedRegistrationPreservesSessionAndRecoversOnNextSync() async throws {
        let transport = FakeTransport()
        let script = Script([
            (403, "<html><body><h1>403 Forbidden</h1>Request forbidden by administrative rules.</body></html>"),
            (200, "{}")
        ])
        transport.add { request in request.url.absoluteString == sessionURL ? script.next(for: request) : nil }
        transport.on("GET", "/paged", body: #"[{"shipmentNo":"EXAMPLE"}]"#)
        var stored = readySecrets()
        stored.extra[GLSProvider.sessionRegisteredKey] = nil
        let context = makeContext(transport, secrets: stored, now: now)

        let error = await #expect(throws: HTTPError.self) { try await provider.fetchParcels(context) }
        #expect(error?.statusCode == 403)
        #expect(error?.description.contains("<html>") == false)
        #expect(error?.description.contains("GLS") == true)
        #expect(transport.requests.map(\.url.absoluteString) == [sessionURL])
        #expect(await context.secrets.value == stored)

        let parcels = try await provider.fetchParcels(context)
        #expect(parcels.map(\.trackingNumber) == ["EXAMPLE"])
        #expect(transport.requests.map(\.url.absoluteString) == [sessionURL, sessionURL, pagedURL])
    }

    @Test func accessDeniedIsNotAnExpiredLoginOrAnEmptyList() async throws {
        for (code, body) in [(403, "<html>Forbidden</html>"), (403, #"{"error":"access_denied"}"#),
                             (200, " <html>Request forbidden by administrative rules.</html>")] {
            for url in [tokenURL, sessionURL, pagedURL] {
                let transport = FakeTransport()
                transport.on(url == pagedURL ? "GET" : "POST", url, status: code, body: body)
                var stored = readySecrets()
                if url == tokenURL { stored.expiresAt = now }
                if url == sessionURL { stored.extra = [:] }
                let context = makeContext(transport, secrets: stored, now: now)
                let error = await #expect(throws: HTTPError.self) { try await provider.fetchParcels(context) }
                #expect(error?.statusCode == 403)
                #expect(await context.secrets.value == stored)
                #expect(transport.requests.count == 1)
            }
        }
    }

    @Test func registrationErrorInSuccessEnvelopeDoesNotRegisterSession() async {
        let transport = FakeTransport()
        transport.on("POST", "/user/session", body: #"{"success":false,"errors":["example"]}"#)
        var stored = readySecrets()
        stored.extra = [:]
        let context = makeContext(transport, secrets: stored, now: now)
        await #expect(throws: HTTPError.self) { try await provider.fetchParcels(context) }
        #expect(await context.secrets.value == stored)
        #expect(transport.requests.count == 1)
    }

    @Test func doesNotTreatErrorEnvelopeAsEmpty() async throws {
        for body in ["{}", "<html>bad</html>", #"{"error":"oops","items":[]}"#, #"{"items":[{"x":0}]}"#,
                     #"{"success":false,"items":[]}"#, #"{"errors":["example"],"content":[]}"#] {
            let transport = FakeTransport()
            transport.on("GET", "/paged", body: body)
            let context = makeContext(transport, secrets: readySecrets(), now: now)
            await #expect(throws: HTTPError.self) { try await provider.fetchParcels(context) }
        }
    }

    @Test func lostSessionReregistersSameIDAndRetriesOnce() async throws {
        let transport = FakeTransport()
        let session = "11111111-2222-4333-8444-555555555555"
        let script = Script([(500, "404 page not found\n"), (200, #"{"items":[{"shipmentNo":"123"}]}"#)])
        transport.add { request in request.url.absoluteString == pagedURL ? script.next(for: request) : nil }
        transport.on("POST", "/user/session", body: "{}")
        let context = ProviderContext(
            http: HTTPSession(transport: transport),
            secrets: SecretsBox(readySecrets(session: session)),
            login: "600100200",
            random: CountingRandom(),
            now: { now }
        )

        let parcels = try await provider.fetchParcels(context)

        #expect(parcels.map(\.trackingNumber) == ["123"])
        #expect(transport.requests.map(\.url.absoluteString) == [pagedURL, sessionURL, pagedURL])
        let stored = await context.secrets.value
        #expect(stored.sessionID == session)
        #expect(stored.extra["sessionRegistered"] == session)
        #expect(transport.requests.map(\.method) == ["GET", "POST", "GET"])
        #expect(transport.requests[1].bodyJSON["sessionId"].string == session)
        for request in transport.requests {
            #expect(request.headers["SessionId"] == session)
            #expect(request.headers["X-Signature"] == recomputedSignature(request))
        }
        // Każde żądanie ma własny nonce.
        #expect(Set(transport.requests.compactMap { $0.headers["X-Nonce"] }).count == 3)

        // Po udanej naprawie także wymiana tokenu godzinę później musi zachować limit rejestracji.
        let next = FakeTransport()
        next.on("POST", "/oauth2/v2.0/token", body: tokenBody(access: "new-token"))
        next.on("GET", "/paged", status: 500, body: "404 page not found")
        let resumed = makeContext(next, secrets: stored, now: now.addingTimeInterval(3600))
        let error = await #expect(throws: HTTPError.self) { try await provider.fetchParcels(resumed) }
        #expect(error?.statusCode == 500)
        #expect(next.requests.map(\.url.absoluteString) == [tokenURL, pagedURL])
        #expect(next.requests.last?.headers["SessionId"] == session)
    }

    @Test func sessionLostTwiceFailsAfterSingleRetry() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/paged", status: 500, body: "404 page not found")
        transport.on("POST", "/user/session", body: "{}")
        let context = makeContext(transport, secrets: readySecrets(), now: now)

        let error = await #expect(throws: HTTPError.self) {
            try await provider.fetchParcels(context)
        }

        #expect(error?.statusCode == 500)
        #expect(transport.requests.map(\.url.absoluteString) == [pagedURL, sessionURL, pagedURL])
    }

    @Test func recoveryCooldownSurvivesFreshContexts() async throws {
        var stored = readySecrets()
        stored.expiresAt = now.addingTimeInterval(8 * 3600)
        for seconds in [0, 3600, 6 * 3600 - 1, 6 * 3600] {
            let transport = FakeTransport()
            transport.on("GET", "/paged", status: 500, body: "404 page not found")
            transport.on("POST", "/user/session", body: "{}")
            let context = makeContext(transport, secrets: stored, now: now.addingTimeInterval(Double(seconds)))
            let error = await #expect(throws: HTTPError.self) {
                try await GLSProvider(pause: { _ in }).fetchParcels(context)
            }
            #expect(error?.statusCode == 500)
            let canRecover = seconds == 0 || seconds == 6 * 3600
            let expected = canRecover ? [pagedURL, sessionURL, pagedURL] : [pagedURL]
            #expect(transport.requests.map(\.url.absoluteString) == expected)
            stored = await context.secrets.value
            #expect(stored.sessionID == "sess-1")
            #expect(stored.extra["sessionRegistered"] == "sess-1")
        }
    }

    @Test func missingDetailsNeverTriggerSessionRecovery() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/paged", body: #"[{"shipmentNo":"123","trackingUid":"a"},{"shipmentNo":"456","trackingUid":"b"}]"#)
        transport.on("GET", "/details/", status: 500, body: "404 page not found")
        let context = makeContext(transport, secrets: readySecrets(), now: now)

        let parcels = try await provider.fetchParcels(context)

        #expect(parcels.map(\.trackingNumber) == ["123", "456"])
        #expect(transport.requests(containing: "/details/").count == 2)
        #expect(transport.requests.map(\.method) == ["GET", "GET", "GET"])
        #expect(await context.secrets.value == readySecrets())
    }

    @Test func ordinaryServerErrorIsNotASessionLoss() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/paged", status: 500, body: "Internal Server Error")
        let context = makeContext(transport, secrets: readySecrets(), now: now)

        await #expect(throws: HTTPError.self) {
            try await provider.fetchParcels(context)
        }

        #expect(transport.requests.count == 1)
        #expect(GLSProvider.isSessionLost(HTTPResponse(status: 500, url: URL(fileURLWithPath: "/"), body: Data("404 page not found".utf8))))
        #expect(!GLSProvider.isSessionLost(HTTPResponse(status: 500, url: URL(fileURLWithPath: "/"), body: Data("other: 404 page not found".utf8))))
        #expect(!GLSProvider.isSessionLost(HTTPResponse(status: 404, url: URL(fileURLWithPath: "/"), body: Data("404 page not found".utf8))))
    }

    @Test func unauthorizedRefreshesOnceAndRetries() async throws {
        let transport = FakeTransport()
        let fresh = makeJWT(["exp": 1_800_009_000])
        transport.add { request in
            guard request.method == "GET", request.url.absoluteString.contains("/paged") else { return nil }
            let authorized = request.headers["Authorization"] == "Bearer \(fresh)"
            return HTTPResponse(status: authorized ? 200 : 401, url: request.url, body: Data((authorized ? "[]" : "").utf8))
        }
        transport.on("POST", "/oauth2/v2.0/token", body: tokenBody(access: fresh, refresh: "refresh-2"))
        let context = makeContext(transport, secrets: readySecrets(token: "revoked"), now: now)

        let parcels = try await provider.fetchParcels(context)

        #expect(parcels.isEmpty)
        #expect(transport.requests.map(\.url.absoluteString) == [pagedURL, tokenURL, pagedURL])
        #expect(transport.requests(containing: "/paged").allSatisfy { $0.headers["SessionId"] == "sess-1" })
        let stored = await context.secrets.value
        #expect(stored.accessToken == fresh)
        #expect(stored.refreshToken == "refresh-2")
        #expect(stored.sessionID == "sess-1")
        #expect(stored.extra["sessionRegistered"] == "sess-1")
    }

    @Test func stillUnauthorizedAfterRefreshNeedsLogin() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/paged", status: 401)
        transport.on("POST", "/oauth2/v2.0/token", body: tokenBody(access: "fresh-but-useless"))
        let context = makeContext(transport, secrets: readySecrets(token: "revoked"), now: now)

        let error = await #expect(throws: CarrierError.self) {
            try await provider.fetchParcels(context)
        }

        #expect(error?.requiresLogin == true)
        #expect(transport.requests.map(\.url.absoluteString) == [pagedURL, tokenURL, pagedURL])
        #expect(transport.requests(containing: "/paged").count == 2)
        #expect(transport.requests.filter(isTokenRequest).count == 1)
    }
}

@Suite struct GLSParcelTests {
    let provider = GLSProvider(pause: { _ in })

    @Test func combinesIntermediateScansFromListAndShipmentDetails() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/paged", body: #"""
        {"items":[{"trackingUid":"a","shipmentNo":"123","progressBarIdent":"INTRANSIT",
          "trackingShipmentPackages":[{"packageStatuses":[
            {"packageStatusDate":"2027-01-13T07:00:00","packageStatusName":"W drodze","packageStatusPlace":"Poznań"}]}]}]}
        """#)
        transport.on("GET", "/details/a", body: #"""
        {"trackingShipment":{"progressBarIdent":"DELIVERED","trackingShipmentPackages":[{"packageStatuses":[
           {"packageStatusDate":"2027-01-14T11:00:00","packageStatusName":"Paczka doręczona"},
           {"packageStatusDate":"2027-01-12T18:00:00","packageStatusName":"Dane paczki zarejestrowane"}]}]},
         "trackingShipmentPackages":[{"packageStatuses":[
           {"packageStatusDate":"2027-01-13T19:00:00","packageStatusName":"W drodze","packageStatusPlace":"Stryków"}]}],
         "shipmentPackages":[{"packageStatuses":[
           {"packageStatusDate":"2027-01-14T08:00:00","packageStatusName":"W doręczeniu"},
           {"packageStatusDate":"2027-01-14T11:00:00","packageStatusName":"Paczka doręczona"}]}],
         "packageStatuses":[{"date":"2027-01-14T06:00:00","code":"INWAREHOUSE"},{"date":"2027-01-14T05:00:00"}]}
        """#)

        let parcels = try await provider.fetchParcels(makeContext(transport, secrets: readySecrets(), now: now))
        let parcel = try #require(parcels.first)
        #expect(parcel.status == .delivered)
        #expect(parcel.events.map(\.title) == ["Paczka doręczona", "W doręczeniu", "W magazynie GLS",
                                              "W drodze", "W drodze", "Dane paczki zarejestrowane"])
        #expect(parcel.events.compactMap(\.place) == ["Stryków", "Poznań"])
        #expect(parcel.shippedAt == TolerantDate.parse("2027-01-13T07:00:00+01:00"))
        #expect(transport.requests.count == 2)
    }

    @Test func mergesDetailsOverListItemsAndMapsFields() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/paged", body: #"""
        {"items":[
          {"trackingUid":"uid-1","shipmentNo":"11111111111","progressBarIdent":"INTRANSIT","senderName":"Sklep"},
          {"shipmentNo":"22222222222","state":"W doręczeniu","stateDate":"2027-01-15T07:10:00","deliveryMethod":"TO_DOOR",
           "senderName":"Nadawca 2","courierPhoneNumber":"600700800"},
          {"trackingUid":"uid/3","trackingId":"33333333333","progressBarIdent":"PREADVICE","deliveryMethod":"APM"}
        ],"totalPages":1}
        """#)
        transport.on("GET", "/details/uid-1", body: #"""
        {"trackingShipment":{"trackingUid":"uid-1","shipmentNo":"11111111111","progressBarIdent":"READY_FOR_PICKUP",
           "state":"Gotowa do odbioru","stateDate":"2027-01-14T10:00:00","pin":"4321","courierPhoneNumber":null,
           "deliveryMethod":"PUDO","sender":{"shipmentName":"Sklep ABC"},
           "parcelShop":{"shipmentName":"Żabka Z1234","street":"Polna 5","postalCode":"00-001","city":"Warszawa"}},
         "trackingShipmentPackages":[
           {"packageNo":"P1","packageStatuses":[
             {"packageStatusDate":"2027-01-14T10:00:00","packageStatusName":"Paczka gotowa do odbioru",
              "packageStatusDescription":"Paczka czeka w punkcie","packageStatusPlace":"Warszawa"},
             {"packageStatusDate":"2027-01-13T06:30:00","packageStatusName":"Paczka w drodze",
              "packageStatusDescription":"Paczka opuściła sortownię","packageStatusPlace":"Stryków"},
             {"packageStatusDate":"2027-01-12T18:00:00","packageStatusName":"Dane paczki zarejestrowane",
              "packageStatusPlace":"Poznań"}]},
           {"packageNo":"P2","packageStatuses":[
             {"packageStatusDate":"2027-01-13T06:30:00","packageStatusName":"Paczka w drodze",
              "packageStatusDescription":"Paczka opuściła sortownię","packageStatusPlace":"Stryków"}]}]}
        """#)
        transport.on("GET", "/details/uid%2F3", status: 500, body: "boom")
        let context = makeContext(transport, secrets: readySecrets(), now: now)

        let parcels = try await provider.fetchParcels(context)

        let details = transport.requests(containing: "/details/")
        #expect(Set(details.map(\.url.absoluteString)) == [
            "\(apiBase)/mygls-tracking/tracking/shipment/details/uid-1?archive=false",
            "\(apiBase)/mygls-tracking/tracking/shipment/details/uid%2F3?archive=false",
        ])
        #expect(details.count == 2)
        for request in details {
            #expect(request.headers["X-Signature"] == recomputedSignature(request))
        }
        #expect(transport.requests(containing: "/paged").count == 1)

        #expect(parcels.map(\.trackingNumber) == ["11111111111", "22222222222", "33333333333"])
        let pickup = parcels[0]
        #expect(pickup.id == "gls:11111111111")
        #expect(pickup.status == .readyForPickup)
        #expect(pickup.rawStatus == "READY_FOR_PICKUP")
        #expect(pickup.statusText == "Gotowa do odbioru")
        #expect(pickup.statusChangedAt == TolerantDate.parse("2027-01-14T10:00:00+01:00"))
        #expect(pickup.pickupCode == "4321")
        #expect(pickup.courierPhone == nil)
        #expect(pickup.deliveryMethod == .pickupPoint)
        #expect(pickup.sender == "Sklep ABC")
        #expect(pickup.pickupPoint == PickupPoint(name: "Żabka Z1234", street: "Polna 5", postalCode: "00-001", city: "Warszawa"))
        #expect(pickup.destinationPlace == "Warszawa")
        // Historia ze wszystkich paczek przesyłki, bez powtórzeń, najnowsze pierwsze.
        #expect(pickup.events.map(\.title) == ["Paczka gotowa do odbioru", "Paczka w drodze", "Dane paczki zarejestrowane"])
        #expect(pickup.events.map(\.detail) == ["Paczka czeka w punkcie", "Paczka opuściła sortownię", nil])
        #expect(pickup.events.map(\.place) == ["Warszawa", "Stryków", "Poznań"])
        #expect(pickup.events.map(\.status) == [.readyForPickup, .inTransit, .created])
        #expect(pickup.events.first?.date == TolerantDate.parse("2027-01-14T10:00:00+01:00"))
        #expect(pickup.shippedAt == TolerantDate.parse("2027-01-13T06:30:00+01:00"))

        let door = parcels[1]
        #expect(door.status == .outForDelivery)
        #expect(door.rawStatus == "W doręczeniu")
        #expect(door.statusText == "W doręczeniu")
        #expect(door.deliveryMethod == .door)
        #expect(door.courierPhone == "600700800")
        #expect(door.sender == "Nadawca 2")
        #expect(door.pickupPoint == nil)
        #expect(door.statusChangedAt == TolerantDate.parse("2027-01-15T07:10:00+01:00"))

        // Szczegóły trzeciej paczki zawiodły — zostaje wpis z listy.
        let locker = parcels[2]
        #expect(locker.status == .created)
        #expect(locker.deliveryMethod == .locker)
        #expect(locker.events.isEmpty)
    }

    @Test func followsPagesOnlyWhenResponseSaysThereAreMore() async throws {
        let transport = FakeTransport()
        transport.on("GET", "page=0", body: #"{"content":[{"shipmentNo":"1"}],"totalPages":2,"last":false}"#)
        transport.on("GET", "page=1", body: #"{"content":[{"shipmentNo":"2"}],"totalPages":2,"last":true}"#)
        let context = makeContext(transport, secrets: readySecrets(), now: now)

        let parcels = try await provider.fetchParcels(context)

        #expect(parcels.map(\.trackingNumber) == ["1", "2"])
        #expect(transport.requests.map(\.url.absoluteString) == [
            pagedURL, pagedURL.replacingOccurrences(of: "page=0", with: "page=1"),
        ])
    }

    @Test func pagingIsCappedAtFivePages() async throws {
        let transport = FakeTransport()
        transport.add { request in
            guard request.url.absoluteString.contains("/paged") else { return nil }
            let page = FormEncoding.queryItems(of: request.url)["page"] ?? "?"
            return HTTPResponse(status: 200, url: request.url, body: Data(#"{"items":[{"shipmentNo":"S\#(page)"}],"last":false}"#.utf8))
        }
        let context = makeContext(transport, secrets: readySecrets(), now: now)

        let parcels = try await provider.fetchParcels(context)

        #expect(parcels.map(\.trackingNumber) == ["S0", "S1", "S2", "S3", "S4"])
        #expect(GLSProvider.hasMorePages(["items": [], "last": false], page: 0, itemCount: 0) == false)
        #expect(GLSProvider.hasMorePages(["page": ["totalPages": 3]], page: 1, itemCount: 10))
        #expect(GLSProvider.hasMorePages(["page": ["totalPages": 3]], page: 2, itemCount: 10) == false)
        #expect(GLSProvider.hasMorePages([["shipmentNo": "1"]], page: 0, itemCount: 1) == false)
    }

    @Test func identifierAndStatusFallbacks() throws {
        #expect(GLSProvider.parcel(from: ["trackingId": "T1", "trackingUid": "U1"])?.trackingNumber == "T1")
        #expect(GLSProvider.parcel(from: ["shipmentNo": "", "trackingUid": "U1", "packageNo": "P1"])?.trackingNumber == "U1")
        #expect(GLSProvider.parcel(from: ["packageNo": 77])?.trackingNumber == "77")
        #expect(GLSProvider.parcel(from: ["packageUid": "PU"])?.trackingNumber == "PU")
        #expect(GLSProvider.parcel(from: ["state": "DELIVERED"]) == nil)

        #expect(GLSProvider.rawStatus(["progressBarIdent": "INDELIVERY", "state": "W doręczeniu"]) == "INDELIVERY")
        #expect(GLSProvider.rawStatus(["progressBarIdent": "", "status": "DELIVERED"]) == "DELIVERED")
        #expect(GLSProvider.rawStatus(["packageStatuses": [["name": "Paczka doręczona"]]]) == "Paczka doręczona")
        #expect(GLSProvider.rawStatus([:]) == nil)

        let delivered = try #require(GLSProvider.parcel(from: ["shipmentNo": "1", "packageStatuses": [["code": "DELIVERED"]]]))
        #expect(delivered.status == .delivered)
        #expect(delivered.statusText == "Doręczona")
        let unknown = try #require(GLSProvider.parcel(from: ["shipmentNo": "2"]))
        #expect(unknown.status == .unknown)
        #expect(unknown.deliveryMethod == nil)
    }

    @Test func combinesOverlappingSummariesWithoutHidingOtherScansAtTheSameTime() throws {
        let parcel = try #require(GLSProvider.parcel(from: [
            "shipmentNo": "1",
            "packageStatuses": [
                ["date": "2027-01-10T08:00:00", "code": "PREADVICE"],
                ["date": "2027-01-11T12:00:00", "code": "INTRANSIT"],
                ["date": "2027-01-12T11:00:00", "packageStatusCode": "DELIVERED"],
            ],
            "trackingShipmentPackages": [["packageStatuses": [
                ["date": "2027-01-11T12:00:00", "name": "W drodze", "place": "Poznań", "description": "Wyjazd"],
                ["date": "2027-01-11T12:00:00", "name": "W drodze", "place": "Stryków"],
            ]]],
        ]))
        #expect(parcel.status == .delivered)
        #expect(parcel.events.map(\.title) == ["Doręczona", "W drodze", "W drodze", "Dane przesyłki zarejestrowane"])
        #expect(parcel.events.compactMap(\.place) == ["Poznań", "Stryków"])
        #expect(parcel.events.compactMap(\.detail) == ["Wyjazd"])
    }

    @Test func historyFallsBackToShipmentPackages() throws {
        let parcel = try #require(GLSProvider.parcel(from: [
            "shipmentNo": "1", "progressBarIdent": "DELIVERED",
            "shipmentPackages": [["packageStatuses": [
                ["packageStatusDate": "2027-01-10T08:00:00", "packageStatusName": "Paczka nadana"],
                ["packageStatusDate": "2027-01-11T12:00:00", "packageStatusName": "Paczka doręczona", "packageStatusDescription": "Paczka doręczona"],
                ["packageStatusDate": "2027-01-11T13:00:00"],
            ]]],
        ]))
        #expect(parcel.events.map(\.title) == ["Paczka doręczona", "Paczka nadana"])
        // Opis identyczny z tytułem nie jest powtarzany.
        #expect(parcel.events.first?.detail == nil)
        #expect(parcel.deliveredAt == TolerantDate.parse("2027-01-11T12:00:00+01:00"))
        #expect(parcel.statusChangedAt == TolerantDate.parse("2027-01-11T12:00:00+01:00"))
    }

    @Test func trackingShipmentWinsOverDetailAndListFields() {
        let item: JSONValue = ["shipmentNo": "1", "pin": "list", "senderName": "Z listy", "trackingUid": "u"]
        let detail: JSONValue = [
            "pin": "detail", "trackingShipmentPackages": [["packageNo": "P"]],
            "trackingShipment": ["pin": "shipment", "senderName": nil, "state": "X"],
        ]
        let merged = GLSProvider.merge(item: item, detail: detail)
        #expect(merged["pin"].string == "shipment")
        #expect(merged["senderName"].string == "Z listy")
        #expect(merged["state"].string == "X")
        #expect(merged["trackingUid"].string == "u")
        #expect(merged["trackingShipmentPackages"].array.count == 1)
        #expect(GLSProvider.merge(item: item, detail: "not json") == item)
        #expect(GLSProvider.merge(item: item, detail: .null) == item)
    }
}
