import Foundation
import Testing
@testable import ParcelKit

private let now = Date(timeIntervalSince1970: 1_800_000_000) // 2027-01-15 08:00 UTC
private let ordersPath = "/myorder-api/myorders?filter=all"

/// Odpowiedź listy zamówień w kształcie czytanym przez integrację Home Assistant (dane zmyślone).
private let ordersJSON = """
{"orderGroups": [
  {"groupId": "g1", "myorders": [
    {"id": "aaaa1111-0000-4000-8000-000000000001", "orderDate": "2027-01-14T18:30:00Z",
     "status": {"primary": {"status": "IN_PREPARATION"}, "primaryCustom": {"label": "Sprzedawca pakuje zamówienie"}},
     "seller": {"login": "sklep_audio"},
     "offers": [{"title": "Słuchawki bezprzewodowe", "quantity": 1}],
     "delivery": {"name": "Allegro Paczkomaty InPost", "status": "NEW"}},
    {"id": "bbbb2222-0000-4000-8000-000000000002", "orderDate": "2027-01-12T09:00:00Z",
     "status": {"primary": {"status": "AVAILABLE_FOR_PICKUP"}, "primaryCustom": {"label": "Czeka w paczkomacie"}},
     "seller": {"login": "dom_i_ogrod"},
     "offers": [{"title": "Lampka biurkowa LED"}, {"title": "Żarówka E27"}, {"title": "Przedłużacz 3 m"}],
     "delivery": {"name": "Allegro Paczkomaty InPost", "timestamp": "2027-01-15T06:10:00Z",
       "generalDelivery": {"name": "WAW123M", "address": {"street": "Polna 5", "code": "00-001", "city": "Warszawa"}},
       "waybillsData": {"waybills": [
         {"waybillId": "620000000000000000000011", "carrier": {"id": "INPOST", "name": "InPost",
           "url": "https://inpost.pl/sledzenie-przesylek?number=620000000000000000000011"},
          "pickupCode": {"code": "445566", "qrCode": "P|600100200|445566"}}]}}}
  ]},
  {"groupId": "g2", "myorders": [
    {"id": "cccc3333-0000-4000-8000-000000000003", "orderDate": "2027-01-10T12:00:00Z",
     "status": {"primary": {"status": "DELIVERED"}, "primaryCustom": {"label": "Dostarczone"}},
     "seller": {"login": "meble24"},
     "offers": [{"title": "Regał modułowy"}],
     "delivery": {"name": "Kurier", "timestamp": "2027-01-14T13:00:00Z",
       "waybillsData": {"waybills": [
         {"waybillId": "0000123456789A", "carrier": {"id": "DPD", "name": "DPD"}},
         {"waybillId": "AD00ZX9KQ1", "carrier": {"id": "ALLEGRO", "name": "Allegro One Kurier",
           "url": "https://allegro.pl/kampania/one/kurier/sledzenie-paczki?numer=AD00ZX9KQ1"}}]}}},
    {"id": "dddd4444-0000-4000-8000-000000000004", "orderDate": "2026-10-01T12:00:00Z",
     "status": {"primary": {"status": "DELIVERED"}},
     "seller": {"login": "stary_sklep"}, "offers": [{"title": "Kabel USB-C"}],
     "delivery": {"name": "Kurier", "timestamp": "2026-10-03T10:00:00Z",
       "waybillsData": {"waybills": [{"waybillId": "1Z999AA10123456784", "carrier": {"id": "UPS", "name": "UPS"}}]}}},
    {"id": "eeee5555-0000-4000-8000-000000000005", "hiddenInMyOrders": true,
     "status": {"primary": {"status": "SENT"}}, "delivery": {}},
    {"id": "ffff6666-0000-4000-8000-000000000006", "orderDate": "2027-01-13T08:00:00Z", "cancelled": true,
     "status": {"primary": {"status": "NEW"}, "primaryCustom": {"label": "Anulowane"}},
     "seller": {"login": "sklep_x"}, "offers": [{"title": "Etui"}], "delivery": {"name": "Kurier"}}
  ]}
]}
"""

private let pickupDetailsJSON = """
{"myorders": [{"id": "bbbb2222-0000-4000-8000-000000000002",
  "delivery": {"address": {"firstName": "Jan", "lastName": "Kowalski", "street": "Polna 5", "zipCode": "00-001",
    "city": "Warszawa", "phoneNumber": "+48 600 100 200"}},
  "timelines": [{"waybillId": "620000000000000000000011", "status": "AVAILABLE_FOR_PICKUP", "label": "Gotowa do odbioru",
    "details": [{"type": "TEXT", "value": "Odbierz do niedzieli"}, {"type": "LINK", "value": "https://example.com"}],
    "pickup": {"point": {"name": "WAW123M", "coordinates": {"lat": 52.2297, "lon": 21.0122},
      "openingTimes": [{"value": "24/7"}]}}}]}]}
"""

private let splitDetailsJSON = """
{"myorders": [{"id": "cccc3333-0000-4000-8000-000000000003",
  "delivery": {"address": {"city": "Kraków", "phoneNumber": "512345678"}},
  "timelines": [
    {"waybillId": "0000123456789A", "status": "DELIVERED", "label": "Dostarczona"},
    {"waybillId": "AD00ZX9KQ1", "status": "IN_TRANSIT", "label": "W drodze",
     "details": [{"type": "TEXT", "value": "Przewidywana dostawa: jutro"}]},
    {"waybillId": "PX1234567890", "carrier": {"id": "POCZTEX", "name": "Pocztex"}, "status": "SENT", "label": "Nadana"}]}]}
"""

private func secrets(_ cookie: String = "sess-1") -> AccountSecrets {
    AccountSecrets(cookies: ["QXLSESSID": cookie])
}

private func stubOrders(_ transport: FakeTransport) {
    transport.on("GET", ordersPath, body: ordersJSON)
    transport.on("GET", "/myorder-api/myorders/bbbb2222", body: pickupDetailsJSON)
    transport.on("GET", "/myorder-api/myorders/cccc3333", body: splitDetailsJSON)
    transport.on("GET", "/myorder-api/myorders/aaaa1111", body: #"{"myorders": []}"#)
}

@Suite struct AllegroLoginTests {
    let provider = AllegroProvider()

    @Test func loginPageAndCookie() {
        let request = provider.makeCookieLogin()
        #expect(request.startURL.absoluteString == "https://allegro.pl/logowanie")
        #expect(request.matches(name: "QXLSESSID", domain: ".allegro.pl"))
        #expect(request.matches(name: "QXLSESSID", domain: "allegro.pl"))
        #expect(!request.matches(name: "QXLSESSID", domain: "notallegro.pl"))
        #expect(!request.matches(name: "datadome", domain: ".allegro.pl"))
        #expect(Carrier.allegro.loginMethod == .web)
        #expect(Carrier.allegro.isMarketplace)
        #expect(Carrier.accountCarriers.contains(.allegro))
        #expect(CarrierProviders.provider(for: .allegro) is AllegroProvider)
    }

    @Test func anonymousCookieIsNotALogin() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/users", status: 401, body: #"{"errors":[{"code":"UNAUTHORIZED"}]}"#)
        let context = makeContext(transport, now: now)
        let identity = try await provider.completeCookieLogin(cookie: "anon", context)
        #expect(identity == nil)
        #expect(await context.secrets.value.isEmpty)
    }

    @Test func validCookieIsStoredAndNamed() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/users", body: #"{"accounts": {"allegro": {"login": "jan_kowalski"}}}"#)
        let context = makeContext(transport, now: now)
        let identity = try await provider.completeCookieLogin(cookie: "QXLSESSID=sess-9; Path=/; HttpOnly", context)
        #expect(identity == "jan_kowalski")
        #expect(await context.secrets.value.cookies == ["QXLSESSID": "sess-9"])
        let request = try #require(transport.requests.first)
        #expect(request.url.absoluteString == "https://api.allegro.pl/users")
        #expect(request.headers["Cookie"] == "QXLSESSID=sess-9")
        #expect(request.headers["Accept"] == "application/vnd.allegro.public.v2+json")
        #expect(request.headers["Referer"] == "https://allegro.pl/")
    }

    @Test func generatedLoginGetsPlainName() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/users", body: #"{"accounts": {"allegro": {"login": "Client:12345"}}}"#)
        let identity = try await provider.completeCookieLogin(cookie: "s", makeContext(transport, now: now))
        #expect(identity == "Allegro")
    }

    @Test func emptyCookieAsksNobody() async throws {
        let transport = FakeTransport()
        let identity = try await provider.completeCookieLogin(cookie: "  ", makeContext(transport, now: now))
        #expect(identity == nil)
        #expect(transport.requests.isEmpty)
    }
}

@Suite struct AllegroParcelTests {
    let provider = AllegroProvider()

    @Test func ordersBecomeParcelsOfTheirCarriers() async throws {
        let transport = FakeTransport()
        stubOrders(transport)
        let parcels = try await provider.fetchParcels(makeContext(transport, secrets: secrets(), now: now))
        #expect(parcels.map(\.id) == [
            "allegro:order-AAAA1111000040008000000000000001",
            "inpost:620000000000000000000011",
            "dpd:0000123456789A",
            "allegro:AD00ZX9KQ1",
            "pocztex:PX1234567890",
            "allegro:order-FFFF6666000040008000000000000006",
        ])

        let list = try #require(transport.requests(containing: ordersPath).first)
        #expect(list.url.absoluteString.contains("limit=25&offset=0&sort=orderdate&order=DESC"))
        #expect(list.headers["Cookie"] == "QXLSESSID=sess-1")
        #expect(list.headers["Accept"] == "application/vnd.allegro.public.v3+json")
    }

    @Test func orderBeforeShipping() async throws {
        let transport = FakeTransport()
        stubOrders(transport)
        let parcels = try await provider.fetchParcels(makeContext(transport, secrets: secrets(), now: now))
        let order = try #require(parcels.first)
        #expect(order.carrier == .allegro)
        #expect(order.status == .created)
        #expect(order.rawStatus == "IN_PREPARATION")
        #expect(order.statusText == "Sprzedawca pakuje zamówienie")
        #expect(order.carrierTitle == "Słuchawki bezprzewodowe")
        #expect(order.sender == "sklep_audio")
        #expect(order.shippedAt == nil)
        #expect(order.events.map(\.title) == ["Zamówienie złożone"])
        #expect(order.manageURL?.absoluteString == "https://allegro.pl/moje-allegro/zakupy/kupione")
    }

    @Test func pickupParcelCarriesCodeAndPoint() async throws {
        let transport = FakeTransport()
        stubOrders(transport)
        let parcels = try await provider.fetchParcels(makeContext(transport, secrets: secrets(), now: now))
        let parcel = try #require(parcels.first { $0.carrier == .inpost })
        #expect(parcel.status == .readyForPickup)
        #expect(parcel.statusText == "Gotowa do odbioru")
        #expect(parcel.pickupCode == "445566")
        #expect(parcel.qrCode == "P|600100200|445566")
        #expect(parcel.carrierTitle == "Lampka biurkowa LED (+2)")
        #expect(parcel.sender == "dom_i_ogrod")
        #expect(parcel.recipient == "Jan Kowalski")
        #expect(parcel.recipientPhone == "600100200")
        #expect(parcel.deliveryMethod == .locker)
        #expect(parcel.pickupPoint?.name == "WAW123M")
        #expect(parcel.pickupPoint?.addressLine == "Polna 5, 00-001 Warszawa")
        #expect(parcel.pickupPoint?.location == GeoPoint(latitude: 52.2297, longitude: 21.0122))
        #expect(parcel.pickupPoint?.hint == "24/7")
        #expect(parcel.destinationPlace == "Warszawa")
        #expect(parcel.events.first?.detail == "Odbierz do niedzieli")
        #expect(parcel.manageURL == nil)
        #expect(parcel.shippedAt == nil)
    }

    @Test func splitOrderHasStatusPerParcel() async throws {
        let transport = FakeTransport()
        stubOrders(transport)
        let parcels = try await provider.fetchParcels(makeContext(transport, secrets: secrets(), now: now))
        let dpd = try #require(parcels.first { $0.carrier == .dpd })
        #expect(dpd.status == .delivered)
        #expect(dpd.carrierTitle == "Regał modułowy (paczka 1 z 3)")
        let one = try #require(parcels.first { $0.id == "allegro:AD00ZX9KQ1" })
        #expect(one.status == .inTransit)
        #expect(one.statusText == "W drodze")
        #expect(one.manageURL?.absoluteString.contains("numer=AD00ZX9KQ1") == true)
        // Numer, który jest tylko w szczegółach zamówienia.
        let late = try #require(parcels.first { $0.carrier == .pocztex })
        #expect(late.status == .inTransit)
        #expect(late.destinationPlace == "Kraków")
    }

    @Test func oldAndHiddenOrdersAreSkippedAndCancelledStaysCancelled() async throws {
        let transport = FakeTransport()
        stubOrders(transport)
        let parcels = try await provider.fetchParcels(makeContext(transport, secrets: secrets(), now: now))
        #expect(!parcels.contains { $0.trackingNumber == "1Z999AA10123456784" })
        #expect(!parcels.contains { $0.id.contains("EEEE5555") })
        let cancelled = try #require(parcels.last)
        #expect(cancelled.status == .cancelled)
        #expect(cancelled.statusText == "Anulowane")
        // Szczegóły tylko dla zamówień w toku i świeżych wielopaczkowych.
        #expect(transport.requests(containing: "/myorders/ffff6666").isEmpty)
        #expect(transport.requests(containing: "/myorders/dddd4444").isEmpty)
        #expect(transport.requests(containing: "/myorders/cccc3333").count == 1)
    }

    @Test func failedDetailsKeepTheListEntry() async throws {
        let transport = FakeTransport()
        transport.on("GET", ordersPath, body: ordersJSON)
        transport.on("GET", "/myorder-api/myorders/bbbb2222", status: 500, body: "oops")
        let parcels = try await provider.fetchParcels(makeContext(transport, secrets: secrets(), now: now))
        let parcel = try #require(parcels.first { $0.carrier == .inpost })
        #expect(parcel.status == .readyForPickup)
        #expect(parcel.statusText == "Czeka w paczkomacie")
        #expect(parcel.pickupPoint?.location == nil)
        // Bez szczegółów obie paczki zamówienia dzielonego biorą status zamówienia.
        #expect(parcels.first { $0.carrier == .dpd }?.status == .delivered)
        #expect(parcels.first { $0.id == "allegro:AD00ZX9KQ1" }?.status == .delivered)
    }

    @Test func repeatedOrderIDFetchesDetailsOncePerSyncAndKeepsAllWaybills() async throws {
        let transport = FakeTransport()
        transport.on("GET", ordersPath, body: """
        {"orderGroups":[
          {"myorders":[{"id":"o1","delivery":{"status":"SENT","waybillsData":{"waybills":[{"waybillId":"BOX1"}]}}}]},
          {"myorders":[{"id":"o1","delivery":{"status":"SENT","waybillsData":{"waybills":[{"waybillId":"BOX2"}]}}}]}
        ]}
        """)
        transport.on("GET", "/myorders/o1", body: """
        {"myorders":[{"id":"o1","timelines":[{"waybillId":"BOX3","status":"IN_TRANSIT"}]}]}
        """)
        let context = makeContext(transport, secrets: secrets(), now: now)
        for round in 1...2 {
            let parcels = try await provider.fetchParcels(context)
            #expect(parcels.map(\.trackingNumber).sorted() == ["BOX1", "BOX2", "BOX3"])
            #expect(transport.requests(containing: "/myorders/o1").count == round)
        }
    }

    @Test func splitCacheRequiresIdenticalOrderAndEveryWaybillConfirmed() async throws {
        let transport = FakeTransport()
        let list = """
        {"orderGroups":[{"myorders":[{"id":"o1","orderDate":"2027-01-10T12:00:00Z",
          "delivery":{"status":"DELIVERED","waybillsData":{"waybills":[{"waybillId":"BOX1"},{"waybillId":"BOX2"}]}}}]}]}
        """
        let delivered = """
        {"myorders":[{"id":"o1","timelines":[{"waybillId":"BOX1","status":"DELIVERED"},
                                              {"waybillId":"BOX2","status":"DELIVERED"}]}]}
        """
        transport.on("GET", ordersPath, body: list)
        transport.on("GET", "/myorders/o1", body: delivered)
        func fetch(with parcels: [Parcel] = []) async throws -> [Parcel] {
            let context = ProviderContext(http: HTTPSession(transport: transport), secrets: SecretsBox(secrets()),
                login: "konto", previousParcels: Dictionary(uniqueKeysWithValues: parcels.map { ($0.id, $0) }), now: { now })
            return try await provider.fetchParcels(context)
        }
        let first = try await fetch()
        #expect(first.count == 2)
        let second = try await fetch(with: first)
        #expect(first == second)
        #expect(transport.requests(containing: "/myorders/o1").count == 1)

        _ = try await fetch(with: Array(first.prefix(1)))
        _ = try await fetch()
        #expect(transport.requests(containing: "/myorders/o1").count == 3)
        transport.on("GET", ordersPath, body: list.replacingOccurrences(of: "o1", with: "o2"))
        transport.on("GET", "/myorders/o2", body: """
        {"myorders":[{"id":"o2","timelines":[{"waybillId":"BOX1","status":"DELIVERED"},
          {"waybillId":"BOX2","status":"DELIVERED"},{"waybillId":"BOX3","status":"IN_TRANSIT"}]}]}
        """)
        let changed = try await fetch(with: first)
        #expect(changed.last?.status == .inTransit)
        let rechecked = try await fetch(with: changed)
        #expect(rechecked.count == 3)
        #expect(transport.requests(containing: "/myorders/o2").count == 2)
    }

    @Test func rateLimitOnDetailsStopsFurtherBatches() async {
        let transport = FakeTransport()
        let rows = (1...15).map { #"{"id":"o\#($0)","delivery":{"status":"SENT"}}"# }.joined(separator: ",")
        transport.on("GET", ordersPath, body: #"{"orderGroups":[{"myorders":[\#(rows)]}]}"#)
        transport.on("GET", "/myorders/o", status: 429, body: "{}")
        await #expect(throws: CarrierError.rateLimited) {
            try await provider.fetchParcels(makeContext(transport, secrets: secrets(), now: now))
        }
        let count = transport.requests(containing: "/myorders/o").count
        #expect(count > 0 && count <= AllegroProvider.detailConcurrency)
    }

    @Test func emptyPrivateListDoesNotHideRecentBusinessOrder() async throws {
        let transport = FakeTransport()
        transport.on("GET", ordersPath, body: """
        {"private":{"orderGroups":[]},"business":{"orderGroups":[{"myOrders":[
          {"hiddenInMyOrders":true},{"id":"company","orderDate":"2027-01-13T08:00:00Z","delivery":{"status":"NEW"}}
        ]}]}}
        """)
        transport.on("GET", "/myorders/company", body: """
        {"myOrders":[{"id":"company","timelines":[{"waybillId":"BOX1","status":"IN_TRANSIT"}]}]}
        """)
        let page = try await provider.fetchOrderPage(makeContext(transport, secrets: secrets(), now: now))
        #expect(!page.isPartial)
        #expect(page.parcels.map(\.trackingNumber) == ["BOX1"])
        #expect(page.parcels.first?.status == .inTransit)
        #expect(transport.requests(containing: "/myorders/").count == 1)
    }

    @Test func skipsBrokenItemsWithoutDiscardingTheRestOfTheirGroup() async throws {
        let transport = FakeTransport()
        transport.on("GET", ordersPath, body: """
        {"orderGroups":[{"myorders":[{"id":false},{"id":" "},{"id":"ok"},{}]},{"orders":[{"id":123}]}]}
        """)
        let page = try await provider.fetchOrderPage(makeContext(transport, secrets: secrets(), now: now))
        #expect(page.isPartial)
        #expect(page.parcels.map(\.id) == ["allegro:order-OK", "allegro:order-123"])
        #expect(transport.requests(containing: "/myorders/").count == 2)
    }

    @Test func unreadablePageReportsCountsWithoutAccountDetails() async throws {
        let transport = FakeTransport()
        transport.on("GET", ordersPath, body: """
        {"private":{"orderGroups":[]},"business":{"orderGroups":[{},{"myorders":[{"offer":"secret"}]}]}}
        """)
        let error = CarrierError.unexpectedResponse("lista zamówień Allegro ma nieznany kształt [lists=0, groups=1, items=1]")
        await #expect(throws: error) {
            try await provider.fetchParcels(makeContext(transport, secrets: secrets(), now: now))
        }
        #expect(transport.requests(containing: "/myorders/").isEmpty)
    }

    @Test func missingOrdersAreNotAnEmptyAccount() async throws {
        let transport = FakeTransport()
        let context = makeContext(transport, secrets: secrets(), now: now)
        for malformed in ["{}", #"{"orderGroups":[{}]}"#, #"{"orderGroups":[{"myorders":[{}]}]}"#,
                          #"{"private":{"orderGroups":[]},"business":null}"#] {
            transport.on("GET", ordersPath, body: malformed)
            await #expect(throws: CarrierError.self) { try await provider.fetchParcels(context) }
        }
        transport.on("GET", ordersPath, body: #"{"orderGroups":[]}"#)
        #expect(try await provider.fetchParcels(context).isEmpty)
        transport.on("GET", ordersPath, body: #"{"orderGroups":[],"myorders":[{"id":"flat"}]}"#)
        #expect(try await provider.fetchParcels(context).map(\.trackingNumber) == ["flat"])
    }

    @Test func expiredSessionNeedsLogin() async {
        let transport = FakeTransport()
        transport.on("GET", ordersPath, status: 401, body: "{}")
        await #expect(throws: CarrierError.needsLogin("Sesja Allegro wygasła — zaloguj się ponownie")) {
            try await provider.fetchParcels(makeContext(transport, secrets: secrets(), now: now))
        }
        await #expect(throws: CarrierError.needsLogin("Zaloguj się do Allegro ponownie")) {
            try await provider.fetchParcels(makeContext(FakeTransport(), now: now))
        }
    }

    @Test func botChallengeIsNotALogout() async {
        let transport = FakeTransport()
        transport.on("GET", ordersPath, status: 403, body: #"{"url":"https://geo.captcha-delivery.com/captcha/?initialCid=x"}"#)
        await #expect(throws: CarrierError.rateLimited) {
            try await provider.fetchParcels(makeContext(transport, secrets: secrets(), now: now))
        }
        let plain = FakeTransport()
        plain.on("GET", ordersPath, status: 403, body: "Forbidden")
        await #expect(throws: CarrierError.needsLogin("Sesja Allegro wygasła — zaloguj się ponownie")) {
            try await provider.fetchParcels(makeContext(plain, secrets: secrets(), now: now))
        }
    }

    @Test func carrierGuessing() {
        func carrier(_ id: String?, _ name: String?, url: String? = nil, number: String = "X1") -> Carrier {
            AllegroProvider.carrier(for: AllegroProvider.Waybill(number: number, carrierID: id, carrierName: name, url: url))
        }
        #expect(carrier("INPOST", "InPost Paczkomaty") == .inpost)
        #expect(carrier("DPD", nil) == .dpd)
        #expect(carrier(nil, "DHL Parcel") == .dhl)
        #expect(carrier("ORLEN", "ORLEN Paczka") == .orlen)
        #expect(carrier("GLS", "GLS") == .gls)
        #expect(carrier("POCZTA_POLSKA", "Poczta Polska") == .pocztex)
        #expect(carrier("UPS", "UPS") == .ups)
        #expect(carrier("FEDEX", "FedEx") == .fedex)
        #expect(carrier("ALLEGRO", "Allegro One Box, UPS") == .allegro)
        #expect(carrier("OTHER", "Inny", url: "https://tracktrace.dpd.com.pl/parcelDetails?p1=1") == .dpd)
        // Nic nie wiadomo o przewoźniku: rozstrzyga kształt numeru, o ile jest jednoznaczny.
        #expect(carrier(nil, nil, number: "620000000000000000000011") == .inpost)
        #expect(carrier("OTHER", "Groups Logistic", number: "ZZ") == .allegro)
    }

    @Test func cookieCleaning() {
        #expect(AllegroProvider.cleanCookie(" abc ") == "abc")
        #expect(AllegroProvider.cleanCookie("qxlsessid=abc; Secure") == "abc")
        #expect(AllegroProvider.localPhone("+48 600-100-200") == "600100200")
        #expect(AllegroProvider.localPhone("0048600100200") == "600100200")
        #expect(AllegroProvider.localPhone("12345") == nil)
    }
}
