import Foundation
import Testing
@testable import ParcelKit

/// Wydaje kolejne, za każdym razem inne wyzwania Altcha i pamięta ich rozwiązania.
private final class ChallengeIssuer: @unchecked Sendable {
    struct Issued {
        var challenge: String
        var salt: String
        var number: Int
        var signature: String
    }

    private let lock = NSLock()
    private var issued: [Issued] = []

    var all: [Issued] {
        lock.lock()
        defer { lock.unlock() }
        return issued
    }

    func next() -> String {
        lock.lock()
        defer { lock.unlock() }
        let index = issued.count
        let salt = "salt-\(index)?expires=1800000600"
        let number = 37 + index * 11
        let entry = Issued(challenge: SHA256.hexDigest("\(salt)\(number)"), salt: salt, number: number, signature: "sig-\(index)")
        issued.append(entry)
        return #"{"algorithm":"SHA-256","challenge":"\#(entry.challenge)","maxnumber":500,"salt":"\#(salt)","signature":"\#(entry.signature)"}"#
    }

    /// Podpina wydawanie wyzwań pod `GET auth/captcha/challenge`.
    func install(on transport: FakeTransport) {
        transport.add { request in
            guard request.method == "GET", request.url.absoluteString.hasSuffix("/auth/captcha/challenge") else { return nil }
            return HTTPResponse(status: 200, url: request.url, body: Data(self.next().utf8))
        }
    }
}

private func decodeCaptcha(_ request: HTTPRequest) -> JSONValue {
    guard let payload = request.bodyJSON["captcha-payload"].string, let data = Data(base64Encoded: payload) else { return .null }
    return (try? JSONValue.parse(data)) ?? .null
}

private func endpoint(_ request: HTTPRequest) -> String {
    request.url.absoluteString.replacingOccurrences(of: "https://mojdhl.pl/api/dhl/public/", with: "")
}

private func date(_ text: String) -> Date? {
    TolerantDate.parse(text)
}

@Suite struct DHLLoginTests {
    let provider = DHLProvider()

    @Test func requestCodeSolvesFreshChallengeAndPersistsCookies() async throws {
        let transport = FakeTransport()
        let issuer = ChallengeIssuer()
        issuer.install(on: transport)
        transport.on("POST", "auth/validate-account", body: #"{"basicRegulationAccepted":true}"#)
        transport.on("POST", "auth/generate-code", body: "{}", headers: HTTPHeaders([("Set-Cookie", "sid=abc; Path=/; HttpOnly")]))
        // Ciasteczka wygasłej sesji nie mogą trafić do nowego logowania.
        let context = makeContext(transport, login: "+48 600 100 200",
                                  secrets: AccountSecrets(cookies: ["access-token": "stale"]), usesCookies: true)

        try await provider.requestCode(context)

        #expect(transport.requests.map(endpoint) == [
            "auth/captcha/challenge", "auth/validate-account", "auth/captcha/challenge", "auth/generate-code",
        ])
        let account = try #require(transport.requests(containing: "auth/validate-account").first)
        #expect(account.bodyJSON["phoneNumber"].string == "600100200")
        #expect(account.bodyJSON["prefix"].string == "48")
        #expect(account.bodyJSON.object?.count == 3)
        let post = try #require(transport.requests.last)
        #expect(post.bodyJSON["phoneNumber"].string == "600100200")
        #expect(post.bodyJSON["prefix"].string == "48")
        #expect(post.bodyJSON["isMobileDevice"] == .bool(false))
        #expect(post.bodyJSON.object?.count == 4)

        let issued = try #require(issuer.all.last)
        let captcha = decodeCaptcha(post)
        #expect(captcha["algorithm"].string == "SHA-256")
        #expect(captcha["challenge"].string == issued.challenge)
        #expect(captcha["salt"].string == issued.salt)
        #expect(captcha["signature"].string == issued.signature)
        #expect(captcha["number"].int == issued.number)
        #expect(SHA256.hexDigest("\(issued.salt)\(captcha["number"].int ?? -1)") == issued.challenge)

        for request in transport.requests {
            #expect(request.headers["Content-Type"] == "application/json")
            #expect(request.headers["User-Agent"] == "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36")
            #expect(request.headers["Accept-Language"] == "pl-PL")
            #expect(request.headers["Origin"] == "https://mojdhl.pl")
            #expect(request.headers["Authorization"] == nil)
            #expect(request.headers["Cookie"] == nil)
        }

        let secrets = await context.secrets.value
        #expect(secrets.deviceID?.count == 32)
        #expect(secrets.cookies == ["sid": "abc"])
    }

    @Test func everyAuthCallGetsItsOwnChallenge() async throws {
        let transport = FakeTransport()
        let issuer = ChallengeIssuer()
        issuer.install(on: transport)
        let token = makeJWT(["exp": 1_800_003_600])
        transport.on("POST", "auth/validate-account", body: #"{"basicRegulationAccepted":true}"#,
                     headers: HTTPHeaders([("Set-Cookie", "sid=checked; Path=/")]))
        transport.on("POST", "auth/generate-code", body: "{}", headers: HTTPHeaders([("Set-Cookie", "sid=abc; Path=/")]))
        transport.on("POST", "auth/validate-code",
                     body: #"{"token":{"token":"\#(token)","refresh":"r-1","expires":"2027-01-15T09:00:00Z"}}"#,
                     headers: HTTPHeaders([("Set-Cookie", "refresh-token=xyz; Path=/; Secure")]))
        let context = makeContext(transport, usesCookies: true)

        try await provider.requestCode(context)
        let deviceID = await context.secrets.value.deviceID
        try await provider.confirmCode(" 123456 ", context)

        #expect(transport.requests.map(endpoint) == [
            "auth/captcha/challenge", "auth/validate-account",
            "auth/captcha/challenge", "auth/generate-code", "auth/captcha/challenge", "auth/validate-code",
        ])
        let account = try #require(transport.requests(containing: "auth/validate-account").first)
        let generate = try #require(transport.requests(containing: "auth/generate-code").first)
        let validate = try #require(transport.requests(containing: "auth/validate-code").first)
        #expect(generate.headers["Cookie"] == "sid=checked")
        try #require(issuer.all.count == 3)
        #expect(decodeCaptcha(account)["challenge"].string == issuer.all[0].challenge)
        #expect(decodeCaptcha(generate)["challenge"].string == issuer.all[1].challenge)
        #expect(decodeCaptcha(validate)["challenge"].string == issuer.all[2].challenge)
        #expect(decodeCaptcha(validate)["number"].int == issuer.all[2].number)
        #expect(decodeCaptcha(generate)["challenge"] != decodeCaptcha(validate)["challenge"])

        let body = validate.bodyJSON
        #expect(body["phoneNumber"].string == "600100200")
        #expect(body["prefix"].string == "48")
        #expect(body["smsCode"].string == "123456")
        #expect(body["deviceId"].string == deviceID)
        #expect(body["deviceName"].string == "MyMultiParcels")
        #expect(body["rememberMe"] == .bool(true))
        #expect(body.object?.count == 7)
        // Ciasteczko z `generate-code` wraca przy `validate-code`.
        #expect(validate.headers["Cookie"] == "sid=abc")

        let secrets = await context.secrets.value
        #expect(secrets.accessToken == token)
        #expect(secrets.expiresAt == Date(timeIntervalSince1970: 1_800_003_600))
        #expect(secrets.deviceID == deviceID)
        #expect(secrets.cookies == ["sid": "abc", "refresh-token": "xyz"])
        // Odnowienie z wyprzedzeniem po 80 % z 3600 s życia tokenu.
        #expect(secrets.extra["renewAfter"] == "1800002880")
    }

    @Test func tokenIsReadFromAllKnownShapes() {
        // Logowanie zagnieżdża token, odnowienie sesji (`auth/refresh`, `auth/recover`) zwraca go płasko.
        #expect(DHLProvider.accessToken(in: ["token": ["token": "a", "refresh": "r"]]) == "a")
        #expect(DHLProvider.accessToken(in: ["token": "d", "expires": "2027-01-15T10:00:00Z", "refresh": "r"]) == "d")
        #expect(DHLProvider.accessToken(in: ["accessToken": "b"]) == "b")
        #expect(DHLProvider.accessToken(in: ["data": ["accessToken": "c"]]) == "c")
        #expect(DHLProvider.accessToken(in: ["data": ["token": "e"]]) == "e")
        #expect(DHLProvider.accessToken(in: ["token": ["refresh": "r"]]) == nil)
        #expect(DHLProvider.accessToken(in: ["token": .null]) == nil)
        #expect(DHLProvider.accessToken(in: ["token": true]) == nil)
        #expect(DHLProvider.accessToken(in: ["token": "  "]) == nil)
        #expect(DHLProvider.accessToken(in: .null) == nil)
    }

    @Test func expiryComesFromTheTokenOrTheResponse() {
        let jwt = makeJWT(["exp": 1_800_003_600])
        #expect(DHLProvider.tokenExpiry(jwt, in: ["token": .string(jwt), "expires": "2030-01-01T00:00:00Z"])
            == Date(timeIntervalSince1970: 1_800_003_600))
        #expect(DHLProvider.tokenExpiry("opaque", in: ["token": "opaque", "expires": "2027-01-15T10:00:00Z"]) == date("2027-01-15T10:00:00Z"))
        // Zapis bez strefy to UTC, jak w pozostałych polach DHL.
        #expect(DHLProvider.tokenExpiry("opaque", in: ["token": ["token": "opaque", "expires": "2027-01-15T10:00:00"]])
            == date("2027-01-15T10:00:00Z"))
        #expect(DHLProvider.tokenExpiry("opaque", in: ["token": "opaque"]) == nil)
    }

    @Test func earlyRenewalIsPlannedAtEightyPercentOfTheLifetime() {
        let issued = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(DHLProvider.renewAfter(issuedAt: issued, expiry: issued.addingTimeInterval(1800)) == issued.addingTimeInterval(1440))
        #expect(DHLProvider.renewAfter(issuedAt: issued, expiry: issued) == nil)
        #expect(DHLProvider.renewAfter(issuedAt: issued, expiry: issued.addingTimeInterval(-60)) == nil)
    }

    @Test func accountSetupIsLeftToTheUserWithoutRequestingAnSMS() async throws {
        let transport = FakeTransport()
        ChallengeIssuer().install(on: transport)
        transport.on("POST", "auth/validate-account", body: #"{"basicRegulationAccepted":false}"#)
        let context = makeContext(transport, usesCookies: true)
        let setup = L("Dokończ konfigurację konta na mojdhl.pl dla tego numeru, a potem wróć do aplikacji i ponownie poproś o kod SMS.")
        await #expect(throws: CarrierError.loginRejected(setup)) {
            try await provider.requestCode(context)
        }
        #expect(transport.requests.map(endpoint) == ["auth/captcha/challenge", "auth/validate-account"])
    }

    @Test func accountCheckMustSucceedBeforeRequestingAnSMS() async throws {
        for status in [200, 429, 503] {
            let transport = FakeTransport()
            ChallengeIssuer().install(on: transport)
            transport.on("POST", "auth/validate-account", status: status, body: "{}")
            let context = makeContext(transport, usesCookies: true)
            let message = L("Nie udało się zalogować do DHL. Sprawdź numer telefonu na mojdhl.pl i spróbuj ponownie później.")
            let expected: CarrierError = status == 429 ? .rateLimited : .loginRejected(message)
            await #expect(throws: expected) {
                try await provider.requestCode(context)
            }
            #expect(transport.requests(containing: "generate-code").isEmpty)
        }
    }

    @Test func loginNotFoundNeverExposesServerExceptionOrRetriesTheSMS() async throws {
        let body = #"{"code":404,"message":"Sequence contains no elements"}"#
        let message = L("Nie udało się zalogować do DHL. Sprawdź numer telefonu na mojdhl.pl i spróbuj ponownie później.")
        for step in ["auth/captcha/challenge", "auth/validate-account", "auth/generate-code", "auth/validate-code"] {
            let transport = FakeTransport()
            if step == "auth/captcha/challenge" {
                transport.on("GET", step, status: 404, body: body)
            } else {
                ChallengeIssuer().install(on: transport)
                if step == "auth/generate-code" {
                    transport.on("POST", "auth/validate-account", body: #"{"basicRegulationAccepted":true}"#)
                }
                transport.on("POST", step, status: 404, body: body)
            }
            let context = makeContext(transport, usesCookies: true)
            await #expect(throws: CarrierError.loginRejected(message)) {
                if step == "auth/validate-code" {
                    try await provider.confirmCode("123456", context)
                } else {
                    try await provider.requestCode(context)
                }
            }
            #expect(transport.requests(containing: step).count == 1)
            #expect(transport.requests(containing: "generate-code").count == (step == "auth/generate-code" ? 1 : 0))
        }
    }

    @Test func wrongCodeIsRejectedWithServerMessage() async throws {
        for status in [400, 401, 422] {
            let transport = FakeTransport()
            ChallengeIssuer().install(on: transport)
            transport.on("POST", "auth/validate-code", status: status, body: #"{"message":"Nieprawidłowy kod SMS."}"#)
            let context = makeContext(transport, usesCookies: true)
            await #expect(throws: CarrierError.loginRejected("Nieprawidłowy kod SMS.")) {
                try await provider.confirmCode("000000", context)
            }
            let stored = await context.secrets.value
            #expect(stored.accessToken == nil)
        }
    }

    @Test func responseWithoutTokenIsRejected() async throws {
        let transport = FakeTransport()
        ChallengeIssuer().install(on: transport)
        transport.on("POST", "auth/validate-code", body: #"{"token":null}"#)
        let context = makeContext(transport, usesCookies: true)
        let error = await #expect(throws: CarrierError.self) {
            try await provider.confirmCode("123456", context)
        }
        guard case .loginRejected = error else {
            Issue.record("oczekiwano loginRejected, jest \(String(describing: error))")
            return
        }
    }

    @Test func unsolvableChallengeStopsBeforeSendingAnything() async throws {
        let transport = FakeTransport()
        let impossible = String(repeating: "0", count: 64)
        transport.on("GET", "auth/captcha/challenge",
                     body: #"{"algorithm":"SHA-256","challenge":"\#(impossible)","maxnumber":20,"salt":"s","signature":"x"}"#)
        let context = makeContext(transport, usesCookies: true)
        let error = await #expect(throws: CarrierError.self) {
            try await provider.requestCode(context)
        }
        guard case .unexpectedResponse = error else {
            Issue.record("oczekiwano unexpectedResponse, jest \(String(describing: error))")
            return
        }
        #expect(transport.requests(containing: "generate-code").isEmpty)
    }

    @Test func invalidPhoneNumberNeverReachesTheNetwork() async throws {
        let transport = FakeTransport()
        let context = makeContext(transport, login: "12345", usesCookies: true)
        await #expect(throws: CarrierError.self) {
            try await provider.requestCode(context)
        }
        #expect(transport.requests.isEmpty)
    }
}

@Suite struct DHLFetchTests {
    let provider = DHLProvider()

    static let emptyList = #"{"shipments":[],"hasNextPage":false}"#

    @Test func sendsTokenAndRestoredCookies() async throws {
        let transport = FakeTransport()
        transport.on("POST", "list/incoming/active/1", body: Self.emptyList)
        let secrets = AccountSecrets(accessToken: "jwt-1", deviceID: "dev-1", cookies: ["sid": "abc"])
        let context = makeContext(transport, secrets: secrets, usesCookies: true)

        let parcels = try await provider.fetchParcels(context)

        #expect(parcels.isEmpty)
        let request = try #require(transport.requests.first)
        #expect(transport.requests.count == 1)
        #expect(request.url.absoluteString == "https://mojdhl.pl/api/dhl/public/user/shipment/v2.1/list/incoming/active/1")
        #expect(request.headers["Authorization"] == "Bearer jwt-1")
        #expect(request.headers["Cookie"] == "sid=abc")
        #expect(request.headers["Origin"] == "https://mojdhl.pl")
        #expect(request.bodyJSON == ["shipmentFilterTypes": [], "shipmentFilterStatuses": [], "page": 1])
    }

    @Test func missingTokenNeedsLogin() async throws {
        let transport = FakeTransport()
        let context = makeContext(transport, usesCookies: true)
        let error = await #expect(throws: CarrierError.self) {
            try await provider.fetchParcels(context)
        }
        #expect(error?.requiresLogin == true)
        #expect(transport.requests.isEmpty)
    }

    // MARK: Odnawianie sesji

    static let listPath = "user/shipment/v2.1/list/incoming/active/1"
    static let refreshPath = "auth/refresh?deviceName=MyMultiParcels&deviceId=dev-1"

    /// Odpowiedź `auth/refresh` / `auth/recover`: token leży płasko, inaczej niż przy logowaniu.
    static func renewed(_ token: String) -> String {
        #"{"token":"\#(token)","expires":"2027-01-15T10:00:00Z","refresh":"2027-02-14T08:00:00Z"}"#
    }

    /// Lista paczek, która wpuszcza tylko podany token; każdy inny dostaje HTTP 401.
    static func guardList(_ transport: FakeTransport, accepting token: String) {
        transport.add { request in
            guard request.url.absoluteString.contains("list/incoming/active/1") else { return nil }
            let authorized = request.headers["Authorization"] == "Bearer \(token)"
            return HTTPResponse(status: authorized ? 200 : 401, url: request.url,
                                body: Data((authorized ? Self.emptyList : "Unauthorized").utf8))
        }
    }

    static func cookies(_ request: HTTPRequest) -> Set<String> {
        Set((request.headers["Cookie"] ?? "").components(separatedBy: "; "))
    }

    @Test func unauthorizedTriggersRefreshAndOneRetry() async throws {
        let transport = FakeTransport()
        let fresh = makeJWT(["exp": 1_800_007_200])
        Self.guardList(transport, accepting: fresh)
        transport.on("GET", "auth/refresh", body: Self.renewed(fresh))
        let secrets = AccountSecrets(accessToken: "stale-jwt", deviceID: "dev-1", cookies: ["sid": "abc"])
        let context = makeContext(transport, secrets: secrets, usesCookies: true)

        let parcels = try await provider.fetchParcels(context)

        #expect(parcels.isEmpty)
        #expect(transport.requests.map(endpoint) == [Self.listPath, Self.refreshPath, Self.listPath])
        let refresh = try #require(transport.requests(containing: "auth/refresh").first)
        #expect(refresh.method == "GET")
        #expect(refresh.body == nil)
        #expect(refresh.headers["Authorization"] == "Bearer stale-jwt")
        #expect(Self.cookies(refresh) == ["sid=abc", "access-token=stale-jwt"])
        // Serwer nie przysłał nowego ciasteczka — niesie je odnowiony token, tak samo jak nagłówek.
        let retried = try #require(transport.requests.last)
        #expect(retried.headers["Authorization"] == "Bearer \(fresh)")
        #expect(Self.cookies(retried) == ["sid=abc", "access-token=\(fresh)"])

        let stored = await context.secrets.value
        #expect(stored.accessToken == fresh)
        #expect(stored.expiresAt == Date(timeIntervalSince1970: 1_800_007_200))
        #expect(stored.cookies == ["sid": "abc", "access-token": fresh])
        // 80 % z 7200 s życia tokenu, licząc od chwili odnowienia.
        #expect(stored.extra["renewAfter"] == "1800005760")
    }

    @Test func refusedRefreshFallsBackToRecover() async throws {
        let transport = FakeTransport()
        let fresh = makeJWT(["exp": 1_800_007_200])
        Self.guardList(transport, accepting: fresh)
        transport.on("GET", "auth/refresh", status: 401, body: "Unauthorized")
        transport.on("POST", "auth/recover", body: Self.renewed(fresh),
                     headers: HTTPHeaders([("Set-Cookie", "access-token=\(fresh); Path=/"), ("Set-Cookie", "rt=next; Path=/")]))
        let secrets = AccountSecrets(accessToken: "stale-jwt", deviceID: "dev-1", cookies: ["sid": "abc"])
        let context = makeContext(transport, secrets: secrets, usesCookies: true)

        let parcels = try await provider.fetchParcels(context)

        #expect(parcels.isEmpty)
        #expect(transport.requests.map(endpoint) == [Self.listPath, Self.refreshPath, "auth/recover", Self.listPath])
        let recover = try #require(transport.requests(containing: "auth/recover").first)
        #expect(recover.method == "POST")
        #expect(recover.bodyJSON == ["deviceName": "MyMultiParcels", "deviceId": "dev-1"])
        #expect(recover.headers["Authorization"] == "Bearer stale-jwt")
        #expect(Self.cookies(recover) == ["sid=abc", "access-token=stale-jwt"])
        #expect(transport.requests.last?.headers["Authorization"] == "Bearer \(fresh)")

        let stored = await context.secrets.value
        #expect(stored.accessToken == fresh)
        #expect(stored.expiresAt == Date(timeIntervalSince1970: 1_800_007_200))
        #expect(stored.cookies == ["sid": "abc", "access-token": fresh, "rt": "next"])
    }

    @Test func renewalAlsoReadsTheLoginAndLegacyShapes() async throws {
        let fresh = makeJWT(["exp": 1_800_007_200])
        for body in [#"{"token":{"token":"\#(fresh)"}}"#, #"{"accessToken":"\#(fresh)"}"#] {
            let transport = FakeTransport()
            Self.guardList(transport, accepting: fresh)
            transport.on("POST", "auth/recover", body: body)
            let context = makeContext(transport, secrets: AccountSecrets(accessToken: "stale-jwt", deviceID: "dev-1"), usesCookies: true)

            _ = try await provider.fetchParcels(context)

            #expect(await context.secrets.value.accessToken == fresh)
            #expect(transport.requests(containing: "list/incoming").count == 2)
        }
    }

    @Test func refreshedButAlreadyExpiredTokenFallsBackToRecover() async throws {
        let transport = FakeTransport()
        let expired = makeJWT(["exp": 1_799_999_000])
        let fresh = makeJWT(["exp": 1_800_007_200])
        Self.guardList(transport, accepting: fresh)
        transport.on("GET", "auth/refresh", body: Self.renewed(expired))
        transport.on("POST", "auth/recover", body: Self.renewed(fresh))
        let context = makeContext(transport, secrets: AccountSecrets(accessToken: "stale-jwt", deviceID: "dev-1"), usesCookies: true)

        _ = try await provider.fetchParcels(context)

        #expect(transport.requests.map(endpoint) == [Self.listPath, Self.refreshPath, "auth/recover", Self.listPath])
        // Ratunkowe odnowienie dostaje najnowszy znany token — w nagłówku i w ciasteczku.
        let recover = try #require(transport.requests(containing: "auth/recover").first)
        #expect(recover.headers["Authorization"] == "Bearer \(expired)")
        #expect(Self.cookies(recover) == ["access-token=\(expired)"])
        #expect(await context.secrets.value.accessToken == fresh)
    }

    @Test func refusedRenewalNeedsLogin() async throws {
        for (status, body) in [(401, "{}"), (403, "{}"), (200, #"{"token":null}"#)] {
            let transport = FakeTransport()
            transport.on("POST", "list/incoming/active/1", status: 401)
            transport.on("GET", "auth/refresh", status: 401)
            transport.on("POST", "auth/recover", status: status, body: body)
            let secrets = AccountSecrets(accessToken: "stale-jwt", deviceID: "dev-1")
            let context = makeContext(transport, secrets: secrets, usesCookies: true)
            let error = await #expect(throws: CarrierError.self) {
                try await provider.fetchParcels(context)
            }
            #expect(error?.requiresLogin == true)
            #expect(transport.requests(containing: "auth/refresh").count == 1)
            #expect(transport.requests(containing: "auth/recover").count == 1)
            #expect(transport.requests(containing: "list/incoming").count == 1)
        }
    }

    /// Awaria serwera DHL w trakcie odnawiania to błąd chwilowy — konto nie może przez nią wymagać logowania.
    @Test func serverFailureDuringRenewalIsNotALogout() async throws {
        let transport = FakeTransport()
        transport.on("POST", "list/incoming/active/1", status: 401)
        transport.on("GET", "auth/refresh", status: 503, body: "Service Unavailable")
        transport.on("POST", "auth/recover", status: 502, body: "Bad Gateway")
        let context = makeContext(transport, secrets: AccountSecrets(accessToken: "stale-jwt", deviceID: "dev-1"), usesCookies: true)

        let error = await #expect(throws: HTTPError.self) {
            try await provider.fetchParcels(context)
        }

        #expect(error?.statusCode == 502)
        #expect(await context.secrets.value.accessToken == "stale-jwt")
    }

    @Test func rateLimitedRenewalIsNotALogout() async throws {
        for limited in ["auth/refresh", "auth/recover"] {
            let transport = FakeTransport()
            transport.on("POST", "list/incoming/active/1", status: 401)
            transport.on("GET", "auth/refresh", status: limited == "auth/refresh" ? 429 : 401)
            transport.on("POST", "auth/recover", status: 429)
            let context = makeContext(transport, secrets: AccountSecrets(accessToken: "stale-jwt", deviceID: "dev-1"), usesCookies: true)
            let error = await #expect(throws: CarrierError.self) {
                try await provider.fetchParcels(context)
            }
            #expect(error == .rateLimited)
            #expect(transport.requests(containing: "auth/recover").count == (limited == "auth/recover" ? 1 : 0))
        }
    }

    @Test(arguments: ["fresh-jwt", "stale-jwt"])
    func stillUnauthorizedAfterRenewalNeedsLogin(renewedToken: String) async throws {
        let transport = FakeTransport()
        transport.on("POST", "list/incoming/active/1", status: 401)
        transport.on("GET", "auth/refresh", body: Self.renewed(renewedToken))
        let context = makeContext(transport, secrets: AccountSecrets(accessToken: "stale-jwt", deviceID: "dev-1"), usesCookies: true)
        let error = await #expect(throws: CarrierError.self) {
            try await provider.fetchParcels(context)
        }
        #expect(error?.requiresLogin == true)
        // Dokładnie jedno odnowienie i jedna ponowna próba.
        #expect(transport.requests(containing: "auth/refresh").count == 1)
        #expect(transport.requests(containing: "auth/recover").isEmpty)
        #expect(transport.requests(containing: "list/incoming").count == 2)
    }

    // MARK: Odnowienie z wyprzedzeniem

    /// Sekrety z ważnym tokenem (jeszcze 10 minut) i podanym progiem wczesnego odnowienia.
    static func liveSecrets(_ token: String, renewAfter: String?) -> AccountSecrets {
        AccountSecrets(accessToken: token, expiresAt: Date(timeIntervalSince1970: 1_800_000_600), deviceID: "dev-1",
                       extra: renewAfter.map { ["renewAfter": $0] } ?? [:])
    }

    @Test func tokenDueForRenewalIsRefreshedBeforeTheList() async throws {
        let transport = FakeTransport()
        let current = makeJWT(["exp": 1_800_000_600])
        let fresh = makeJWT(["exp": 1_800_003_600])
        Self.guardList(transport, accepting: fresh)
        transport.on("POST", "list/send/active/1", body: Self.emptyList)
        transport.on("GET", "auth/refresh", body: Self.renewed(fresh))
        let context = makeContext(transport, secrets: Self.liveSecrets(current, renewAfter: "1799999900"), usesCookies: true)

        _ = try await provider.fetchParcels(context)

        // Żadnego HTTP 401 po drodze: lista dostaje już odnowiony token.
        #expect(transport.requests.map(endpoint) == [Self.refreshPath, Self.listPath])
        #expect(transport.requests.first?.headers["Authorization"] == "Bearer \(current)")
        let stored = await context.secrets.value
        #expect(stored.accessToken == fresh)
        #expect(stored.expiresAt == Date(timeIntervalSince1970: 1_800_003_600))
        #expect(stored.extra["renewAfter"] == "1800002880")

        // Świeży token nie jest odnawiany przy kolejnym sprawdzeniu.
        _ = try await provider.fetchSentParcels(context)
        #expect(transport.requests(containing: "auth/refresh").count == 1)
    }

    @Test func tokenNotDueIsLeftAlone() async throws {
        let current = makeJWT(["exp": 1_800_000_600])
        // Przed progiem, bez progu (sesja sprzed tej wersji) i po wygaśnięciu (to obsługuje ścieżka HTTP 401).
        var expired = Self.liveSecrets(current, renewAfter: "1799999900")
        expired.expiresAt = Date(timeIntervalSince1970: 1_799_999_990)
        for secrets in [Self.liveSecrets(current, renewAfter: "1800000300"), Self.liveSecrets(current, renewAfter: nil), expired] {
            let transport = FakeTransport()
            Self.guardList(transport, accepting: current)
            let context = makeContext(transport, secrets: secrets, usesCookies: true)

            _ = try await provider.fetchParcels(context)

            #expect(transport.requests.map(endpoint) == [Self.listPath])
        }
    }

    @Test func refusedEarlyRefreshKeepsTheCurrentToken() async throws {
        let transport = FakeTransport()
        let current = makeJWT(["exp": 1_800_000_600])
        Self.guardList(transport, accepting: current)
        transport.on("GET", "auth/refresh", status: 400, body: "{}")
        let context = makeContext(transport, secrets: Self.liveSecrets(current, renewAfter: "1799999900"), usesCookies: true)

        _ = try await provider.fetchParcels(context)
        _ = try await provider.fetchParcels(context)

        // Jedna próba na token; odmowa niczego nie psuje i nie wraca przy każdym sprawdzeniu.
        #expect(transport.requests.map(endpoint) == [Self.refreshPath, Self.listPath, Self.listPath])
        #expect(transport.requests(containing: "auth/recover").isEmpty)
        let stored = await context.secrets.value
        #expect(stored.accessToken == current)
        #expect(stored.extra["renewAfter"] == nil)
    }

    @Test func rateLimitedEarlyRefreshStopsBeforeTheListAndPreservesLogin() async throws {
        let transport = FakeTransport()
        let current = makeJWT(["exp": 1_800_000_600])
        Self.guardList(transport, accepting: current)
        transport.on("GET", "auth/refresh", status: 429)
        let context = makeContext(transport, secrets: Self.liveSecrets(current, renewAfter: "1799999900"), usesCookies: true)

        await #expect(throws: CarrierError.rateLimited) { try await provider.fetchParcels(context) }
        #expect(transport.requests.map(endpoint) == [Self.refreshPath])
        #expect(await context.secrets.value.accessToken == current)
        #expect(await context.secrets.value.extra["renewAfter"] == "1799999900")
    }

    @Test func rateLimitedDetailStopsTheAccount() async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.listPath, body: #"{"shipments":[{"shipmentNumber":"JD0001","status":"TT_MAG"}]}"#)
        transport.on("POST", "v2/details/JD0001", status: 429)
        let context = makeContext(transport, secrets: AccountSecrets(accessToken: "jwt-1", deviceID: "dev-1"), usesCookies: true)
        await #expect(throws: CarrierError.rateLimited) { try await provider.fetchParcels(context) }
        #expect(transport.requests.map(endpoint) == [Self.listPath, "user/shipment/v2/details/JD0001"])
    }

    @Test func followsPagesAndMergesDetailsOverListItems() async throws {
        let transport = FakeTransport()
        transport.on("POST", "list/incoming/active/1", body: #"""
        {"shipments":[{"shipmentNumber":"JD0001","status":"TT_LK","sender":"Sklep ABC","customTitle":"Buty",
          "packageType":"LOCKER","menuTimelineLabel":{"status":"DeliveredToLocker"}}],"hasNextPage":true}
        """#)
        transport.on("POST", "list/incoming/active/2", body: #"""
        {"shipments":[{"shipmentNumber":"JD0002","status":"TT_MAG","sender":{"name":"Firma XYZ"},
          "dateOfPostingUtc":"2027-01-13T15:30:00Z"},
          {"shipmentNumber":"JD0001","status":"TT_MAG"}],"hasNextPage":false}
        """#)
        transport.on("POST", "v2/details/JD0001", body: #"""
        {"shipmentNumber":"JD0001","pin":"123456","qrCode":"QR-DATA","parcelExpirationDate":"2027-01-17T23:59:00",
         "dateOfPostingUtc":"2027-01-12T08:00:00","deliveryDateUtc":"2027-01-14T10:15:00",
         "planOfDeliveryFromUtc":"2027-01-14T09:00:00","planOfDeliveryToUtc":"2027-01-14T11:00:00",
         "lockerInfo":{"name":"DHL BOX Żabka","street":"Polna","houseNumber":"5","zipCode":"00-001","city":"Warszawa",
                       "latitude":52.2297,"longitude":21.0122},
         "cod":{"codService":true,"paymentValue":49.99,"currency":"PLN"}}
        """#)
        transport.on("POST", "v2/details/JD0002", status: 500, body: "boom")
        let context = makeContext(transport, secrets: AccountSecrets(accessToken: "jwt-1", deviceID: "dev-1"), usesCookies: true)

        let parcels = try await provider.fetchParcels(context)

        let lists = transport.requests(containing: "list/incoming/active/")
        #expect(lists.map { $0.bodyJSON["page"].int } == [1, 2])
        #expect(lists.map(endpoint) == ["user/shipment/v2.1/list/incoming/active/1", "user/shipment/v2.1/list/incoming/active/2"])
        let details = transport.requests(containing: "user/shipment/v2/details/")
        #expect(Set(details.map(endpoint)) == ["user/shipment/v2/details/JD0001", "user/shipment/v2/details/JD0002"])
        #expect(details.count == 2)
        for detail in details {
            #expect(detail.method == "POST")
            #expect(detail.bodyText == "{}")
            #expect(detail.headers["Authorization"] == "Bearer jwt-1")
        }

        #expect(parcels.map(\.trackingNumber) == ["JD0001", "JD0002"])
        let locker = try #require(parcels.first)
        #expect(locker.id == "dhl:JD0001")
        #expect(locker.status == .readyForPickup)
        #expect(locker.rawStatus == "DeliveredToLocker")
        #expect(locker.statusText == "Gotowa do odbioru")
        #expect(locker.sender == "Sklep ABC")
        #expect(locker.carrierTitle == "Buty")
        #expect(locker.deliveryMethod == .locker)
        #expect(locker.pickupCode == "123456")
        #expect(locker.qrCode == "QR-DATA")
        #expect(locker.pickupPoint == PickupPoint(name: "DHL BOX Żabka", street: "Polna 5", postalCode: "00-001", city: "Warszawa",
                                                  location: GeoPoint(latitude: 52.2297, longitude: 21.0122)))
        #expect(locker.destinationPlace == "Warszawa")
        #expect(locker.pickupDeadline == date("2027-01-17T23:59:00+01:00"))
        #expect(locker.shippedAt == date("2027-01-12T08:00:00Z"))
        #expect(locker.storedAt == date("2027-01-14T10:15:00Z"))
        #expect(locker.deliveredAt == nil)
        #expect(locker.etaFrom == date("2027-01-14T09:00:00Z"))
        #expect(locker.etaTo == date("2027-01-14T11:00:00Z"))
        #expect(locker.codAmount == "49,99 zł")
        #expect(locker.events.map(\.title) == ["W doręczeniu", "Nadana"])

        // Szczegóły drugiej paczki zawiodły — zostaje wpis z listy.
        let courier = try #require(parcels.last)
        #expect(courier.status == .inTransit)
        #expect(courier.rawStatus == "TT_MAG")
        #expect(courier.statusText == "W magazynie DHL")
        #expect(courier.sender == "Firma XYZ")
        #expect(courier.deliveryMethod == .door)
        #expect(courier.pickupPoint == nil)
        #expect(courier.pickupCode == nil)
        #expect(courier.shippedAt == date("2027-01-13T15:30:00Z"))
        #expect(courier.events.map(\.title) == ["Nadana"])
    }

    @Test func stopsAtPageCap() async throws {
        let transport = FakeTransport()
        transport.add { request in
            guard request.url.absoluteString.contains("list/incoming/active/") else { return nil }
            let page = request.bodyJSON["page"].int ?? 0
            return HTTPResponse(status: 200, url: request.url,
                                body: Data(#"{"shipments":[{"shipmentNumber":"P\#(page)"}],"hasNextPage":true}"#.utf8))
        }
        transport.on("POST", "v2/details/", status: 404)
        let context = makeContext(transport, secrets: AccountSecrets(accessToken: "jwt-1"), usesCookies: true)

        let parcels = try await provider.fetchParcels(context)

        #expect(transport.requests(containing: "list/incoming/active/").count == 50)
        #expect(parcels.count == 50)
    }

    @Test func detailNestedUnderCommonKeyIsUnwrapped() {
        let nested: JSONValue = ["data": ["shipmentNumber": "JD1", "pin": "1"], "other": 1]
        #expect(DHLProvider.detailObject(in: nested, number: "JD1")?["pin"].string == "1")
        let list: JSONValue = ["shipment": [["shipmentNumber": "X"], ["shipmentNumber": "jd-1", "pin": "2"]]]
        #expect(DHLProvider.detailObject(in: list, number: "JD1")?["pin"].string == "2")
        let flat: JSONValue = ["pin": "3"]
        #expect(DHLProvider.detailObject(in: flat, number: "JD1")?["pin"].string == "3")
        #expect(DHLProvider.detailObject(in: "text", number: "JD1") == nil)
    }
}

@Suite struct DHLMappingTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000) // 2027-01-15 08:00 UTC

    private func mapped(_ json: JSONValue) -> Parcel? {
        DHLProvider.parcel(from: json, now: Self.now)
    }

    @Test func statusSelectionRule() {
        // Dalej zaawansowany sygnał wygrywa — w obie strony.
        var selection = DHLProvider.selectStatus(primary: "TT_LK", timeline: "DeliveredToPoint")
        #expect(selection.status == .readyForPickup)
        #expect(selection.raw == "DeliveredToPoint")
        selection = DHLProvider.selectStatus(primary: "TT_OP", timeline: "Delivery")
        #expect(selection.status == .delivered)
        #expect(selection.raw == "TT_OP")
        // Remis: zostaje kod TT.
        selection = DHLProvider.selectStatus(primary: "TT_DWP", timeline: "Delivery")
        #expect(selection.status == .outForDelivery)
        #expect(selection.raw == "TT_DWP")
        // Stan problemowy wygrywa, nawet gdy drugi sygnał mówi „doręczona”.
        selection = DHLProvider.selectStatus(primary: "TT_ZWN", timeline: "Delivered")
        #expect(selection.status == .returned)
        #expect(selection.raw == "TT_ZWN")
        selection = DHLProvider.selectStatus(primary: "TT_OP", timeline: "Lost")
        #expect(selection.status == .exception)
        #expect(selection.raw == "Lost")
        // Oba problemowe: najpierw sprawdzany jest kod TT.
        selection = DHLProvider.selectStatus(primary: "TT_DELAY_KUR", timeline: "Return")
        #expect(selection.status == .exception)
        #expect(selection.raw == "TT_DELAY_KUR")
        // Brak jednego z sygnałów.
        selection = DHLProvider.selectStatus(primary: nil, timeline: "Posted")
        #expect(selection.status == .inTransit)
        #expect(selection.raw == "Posted")
        selection = DHLProvider.selectStatus(primary: "TT_EDWP", timeline: nil)
        #expect(selection.status == .created)
        #expect(selection.raw == "TT_EDWP")
        selection = DHLProvider.selectStatus(primary: nil, timeline: nil)
        #expect(selection.status == .unknown)
        #expect(selection.raw == nil)
    }

    @Test func pinAndQRAreVisibleOnlyWhenCollectable() throws {
        let cases: [(String, ParcelStatus, Bool)] = [
            ("TT_EDWP", .created, false),
            ("TT_MAG", .inTransit, false),
            ("TT_LK", .outForDelivery, true),
            ("TT_AWI", .readyForPickup, true),
            ("TT_OP", .delivered, false),
            ("TT_ZWN", .returned, false),
        ]
        for (raw, status, visible) in cases {
            let parcel = try #require(mapped(["shipmentNumber": "JD1", "status": .string(raw), "pin": 4321, "qrCode": "QR"]))
            #expect(parcel.status == status)
            #expect(parcel.pickupCode == (visible ? "4321" : nil))
            #expect(parcel.qrCode == (visible ? "QR" : nil))
        }
    }

    @Test func deliveryMethodAndPickupPoint() throws {
        let pop = try #require(mapped([
            "shipmentNumber": "JD1", "packageType": "pop",
            "dhlPointInfo": ["name": "Kiosk", "street": "Długa", "streetNumber": "7A", "zipCode": "30-001", "city": "Kraków",
                             "latitude": 0, "longitude": 0],
        ]))
        #expect(pop.deliveryMethod == .pickupPoint)
        #expect(pop.pickupPoint == PickupPoint(name: "Kiosk", street: "Długa 7A", postalCode: "30-001", city: "Kraków"))

        let door = try #require(mapped([
            "shipmentNumber": "JD2", "lockerInfo": nil, "courierDeliveryShipmentInfo": ["city": "Gdynia"],
        ]))
        #expect(door.deliveryMethod == .door)
        #expect(door.pickupPoint == nil)
        #expect(door.destinationPlace == "Gdynia")

        #expect(mapped(["status": "TT_MAG"]) == nil)
    }

    @Test func datesAndEstimates() throws {
        let delivered = try #require(mapped([
            "shipmentNumber": "JD1", "status": "TT_DOR",
            "shipmentDateUtc": "2027-01-10T00:00:00", "receiptDateUtc": "2027-01-12T12:00:00+01:00",
            "menuTimelineLabel": ["status": "Delivered", "dateUtc": "2027-01-12T09:00:00", "dateToUtc": "2027-01-12T13:00:00"],
            "deliveryUpToUtc": "2027-01-13T00:00:00",
        ]))
        #expect(delivered.shippedAt == date("2027-01-10T00:00:00Z"))
        #expect(delivered.deliveredAt == date("2027-01-12T11:00:00Z"))
        // Bez planu doręczenia: daty z etykiety osi czasu.
        #expect(delivered.etaFrom == date("2027-01-12T09:00:00Z"))
        #expect(delivered.etaTo == date("2027-01-12T13:00:00Z"))

        let upTo = try #require(mapped(["shipmentNumber": "JD2", "status": "TT_MAG", "deliveryUpToUtc": "2027-01-16T17:00:00Z"]))
        #expect(upTo.etaFrom == nil)
        #expect(upTo.etaTo == date("2027-01-16T17:00:00Z"))

        // Paczka niedoręczona nie dostaje daty doręczenia.
        let waiting = try #require(mapped(["shipmentNumber": "JD3", "status": "TT_MAG", "deliveryDateUtc": "2027-01-12T09:00:00"]))
        #expect(waiting.deliveredAt == nil)
    }

    @Test func utcFieldsWithoutZoneAreUTC() {
        #expect(DHLProvider.utcDate("2027-01-10T12:00:00") == date("2027-01-10T12:00:00Z"))
        #expect(DHLProvider.utcDate("2027-01-10 12:00") == date("2027-01-10T12:00:00Z"))
        #expect(DHLProvider.utcDate("2027-01-10T12:00:00.500Z") == date("2027-01-10T12:00:00.500Z"))
        #expect(DHLProvider.utcDate("2027-01-10T12:00:00+02:00") == date("2027-01-10T10:00:00Z"))
        #expect(DHLProvider.utcDate("2027-01-10") == date("2027-01-10"))
        #expect(DHLProvider.utcDate(1_800_000_000) == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(DHLProvider.utcDate("") == nil)
        #expect(DHLProvider.utcDate(.null) == nil)
    }

    @Test func cashOnDeliveryOnlyWhenServiceIsOn() throws {
        func cod(_ value: JSONValue) -> String? {
            mapped(["shipmentNumber": "JD1", "cod": value])?.codAmount
        }
        #expect(cod(["codService": true, "paymentValue": 120, "currency": "PLN"]) == "120,00 zł")
        #expect(cod(["codService": true, "paymentValue": "35.5", "currency": "EUR"]) == "35,50 EUR")
        #expect(cod(["codService": true, "paymentValue": 9.05]) == "9,05 zł")
        #expect(cod(["codService": false, "paymentValue": 120, "currency": "PLN"]) == nil)
        #expect(cod(["codService": true, "paymentValue": 0]) == nil)
        #expect(cod(["codService": true]) == nil)
    }

    @Test func timelineIsSynthesizedFromKnownDates() throws {
        // Komplet dat: cztery kroki, najnowszy pierwszy.
        let delivered = try #require(mapped([
            "shipmentNumber": "JD1", "status": "TT_DOR",
            "dateOfPostingUtc": "2027-01-10T14:00:00", "shipmentDateUtc": "2027-01-10T20:00:00",
            "planOfDeliveryFromUtc": "2027-01-12T08:00:00", "deliveryDateUtc": "2027-01-12T10:30:00",
        ]))
        #expect(delivered.events.map(\.title) == ["Doręczona", "W doręczeniu", "W drodze", "Nadana"])
        #expect(delivered.events.map(\.status) == [.delivered, .outForDelivery, .inTransit, .inTransit])
        #expect(delivered.events.map(\.date) == [
            date("2027-01-12T10:30:00Z"), date("2027-01-12T08:00:00Z"), date("2027-01-10T20:00:00Z"), date("2027-01-10T14:00:00Z"),
        ])
        #expect(delivered.deliveredAt == date("2027-01-12T10:30:00Z"))
        #expect(delivered.statusChangedAt == date("2027-01-12T10:30:00Z"))

        // W drodze: plan doręczenia to jeszcze nie zdarzenie.
        let inTransit = try #require(mapped([
            "shipmentNumber": "JD2", "status": "TT_MAG",
            "dateOfPostingUtc": "2027-01-13T14:00:00", "planOfDeliveryFromUtc": "2027-01-14T08:00:00",
        ]))
        #expect(inTransit.events.map(\.title) == ["Nadana"])
        #expect(inTransit.events.first?.date == date("2027-01-13T14:00:00Z"))

        // W doręczeniu, ale okno zaczyna się dopiero za godzinę.
        let later = try #require(mapped([
            "shipmentNumber": "JD3", "status": "TT_LK",
            "dateOfPostingUtc": "2027-01-13T14:00:00", "planOfDeliveryFromUtc": "2027-01-15T09:00:00",
        ]))
        #expect(later.events.map(\.title) == ["Nadana"])

        // Okno już trwa.
        let out = try #require(mapped([
            "shipmentNumber": "JD4", "status": "TT_LK",
            "dateOfPostingUtc": "2027-01-13T14:00:00", "planOfDeliveryFromUtc": "2027-01-15T07:00:00",
        ]))
        #expect(out.events.map(\.title) == ["W doręczeniu", "Nadana"])

        // Tylko jedna data wysyłki → jeden krok „Nadana”; brak dat → pusta oś czasu.
        let single = try #require(mapped(["shipmentNumber": "JD5", "status": "TT_MAG", "shipmentDateUtc": "2027-01-13T14:00:00"]))
        #expect(single.events.map(\.title) == ["Nadana"])
        let none = try #require(mapped(["shipmentNumber": "JD6", "status": "TT_EDWP"]))
        #expect(none.events.isEmpty)
        #expect(none.shippedAt == nil)
    }
}
