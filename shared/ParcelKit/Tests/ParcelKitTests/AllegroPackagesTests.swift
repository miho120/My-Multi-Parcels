import Foundation
import Testing
@testable import ParcelKit

@Suite struct AllegroPackagesTests {
    private let provider = AllegroProvider()
    private let packagesURL = "https://edge.allegro.pl/packages"
    private let list = "/myorder-api/myorders?"
    private let missing = #"{"viewMode":"REGISTERED","total":1,"offset":0}"#
    private let empty = #"{"viewMode":"REGISTERED","total":0,"offset":0,"orderGroups":null}"#

    private func context(_ http: FakeTransport, old: [String: Parcel] = [:]) -> ProviderContext {
        ProviderContext(http: HTTPSession(transport: http),
                        secrets: SecretsBox(AccountSecrets(cookies: ["QXLSESSID": "test"])),
                        login: "test", previousParcels: old)
    }

    @Test func activeShipmentsRecoverARegisteredPageWithNoOrderGroups() async throws {
        let http = FakeTransport()
        http.on("GET", list, body: empty)
        http.on("GET", packagesURL, body: """
          {"packages":[
            {"order":{"id":"ignored"},"delivery":{"waybill":"   "}},
            {"delivery":{"waybill":false}},
            {"delivery":{"carrierId":"GLS","waybill":"GL123","status":"IN_TRANSIT"}},
            {"delivery":{"carrierId":"GLS","waybill":"gl123","status":"IN_TRANSIT"}},
            {"content":{"description":"Książka"},"delivery":{"carrierId":"ALLEGRO","waybill":"AD123",
              "status":"AVAILABLE_FOR_PICKUP","pickup":{"validTo":"2026-12-20T12:00:00Z"}}}
          ]}
          """)
        let page = try await provider.fetchOrderPage(context(http))
        #expect(page.isPartial)
        #expect(page.parcels.map(\.id) == ["gls:GL123", "allegro:AD123"])
        #expect(page.parcels.map(\.status) == [.inTransit, .readyForPickup])
        let ready = try #require(page.parcels.last)
        #expect(ready.pickupDeadline != nil)
        #expect(ready.carrierTitle == "Książka")
        #expect(http.requests.count == 2)
        let request = try #require(http.requests.last)
        #expect(request.headers["Accept"] == "application/vnd.allegro.internal.v1+json")
        #expect(request.headers["Cookie"] == "QXLSESSID=test")
    }

    @Test func onlyConfirmedZeroWithNoShipmentsCanReturnAnEmptyPartialPage() async throws {
        let http = FakeTransport()
        http.on("GET", packagesURL, body: #"{"packages":[]}"#)
        for body in [empty, #"{"total":0,"offset":0}"#] {
            http.on("GET", list, body: body)
            let page = try await provider.fetchOrderPage(context(http))
            #expect(page.parcels.isEmpty && page.isPartial)
        }
        for body in [missing, "{}", #"{"total":0}"#, #"{"orderGroups":[],"total":1}"#,
                     #"{"total":0,"viewMode":"REGISTERED","offset":25}"#] {
            http.on("GET", list, body: body)
            await #expect(throws: CarrierError.self) { try await provider.fetchOrderPage(context(http)) }
        }
    }

    @Test func anonymousHTTP200IsAnExpiredSessionEvenWithAnEmptyArray() async {
        for body in [#"{"viewMode":"ANONYMOUS","orderGroups":[]}"#, #"{"viewMode":"ANONYMOUS"}"#] {
            let http = FakeTransport()
            http.on("GET", list, body: body)
            await #expect(throws: CarrierError.needsLogin("Sesja Allegro wygasła — zaloguj się ponownie")) {
                try await provider.fetchOrderPage(context(http))
            }
            #expect(http.requests.count == 1)
        }
    }

    @Test func secondaryRequestCannotLogOutAnExplicitlyRegisteredAccountOrFollowRedirects() async {
        for code in [401, 302] {
            let http = FakeTransport()
            http.on("GET", list, body: missing)
            http.on("GET", packagesURL, status: code, headers: ["Location": "https://example.org/"])
            do {
                _ = try await provider.fetchOrderPage(context(http))
                Issue.record("Expected an unavailable shipment list")
            } catch {
                #expect((error as? CarrierError)?.requiresLogin == false)
            }
            #expect(http.requests.count == 2)
        }
    }

    @Test func ordinaryPagesDoNotPollPackagesOrUseUnrelatedIDs() async throws {
        let http = FakeTransport()
        for body in [#"{"orderGroups":[]}"#, #"{"viewMode":"REGISTERED","orderGroups":[],"total":0}"#] {
            http.on("GET", list, body: body)
            let page = try await provider.fetchOrderPage(context(http))
            #expect(page.parcels.isEmpty && !page.isPartial)
        }
        for body in [#"{"data":{"orderGroups":[{"myorders":[{"id":"O1"}]}]}}"#,
                     #"{"orders":[{"id":"wrong"},{"id":"O1","delivery":{"status":"SENT"}}]}"#] {
            http.on("GET", list, body: body)
            let page = try await provider.fetchOrderPage(context(http))
            #expect(page.parcels.map(\.id) == ["allegro:order-O1"])
        }
        #expect(http.requests(containing: packagesURL).isEmpty)
        #expect(http.requests(containing: "/myorders/wrong").isEmpty)
    }

    @Test func partialShipmentsKeepCodesAndDoNotReopenDeliveredParcels() async throws {
        let http = FakeTransport()
        http.on("GET", list, body: missing)
        http.on("GET", packagesURL, body: """
        {"packages":[{"delivery":{"carrierId":"ALLEGRO","waybill":"AD1","status":"AVAILABLE_FOR_PICKUP"}},
                     {"delivery":{"carrierId":"GLS","waybill":"GL1","status":"IN_TRANSIT"}}]}
        """)
        var ready = Parcel(carrier: .allegro, trackingNumber: "AD1", status: .readyForPickup)
        ready.pickupCode = "000000"
        let done = Parcel(carrier: .gls, trackingNumber: "GL1", status: .delivered)
        let page = try await provider.fetchOrderPage(context(http, old: [ready.id: ready, done.id: done]))
        #expect(page.parcels.first?.pickupCode == ready.pickupCode)
        #expect(page.parcels.last == done)
    }

    @Test func malformedDataDoesNotLeakAndRateLimitingStopsRequests() async {
        let http = FakeTransport()
        http.on("GET", list, body: #"{"viewMode":"secret","total":7,"data":{"personal":"private"},"privateKey":"sensitive"}"#)
        http.on("GET", packagesURL, body: #"{"packages":[{"order":{"id":"sensitive"}}]}"#)
        let expected = CarrierError.unexpectedResponse("lista zamówień Allegro ma nieznany kształt [lists=1, groups=0, items=0] [root=object, view=other, total=positive, data=object, packages=unreadable]")
        await #expect(throws: expected) { try await provider.fetchOrderPage(context(http)) }
        http.on("GET", packagesURL, status: 429)
        await #expect(throws: CarrierError.rateLimited) { try await provider.fetchOrderPage(context(http)) }
        #expect(http.requests.count == 4)
    }
}
