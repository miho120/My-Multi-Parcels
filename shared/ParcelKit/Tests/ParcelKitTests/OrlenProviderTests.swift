import Foundation
import Testing
@testable import ParcelKit

@Suite struct OrlenProviderTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private static let tokenHost = "login.microsoftonline.com"
    private static let apiBase = "https://orlenapm.azure-api.net/CustomerAPP2026/v1"
    private static let deviceID = "0a1b2c3d4e5f60718293a4b5c6d7e8f9"
    private static let shipmentsPath = "/customers/600100200/\(deviceID)/shipments"
    /// Identyfikator, który `SequenceRandom` daje z `hexID()`.
    private static let generatedDeviceID = "000102030405060708090a0b0c0d0e0f"

    private let provider = OrlenProvider()

    private static func tokenResponse(_ token: String) -> String {
        #"{"token_type":"Bearer","expires_in":3599,"ext_expires_in":3599,"access_token":"\#(token)"}"#
    }

    /// Sekrety aktywowanego urządzenia; `appToken` z ważnością liczoną od „teraz” z kontekstu testowego.
    private static func secrets(appToken: String? = nil, expiresIn: TimeInterval = 3000) -> AccountSecrets {
        var secrets = AccountSecrets(deviceID: deviceID, extra: ["activated": "1"])
        if let appToken {
            secrets.extra["appToken"] = appToken
            secrets.expiresAt = now.addingTimeInterval(expiresIn)
        }
        return secrets
    }

    private static func warsawWinter(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        let days = TolerantDate.daysFromCivil(year: year, month: month, day: day)
        return Date(timeIntervalSince1970: Double(days * 86_400 + (hour - 1) * 3600 + minute * 60))
    }

    // MARK: Token aplikacji

    @Test func requestsAppTokenWithClientCredentialsAndCachesIt() async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.tokenHost, body: Self.tokenResponse("app-token-1"))
        transport.on("GET", Self.shipmentsPath, body: #"{"data":{"data":[]}}"#)
        let context = makeContext(transport, secrets: Self.secrets())

        _ = try await provider.fetchParcels(context)
        _ = try await provider.fetchParcels(context)

        let tokenRequests = transport.requests(containing: Self.tokenHost)
        #expect(tokenRequests.count == 1)
        let request = try #require(tokenRequests.first)
        #expect(request.method == "POST")
        #expect(request.url.absoluteString
            == "https://login.microsoftonline.com/65ea349c-0ecd-4648-96e0-9ff6f64b0880/oauth2/v2.0/token")
        #expect(request.headers.entries.map(\.name) == ["Content-Type"])
        #expect(request.headers["Content-Type"] == "application/x-www-form-urlencoded")
        let secretData = try #require(Data(base64Encoded: "ZC00OFF+VXVpUnMwNmR2ZXlwMGNfX2I3bDVTV3hkcV9KZ1owU2FHag=="))
        #expect(request.formFields == [
            "grant_type": "client_credentials",
            "client_id": "113ecb3c-caa8-44b7-a45f-abdcb72011d7",
            "client_secret": String(decoding: secretData, as: UTF8.self),
            "scope": "api://9c103a1b-25d8-4aff-bf1c-2496bc00a1bf/.default",
        ])
        #expect(request.formFields["client_secret"]?.count == 40)

        let lists = transport.requests(containing: Self.shipmentsPath)
        #expect(lists.count == 2)
        #expect(lists.allSatisfy { $0.headers["Authorization"] == "Bearer app-token-1" })
        let secrets = await context.secrets.value
        #expect(secrets.extra["appToken"] == "app-token-1")
        #expect(secrets.expiresAt == Self.now.addingTimeInterval(3599))
    }

    @Test func reusesCachedTokenUntilSixtySecondsBeforeExpiry() async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.tokenHost, body: Self.tokenResponse("app-token-2"))
        transport.on("GET", Self.shipmentsPath, body: "[]")

        let fresh = makeContext(transport, secrets: Self.secrets(appToken: "cached-token", expiresIn: 61))
        _ = try await provider.fetchParcels(fresh)
        #expect(transport.requests(containing: Self.tokenHost).isEmpty)
        #expect(transport.requests.last?.headers["Authorization"] == "Bearer cached-token")

        let expiring = makeContext(transport, secrets: Self.secrets(appToken: "cached-token", expiresIn: 60))
        _ = try await provider.fetchParcels(expiring)
        #expect(transport.requests(containing: Self.tokenHost).count == 1)
        #expect(transport.requests.last?.headers["Authorization"] == "Bearer app-token-2")
        #expect(await expiring.secrets.value.extra["appToken"] == "app-token-2")
    }

    @Test func tokenWithoutLifetimeIsNotCached() async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.tokenHost, body: #"{"access_token":"short-lived"}"#)
        transport.on("GET", Self.shipmentsPath, body: "[]")
        let context = makeContext(transport, secrets: Self.secrets())

        _ = try await provider.fetchParcels(context)
        _ = try await provider.fetchParcels(context)

        #expect(transport.requests(containing: Self.tokenHost).count == 2)
        #expect(transport.requests(containing: Self.shipmentsPath).allSatisfy { $0.headers["Authorization"] == "Bearer short-lived" })
    }

    @Test func unauthorizedRenewsAppTokenOnceAndRetries() async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.tokenHost, body: Self.tokenResponse("app-token-2"))
        transport.add { request in
            guard request.url.path.hasSuffix(Self.shipmentsPath) else { return nil }
            guard request.headers["Authorization"] == "Bearer app-token-2" else {
                return HTTPResponse(status: 401, url: request.url)
            }
            return HTTPResponse(status: 200, url: request.url, body: Data(#"{"data":[{"barcode":"111"}]}"#.utf8))
        }
        let context = makeContext(transport, secrets: Self.secrets(appToken: "revoked-token"))

        let parcels = try await provider.fetchParcels(context)

        #expect(parcels.map(\.trackingNumber) == ["111"])
        #expect(transport.requests.map(\.url.host) == ["orlenapm.azure-api.net", Self.tokenHost, "orlenapm.azure-api.net"])
        #expect(await context.secrets.value.extra["appToken"] == "app-token-2")
    }

    @Test func appTokenFailureIsNotALoginProblem() async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.tokenHost, status: 500, body: "unavailable")

        await #expect(throws: HTTPError.status(500, prefix: "unavailable")) {
            try await provider.fetchParcels(makeContext(transport, secrets: Self.secrets()))
        }
        #expect(transport.requests(containing: "orlenapm").isEmpty)
    }

    // MARK: Logowanie

    @Test func requestCodeCreatesDeviceIDAndPostsCustomer() async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.tokenHost, body: Self.tokenResponse("app-token-1"))
        transport.on("POST", "/customers", status: 201, body: "{}")
        let context = makeContext(transport, login: "+48 600 100 200")

        try await provider.requestCode(context)

        #expect(await context.secrets.value.deviceID == Self.generatedDeviceID)
        #expect(await context.secrets.value.extra["activated"] == nil)
        let request = try #require(transport.requests.last)
        #expect(request.method == "POST")
        #expect(request.url.absoluteString == "\(Self.apiBase)/customers")
        #expect(request.headers["Authorization"] == "Bearer app-token-1")
        #expect(request.headers["Cache-Control"] == "no-store")
        #expect(request.headers["Content-Type"] == "application/json")
        #expect(request.bodyJSON == [
            "phone": "600100200",
            "deviceid": .string(Self.generatedDeviceID),
            "versionapp": "3.7.0",
            "ostype": "android",
            "pushtoken": "",
            "appconfiguration": [["type": "languages", "value": "pl-PL"]],
            "sms": 2,
        ])
    }

    @Test func requestCodeReusesExistingDeviceID() async throws {
        let transport = FakeTransport()
        transport.on("POST", "/customers", body: "{}")
        let context = makeContext(transport, secrets: Self.secrets(appToken: "cached-token"))

        try await provider.requestCode(context)
        try await provider.requestCode(context)

        #expect(transport.requests.count == 2)
        #expect(transport.requests.allSatisfy { $0.bodyJSON["deviceid"].string == Self.deviceID })
        #expect(await context.secrets.value.deviceID == Self.deviceID)
    }

    @Test func confirmCodePatchesCustomerAndMarksActivation() async throws {
        let transport = FakeTransport()
        transport.on("PATCH", "/customers/", body: "{}")
        var secrets = Self.secrets(appToken: "cached-token")
        secrets.extra["activated"] = nil
        let context = makeContext(transport, secrets: secrets)

        try await provider.confirmCode("123456\n", context)

        #expect(transport.requests.count == 1)
        let request = try #require(transport.requests.first)
        #expect(request.method == "PATCH")
        #expect(request.url.absoluteString == "\(Self.apiBase)/customers/600100200/\(Self.deviceID)")
        #expect(request.headers["Authorization"] == "Bearer cached-token")
        #expect(request.headers["Cache-Control"] == "no-store")
        #expect(request.bodyJSON == ["validationtoken": "123456", "versionapp": "3.7.0"])
        #expect(await context.secrets.value.extra["activated"] == "1")
    }

    @Test func wrongCodeIsRejectedAndLeavesAccountInactive() async throws {
        let transport = FakeTransport()
        transport.on("PATCH", "/customers/", status: 400, body: #"{"error":"invalid token"}"#)
        var secrets = Self.secrets(appToken: "cached-token")
        secrets.extra["activated"] = nil
        let context = makeContext(transport, secrets: secrets)

        let error = await #expect(throws: CarrierError.self) {
            try await provider.confirmCode("000000", context)
        }

        #expect(error == .loginRejected("Niepoprawny kod SMS"))
        #expect(await context.secrets.value.extra["activated"] == nil)
    }

    @Test func confirmCodeNeedsRequestedCodeFirst() async throws {
        let transport = FakeTransport()

        let error = await #expect(throws: CarrierError.self) {
            try await provider.confirmCode("123456", makeContext(transport))
        }

        guard case .loginRejected = error else {
            Issue.record("oczekiwano loginRejected, jest \(String(describing: error))")
            return
        }
        #expect(transport.requests.isEmpty)
    }

    // MARK: Paczki

    private static let listFixture = #"""
    {
      "success": true,
      "data": {
        "data": [
          {
            "id": 1001,
            "barcode": "0012345678901",
            "statusid": "DEPOSITED",
            "statusname": "Paczka czeka na odbiór",
            "sender": {"name": ""},
            "sendercompany": "Sklep Online",
            "receiver": {"phone": "+48600100200"},
            "pincollection": {"pin": "445566"},
            "pindeposit": {"pin": null},
            "apmdestination": {
              "name": "ORLEN Paczka AP-GD-017",
              "type": "APM",
              "address": {"addressLine": "Dworcowa 1", "zipcode": "80-001", "city": "Gdańsk"}
            },
            "proposedDeliveryDate": "2026-12-08T00:00:00",
            "archiveshipment": false,
            "events": []
          },
          {
            "id": 1002,
            "barcode": "0012345678902",
            "statusid": "InTransit",
            "sender": {"name": "Księgarnia"},
            "receiver": {"phone": "600 100 200"},
            "pincollection": {"pin": "999000"},
            "apmdestination": {
              "name": "Kiosk RUCH 123",
              "type": "PSD",
              "address": {"addressLine": "Długa 7", "zipcode": "80-827", "city": "Gdańsk"}
            },
            "archiveshipment": false
          },
          {
            "id": 1003,
            "barcode": "0012345678903",
            "statusid": "Sent",
            "receiver": {"phone": "700800900", "name": "Jan Odbiorca"},
            "pincollection": {"pin": "999000"},
            "pindeposit": {"pin": "313131"},
            "archiveshipment": false
          },
          {
            "id": 1004,
            "barcode": "0012345678904",
            "statusid": "Collected",
            "statusname": "Odebrano paczkę",
            "pincollection": {"pin": "121212"},
            "archiveshipment": true
          }
        ]
      }
    }
    """#

    /// Szczegóły przychodzą tak jak lista: jednoelementowa tablica w zagnieżdżonym `data`.
    private static let detailFixture = #"""
    {
      "success": true,
      "data": {
        "data": [
          {
            "id": 1001,
            "barcode": "0012345678901",
            "statusid": "DEPOSITED",
            "events": [
              {"time": "2026-12-07T10:00:00", "typeid": "Deposited", "typename": "Paczka w automacie",
               "comments": "Odbierz do 9 grudnia"},
              {"time": "2026-12-06T18:00:00", "typeid": "InTransit", "typename": "", "comments": ""},
              {"time": "2026-12-06T06:00:00", "typeid": "CustomsCheck", "typename": "Paczka wydana kurierowi do doręczenia"},
              {"time": "2026-12-05T09:00:00", "typeid": "PreShipment", "typename": "Przesyłka zarejestrowana"},
              {"time": "2026-12-05T08:00:00", "comments": "wpis bez typu"}
            ]
          }
        ]
      }
    }
    """#

    private func fixtureParcels(_ transport: FakeTransport = FakeTransport()) async throws -> [Parcel] {
        transport.on("GET", Self.shipmentsPath, body: Self.listFixture)
        transport.on("GET", Self.shipmentsPath + "/1001", body: Self.detailFixture)
        transport.on("GET", Self.shipmentsPath + "/1002", status: 500)
        return try await provider.fetchParcels(makeContext(transport, secrets: Self.secrets(appToken: "cached-token")))
    }

    @Test func missingDeviceIDNeedsLoginWithoutCallingTheServer() async throws {
        let transport = FakeTransport()

        let error = await #expect(throws: CarrierError.self) {
            try await provider.fetchParcels(makeContext(transport))
        }

        #expect(error?.requiresLogin == true)
        #expect(transport.requests.isEmpty)
    }

    @Test(arguments: [401, 403])
    func rejectedDeviceNeedsLogin(status: Int) async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.tokenHost, body: Self.tokenResponse("app-token-2"))
        transport.on("GET", Self.shipmentsPath, status: status)
        let context = makeContext(transport, secrets: Self.secrets(appToken: "cached-token"))

        let error = await #expect(throws: CarrierError.self) {
            try await provider.fetchParcels(context)
        }

        #expect(error?.requiresLogin == true)
        // Po 401 jedna odnowa tokenu aplikacji i jedna ponowna próba; 403 kończy od razu.
        #expect(transport.requests(containing: Self.shipmentsPath).count == (status == 401 ? 2 : 1))
    }

    @Test func rateLimitIsReported() async throws {
        let transport = FakeTransport()
        transport.on("GET", Self.shipmentsPath, status: 429)

        await #expect(throws: CarrierError.rateLimited) {
            try await provider.fetchParcels(makeContext(transport, secrets: Self.secrets(appToken: "cached-token")))
        }
    }

    @Test(arguments: [false, true])
    func rateLimitDuringDetailOrTokenRenewalStopsTheAccount(renewal: Bool) async throws {
        let transport = FakeTransport()
        transport.on("GET", Self.shipmentsPath, body: #"[{"id":1,"barcode":"AAA","statusid":"Sent"}]"#)
        transport.on("GET", Self.shipmentsPath + "/1", status: renewal ? 401 : 429)
        transport.on("POST", Self.tokenHost, status: 429)
        let context = makeContext(transport, secrets: Self.secrets(appToken: "cached-token"))

        await #expect(throws: CarrierError.rateLimited) { try await provider.fetchParcels(context) }
        #expect(transport.requests(containing: Self.shipmentsPath).count == 2)
        #expect(transport.requests(containing: Self.tokenHost).count == (renewal ? 1 : 0))
        #expect(await context.secrets.value.extra["appToken"] == "cached-token")
    }

    @Test func marksParcelsSentFromAccountAsOutgoing() async throws {
        let transport = FakeTransport()

        let parcels = try await fixtureParcels(transport)

        // 1003 jedzie na inny numer, więc została nadana z tego konta; 1004 nie ma numeru odbiorcy — zostaje odbieraną.
        #expect(parcels.map(\.trackingNumber) == ["0012345678901", "0012345678902", "0012345678903", "0012345678904"])
        #expect(parcels.map(\.recipientPhone) == ["600100200", "600100200", "700800900", nil])
        #expect(parcels.map(\.direction) == [.incoming, .incoming, .outgoing, .incoming])
        let sent = parcels[2]
        #expect(sent.recipient == "Jan Odbiorca")
        #expect(sent.status == .inTransit)
        // Paczka już w drodze: kod nadania jest nieaktualny, a kod odbioru należy do odbiorcy.
        #expect(sent.pickupCode == nil)
        let list = try #require(transport.requests.first)
        #expect(list.method == "GET")
        #expect(list.url.absoluteString == "\(Self.apiBase)/customers/600100200/\(Self.deviceID)/shipments")
        #expect(list.headers["Authorization"] == "Bearer cached-token")
        #expect(list.headers["Cache-Control"] == "no-store")
        #expect(list.body == nil)
    }

    @Test func fetchesDetailsOnlyForActiveParcels() async throws {
        let transport = FakeTransport()

        _ = try await fixtureParcels(transport)

        let details = transport.requests(containing: Self.shipmentsPath + "/")
        #expect(Set(details.map(\.url.absoluteString)) == [
            "\(Self.apiBase)/customers/600100200/\(Self.deviceID)/shipments/1001",
            "\(Self.apiBase)/customers/600100200/\(Self.deviceID)/shipments/1002",
            "\(Self.apiBase)/customers/600100200/\(Self.deviceID)/shipments/1003",
        ])
        #expect(details.allSatisfy { $0.headers["Authorization"] == "Bearer cached-token" && $0.headers["Cache-Control"] == "no-store" })
    }

    @Test func mapsReadyParcelWithPinPointAndEvents() async throws {
        let parcel = try #require(try await fixtureParcels().first)

        #expect(parcel.id == "orlen:0012345678901")
        #expect(parcel.carrier == .orlen)
        #expect(parcel.status == .readyForPickup)
        #expect(parcel.rawStatus == "DEPOSITED")
        #expect(parcel.statusText == "Paczka czeka na odbiór")
        #expect(parcel.sender == "Sklep Online")
        #expect(parcel.pickupCode == "445566")
        #expect(parcel.etaFrom == Self.warsawWinter(2026, 12, 8))
        #expect(parcel.archivedByCarrier == false)
        #expect(parcel.deliveryMethod == .locker)
        #expect(parcel.destinationPlace == "Gdańsk")
        #expect(parcel.pickupPoint == PickupPoint(
            name: "ORLEN Paczka AP-GD-017", street: "Dworcowa 1", postalCode: "80-001", city: "Gdańsk"
        ))
        #expect(parcel.events == [
            TrackingEvent(date: Self.warsawWinter(2026, 12, 7, 10, 0), code: "Deposited", title: "Paczka w automacie",
                          detail: "Odbierz do 9 grudnia", status: .readyForPickup),
            // Bez opisu od przewoźnika tytułem jest polska etykieta kodu.
            TrackingEvent(date: Self.warsawWinter(2026, 12, 6, 18, 0), code: "InTransit", title: "W drodze", status: .inTransit),
            // Kod spoza tabeli — status z opisu.
            TrackingEvent(date: Self.warsawWinter(2026, 12, 6, 6, 0), code: "CustomsCheck",
                          title: "Paczka wydana kurierowi do doręczenia", status: .outForDelivery),
            TrackingEvent(date: Self.warsawWinter(2026, 12, 5, 9, 0), code: "PreShipment", title: "Przesyłka zarejestrowana",
                          status: .created),
        ])
        #expect(parcel.statusChangedAt == Self.warsawWinter(2026, 12, 7, 10, 0))
        #expect(parcel.shippedAt == Self.warsawWinter(2026, 12, 6, 6, 0))
    }

    @Test func hidesPinUntilParcelIsReadyForPickup() async throws {
        let parcels = try await fixtureParcels()
        try #require(parcels.count == 4)

        let inTransit = parcels[1]
        #expect(inTransit.status == .inTransit)
        #expect(inTransit.rawStatus == "InTransit")
        #expect(inTransit.statusText == "W drodze")
        #expect(inTransit.pickupCode == nil)
        #expect(inTransit.sender == "Księgarnia")
        #expect(inTransit.deliveryMethod == .pickupPoint)
        // Szczegóły tej paczki zwróciły błąd — zostaje pozycja z listy, bez historii.
        #expect(inTransit.events.isEmpty)

        let archived = parcels[3]
        #expect(archived.status == .delivered)
        #expect(archived.rawStatus == "Collected")
        #expect(archived.statusText == "Odebrano paczkę")
        #expect(archived.pickupCode == nil)
        #expect(archived.archivedByCarrier)
        #expect(archived.pickupPoint == nil)
    }

    @Test func sentParcelShowsDepositCodeOnlyBeforePosting() throws {
        let waiting = try #require(OrlenProvider.parcel(from: [
            "barcode": "0099", "statusid": "PreShipment", "receiver": ["phone": "700800900", "name": "Anna"],
            "pincollection": ["pin": "111111"], "pindeposit": ["pin": "222222"],
        ], accountPhone: "600100200"))
        #expect(waiting.direction == .outgoing)
        #expect(waiting.status == .created)
        #expect(waiting.pickupCode == "222222")
        #expect(waiting.recipient == "Anna")

        // Bez numeru konta nie da się rozstrzygnąć kierunku — paczka zostaje odbieraną.
        let unknown = try #require(OrlenProvider.parcel(from: ["barcode": "0099", "receiver": ["phone": "700800900"]]))
        #expect(unknown.direction == .incoming)
    }

    @Test func mapsFallbackFields() throws {
        let deposit = try #require(OrlenProvider.parcel(from: [
            "id": 2001,
            "statusid": "deposited",
            "sender": ["name": "Nadawca"],
            "pincollection": ["pin": ""],
            "pindeposit": ["pin": 778899],
            "apmdestination": ["name": "Stacja ORLEN 4411"],
        ]))
        #expect(deposit.trackingNumber == "2001")
        #expect(deposit.status == .readyForPickup)
        #expect(deposit.statusText == "Gotowa do odbioru")
        #expect(deposit.sender == "Nadawca")
        #expect(deposit.pickupCode == "778899")
        #expect(deposit.pickupPoint?.name == "Stacja ORLEN 4411")
        #expect(deposit.deliveryMethod == nil)

        #expect(OrlenProvider.parcel(from: ["statusid": "DEPOSITED"]) == nil)

        // Nowy kod statusu: stan z opisu od przewoźnika, surowy status to nadal kod.
        let described = try #require(OrlenProvider.parcel(from: ["barcode": "1", "statusid": "NewCode", "statusname": "Zwrot do nadawcy"]))
        #expect(described.status == .returned)
        #expect(described.rawStatus == "NewCode")
        #expect(described.statusText == "Zwrot do nadawcy")

        let unknown = try #require(OrlenProvider.parcel(from: ["barcode": "1", "statusid": 99]))
        #expect(unknown.status == .unknown)
        #expect(unknown.rawStatus == "99")
        #expect(unknown.statusText == "Status nieznany")
    }

    @Test func detailIsIgnoredWhenItDescribesAnotherParcelOrComesBare() async throws {
        let list = #"{"data":[{"id":1,"barcode":"AAA","statusid":"Sent"},{"id":2,"barcode":"BBB","statusid":"Sent"}]}"#
        let transport = FakeTransport()
        transport.on("GET", Self.shipmentsPath, body: list)
        // Szczegóły innej paczki niż ta, o którą pytaliśmy.
        transport.on("GET", Self.shipmentsPath + "/1", body: #"{"data":[{"id":9,"barcode":"ZZZ","statusid":"Collected"}]}"#)
        // Sam obiekt, bez tablicy.
        transport.on("GET", Self.shipmentsPath + "/2", body: #"""
        {"data": {"id": 2, "barcode": "BBB", "statusid": "Deposited", "events": [{"time": "2026-12-07T10:00:00", "typeid": "Deposited"}]}}
        """#)

        let parcels = try await provider.fetchParcels(makeContext(transport, secrets: Self.secrets(appToken: "cached-token")))

        #expect(parcels.map(\.trackingNumber) == ["AAA", "BBB"])
        #expect(parcels.map(\.status) == [.inTransit, .readyForPickup])
        #expect(parcels.map(\.events.count) == [0, 1])
        #expect(parcels.last?.events.first?.title == "Gotowa do odbioru")
    }

    @Test func readsShipmentsFromAlternativeWrappers() async throws {
        for body in [
            #"{"shipments":[{"barcode":"111"}]}"#,
            #"{"data":{"items":[{"barcode":"111"}]}}"#,
            #"[{"barcode":"111"}]"#,
        ] {
            let transport = FakeTransport()
            transport.on("GET", Self.shipmentsPath, body: body)
            let parcels = try await provider.fetchParcels(makeContext(transport, secrets: Self.secrets(appToken: "cached-token")))
            #expect(parcels.map(\.id) == ["orlen:111"])
        }
    }
}
