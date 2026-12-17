import Foundation
import Testing
@testable import ParcelKit

@Suite struct DPDProviderTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private static let tokenPath = "/auth/realms/DPD/protocol/openid-connect/token"
    private static let packagesPath = "/mdupackageservices/api/v1/packages"

    private let provider = DPDProvider()

    private static func secrets(access: String = "access-1", refresh: String? = "refresh-1",
                                expiresIn: TimeInterval = 200) -> AccountSecrets {
        AccountSecrets(accessToken: access, refreshToken: refresh, expiresAt: now.addingTimeInterval(expiresIn))
    }

    private static func tokenResponse(access: String, refresh: String) -> String {
        #"{"access_token":"\#(access)","refresh_token":"\#(refresh)","expires_in":300,"refresh_expires_in":2592000}"#
    }

    /// Chwila w czasie polskim (zimą UTC+1).
    private static func warsawWinter(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        let days = TolerantDate.daysFromCivil(year: year, month: month, day: day)
        return Date(timeIntervalSince1970: Double(days * 86_400 + (hour - 1) * 3600 + minute * 60))
    }

    // MARK: Logowanie

    @Test func requestCodeSendsBodylessPutForNormalizedPhone() async throws {
        let transport = FakeTransport()
        transport.on("PUT", "/api/phone-verifications/", status: 204)
        let context = makeContext(transport, login: "+48 600-100-200")

        try await provider.requestCode(context)

        #expect(transport.requests.count == 1)
        let request = try #require(transport.requests.first)
        #expect(request.method == "PUT")
        #expect(request.url.absoluteString == "https://dpdsso.dpd.com.pl/api/phone-verifications/600100200")
        #expect(request.body == nil)
        #expect(request.headers["Accept"] == "application/json")
        #expect(request.headers["User-Agent"] == "DPD Mobile")
        #expect(request.headers["Authorization"] == nil)
    }

    @Test func requestCodeRejectsBadPhoneAndReportsRefusals() async throws {
        let transport = FakeTransport()
        let invalid = await #expect(throws: CarrierError.self) {
            try await provider.requestCode(makeContext(transport, login: "12345"))
        }
        guard case .loginRejected = invalid else {
            Issue.record("oczekiwano loginRejected, jest \(String(describing: invalid))")
            return
        }
        #expect(transport.requests.isEmpty)

        transport.on("PUT", "/api/phone-verifications/", status: 429)
        await #expect(throws: CarrierError.rateLimited) {
            try await provider.requestCode(makeContext(transport))
        }
    }

    @Test func confirmCodeRegistersExchangesAndStoresTokens() async throws {
        let transport = FakeTransport()
        transport.on("POST", "/api/users", body: #"{"code":"authorization-code-1"}"#)
        transport.on("POST", Self.tokenPath, body: #"{"access_token":"access-1","refresh_token":"refresh-1"}"#)
        let context = makeContext(transport)

        try await provider.confirmCode(" 123456 ", context)

        try #require(transport.requests.count == 2)
        let registration = transport.requests[0]
        #expect(registration.method == "POST")
        #expect(registration.url.absoluteString == "https://dpdsso.dpd.com.pl/api/users"
            + "?redirect_uri=https%3A%2F%2Fdpdsso.dpd.com.pl%2Flanding-page%3FmessageType%3DactiveAccount&client_id=DPDClientMDU")
        #expect(registration.headers["Content-Type"] == "application/json")
        #expect(registration.headers["Accept"] == "application/json")
        #expect(registration.headers["User-Agent"] == "DPD Mobile")
        #expect(registration.bodyJSON == [
            "emailRegistration": nil,
            "phoneRegistration": ["phone": "600100200", "code": "123456"],
            "type": "PhoneBasedUserRegistrationModel",
        ])
        // `null` musi być w treści dosłownie — serwer oczekuje pełnego modelu rejestracji.
        #expect(registration.bodyText.contains(#""emailRegistration":null"#))

        let exchange = transport.requests[1]
        #expect(exchange.method == "POST")
        #expect(exchange.url.absoluteString == "https://dpdsso.dpd.com.pl/auth/realms/DPD/protocol/openid-connect/token")
        #expect(exchange.headers["Content-Type"] == "application/x-www-form-urlencoded")
        #expect(exchange.formFields == [
            "code": "authorization-code-1",
            "grant_type": "authorization_code",
            "client_id": "DPDClientMDU",
        ])

        let secrets = await context.secrets.value
        #expect(secrets.accessToken == "access-1")
        #expect(secrets.refreshToken == "refresh-1")
        // Bez `expires_in` w odpowiedzi token żyje domyślne 300 s.
        #expect(secrets.expiresAt == Self.now.addingTimeInterval(300))
    }

    @Test func wrongSMSCodeIsRejectedBeforeTokenExchange() async throws {
        let transport = FakeTransport()
        transport.on("POST", "/api/users", status: 400, body: #"{"message":"Invalid verification code"}"#)
        let context = makeContext(transport)

        let error = await #expect(throws: CarrierError.self) {
            try await provider.confirmCode("000000", context)
        }

        #expect(error == .loginRejected("Niepoprawny kod SMS"))
        #expect(transport.requests(containing: Self.tokenPath).isEmpty)
        #expect(await context.secrets.value.accessToken == nil)
    }

    @Test func registrationWithoutCodeIsUnexpected() async throws {
        let transport = FakeTransport()
        transport.on("POST", "/api/users", body: #"{"status":"ok"}"#)

        let error = await #expect(throws: CarrierError.self) {
            try await provider.confirmCode("123456", makeContext(transport))
        }

        guard case .unexpectedResponse = error else {
            Issue.record("oczekiwano unexpectedResponse, jest \(String(describing: error))")
            return
        }
        #expect(transport.requests.count == 1)
    }

    // MARK: Odświeżanie tokenu

    @Test func refreshesSixtySecondsBeforeExpiryWithBareForm() async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.tokenPath, body: Self.tokenResponse(access: "access-2", refresh: "refresh-2"))
        transport.on("POST", Self.packagesPath, body: "[]")
        let context = makeContext(transport, secrets: Self.secrets(expiresIn: 60))

        _ = try await provider.fetchParcels(context)

        try #require(transport.requests.map(\.url.path) == [Self.tokenPath, Self.packagesPath])
        let refresh = transport.requests[0]
        #expect(refresh.method == "POST")
        #expect(refresh.url.absoluteString == "https://dpdsso.dpd.com.pl/auth/realms/DPD/protocol/openid-connect/token")
        #expect(refresh.formFields == ["refresh_token": "refresh-1", "grant_type": "refresh_token", "client_id": "DPDClientMDU"])
        // Żadnych własnych nagłówków poza typem treści formularza.
        #expect(refresh.headers.entries.map(\.name) == ["Content-Type"])
        #expect(refresh.headers["Content-Type"] == "application/x-www-form-urlencoded")
        #expect(transport.requests[1].headers["Authorization"] == "Bearer access-2")

        let secrets = await context.secrets.value
        #expect(secrets.accessToken == "access-2")
        #expect(secrets.refreshToken == "refresh-2")
        #expect(secrets.expiresAt == Self.now.addingTimeInterval(300))
        #expect(secrets.refreshExpiresAt == Self.now.addingTimeInterval(2_592_000))
    }

    @Test func doesNotRefreshWhenTokenIsFresh() async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.packagesPath, body: "[]")
        let context = makeContext(transport, secrets: Self.secrets(expiresIn: 61))

        _ = try await provider.fetchParcels(context)

        #expect(transport.requests.map(\.url.path) == [Self.packagesPath])
        #expect(await context.secrets.value.refreshToken == "refresh-1")
    }

    @Test func unauthorizedListTriggersOneRefreshAndOneRetry() async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.tokenPath, body: Self.tokenResponse(access: "access-2", refresh: "refresh-2"))
        transport.add { request in
            guard request.url.path == Self.packagesPath else { return nil }
            guard request.headers["Authorization"] == "Bearer access-2" else {
                return HTTPResponse(status: 401, url: request.url)
            }
            return HTTPResponse(status: 200, url: request.url, body: Data(#"[{"waybill":"111"}]"#.utf8))
        }
        transport.on("GET", Self.packagesPath + "/111", body: #"{"waybill":"111","main_status":{"status":"SENT"}}"#)
        let context = makeContext(transport, secrets: Self.secrets())

        let parcels = try await provider.fetchParcels(context)

        #expect(parcels.map(\.status) == [.inTransit])
        #expect(transport.requests.map(\.url.path) == [Self.packagesPath, Self.tokenPath, Self.packagesPath, Self.packagesPath + "/111"])
        #expect(transport.requests.last?.headers["Authorization"] == "Bearer access-2")
        #expect(await context.secrets.value.refreshToken == "refresh-2")
    }

    @Test(arguments: [false, true])
    func doesNotRepeatRejectedTokenOrRefreshTwice(proactive: Bool) async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.packagesPath, status: 401)
        transport.on("POST", Self.tokenPath, body: Self.tokenResponse(access: "access-1", refresh: "refresh-2"))
        let context = makeContext(transport, secrets: Self.secrets(expiresIn: proactive ? 1 : 200))
        let error = await #expect(throws: CarrierError.self) { try await provider.fetchSentParcels(context) }
        #expect(error?.requiresLogin == true)
        #expect(transport.requests(containing: Self.tokenPath).count == 1)
        #expect(transport.requests(containing: Self.packagesPath).count == 1)
    }

    @Test(arguments: [400, 401, 403, 503])
    func ambiguousRefreshFailureKeepsTheSessionAndRedactsTheBody(status: Int) async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.tokenPath, status: status, body: #"{"error":"temporarily_unavailable","message":"private"}"#)
        let context = makeContext(transport, secrets: Self.secrets(expiresIn: 10))
        let failure = await #expect(throws: HTTPError.self) {
            try await provider.fetchParcels(context)
        }
        #expect(failure?.statusCode == status)
        #expect(failure?.description.contains("private") == false)
        #expect(await context.secrets.value.refreshToken == "refresh-1")
        #expect(transport.requests.count == 1)
    }

    @Test func revokedRefreshTokenStillRequiresLogin() async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.tokenPath, status: 401, body: #"{"error":"invalid_token"}"#)
        let context = makeContext(transport, secrets: Self.secrets(expiresIn: 10))
        let failure = await #expect(throws: CarrierError.self) {
            try await provider.fetchParcels(context)
        }
        #expect(failure?.requiresLogin == true)
        #expect(transport.requests.count == 1)
    }

    @Test func rejectedRefreshOrPersistentUnauthorizedNeedsLogin() async throws {
        let rejected = FakeTransport()
        rejected.on("POST", Self.tokenPath, status: 400, body: #"{"error":"invalid_grant"}"#)
        let refreshError = await #expect(throws: CarrierError.self) {
            try await provider.fetchParcels(makeContext(rejected, secrets: Self.secrets(expiresIn: 10)))
        }
        #expect(refreshError?.requiresLogin == true)
        #expect(rejected.requests(containing: Self.packagesPath).isEmpty)

        let unauthorized = FakeTransport()
        unauthorized.on("POST", Self.tokenPath, body: Self.tokenResponse(access: "access-2", refresh: "refresh-2"))
        unauthorized.on("POST", Self.packagesPath, status: 401)
        let listError = await #expect(throws: CarrierError.self) {
            try await provider.fetchParcels(makeContext(unauthorized, secrets: Self.secrets()))
        }
        #expect(listError?.requiresLogin == true)
        #expect(unauthorized.requests.map(\.url.path) == [Self.packagesPath, Self.tokenPath, Self.packagesPath])

        let loggedOut = FakeTransport()
        let missingError = await #expect(throws: CarrierError.self) {
            try await provider.fetchParcels(makeContext(loggedOut))
        }
        #expect(missingError?.requiresLogin == true)
        #expect(loggedOut.requests.isEmpty)
    }

    // MARK: Lista i szczegóły

    private static let listFixture = #"""
    [
      {
        "waybill": "1000123456789U",
        "display_waybill": "AD0001234567PL",
        "main_status": {"status": "IN_TRANSPORT"},
        "sender": {"name": "Sklep ABC"}
      },
      {
        "waybill": "2000987654321X",
        "display_waybill": "",
        "main_status": {"status": "HANDED_OVER_FOR_DELIVERY"},
        "sender": {"name": "Hurtownia XYZ"}
      }
    ]
    """#

    private static let detailFixture = #"""
    {
      "waybill": "1000123456789U",
      "display_waybill": null,
      "main_status": {"status": "READY_TO_PICK_UP_SP", "date": "2026-12-07T09:30:00+01:00"},
      "sender": {"name": "Sklep ABC Sp. z o.o."},
      "delivery": {
        "point": {
          "name": "DPD Pickup Station PL12345",
          "address": {"address": "Kwiatowa 12", "postal_code": "30-001", "city": "Kraków"},
          "pudo_type_group": "SP",
          "latitude": 50.0647,
          "longitude": 19.945
        },
        "pick_up_pin": "482913",
        "courier_name": "Jan K.",
        "courier_phone": "500600700",
        "planned_delivery_date": "2026-12-07"
      },
      "statuses": [
        {"status": "READY_TO_PICK_UP_SP", "date": "2026-12-07T09:30:00+01:00"},
        {"status": "HANDED_OVER_FOR_DELIVERY_SP", "date": "2026-12-07T06:10:00+01:00"},
        {"status": "IN_TRANSPORT", "date": "2026-12-06T22:00:00+01:00"},
        {"status": "CUSTOMS_CHECK", "date": "2026-12-06T08:00:00+01:00"},
        {"status": "READY_TO_SEND", "date": "2026-12-05T12:00:00+01:00"}
      ]
    }
    """#

    @Test func listRequestCarriesBodyAndMobileHeaders() async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.packagesPath, body: "[]")
        let context = makeContext(transport, secrets: Self.secrets())

        let parcels = try await provider.fetchParcels(context)

        #expect(parcels.isEmpty)
        #expect(transport.requests.count == 1)
        let request = try #require(transport.requests.first)
        #expect(request.method == "POST")
        #expect(request.url.absoluteString == "https://mobapp.dpd.com.pl/mdupackageservices/api/v1/packages?userContext=RECEIVER")
        #expect(request.bodyText == #"{"alias":null,"sent":null}"#)
        #expect(request.headers["Content-Type"] == "application/json")
        #expect(request.headers["Accept"] == "application/json")
        #expect(request.headers["User-Agent"] == "DPD Mobile")
        #expect(request.headers["Authorization"] == "Bearer access-1")
        #expect(request.headers["X-Mobile-Platform"] == "android")
        #expect(request.headers["X-Mobile-Version"] == "2.10.2")
    }

    @Test func mergesDetailOverListItemAndSurvivesFailingDetail() async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.packagesPath, body: Self.listFixture)
        transport.on("GET", Self.packagesPath + "/1000123456789U", body: Self.detailFixture)
        transport.on("GET", Self.packagesPath + "/2000987654321X", status: 500, body: "Internal Server Error")
        let context = makeContext(transport, secrets: Self.secrets())

        let parcels = try await provider.fetchParcels(context)

        try #require(parcels.count == 2)
        let details = transport.requests(containing: Self.packagesPath + "/")
        #expect(Set(details.map(\.url.absoluteString)) == [
            "https://mobapp.dpd.com.pl/mdupackageservices/api/v1/packages/1000123456789U",
            "https://mobapp.dpd.com.pl/mdupackageservices/api/v1/packages/2000987654321X",
        ])
        for detail in details {
            #expect(detail.method == "GET")
            #expect(detail.headers["Authorization"] == "Bearer access-1")
            #expect(detail.headers["X-Mobile-Platform"] == "android")
            #expect(detail.headers["X-Mobile-Version"] == "2.10.2")
            #expect(detail.headers["User-Agent"] == "DPD Mobile")
        }

        let merged = parcels[0]
        #expect(merged.id == "dpd:1000123456789U")
        // `null` w szczegółach nie kasuje numeru do wyświetlenia z listy.
        #expect(merged.trackingNumber == "AD0001234567PL")
        #expect(merged.status == .readyForPickup)
        #expect(merged.rawStatus == "READY_TO_PICK_UP_SP")
        #expect(merged.statusText == "Gotowa do odbioru w automacie")
        #expect(merged.sender == "Sklep ABC Sp. z o.o.")
        #expect(merged.pickupCode == "482913")
        #expect(merged.courierName == "Jan K.")
        #expect(merged.courierPhone == "500600700")
        #expect(merged.etaFrom == Self.warsawWinter(2026, 12, 7))
        #expect(merged.deliveryMethod == .locker)
        #expect(merged.destinationPlace == "Kraków")
        #expect(merged.pickupPoint == PickupPoint(
            name: "DPD Pickup Station PL12345", street: "Kwiatowa 12", postalCode: "30-001", city: "Kraków",
            location: GeoPoint(latitude: 50.0647, longitude: 19.945)
        ))
        #expect(merged.events == [
            TrackingEvent(date: Self.warsawWinter(2026, 12, 7, 9, 30), code: "READY_TO_PICK_UP_SP",
                          title: "Gotowa do odbioru w automacie", status: .readyForPickup),
            TrackingEvent(date: Self.warsawWinter(2026, 12, 7, 6, 10), code: "HANDED_OVER_FOR_DELIVERY_SP",
                          title: "W drodze do automatu", status: .outForDelivery),
            TrackingEvent(date: Self.warsawWinter(2026, 12, 6, 22, 0), code: "IN_TRANSPORT", title: "W drodze", status: .inTransit),
            TrackingEvent(date: Self.warsawWinter(2026, 12, 6, 8, 0), code: "CUSTOMS_CHECK", title: "CUSTOMS_CHECK", status: .unknown),
            TrackingEvent(date: Self.warsawWinter(2026, 12, 5, 12, 0), code: "READY_TO_SEND", title: "Gotowa do wysłania",
                          status: .created),
        ])
        #expect(merged.statusChangedAt == Self.warsawWinter(2026, 12, 7, 9, 30))

        let listOnly = parcels[1]
        #expect(listOnly.id == "dpd:2000987654321X")
        #expect(listOnly.trackingNumber == "2000987654321X")
        #expect(listOnly.status == .outForDelivery)
        #expect(listOnly.statusText == "Wydana do doręczenia")
        #expect(listOnly.sender == "Hurtownia XYZ")
        #expect(listOnly.pickupPoint == nil)
        #expect(listOnly.deliveryMethod == nil)
        #expect(listOnly.events.isEmpty)
    }

    @Test(arguments: ["packages", "parcelList", "shipments"])
    func acceptsListWrappedInObject(key: String) async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.packagesPath, body: #"{"\#(key)":[{"waybill":"111"},{"display_waybill":"bez numeru"}]}"#)
        let context = makeContext(transport, secrets: Self.secrets())

        let parcels = try await provider.fetchParcels(context)

        #expect(parcels.map(\.id) == ["dpd:111"])
        #expect(transport.requests(containing: Self.packagesPath + "/").count == 1)
    }

    @Test(arguments: [
        #"{"package":{"waybill":"111","main_status":{"status":"DELIVERED"}}}"#,
        #"{"data":[{"waybill":"999","main_status":{"status":"SENT"}},{"waybill":"111","main_status":{"status":"DELIVERED"}}]}"#,
        #"[{"waybill":"999","main_status":{"status":"SENT"}},{"waybill":"111","main_status":{"status":"DELIVERED"}}]"#,
    ])
    func findsParcelInsideWrappedDetail(detail: String) async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.packagesPath, body: #"[{"waybill":"111","main_status":{"status":"SENT"}}]"#)
        transport.on("GET", Self.packagesPath + "/111", body: detail)

        let parcels = try await provider.fetchParcels(makeContext(transport, secrets: Self.secrets()))

        #expect(parcels.map(\.id) == ["dpd:111"])
        #expect(parcels.map(\.status) == [.delivered])
    }

    @Test func detailListWithoutMatchingWaybillIsIgnored() async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.packagesPath, body: #"[{"waybill":"111","main_status":{"status":"SENT"}}]"#)
        transport.on("GET", Self.packagesPath + "/111", body: #"[{"waybill":"999","main_status":{"status":"DELIVERED"}}]"#)

        let parcels = try await provider.fetchParcels(makeContext(transport, secrets: Self.secrets()))

        #expect(parcels.map(\.status) == [.inTransit])
    }

    @Test func fetchesDetailsForEveryParcel() async throws {
        let transport = FakeTransport()
        let waybills = (1...12).map { "W\($0)" }
        let list = JSONValue.array(waybills.map { ["waybill": .string($0)] })
        transport.add { request in
            guard request.method == "GET", request.url.path.hasPrefix(Self.packagesPath + "/") else { return nil }
            let body = #"{"main_status":{"status":"DELIVERED"}}"#
            return HTTPResponse(status: 200, url: request.url, body: Data(body.utf8))
        }
        transport.on("POST", Self.packagesPath, body: list.serializedString)
        let context = makeContext(transport, secrets: Self.secrets())

        let parcels = try await provider.fetchParcels(context)

        #expect(parcels.map(\.trackingNumber) == waybills)
        #expect(parcels.allSatisfy { $0.status == .delivered })
        #expect(transport.requests(containing: Self.packagesPath + "/").count == 12)
    }

    @Test func detailRateLimitStopsSchedulingSubsequentRequests() async throws {
        let transport = FakeTransport()
        let list = JSONValue.array((1...20).map { ["waybill": .string("W\($0)")] })
        transport.on("POST", Self.packagesPath, body: list.serializedString)
        transport.on("GET", Self.packagesPath + "/", status: 429)
        let context = makeContext(transport, secrets: Self.secrets())

        await #expect(throws: CarrierError.rateLimited) { try await provider.fetchSentParcels(context) }
        let count = transport.requests(containing: Self.packagesPath + "/").count
        #expect(count > 0 && count <= DPDProvider.detailConcurrency)
        #expect(transport.requests(containing: Self.tokenPath).isEmpty)
    }

    @Test func remembersOnlyConfirmedMissingDetailsOfFinishedPackages() async throws {
        let transport = FakeTransport()
        let missing = #"{"errors":[{"code":"NOT_FOUND","subcode":"PACKAGE_NOT_FOUND"}]}"#
        let rows = #"[{"waybill":"W1","status":"DELIVERED"},{"waybill":"W2","status":"SENT"},{"waybill":"W3","status":"DELIVERED"}]"#
        transport.on("POST", Self.packagesPath, body: rows)
        transport.on("GET", Self.packagesPath + "/", status: 404, body: missing)
        transport.on("GET", Self.packagesPath + "/W3", status: 404, body: "Not Found")
        let context = makeContext(transport, secrets: Self.secrets())
        let first = try await provider.fetchParcels(context)
        #expect(first.map(\.status) == [.delivered, .inTransit, .delivered])
        let previous = Dictionary(uniqueKeysWithValues: first.map { ($0.id, $0) })
        let resumed = ProviderContext(http: context.http, secrets: context.secrets, login: context.login,
                                      previousParcels: previous, now: context.now)
        let next = try await provider.fetchParcels(resumed)
        #expect(next == first)
        #expect(transport.requests(containing: "/W1").count == 1)
        #expect(transport.requests(containing: "/W2").count == 2)
        #expect(transport.requests(containing: "/W3").count == 2)

        transport.on("POST", Self.packagesPath, body: #"[{"waybill":"W1","status":"DELIVERED","revision":2}]"#)
        _ = try await provider.fetchParcels(resumed)
        #expect(transport.requests(containing: "/W1").count == 2)
    }

    @Test func rateLimitAndServerErrorsAreReported() async throws {
        let limited = FakeTransport()
        limited.on("POST", Self.packagesPath, status: 429)
        await #expect(throws: CarrierError.rateLimited) {
            try await provider.fetchParcels(makeContext(limited, secrets: Self.secrets()))
        }

        let broken = FakeTransport()
        broken.on("POST", Self.packagesPath, status: 502, body: "Bad Gateway")
        await #expect(throws: HTTPError.status(502, prefix: "Bad Gateway")) {
            try await provider.fetchParcels(makeContext(broken, secrets: Self.secrets()))
        }
    }

    // MARK: Mapowanie

    @Test func depositAtPudoIsDispatchAndNotAProblemOrDeliveryToAPoint() throws {
        let parcel = try #require(DPDProvider.sentParcel(from: [
            "waybill": "DPD1",
            "main_status": ["status": "HANDED_OVER_TO_PUDO"],
            "delivery": [:],
            "statuses": [
                ["status": "READY_TO_SEND", "date": "2026-12-13T21:13:00+01:00"],
                ["status": "HANDED_OVER_TO_PUDO", "date": "2026-12-14T13:20:00+01:00"],
            ],
        ]))
        #expect(parcel.status == .inTransit)
        #expect(parcel.statusText == "Nadana w punkcie")
        #expect(parcel.deliveryMethod == .door)
        #expect(parcel.shippedAt == Self.warsawWinter(2026, 12, 14, 13, 20))
        let first = try #require(parcel.events.first)
        #expect(first.status == .inTransit)
        #expect(first.title == "Nadana w punkcie")
        #expect(DispatchScan.classify(first, carrier: .dpd) == .deposited)
        #expect(StatusNormalizer.normalize("HANDED_OVER_FOR_DELIVERY_PUDO", carrier: .dpd) == .outForDelivery)
        #expect(StatusNormalizer.normalize("READY_TO_PICK_UP_PUDO", carrier: .dpd) == .readyForPickup)
    }

    @Test func cachedHistoryIsRepairedWithoutReopeningADeliveredParcel() {
        var old = Parcel(carrier: .dpd, trackingNumber: "DPD1", status: .delivered)
        let code = "HANDED_OVER_TO_PUDO"
        old.rawStatus = "DELIVERED"
        old.events = [TrackingEvent(code: code, title: code, status: .unknown)]
        old.pickupPoint = PickupPoint(name: "Miko?aj Nowak", street: "Kwiatowa 1,,, ", postalCode: "80180", city: "Gda?sk")
        old.destinationPlace = "Gda?sk"
        DPDProvider.normalizeStoredParcel(&old)
        #expect(old.status == .delivered)
        #expect(old.events.first?.title == "Nadana w punkcie")
        #expect(old.events.first?.status == .inTransit)
        #expect(old.pickupPoint?.name == nil)
        #expect(old.pickupPoint?.addressLine == "Kwiatowa 1, 80-180 Gdańsk")
        #expect(old.destinationPlace == "Gdańsk")
        let copy = old
        DPDProvider.normalizeStoredParcel(&old)
        #expect(old == copy)
    }

    @Test func recipientAddressIsNotAPickupShop() throws {
        let parcel = try #require(DPDProvider.parcel(from: [
            "waybill": "DPD1", "status": "IN_TRANSPORT",
            "receiver": ["name": "Miko?aj Nowak"], "receiver_name": "Mikołaj Nowak",
            "delivery": ["courier_phone": ["prefix": "+48", "value": "501502503"], "point": [
                "name": "Miko?aj Nowak",
                "address": ["address": "Kwiatowa 1,", "postal_code": "80180", "city": "Gda?sk"],
                "latitude": 54.34, "longitude": 18.63,
            ]],
        ]))
        #expect(parcel.recipient == "Mikołaj Nowak")
        #expect(parcel.deliveryMethod == .door)
        #expect(parcel.pickupPoint == nil)
        #expect(parcel.destinationPlace == "Gdańsk")
        #expect(parcel.courierPhone == "501502503")
        #expect(parcel.allowsCourierDetails)
    }

    @Test func pickupWithoutPrivateNameKeepsPointAddressAndCode() throws {
        let parcel = try #require(DPDProvider.parcel(from: [
            "waybill": "DPD1", "status": "READY_TO_PICK_UP_PUDO",
            "receiver": ["name": "Łukasz Nowak"],
            "delivery": ["pick_up_pin": "0102", "point": [
                "name": "?ukasz Nowak", "pudo_type_group": "PUDO",
                "address": ["address": "D&#322;uga 3, , ", "postal_code": "80180", "city": "Gda?sk"],
            ]],
        ]))
        #expect(parcel.deliveryMethod == .pickupPoint)
        #expect(parcel.pickupPoint?.name == nil)
        #expect(parcel.pickupPoint?.addressLine == "Długa 3, 80-180 Gdańsk")
        #expect(parcel.pickupCode == "0102")
    }

    @Test func damagedDetailFallsBackOnlyToMatchingTextFromSameListItem() async throws {
        let transport = FakeTransport()
        transport.on("POST", Self.packagesPath, body: #"""
        [{"waybill":"DPD1","receiver":{"name":"Mikołaj Nowak"},"sender":{"name":"Firma B"},
          "delivery":{"point":{"name":"Żabka","address":{"address":"Łąkowa 1"}}}}]
        """#)
        transport.on("GET", Self.packagesPath + "/DPD1", body: #"""
        {"waybill":"DPD1","receiver":{"name":"Miko?aj Nowak"},"sender":{"name":"Sklep ?ód?"},"delivery":{
            "point":{"name":"?abka","address":{"address":"??kowa 1","city":"Gda?sk"},"latitude":50.06,"longitude":19.94}
        }}
        """#)
        let parcels = try await provider.fetchParcels(makeContext(transport, secrets: Self.secrets()))
        let parcel = try #require(parcels.first)
        #expect(parcel.recipient == "Mikołaj Nowak")
        #expect(parcel.sender == nil)
        #expect(parcel.pickupPoint?.name == "Żabka")
        #expect(parcel.pickupPoint?.street == "Łąkowa 1")
        #expect(parcel.pickupPoint?.city != "Gdańsk")
        #expect(transport.requests.count == 2)
    }

    @Test func mapsAlternativeFieldLocations() throws {
        let parcel = try #require(DPDProvider.parcel(from: [
            "waybill": "3000111222333A",
            "main_status": ["status": "READY_TO_PICK_UP_PUDO"],
            "pick_up_pin": "7788",
            "planned_delivery_date": "2026-12-09T00:00:00+01:00",
            "delivery_point": [
                "name": "Kiosk przy rynku",
                "address": ["address": "Rynek 1", "postal_code": "31-042", "city": "Kraków"],
                "pudo_type_group": "PUDO",
                "latitude": 0,
                "longitude": 0,
            ],
        ]))

        #expect(parcel.status == .readyForPickup)
        #expect(parcel.pickupCode == "7788")
        #expect(parcel.etaFrom == Self.warsawWinter(2026, 12, 9))
        #expect(parcel.deliveryMethod == .pickupPoint)
        #expect(parcel.pickupPoint?.name == "Kiosk przy rynku")
        #expect(parcel.pickupPoint?.street == "Rynek 1")
        // Współrzędne 0,0 to brak danych, nie punkt na mapie.
        #expect(parcel.pickupPoint?.location == nil)
    }

    @Test func courierDeliveryIsDoorAndMissingWaybillIsSkipped() throws {
        let courier = try #require(DPDProvider.parcel(from: [
            "waybill": "4000111222333B",
            "main_status": ["status": "HANDED_OVER_FOR_DELIVERY"],
            "delivery": ["courier_name": "Anna N.", "courier_phone": "501502503", "pick_up_pin": "1234"],
        ]))
        #expect(courier.deliveryMethod == .door)
        #expect(courier.courierName == "Anna N.")
        #expect(courier.pickupCode == "1234")
        #expect(courier.pickupPoint == nil)

        #expect(DPDProvider.parcel(from: ["display_waybill": "1000 2000"]) == nil)
    }
}
