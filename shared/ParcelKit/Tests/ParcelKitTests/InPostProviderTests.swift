import Foundation
import Testing
@testable import ParcelKit

@Suite struct InPostProviderTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private static let tokenPath = "/global/oauth2/token"
    private static let listPath = "/v4/parcels/tracked"
    private static let emptyList = #"{"parcels":[],"more":false}"#

    private let provider = InPostProvider()

    /// Sekrety zalogowanego konta; `expiresIn` liczone od „teraz” z kontekstu testowego.
    private static func secrets(access: String = "access-1", refresh: String? = "refresh-1",
                                expiresIn: TimeInterval = 3600) -> AccountSecrets {
        AccountSecrets(accessToken: access, refreshToken: refresh, expiresAt: now.addingTimeInterval(expiresIn),
                       deviceID: "device-1")
    }

    private static func tokenResponse(access: String, refresh: String) -> String {
        #"{"access_token":"\#(access)","refresh_token":"\#(refresh)","expires_in":7200,"token_type":"Bearer"}"#
    }

    private static func utc(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        let days = TolerantDate.daysFromCivil(year: year, month: month, day: day)
        return Date(timeIntervalSince1970: Double(days * 86_400 + hour * 3600 + minute * 60))
    }

    // MARK: Logowanie

    @Test func authorizeURLCarriesExactParametersAndPKCE() throws {
        let login = provider.makeWebLogin(random: SequenceRandom())
        let verifier = Base64URL.encode((0..<48).map { UInt8($0) })
        let stateAndNonce = Base64URL.encode((0..<24).map { UInt8($0) })

        #expect(login.pkce.verifier == verifier)
        #expect(login.pkce.verifier.count == 64)
        #expect(login.pkce.challenge == Base64URL.encode(SHA256.hash(verifier.utf8)))
        #expect(login.state == stateAndNonce)
        #expect(login.callbackPrefix == "https://account.inpost-group.com/callback")
        #expect(login.matchesCallback(try #require(URL(string: "https://account.inpost-group.com/callback?code=x&state=y"))))

        let absolute = login.startURL.absoluteString
        #expect(absolute.hasPrefix("https://account.inpost-group.com/oauth2/authorize?response_type=code&client_id=inpost-mobile&"))
        #expect(absolute.contains("redirect_uri=https%3A%2F%2Faccount.inpost-group.com%2Fcallback&"))
        #expect(FormEncoding.queryItems(of: login.startURL) == [
            "response_type": "code",
            "client_id": "inpost-mobile",
            "redirect_uri": "https://account.inpost-group.com/callback",
            "scope": "openid",
            "code_challenge": login.pkce.challenge,
            "code_challenge_method": "S256",
            "state": stateAndNonce,
            "nonce": stateAndNonce,
            "response_mode": "query",
            "lang": "pl-PL",
            "prompt": "login",
            "supported_markets": "PL",
        ])
        let names = absolute.split(separator: "?").last?.split(separator: "&").map { $0.split(separator: "=")[0] }
        #expect(names == [
            "response_type", "client_id", "redirect_uri", "scope", "code_challenge", "code_challenge_method", "state",
            "nonce", "response_mode", "lang", "prompt", "supported_markets",
        ])
    }

    @Test func randomLoginUsesDistinctStateAndNonce() {
        let login = provider.makeWebLogin(random: SystemRandomSource())
        let items = FormEncoding.queryItems(of: login.startURL)
        #expect(items["state"] == login.state)
        #expect(items["state"]?.count == 32)
        #expect(items["nonce"]?.count == 32)
        #expect(items["nonce"] != items["state"])
        #expect(items["code_challenge"] == login.pkce.challenge)
    }

    @Test func exchangesCodeForTokensAndReturnsPhone() async throws {
        let transport = FakeTransport()
        let access = makeJWT(["exp": 1_800_007_000, "phone": "+48 600 100 200"])
        transport.on("POST", Self.tokenPath, body: Self.tokenResponse(access: access, refresh: "refresh-1"))
        let context = makeContext(transport)
        let login = provider.makeWebLogin(random: SequenceRandom())
        let callback = try #require(URL(string: "https://account.inpost-group.com/callback?code=auth%2Fcode&state=\(login.state)"))

        let phone = try await provider.completeWebLogin(login, callbackURL: callback, context)

        #expect(phone == "600100200")
        #expect(transport.requests.count == 1)
        let request = try #require(transport.requests.first)
        #expect(request.method == "POST")
        #expect(request.url.absoluteString == "https://api-inmobile-pl.easypack24.net/global/oauth2/token")
        #expect(request.formFields == [
            "client_id": "inpost-mobile",
            "grant_type": "authorization_code",
            "redirect_uri": "https://account.inpost-group.com/callback",
            "code_verifier": login.pkce.verifier,
            "code": "auth/code",
        ])
        #expect(request.headers["Content-Type"] == "application/x-www-form-urlencoded")
        #expect(request.headers["User-Agent"] == "InPost-Mobile")
        #expect(request.headers["Accept"] == "application/json")
        #expect(request.headers["X-App-Id"] == "pl.inpost.inmobile")
        #expect(request.headers["device-uid"] == "000102030405060708090a0b0c0d0e0f")
        #expect(request.headers["Authorization"] == nil)

        let secrets = await context.secrets.value
        #expect(secrets.accessToken == access)
        #expect(secrets.refreshToken == "refresh-1")
        #expect(secrets.expiresAt == Date(timeIntervalSince1970: 1_800_007_000))
        #expect(secrets.deviceID == "000102030405060708090a0b0c0d0e0f")
    }

    @Test func exchangeKeepsExistingDeviceIDAndUsesDefaultLifetime() async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.tokenPath, body: #"{"access_token":"opaque-token","refresh_token":"refresh-1"}"#)
        let context = makeContext(transport, secrets: AccountSecrets(deviceID: "kept-device"))
        let login = provider.makeWebLogin(random: SequenceRandom())
        let callback = try #require(URL(string: "https://account.inpost-group.com/callback?code=abc&state=\(login.state)"))

        let phone = try await provider.completeWebLogin(login, callbackURL: callback, context)

        #expect(phone == nil)
        #expect(transport.requests.first?.headers["device-uid"] == "kept-device")
        let secrets = await context.secrets.value
        #expect(secrets.deviceID == "kept-device")
        #expect(secrets.expiresAt == Self.now.addingTimeInterval(7200))
    }

    @Test func loginIsRejectedOnStateMismatchOrTokenRefusal() async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.tokenPath, status: 400, body: #"{"error":"invalid_grant"}"#)
        let context = makeContext(transport)
        let login = provider.makeWebLogin(random: SequenceRandom())

        let wrongState = try #require(URL(string: "https://account.inpost-group.com/callback?code=abc&state=other"))
        await #expect(throws: CarrierError.self) {
            try await provider.completeWebLogin(login, callbackURL: wrongState, context)
        }
        #expect(transport.requests.isEmpty)

        let goodState = try #require(URL(string: "https://account.inpost-group.com/callback?code=abc&state=\(login.state)"))
        let error = await #expect(throws: CarrierError.self) {
            try await provider.completeWebLogin(login, callbackURL: goodState, context)
        }
        guard case .loginRejected = error else {
            Issue.record("oczekiwano loginRejected, jest \(String(describing: error))")
            return
        }
        #expect(await context.secrets.value.accessToken == nil)
    }

    // MARK: Odświeżanie tokenu

    @Test func refreshesNearExpiryAndPersistsRotatedPairBeforeUse() async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.tokenPath, body: Self.tokenResponse(access: "access-2", refresh: "refresh-2"))
        transport.on("GET", Self.listPath, body: Self.emptyList)
        let persisted = PersistLog()
        let context = ProviderContext(
            http: HTTPSession(transport: transport),
            secrets: SecretsBox(Self.secrets(expiresIn: 600)) { secrets in
                persisted.record(refreshToken: secrets.refreshToken, requestsSoFar: transport.requests.count)
            },
            login: "600100200",
            random: SequenceRandom(),
            now: { Self.now }
        )

        _ = try await provider.fetchParcels(context)

        #expect(transport.requests.map(\.url.path) == [Self.tokenPath, Self.listPath])
        let refresh = try #require(transport.requests.first)
        #expect(refresh.method == "POST")
        #expect(refresh.formFields == ["client_id": "inpost-mobile", "grant_type": "refresh_token", "refresh_token": "refresh-1"])
        #expect(refresh.headers["device-uid"] == "device-1")
        #expect(transport.requests.last?.headers["Authorization"] == "Bearer access-2")

        let secrets = await context.secrets.value
        #expect(secrets.accessToken == "access-2")
        #expect(secrets.refreshToken == "refresh-2")
        #expect(secrets.expiresAt == Self.now.addingTimeInterval(7200))
        // Nowa para trafiła do magazynu, zanim poszło pierwsze żądanie z nowym tokenem.
        #expect(persisted.entries == [PersistLog.Entry(refreshToken: "refresh-2", requestsSoFar: 1)])
    }

    @Test func doesNotRefreshWhenTokenIsFresh() async throws {
        let transport = FakeTransport()
        transport.on("GET", Self.listPath, body: Self.emptyList)
        let context = makeContext(transport, secrets: Self.secrets(expiresIn: 601))

        _ = try await provider.fetchParcels(context)

        #expect(transport.requests.map(\.url.path) == [Self.listPath])
        let request = try #require(transport.requests.first)
        #expect(request.url.absoluteString == "https://api-inmobile-pl.easypack24.net/v4/parcels/tracked")
        #expect(request.headers["Authorization"] == "Bearer access-1")
        #expect(request.headers["User-Agent"] == "InPost-Mobile")
        #expect(request.headers["Accept"] == "application/json")
        #expect(request.headers["X-App-Id"] == "pl.inpost.inmobile")
        #expect(request.headers["device-uid"] == "device-1")
    }

    @Test func parcelListsRequestTheCurrentAppLanguage() async throws {
        let transport = FakeTransport()
        transport.on("GET", Self.listPath, body: Self.emptyList)
        transport.on("GET", "/v2/parcels/sent", body: Self.emptyList)
        let context = makeContext(transport, secrets: Self.secrets())

        _ = try await L10n.$override.withValue(.pl) { try await provider.fetchParcels(context) }
        _ = try await L10n.$override.withValue(.uk) { try await provider.fetchSentParcels(context) }

        #expect(transport.requests.map { $0.headers["Accept-Language"] } == ["pl-PL", "uk-UA"])
    }

    @Test func concurrentFetchesShareOneRefresh() async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.tokenPath, body: Self.tokenResponse(access: "access-2", refresh: "refresh-2"))
        transport.on("GET", Self.listPath, body: Self.emptyList)
        let context = makeContext(transport, secrets: Self.secrets(expiresIn: 30))

        async let first = provider.fetchParcels(context)
        async let second = provider.fetchParcels(context)
        async let third = provider.fetchParcels(context)
        _ = try await (first, second, third)

        #expect(transport.requests(containing: Self.tokenPath).count == 1)
        #expect(transport.requests(containing: Self.listPath).allSatisfy { $0.headers["Authorization"] == "Bearer access-2" })
    }

    @Test func unauthorizedTriggersOneRefreshAndOneRetry() async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.tokenPath, body: Self.tokenResponse(access: "access-2", refresh: "refresh-2"))
        transport.add { request in
            guard request.method == "GET", request.url.path == Self.listPath else { return nil }
            guard request.headers["Authorization"] == "Bearer access-2" else {
                return HTTPResponse(status: 401, url: request.url)
            }
            return HTTPResponse(status: 200, url: request.url, body: Data(#"{"parcels":[{"shipmentNumber":"111"}]}"#.utf8))
        }
        let context = makeContext(transport, secrets: Self.secrets())

        let parcels = try await provider.fetchParcels(context)

        #expect(parcels.map(\.trackingNumber) == ["111"])
        #expect(transport.requests.map(\.url.path) == [Self.listPath, Self.tokenPath, Self.listPath])
        #expect(transport.requests(containing: Self.tokenPath).first?.formFields["refresh_token"] == "refresh-1")
        let secrets = await context.secrets.value
        #expect(secrets.accessToken == "access-2")
        #expect(secrets.refreshToken == "refresh-2")
    }

    @Test(arguments: [false, true])
    func doesNotRepeatRejectedTokenOrRefreshTwice(proactive: Bool) async throws {
        let transport = FakeTransport()
        transport.on("GET", Self.listPath, status: 401)
        transport.on("POST", Self.tokenPath, body: Self.tokenResponse(access: "access-1", refresh: "refresh-2"))
        let context = makeContext(transport, secrets: Self.secrets(expiresIn: proactive ? 1 : 3600))
        let error = await #expect(throws: CarrierError.self) { try await provider.fetchParcels(context) }
        #expect(error?.requiresLogin == true)
        #expect(transport.requests(containing: Self.tokenPath).count == 1)
        #expect(transport.requests(containing: Self.listPath).count == 1)
    }

    @Test(arguments: [false, true])
    func sentRateLimitStopsVersionAndCursorFallbacks(useFallback: Bool) async {
        let transport = FakeTransport()
        transport.on("GET", "/v2/parcels/sent", status: useFallback ? 404 : 429)
        transport.on("GET", "/v4/parcels/sent", status: 429)
        let context = makeContext(transport, secrets: Self.secrets())
        await #expect(throws: CarrierError.rateLimited) {
            try await provider.fetchChanges(context, outgoing: true, updatedAfter: "cursor", endpoint: "0")
        }
        #expect(transport.requests.count == (useFallback ? 2 : 1))
        #expect(transport.requests.first?.url.query == "updatedAfter=cursor")
    }

    @Test func stillUnauthorizedAfterRefreshNeedsLogin() async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.tokenPath, body: Self.tokenResponse(access: "access-2", refresh: "refresh-2"))
        transport.on("GET", Self.listPath, status: 401)
        let context = makeContext(transport, secrets: Self.secrets())

        let error = await #expect(throws: CarrierError.self) {
            try await provider.fetchParcels(context)
        }

        #expect(error?.requiresLogin == true)
        #expect(transport.requests.map(\.url.path) == [Self.listPath, Self.tokenPath, Self.listPath])
    }

    @Test(arguments: [400, 401, 403])
    func rejectedRefreshNeedsLogin(status: Int) async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.tokenPath, status: status, body: #"{"error":"invalid_grant"}"#)
        transport.on("GET", Self.listPath, body: Self.emptyList)
        let context = makeContext(transport, secrets: Self.secrets(expiresIn: 60))

        let error = await #expect(throws: CarrierError.self) {
            try await provider.fetchParcels(context)
        }

        #expect(error?.requiresLogin == true)
        #expect(transport.requests(containing: Self.listPath).isEmpty)
        #expect(await context.secrets.value.refreshToken == "refresh-1")
    }

    @Test func missingRefreshTokenNeedsLoginWithoutCallingTheServer() async throws {
        let transport = FakeTransport()
        let expired = makeContext(transport, secrets: Self.secrets(refresh: nil, expiresIn: -10))
        let loggedOut = makeContext(transport)

        for context in [expired, loggedOut] {
            let error = await #expect(throws: CarrierError.self) {
                try await provider.fetchParcels(context)
            }
            #expect(error?.requiresLogin == true)
        }
        #expect(transport.requests.isEmpty)
    }

    @Test func rateLimitAndServerErrorsAreReported() async throws {
        let limited = FakeTransport()
        limited.on("GET", Self.listPath, status: 429)
        await #expect(throws: CarrierError.rateLimited) {
            try await provider.fetchParcels(makeContext(limited, secrets: Self.secrets()))
        }

        let broken = FakeTransport()
        broken.on("GET", Self.listPath, status: 503, body: "maintenance")
        await #expect(throws: HTTPError.status(503, prefix: "maintenance")) {
            try await provider.fetchParcels(makeContext(broken, secrets: Self.secrets()))
        }
    }

    // MARK: Stronicowanie

    @Test func followsCursorAndKeepsLastVersionOfEachParcel() async throws {
        let transport = FakeTransport()
        transport.add { request in
            guard request.method == "GET", request.url.path == Self.listPath else { return nil }
            let body: String
            switch FormEncoding.queryItems(of: request.url)["updatedAfter"] {
            case nil:
                body = #"""
                {"parcels": [{"shipmentNumber": "AAA", "status": "CONFIRMED"}, {"shipmentNumber": "BBB", "status": "DELIVERED"}],
                 "more": true, "updatedUntil": "2026-12-01T10:00:00.000Z"}
                """#
            case "2026-12-01T10:00:00.000Z":
                body = #"""
                {"parcels": [{"shipmentNumber": "AAA", "status": "READY_TO_PICKUP"}, {"shipmentNumber": "CCC", "status": "CREATED"},
                             {"status": "DELIVERED"}],
                 "more": false, "updatedUntil": "2026-12-02T10:00:00.000Z"}
                """#
            default:
                return HTTPResponse(status: 500, url: request.url)
            }
            return HTTPResponse(status: 200, url: request.url, body: Data(body.utf8))
        }
        let context = makeContext(transport, secrets: Self.secrets())

        let parcels = try await provider.fetchParcels(context)

        #expect(parcels.map(\.trackingNumber) == ["AAA", "BBB", "CCC"])
        #expect(parcels.map(\.status) == [.readyForPickup, .delivered, .created])
        #expect(transport.requests.map(\.url.absoluteString) == [
            "https://api-inmobile-pl.easypack24.net/v4/parcels/tracked",
            "https://api-inmobile-pl.easypack24.net/v4/parcels/tracked?updatedAfter=2026-12-01T10%3A00%3A00.000Z",
        ])
    }

    @Test func stopsAfterTwentyPages() async throws {
        let transport = FakeTransport()
        transport.add { request in
            guard request.method == "GET", request.url.path == Self.listPath else { return nil }
            let page = (FormEncoding.queryItems(of: request.url)["updatedAfter"].flatMap { Int($0) } ?? 0) + 1
            let body = #"{"parcels":[{"shipmentNumber":"P\#(page)"}],"more":true,"updatedUntil":"\#(page)"}"#
            return HTTPResponse(status: 200, url: request.url, body: Data(body.utf8))
        }
        let context = makeContext(transport, secrets: Self.secrets())

        let parcels = try await provider.fetchParcels(context)

        #expect(transport.requests.count == 20)
        #expect(parcels.count == 20)
        #expect(parcels.last?.trackingNumber == "P20")
    }

    @Test func acceptsBareArrayAndStopsWithoutCursor() async throws {
        let bare = FakeTransport()
        bare.on("GET", Self.listPath, body: #"[{"shipmentNumber":"AAA"},{"shipmentNumber":"BBB"}]"#)
        let fromArray = try await provider.fetchParcels(makeContext(bare, secrets: Self.secrets()))
        #expect(fromArray.map(\.trackingNumber) == ["AAA", "BBB"])
        #expect(bare.requests.count == 1)

        let noCursor = FakeTransport()
        noCursor.on("GET", Self.listPath, body: #"{"parcels":[{"shipmentNumber":"AAA"}],"more":true}"#)
        let withoutCursor = try await provider.fetchParcels(makeContext(noCursor, secrets: Self.secrets()))
        #expect(withoutCursor.count == 1)
        #expect(noCursor.requests.count == 1)

        // Pusta strona kończy stronicowanie, nawet gdy serwer nadal zgłasza `more`.
        let emptyPage = FakeTransport()
        emptyPage.on("GET", Self.listPath, body: #"{"parcels":[],"more":true,"updatedUntil":"2026-12-01T10:00:00.000Z"}"#)
        let fromEmptyPage = try await provider.fetchParcels(makeContext(emptyPage, secrets: Self.secrets()))
        #expect(fromEmptyPage.isEmpty)
        #expect(emptyPage.requests.count == 1)
    }

    // MARK: Mapowanie

    @Test func onlyReadyIncomingLockersHaveCompartmentMembership() throws {
        let item: JSONValue = [
            "shipmentNumber": "A1", "status": "READY_TO_PICKUP", "pickUpPoint": ["name": "WAW123M"],
            "multiCompartment": ["shipmentNumbers": ["b-2345678", "B2345678", "---"]]
        ]
        let parcel = try #require(InPostProvider.parcel(from: item))
        let group = try #require(parcel.multiCompartment)
        #expect(group.count == 2)
        #expect(group == MultiCompartment(shipmentNumber: "B2345678", shipmentNumbers: ["B2345678", "A1"]))
        #expect(MultiCompartment(shipmentNumber: "A1", shipmentNumbers: ["A-1", " "]) == nil)
        #expect(InPostProvider.sentParcel(from: item)?.multiCompartment == nil)
        #expect(InPostProvider.parcel(from: item.merging(["status": "DELIVERED"]))?.multiCompartment == nil)
        #expect(InPostProvider.parcel(from: item.merging(["pickUpPoint": ["name": "POP-KRK"]]))?.multiCompartment == nil)
        let data = try JSONEncoder().encode(parcel)
        #expect(!String(decoding: data, as: UTF8.self).contains("B2345678"))
        #expect(try JSONDecoder().decode(Parcel.self, from: data).multiCompartment == group)
    }

    private static let fixture = #"""
    {
      "parcels": [
        {
          "shipmentNumber": "612345678901234567890123",
          "shipmentType": "parcel",
          "status": "READY_TO_PICKUP",
          "statusGroup": "READY_TO_PICKUP",
          "parcelSize": "A",
          "ownershipStatus": "OWN",
          "openCode": "654321",
          "qrCode": "P|600100200|654321",
          "storedDate": "2026-12-07T08:15:00.000Z",
          "expiryDate": "2026-12-09T08:15:00.000Z",
          "pickUpDate": null,
          "sender": {"name": "Sklep Testowy"},
          "receiver": {"phoneNumber": {"prefix": "+48", "value": "600100200"}, "email": "odbiorca@example.com"},
          "pickUpPoint": {
            "name": "WAW123M",
            "locationDescription": "Przy sklepie spożywczym",
            "location": {"latitude": 52.2297, "longitude": 21.0122},
            "addressDetails": {"street": "Polna", "buildingNumber": "5", "city": "Warszawa", "postCode": "00-001"}
          },
          "events": [
            {"date": "2026-12-07T08:15:00.000Z", "eventTitle": "Gotowa do odbioru",
             "eventDescription": "Paczka czeka w automacie Paczkomat WAW123M."},
            {"date": "2026-12-06T20:00:00.000Z", "eventTitle": "Przyjęta w oddziale", "eventDescription": null},
            {"date": "2026-12-05T10:00:00.000Z", "eventTitle": "Przesyłka utworzona"}
          ],
          "eventLog": [
            {"type": "PARCEL_STATUS", "name": "READY_TO_PICKUP", "date": "2026-12-07T08:15:00.000Z"},
            {"type": "PARCEL_STATUS", "name": "ADOPTED_AT_TARGET_BRANCH", "date": "2026-12-06T20:00:00.000Z"},
            {"type": "PARCEL_STATUS", "name": "CONFIRMED", "date": "2026-12-05T10:00:00.000Z"}
          ]
        },
        {
          "shipmentNumber": "520000012345678901234567",
          "shipmentType": "courier",
          "status": "DELIVERED",
          "parcelSize": "C",
          "ownershipStatus": "FRIEND",
          "pickUpDate": "2026-12-04T14:30:00.000Z",
          "sender": {"name": "  "},
          "pickUpPoint": null,
          "events": [],
          "eventLog": [
            {"name": "DELIVERED", "date": "2026-12-04T14:30:00.000Z"},
            {"status": "OUT_FOR_DELIVERY", "date": "2026-12-04T07:00:00.000Z"},
            {"name": "BRAND_NEW_CODE", "date": "2026-12-03T07:00:00.000Z"},
            {"date": "2026-12-02T07:00:00.000Z"}
          ]
        }
      ],
      "more": false
    }
    """#

    private func fixtureParcels() async throws -> [Parcel] {
        let transport = FakeTransport()
        transport.on("GET", Self.listPath, body: Self.fixture)
        return try await provider.fetchParcels(makeContext(transport, secrets: Self.secrets()))
    }

    @Test func staffedPickupPointIsNotALocker() {
        let parcel = InPostProvider.parcel(from: [
            "shipmentNumber": "1", "status": "READY_TO_PICKUP", "openCode": "012345",
            "pickUpPoint": ["name": "POP-WAW123"], "operations": ["collect": true]
        ])
        #expect(parcel?.deliveryMethod == .pickupPoint)
        #expect(parcel?.canOpenRemotely != true)
        #expect(parcel?.pickupCode == "012345")
    }

    @Test func mapsLockerParcelWithPickupDetails() async throws {
        let parcel = try #require(try await fixtureParcels().first)

        #expect(parcel.id == "inpost:612345678901234567890123")
        #expect(parcel.carrier == .inpost)
        #expect(parcel.trackingNumber == "612345678901234567890123")
        #expect(parcel.status == .readyForPickup)
        #expect(parcel.rawStatus == "READY_TO_PICKUP")
        #expect(parcel.statusText == "Umieszczona w automacie Paczkomat (odbiorczym)")
        #expect(parcel.sender == "Sklep Testowy")
        #expect(parcel.recipientPhone == "600100200")
        #expect(parcel.pickupCode == "654321")
        #expect(parcel.qrCode == "P|600100200|654321")
        #expect(parcel.sizeLabel == "S")
        #expect(parcel.deliveryMethod == .locker)
        #expect(parcel.destinationPlace == "Warszawa")
        #expect(parcel.storedAt == Self.utc(2026, 12, 7, 8, 15))
        #expect(parcel.pickupDeadline == Self.utc(2026, 12, 9, 8, 15))
        #expect(parcel.deliveredAt == nil)
        #expect(parcel.statusChangedAt == Self.utc(2026, 12, 7, 8, 15))
        #expect(parcel.shippedAt == Self.utc(2026, 12, 6, 20, 0))
        #expect(parcel.pickupPoint == PickupPoint(
            name: "WAW123M", street: "Polna 5", postalCode: "00-001", city: "Warszawa",
            hint: "Przy sklepie spożywczym", location: GeoPoint(latitude: 52.2297, longitude: 21.0122)
        ))
        #expect(parcel.events == [
            TrackingEvent(date: Self.utc(2026, 12, 7, 8, 15), code: "READY_TO_PICKUP", title: "Gotowa do odbioru",
                          detail: "Paczka czeka w automacie Paczkomat WAW123M.", status: .readyForPickup),
            TrackingEvent(date: Self.utc(2026, 12, 6, 20, 0), code: "ADOPTED_AT_TARGET_BRANCH", title: "Przyjęta w oddziale",
                          status: .inTransit),
            TrackingEvent(date: Self.utc(2026, 12, 5, 10, 0), code: "CONFIRMED", title: "Przesyłka utworzona", status: .created),
        ])
    }

    @Test func mapsCourierParcelFromEventLogAndKeepsSharedParcels() async throws {
        let parcels = try await fixtureParcels()
        #expect(parcels.count == 2)
        let parcel = try #require(parcels.last)

        #expect(parcel.status == .delivered)
        #expect(parcel.statusText == "Dostarczona")
        #expect(parcel.sender == nil)
        #expect(parcel.recipientPhone == nil)
        #expect(parcel.pickupPoint == nil)
        #expect(parcel.pickupCode == nil)
        #expect(parcel.deliveryMethod == .door)
        #expect(parcel.sizeLabel == "L")
        #expect(parcel.deliveredAt == Self.utc(2026, 12, 4, 14, 30))
        #expect(parcel.events == [
            TrackingEvent(date: Self.utc(2026, 12, 4, 14, 30), code: "DELIVERED", title: "Dostarczona", status: .delivered),
            TrackingEvent(date: Self.utc(2026, 12, 4, 7, 0), code: "OUT_FOR_DELIVERY", title: "Przekazano do doręczenia",
                          status: .outForDelivery),
            TrackingEvent(date: Self.utc(2026, 12, 3, 7, 0), code: "BRAND_NEW_CODE", title: "BRAND_NEW_CODE", status: .unknown),
        ])
    }

    @Test func mapsReceivedRouteFromDropOffAndMatchingStatusScans() throws {
        let parcel = try #require(InPostProvider.parcel(from: [
            "shipmentNumber": "1", "status": "DELIVERED",
            "dropOffPoint": ["addressDetails": ["city": " Kraków "]],
            "pickUpPoint": ["addressDetails": ["city": "Gdańsk"]],
            "events": [
                ["date": "2026-12-07T08:15:00Z", "eventTitle": "Delivered", "location": ["city": "Gdańsk"]],
                ["date": "2026-12-06T16:00:00Z", "eventTitle": "Handed over for delivery"],
            ],
            "eventLog": [
                ["date": "2026-12-06T16:00:00Z", "type": "NOTIFICATION", "name": "SMS", "city": "Poznań"],
                ["date": "2026-12-06T16:00:00Z", "type": "PARCEL_STATUS", "name": "OUT_FOR_DELIVERY",
                 "location": ["addressDetails": ["city": "Toruń"]]],
                ["date": "2026-12-07T08:15:00Z", "name": "DELIVERED", "city": "Gdynia"],
            ],
        ]))
        #expect(!parcel.isOutgoing)
        #expect(parcel.originPlace == "Kraków")
        #expect(parcel.destinationPlace == "Gdańsk")
        #expect(parcel.events.map(\.code) == ["DELIVERED", "OUT_FOR_DELIVERY"])
        #expect(parcel.events.map(\.place) == ["Gdańsk", "Toruń"])
    }

    @Test func neverBorrowsCitiesFromTheSenderOrAmbiguousScans() throws {
        let parcel = try #require(InPostProvider.parcel(from: [
            "shipmentNumber": "2",
            "sender": ["addressDetails": ["city": "Kraków"]],
            "events": [
                ["date": "2026-12-06T16:00:00Z", "eventTitle": "In transit"],
                ["date": "2026-12-06T15:00:00Z", "status": "CONFIRMED", "city": 42],
            ],
            "eventLog": [
                ["date": "2026-12-06T16:00:00Z", "name": "OUT_FOR_DELIVERY", "city": "Bydgoszcz"],
                ["date": "2026-12-06T16:00:00Z", "name": "ADOPTED_AT_TARGET_BRANCH", "city": "Toruń"],
                ["date": "2026-12-06T15:00:00Z", "name": "TAKEN_BY_COURIER", "city": "Opole"],
            ],
        ]))
        #expect(parcel.originPlace == nil)
        #expect(parcel.events.count == 2)
        #expect(parcel.events.allSatisfy { $0.place == nil })
    }

    @Test func usesEventLogCitiesWithoutDescriptionsOnTheSentList() throws {
        let parcel = try #require(InPostProvider.sentParcel(from: [
            "shipmentNumber": "3", "dropOffPoint": ["addressDetails": ["city": "Kraków"]],
            "deliveryPoint": ["addressDetails": ["city": "Gdańsk"]],
            "eventLog": [["status": "ADOPTED_AT_SORTING_CENTER", "addressDetails": ["city": "Łódź"]]],
        ]))
        #expect(parcel.isOutgoing)
        #expect(parcel.originPlace == "Kraków")
        #expect(parcel.destinationPlace == "Gdańsk")
        #expect(parcel.events.map(\.place) == ["Łódź"])
    }

    @Test func mapsSizesAndFallsBackToStatusGroup() throws {
        let sizes = ["D": "XS", "A": "S", "E": "S", "H": "S", "B": "M", "F": "M", "I": "M", "C": "L", "G": "L", "J": "L"]
        for (raw, label) in sizes {
            let parcel = InPostProvider.parcel(from: ["shipmentNumber": "1", "parcelSize": .string(raw.lowercased())])
            #expect(parcel?.sizeLabel == label)
        }
        #expect(InPostProvider.parcel(from: ["shipmentNumber": "1", "parcelSize": "Z"])?.sizeLabel == nil)
        #expect(InPostProvider.parcel(from: ["status": "DELIVERED"]) == nil)

        let grouped = try #require(InPostProvider.parcel(from: ["shipmentNumber": "1", "status": "OTHER", "statusGroup": "IN_TRANSIT"]))
        #expect(grouped.status == .inTransit)
        #expect(grouped.rawStatus == "OTHER")
        // `pickUpDate` to data doręczenia dopiero wtedy, gdy paczka jest doręczona.
        let waiting = try #require(InPostProvider.parcel(from: [
            "shipmentNumber": "1", "status": "READY_TO_PICKUP", "pickUpDate": "2026-12-04T14:30:00.000Z",
        ]))
        #expect(waiting.deliveredAt == nil)
    }
}

/// Zapis kolejnych utrwaleń sekretów — do sprawdzenia, że nowa para tokenów jest zapisana przed użyciem.
private final class PersistLog: @unchecked Sendable {
    struct Entry: Equatable {
        var refreshToken: String?
        var requestsSoFar: Int
    }

    private let lock = NSLock()
    private var recorded: [Entry] = []

    var entries: [Entry] {
        lock.withLock { recorded }
    }

    func record(refreshToken: String?, requestsSoFar: Int) {
        lock.withLock { recorded.append(Entry(refreshToken: refreshToken, requestsSoFar: requestsSoFar)) }
    }
}
