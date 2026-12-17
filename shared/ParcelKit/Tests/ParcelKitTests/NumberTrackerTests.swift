import Foundation
import Testing
@testable import ParcelKit

/// Chwila zapisana z jawną strefą — niezależnie od tego, jak parser traktuje daty bez strefy.
private func instant(_ iso: String) -> Date? {
    TolerantDate.parse(iso)
}

private func makeSession(_ transport: FakeTransport) -> HTTPSession {
    HTTPSession(transport: transport)
}

private let noKeys = APIKeys()

// MARK: - Skaner znaczników

@Suite struct MarkupScannerTests {
    @Test func decodesBasicNumericAndPolishEntities() {
        #expect(MarkupEntities.decode("Krak&oacute;w &amp; &Lstrok;&oacute;d&zacute;") == "Kraków & Łódź")
        #expect(MarkupEntities.decode("&lt;b&gt; &quot;x&quot; &apos;y&apos;") == "<b> \"x\" 'y'")
        #expect(MarkupEntities.decode("Przesy&#322;ka dor&#x119;czona") == "Przesyłka doręczona")
        #expect(MarkupEntities.decode("a&nbsp;b") == "a\u{00A0}b")
        #expect(MarkupEntities.decode("&aogon;&cacute;&eogon;&lstrok;&nacute;&sacute;&zacute;&zdot;") == "ąćęłńśźż")
        // Nieznane encje i samotne „&” zostają bez zmian.
        #expect(MarkupEntities.decode("A & B &nieznana; &#0; &;") == "A & B &nieznana; &#0; &;")
        #expect(MarkupEntities.decode("bez encji") == "bez encji")
    }

    @Test func tokenizesTagsAttributesAndText() {
        let tokens = MarkupScanner.tokens(#"<P Class="a b" data-x=1 hidden>Ala &amp; kot<br/><!-- uwaga --></p>"#)
        #expect(tokens == [
            .open(name: "p", attributes: ["class": "a b", "data-x": "1", "hidden": ""], selfClosing: false),
            .text("Ala & kot"),
            .open(name: "br", attributes: [:], selfClosing: true),
            .close(name: "p"),
        ])
    }

    @Test func skipsScriptsCommentsAndDeclarations() {
        let html = "<!DOCTYPE html><?pi x?><script>if (a < b) { document.write('<td>x</td>'); }</script><b>ok</b> 2 < 3"
        let tokens = MarkupScanner.tokens(html, rawTextElements: ["script"])
        #expect(tokens == [
            .open(name: "script", attributes: [:], selfClosing: false),
            .close(name: "script"),
            .open(name: "b", attributes: [:], selfClosing: false),
            .text("ok"),
            .close(name: "b"),
            .text(" 2 < 3"),
        ])
    }

    @Test func tableRowsWithoutTbodyAndWithNestedMarkup() {
        let html = """
        <table class="other"><tr><td>nie ta tabela</td></tr></table>
        <TABLE CLASS='x table-track'>
          <tr><th>Data</th><th>Opis</th></tr>
          <tr><td>2026-01-02</td><td> Ala<br>ma\n   <b>kota</b> <table><tr><td>zagnieżdżona</td></tr></table></td><td/></tr>
          <tr><td>ostatni
        """
        let rows = MarkupScanner.tableRows(in: html, tableClass: "table-track")
        #expect(rows == [["2026-01-02", "Ala ma kota zagnieżdżona", ""], ["ostatni"]])
        #expect(MarkupScanner.tableRows(in: html, tableClass: "missing") == nil)
        #expect(MarkupScanner.tableRows(in: "<table class=\"table-track\"><thead><tr><td>x</td></tr></thead></table>", tableClass: "table-track") == [])
    }

    @Test func xmlTreeIgnoresPrefixesAndReadsNil() {
        let xml = """
        <?xml version="1.0"?>
        <soap:Envelope xmlns:soap="urn:x"><soap:Body>
          <ns:Wynik xmlns:ns="urn:y"><ax21:Nazwa>Krak&#243;w <![CDATA[<1>]]></ax21:Nazwa><ax21:pusty xsi:nil="true"/><ax21:lista><ax21:el>a</ax21:el><ax21:el>b</ax21:el></ax21:lista></ns:Wynik>
        </soap:Body></soap:Envelope>
        """
        let root = MarkupNode.parse(xml)
        let result = root.descendant("wynik")
        #expect(result?.value(at: "nazwa") == "Kraków <1>")
        #expect(result?.child("PUSTY")?.isNil == true)
        #expect(result?.child("nazwa")?.isNil == false)
        #expect(result?.child("lista")?.children(named: "el").compactMap(\.value) == ["a", "b"])
        #expect(result?.value(at: "lista.brak") == nil)
        #expect(root.descendant("nieistniejący") == nil)
        // Niedomknięte i nadmiarowe znaczniki nie wywracają parsera.
        let broken = MarkupNode.parse("</x><a><b>1<c>2</a><d>3")
        #expect(broken.child("a")?.value(at: "b.c") == "2")
        #expect(broken.value(at: "d") == "3")
    }
}

// MARK: - InPost

@Suite struct InPostNumberTrackerTests {
    @Test func mapsShipXResponse() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/v1/tracking/", body: TrackerFixtures.inpostReadyToPickup)
        let parcel = try #require(try await InPostNumberTracker().track(number: " 5200 0001 7153 0100 1234 5678 ", keys: noKeys, http: makeSession(transport)))

        let request = try #require(transport.requests.first)
        #expect(transport.requests.count == 1)
        #expect(request.method == "GET")
        #expect(request.url.absoluteString == "https://api-shipx-pl.easypack24.net/v1/tracking/520000017153010012345678")
        #expect(request.headers["Accept"] == "application/json")
        #expect(request.headers["User-Agent"]?.contains("Mozilla/5.0") == true)
        #expect(request.body == nil)

        #expect(parcel.carrier == .inpost)
        #expect(parcel.trackingNumber == "520000017153010012345678")
        #expect(parcel.id == "inpost:520000017153010012345678")
        #expect(parcel.status == .readyForPickup)
        #expect(parcel.rawStatus == "ready_to_pickup")
        #expect(parcel.statusText == "Umieszczona w automacie Paczkomat (odbiorczym)")
        #expect(parcel.deliveryMethod == .locker)

        #expect(parcel.events.count == 5)
        #expect(parcel.events.map(\.code) == ["ready_to_pickup", "out_for_delivery", "adopted_at_source_branch", "collected_from_sender", "confirmed"])
        #expect(parcel.events.map(\.status) == [.readyForPickup, .outForDelivery, .inTransit, .inTransit, .created])
        #expect(parcel.events[0].title == "Umieszczona w automacie Paczkomat (odbiorczym)")
        #expect(parcel.events[0].date == instant("2026-11-20T06:12:44Z"))
        #expect(parcel.events[2].title == "Przyjęta w oddziale InPost")
        #expect(parcel.events[2].place == "KRA")
        #expect(parcel.events[0].place == nil)
        #expect(parcel.statusChangedAt == instant("2026-11-20T06:12:44Z"))
        // Pierwsze zdarzenie inne niż „utworzona”.
        #expect(parcel.shippedAt == instant("2026-11-19T12:05:40Z"))

        let point = try #require(parcel.pickupPoint)
        #expect(point.name == "KRA010")
        #expect(point.street == "Wielicka 28")
        #expect(point.postalCode == "30-552")
        #expect(point.city == "Kraków")
        #expect(point.hint == "Przy sklepie spożywczym")
        #expect(point.location == GeoPoint(latitude: 50.03501, longitude: 19.95921))
        #expect(point.addressLine == "Wielicka 28, 30-552 Kraków")
    }

    @Test func unknownStatusFallsBackToRawCodeAndCreatedAt() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/v1/tracking/", body: TrackerFixtures.inpostCourierCreated)
        let parcel = try #require(try await InPostNumberTracker().track(number: "620000017153010012345678", keys: noKeys, http: makeSession(transport)))
        #expect(parcel.status == .created)
        #expect(parcel.statusText == "Przygotowana przez Nadawcę")
        #expect(parcel.deliveryMethod == .door)
        #expect(parcel.pickupPoint == nil)
        #expect(parcel.events.map(\.title) == ["some_brand_new_status", "Przygotowana przez Nadawcę"])
        #expect(parcel.events.map(\.status) == [nil, .created])
        // Nieznane zdarzenie nie jest „utworzeniem”, więc finalize() bierze jego datę jako początek drogi.
        #expect(parcel.shippedAt == instant("2026-11-18T09:05:00Z"))
    }

    @Test func createdAtIsShippedAtFallback() throws {
        let json = try JSONValue.parse(#"{"status":"confirmed","tracking_details":[],"created_at":"2026-11-18T10:02:11+01:00","updated_at":"2026-11-18T10:03:00+01:00"}"#)
        let parcel = try #require(try InPostNumberTracker.parcel(from: json, number: "1"))
        #expect(parcel.status == .created)
        #expect(parcel.events.isEmpty)
        #expect(parcel.shippedAt == instant("2026-11-18T09:02:11Z"))
        #expect(parcel.statusChangedAt == instant("2026-11-18T09:03:00Z"))
    }

    @Test func pickupPointVariants() throws {
        let pop = try JSONValue.parse(#"""
        {"status":"ready_to_pickup","service":"inpost_locker_standard","tracking_details":[],
         "custom_attributes":{"target_machine_id":"POP-WAW123","target_machine_detail":{"name":"POP-WAW123","type":["pop"],"address":{"line1":"Polna 5","line2":"Warszawa"}}}}
        """#)
        let popParcel = try #require(try InPostNumberTracker.parcel(from: pop, number: "1"))
        #expect(popParcel.deliveryMethod == .pickupPoint)
        #expect(popParcel.pickupPoint?.postalCode == nil)
        #expect(popParcel.pickupPoint?.city == "Warszawa")

        // Sam identyfikator maszyny, bez szczegółów.
        let idOnly = try JSONValue.parse(#"{"status":"sent_from_source_branch","tracking_details":[],"custom_attributes":{"target_machine_id":"KRA010"}}"#)
        let idParcel = try #require(try InPostNumberTracker.parcel(from: idOnly, number: "1"))
        #expect(idParcel.pickupPoint == PickupPoint(name: "KRA010"))
        #expect(idParcel.deliveryMethod == .locker)
        #expect(idParcel.status == .inTransit)

        // Usługa paczkomatowa bez danych maszyny.
        let lockerService = try JSONValue.parse(#"{"status":"created","service":"inpost_locker_standard","tracking_details":[]}"#)
        #expect(try InPostNumberTracker.parcel(from: lockerService, number: "1")?.deliveryMethod == .locker)
    }

    @Test func notFoundAndErrors() async throws {
        let missing = FakeTransport()
        missing.on("GET", "/v1/tracking/", status: 404, body: TrackerFixtures.inpostNotFound)
        #expect(try await InPostNumberTracker().track(number: "000000000000000000000000", keys: noKeys, http: makeSession(missing)) == nil)

        // Pusty numer nie wychodzi w sieć.
        #expect(try await InPostNumberTracker().track(number: "  - ", keys: noKeys, http: makeSession(missing)) == nil)
        #expect(missing.requests.count == 1)

        let limited = FakeTransport()
        limited.on("GET", "/v1/tracking/", status: 429, body: "{}")
        await #expect(throws: CarrierError.rateLimited) {
            _ = try await InPostNumberTracker().track(number: "1", keys: noKeys, http: makeSession(limited))
        }

        let broken = FakeTransport()
        broken.on("GET", "/v1/tracking/", status: 500, body: "oops")
        await #expect(throws: HTTPError.status(500, prefix: "oops")) {
            _ = try await InPostNumberTracker().track(number: "1", keys: noKeys, http: makeSession(broken))
        }

        let html = FakeTransport()
        html.on("GET", "/v1/tracking/", body: "<html>")
        await #expect(throws: HTTPError.self) {
            _ = try await InPostNumberTracker().track(number: "1", keys: noKeys, http: makeSession(html))
        }

        // Obiekt bez statusu i historii — przewoźnik nic nie wie o numerze.
        #expect(try InPostNumberTracker.parcel(from: [:], number: "1") == nil)
        #expect(throws: CarrierError.self) { _ = try InPostNumberTracker.parcel(from: [1, 2], number: "1") }
    }

    @Test func isAlwaysAvailable() {
        #expect(InPostNumberTracker().isAvailable(keys: noKeys))
        #expect(InPostNumberTracker().carrier == .inpost)
    }
}

// MARK: - DPD

@Suite struct DPDNumberTrackerTests {
    @Test func parsesHistoryTable() async throws {
        let transport = FakeTransport()
        transport.on("POST", "tracktrace.dpd.com.pl/findPackage", body: TrackerFixtures.dpdHistory)
        let parcel = try #require(try await DPDNumberTracker().track(number: "0000 1234 5678 9u", keys: noKeys, http: makeSession(transport)))

        let request = try #require(transport.requests.first)
        #expect(transport.requests.count == 1)
        #expect(request.method == "POST")
        #expect(request.url.absoluteString == "https://tracktrace.dpd.com.pl/findPackage")
        #expect(request.headers["Content-Type"] == "application/x-www-form-urlencoded")
        #expect(request.headers["User-Agent"]?.contains("Mozilla/5.0") == true)
        #expect(request.bodyText == "q=0000123456789U&typ=1")
        #expect(request.formFields == ["q": "0000123456789U", "typ": "1"])

        #expect(parcel.carrier == .dpd)
        #expect(parcel.trackingNumber == "0000123456789U")
        #expect(parcel.events.count == 6)
        #expect(parcel.events.map(\.title) == [
            "Powiadomienie SMS",
            "Przesyłka doręczona odebrał: KOWALSKI & SYN",
            "Wydanie przesyłki do doręczenia",
            "Przyjęcie przesyłki w oddziale DPD",
            "Przesyłka odebrana przez Kuriera",
            "Zarejestrowano dane przesyłki, przesyłka jeszcze nie nadana",
        ])
        #expect(parcel.events.map(\.status) == [nil, .delivered, .outForDelivery, .inTransit, .inTransit, .created])
        #expect(parcel.events.map(\.place) == [nil, "Kraków", "Kraków", "Kraków", "Warszawa", "Warszawa"])
        // Daty bez strefy to czas polski (listopad: UTC+1).
        #expect(parcel.events[0].date == instant("2026-11-20T10:43:10Z"))
        #expect(parcel.events[5].date == instant("2026-11-18T08:01:12Z"))

        // Powiadomienie SMS po doręczeniu nie zmienia statusu.
        #expect(parcel.status == .delivered)
        #expect(parcel.statusText == "Przesyłka doręczona odebrał: KOWALSKI & SYN")
        #expect(parcel.deliveredAt == instant("2026-11-20T10:42:07Z"))
        #expect(parcel.shippedAt == instant("2026-11-19T13:20:45Z"))
        #expect(parcel.statusChangedAt == instant("2026-11-20T10:43:10Z"))
    }

    @Test func statusFollowsNewestRecognizedDescription() {
        func status(_ descriptions: [String]) -> ParcelStatus? {
            let rows = descriptions.enumerated().map { index, text in
                "<tr><td>2026-11-\(20 - index)</td><td>10:00:00</td><td>\(text)</td><td>X</td></tr>"
            }.joined()
            return DPDNumberTracker.parcel(fromHTML: "<table class=\"table-track\"><tbody>\(rows)</tbody></table>", number: "1")?.status
        }
        #expect(status(["Zarejestrowano dane przesyłki, przesyłka jeszcze nie nadana"]) == .created)
        #expect(status(["Przesyłka odebrana przez Kuriera", "Zarejestrowano dane przesyłki"]) == .inTransit)
        #expect(status(["Wydanie przesyłki do doręczenia", "Przyjęcie przesyłki w oddziale DPD"]) == .outForDelivery)
        #expect(status(["Przesyłka oczekuje na odbiór w punkcie DPD Pickup", "Wydanie przesyłki do doręczenia"]) == .readyForPickup)
        #expect(status(["Przesyłka doręczona", "Wydanie przesyłki do doręczenia"]) == .delivered)
        #expect(status(["Nieudana próba doręczenia", "Wydanie przesyłki do doręczenia"]) == .exception)
        #expect(status(["Zwrot przesyłki do nadawcy", "Nieudana próba doręczenia"]) == .returned)
        #expect(status(["Coś zupełnie nowego"]) == .unknown)
    }

    @Test func pageWithoutTableMeansNotFound() async throws {
        let transport = FakeTransport()
        transport.on("POST", "/findPackage", body: TrackerFixtures.dpdNotFound)
        #expect(try await DPDNumberTracker().track(number: "0000000000000A", keys: noKeys, http: makeSession(transport)) == nil)

        #expect(DPDNumberTracker.parcel(fromHTML: "", number: "1") == nil)
        #expect(DPDNumberTracker.parcel(fromHTML: "<table class=\"table-track\"><thead><tr><th>Data</th></tr></thead><tbody></tbody></table>", number: "1") == nil)
        // Tabela o innej klasie i wiersze bez opisu nie są historią.
        #expect(DPDNumberTracker.parcel(fromHTML: "<table class=\"table\"><tr><td>2026-01-01</td><td>10:00:00</td><td>Opis</td></tr></table>", number: "1") == nil)
        #expect(DPDNumberTracker.parcel(fromHTML: "<table class=\"table-track\"><tr><td>2026-01-01</td><td>10:00:00</td><td> </td></tr></table>", number: "1") == nil)
    }

    @Test func httpErrors() async {
        let limited = FakeTransport()
        limited.on("POST", "/findPackage", status: 429)
        await #expect(throws: CarrierError.rateLimited) {
            _ = try await DPDNumberTracker().track(number: "1", keys: noKeys, http: makeSession(limited))
        }
        let blocked = FakeTransport()
        blocked.on("POST", "/findPackage", status: 403, body: "Forbidden")
        await #expect(throws: HTTPError.status(403, prefix: "Forbidden")) {
            _ = try await DPDNumberTracker().track(number: "1", keys: noKeys, http: makeSession(blocked))
        }
    }
}

// MARK: - Poczta Polska

@Suite struct PocztaPolskaNumberTrackerTests {
    @Test func sendsSOAPEnvelope() async throws {
        let transport = FakeTransport()
        transport.on("POST", "/Sledzenie/services/Sledzenie", body: TrackerFixtures.pocztaHistory)
        _ = try await PocztaPolskaNumberTracker().track(number: "px 1234567890", keys: noKeys, http: makeSession(transport))

        let request = try #require(transport.requests.first)
        #expect(transport.requests.count == 1)
        #expect(request.method == "POST")
        #expect(request.url.absoluteString == "https://tt.poczta-polska.pl/Sledzenie/services/Sledzenie")
        #expect(request.headers["Content-Type"] == "text/xml; charset=utf-8")
        #expect(request.headers["SOAPAction"] == "\"\"")

        // Koperta jest poprawnym XML-em o strukturze z dokumentacji usługi.
        let envelope = MarkupNode.parse(request.bodyText)
        let root = try #require(envelope.child("Envelope"))
        #expect(root.attributes["xmlns:sled"] == "http://sledzenie.pocztapolska.pl")
        #expect(root.attributes["xmlns:soapenv"] == "http://schemas.xmlsoap.org/soap/envelope/")
        let security = try #require(root.child("Header")?.child("Security"))
        #expect(security.attributes["soapenv:mustunderstand"] == "1")
        #expect(security.attributes["xmlns:wsse"] == "http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-wssecurity-secext-1.0.xsd")
        let token = try #require(security.child("UsernameToken"))
        #expect(token.attributes["xmlns:wsu"] == "http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-wssecurity-utility-1.0.xsd")
        #expect(token.value(at: "Username") == "sledzeniepp")
        #expect(token.value(at: "Password") == "PPSA")
        #expect(token.child("Password")?.attributes["type"]
            == "http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-username-token-profile-1.0#PasswordText")
        #expect(token.value(at: "Nonce") == "X41PkdzntfgpowZsKegMFg==")
        #expect(token.value(at: "Created") == "2011-12-08T07:59:28.656Z")
        #expect(root.value(at: "Body.sprawdzPrzesylke.numer") == "PX1234567890")
        #expect(request.bodyText.contains("<sled:sprawdzPrzesylke>"))
        #expect(request.bodyText.contains("<sled:numer>PX1234567890</sled:numer>"))
    }

    @Test func escapesNumberInEnvelope() {
        #expect(PocztaPolskaNumberTracker.escapeXML(#"A&B<C>"D'"#) == "A&amp;B&lt;C&gt;&quot;D&apos;")
        let envelope = PocztaPolskaNumberTracker.envelope(number: "X<&>")
        #expect(envelope.contains("<sled:numer>X&lt;&amp;&gt;</sled:numer>"))
        #expect(MarkupNode.parse(envelope).value(at: "Envelope.Body.sprawdzPrzesylke.numer") == "X<&>")
    }

    @Test func mapsHistory() async throws {
        let transport = FakeTransport()
        transport.on("POST", "/Sledzenie/services/Sledzenie", body: TrackerFixtures.pocztaHistory)
        let parcel = try #require(try await PocztaPolskaNumberTracker().track(number: "PX1234567890", keys: noKeys, http: makeSession(transport)))

        #expect(parcel.carrier == .pocztex)
        #expect(parcel.trackingNumber == "PX1234567890")
        #expect(parcel.events.count == 4)
        // Usługa podaje historię chronologicznie; u nas najnowsze pierwsze.
        #expect(parcel.events.map(\.code) == ["P_OWU", "P_A", "P_WZL", "P_NAD"])
        #expect(parcel.events.map(\.title) == ["Odebrano w urzędzie", "Awizo", "Wysłanie z węzła", "Nadanie"])
        // P_OWU, P_WZL, P_NAD z tabeli; P_A spoza tabeli — z nazwy „Awizo”.
        #expect(parcel.events.map(\.status) == [.delivered, .readyForPickup, .inTransit, .inTransit])
        #expect(parcel.events.map(\.place) == ["UP Kraków 23", "UP Kraków 23", "WER Warszawa", "UP Warszawa 1"])
        #expect(parcel.events.map(\.detail) == [nil, "Adresat nieobecny", nil, nil])
        #expect(parcel.events[0].date == instant("2026-11-20T15:48:00Z"))
        #expect(parcel.events[3].date == instant("2026-11-17T14:02:00Z"))

        #expect(parcel.status == .delivered)
        #expect(parcel.rawStatus == "P_OWU")
        #expect(parcel.statusText == "Odebrano w urzędzie")
        #expect(parcel.carrierTitle == "Pocztex Kurier 48")
        #expect(parcel.isInternational == false)
        #expect(parcel.originPlace == "UP Warszawa 1")
        #expect(parcel.destinationPlace == "UP Kraków 23")
        #expect(parcel.shippedAt == instant("2026-11-17T14:02:00Z"))
        #expect(parcel.deliveredAt == instant("2026-11-20T15:48:00Z"))
    }

    @Test func internationalParcelUsesCountryAndPostingDate() throws {
        let parcel = try #require(try PocztaPolskaNumberTracker.parcel(fromXML: TrackerFixtures.pocztaInternational, number: "RR123456789PL"))
        #expect(parcel.status == .inTransit)
        #expect(parcel.rawStatus == "P_ZWOLDDOR")
        #expect(parcel.statusText == "Przesyłka w transporcie z kraju nadania")
        #expect(parcel.events.count == 1)
        #expect(parcel.events[0].date == nil)
        #expect(parcel.events[0].place == nil)
        #expect(parcel.originPlace == "Chiny")
        #expect(parcel.isInternational == true)
        #expect(parcel.destinationPlace == "UP Gdańsk 50")
        #expect(parcel.carrierTitle == "Przesyłka polecona")
        // Zdarzenie bez daty — początek drogi z `dataNadania` (północ czasu polskiego).
        #expect(parcel.shippedAt == instant("2026-11-09T23:00:00Z"))
    }

    @Test func notFoundVariants() async throws {
        let transport = FakeTransport()
        transport.on("POST", "/Sledzenie/services/Sledzenie", body: TrackerFixtures.pocztaNotFound)
        #expect(try await PocztaPolskaNumberTracker().track(number: "00000000000000000000", keys: noKeys, http: makeSession(transport)) == nil)

        // Status 2: numer znany, zdarzeń jeszcze nie ma.
        #expect(try PocztaPolskaNumberTracker.parcel(fromXML: TrackerFixtures.pocztaNoEvents, number: "RR123456789PL") == nil)
        // Ujemny status wygrywa nawet wtedy, gdy dane są obecne.
        let negative = TrackerFixtures.pocztaHistory.replacingOccurrences(of: ">0</ax21:status>", with: ">-2</ax21:status>")
        #expect(negative != TrackerFixtures.pocztaHistory)
        #expect(try PocztaPolskaNumberTracker.parcel(fromXML: negative, number: "PX1234567890") == nil)
    }

    @Test func faultsAndGarbageThrow() async {
        #expect(throws: CarrierError.unexpectedResponse("Poczta Polska: WSDoAllReceiver: security processing failed")) {
            _ = try PocztaPolskaNumberTracker.parcel(fromXML: TrackerFixtures.pocztaFault, number: "1")
        }
        #expect(throws: CarrierError.self) {
            _ = try PocztaPolskaNumberTracker.parcel(fromXML: "<html><body>Service unavailable</body></html>", number: "1")
        }
        let transport = FakeTransport()
        transport.on("POST", "/Sledzenie/services/Sledzenie", status: 500, body: TrackerFixtures.pocztaFault)
        await #expect(throws: HTTPError.self) {
            _ = try await PocztaPolskaNumberTracker().track(number: "1", keys: noKeys, http: makeSession(transport))
        }
    }
}

// MARK: - ORLEN Paczka

@Suite struct OrlenNumberTrackerTests {
    @Test func mapsJSONPHistory() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/parcel/api-status", body: TrackerFixtures.orlenHistory)
        let tracker = OrlenNumberTracker(now: { Date(timeIntervalSince1970: 1_800_000_000.9) })
        let parcel = try #require(try await tracker.track(number: "000-1234567890", keys: noKeys, http: makeSession(transport)))

        let request = try #require(transport.requests.first)
        #expect(transport.requests.count == 1)
        #expect(request.method == "GET")
        #expect(request.url.absoluteString == "https://nadaj.orlenpaczka.pl/parcel/api-status?id=0001234567890&jsonp=callback&_=1800000000")
        #expect(request.headers["User-Agent"]?.contains("Mozilla/5.0") == true)

        #expect(parcel.carrier == .orlen)
        #expect(parcel.trackingNumber == "0001234567890")
        #expect(parcel.status == .readyForPickup)
        #expect(parcel.statusText == "Paczka gotowa do odbioru")
        #expect(parcel.rawStatus == "300")
        #expect(parcel.events.count == 4)
        #expect(parcel.events.map(\.title) == [
            "Paczka gotowa do odbioru", "Paczka w sortowni regionalnej", "Paczka nadana", "Paczka w trakcie przygotowania",
        ])
        // Długa etykieta pierwszego wpisu wspomina o zwrocie — status bierzemy z krótkiej.
        #expect(parcel.events.map(\.status) == [.readyForPickup, .inTransit, .inTransit, .created])
        #expect(parcel.events.map(\.code) == ["300", "220", "200", "100"])
        #expect(parcel.events[0].detail == "Twoja paczka czeka na Ciebie w punkcie odbioru. Odbierz ją w ciągu 3 dni, potem nastąpi zwrot do nadawcy.")
        #expect(parcel.events[1].detail == nil)
        #expect(parcel.events[0].date == instant("2026-11-20T08:14:00Z"))
        #expect(parcel.events[3].date == instant("2026-11-18T16:45:00Z"))
        #expect(parcel.shippedAt == instant("2026-11-19T07:02:00Z"))
    }

    @Test func tableCodeWinsOverLabel() throws {
        let jsonp = #"callback({"status":"OK","number":"1","history":[{"date":"20-11-2026, 09:14","code":"Collected","label":"Paczka w drodze","labelShort":"Paczka w drodze"},{"date":"21-11-2026, 10:00","code":"","label":"Dziękujemy za skorzystanie z usługi","labelShort":""}],"label":""});"#
        let parcel = try #require(try OrlenNumberTracker.parcel(fromJSONP: jsonp, number: "1"))
        // Najnowszy wpis nie ma rozpoznawalnego statusu — obowiązuje poprzedni, z kodu tabeli.
        #expect(parcel.events.map(\.status) == [nil, .delivered])
        #expect(parcel.status == .delivered)
        #expect(parcel.rawStatus == "Collected")
        #expect(parcel.statusText == "Paczka w drodze")
        #expect(parcel.deliveredAt == instant("2026-11-20T08:14:00Z"))
    }

    @Test func unwrapsJSONP() {
        #expect(OrlenNumberTracker.unwrapJSONP(#"callback({"err":1003});"#) == #"{"err":1003}"#)
        #expect(OrlenNumberTracker.unwrapJSONP("  jQuery123_456({\"a\":\"(x)\"})\n") == "{\"a\":\"(x)\"}")
        // Zwykły JSON (także z nawiasami w treści) zostaje nietknięty.
        #expect(OrlenNumberTracker.unwrapJSONP(#"{"a":"f(x)"}"#) == #"{"a":"f(x)"}"#)
        #expect(OrlenNumberTracker.unwrapJSONP("") == "")
    }

    @Test func notFoundAndErrors() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/parcel/api-status", body: TrackerFixtures.orlenNotFound)
        #expect(try await OrlenNumberTracker().track(number: "0000000000000", keys: noKeys, http: makeSession(transport)) == nil)
        // Publiczny inicjalizator wstawia bieżący czas jako parametr `_`.
        let stamp = FormEncoding.queryItems(of: try #require(transport.requests.first).url)["_"].flatMap { Int($0) } ?? 0
        #expect(abs(Double(stamp) - Date().timeIntervalSince1970) < 120)

        #expect(try OrlenNumberTracker.parcel(fromJSONP: #"callback({"status":"ERROR","history":[]});"#, number: "1") == nil)
        #expect(try OrlenNumberTracker.parcel(fromJSONP: #"callback({"status":"OK","number":"1","history":[],"label":""});"#, number: "1") == nil)
        #expect(throws: CarrierError.self) { _ = try OrlenNumberTracker.parcel(fromJSONP: "<html>503</html>", number: "1") }
        #expect(throws: CarrierError.self) { _ = try OrlenNumberTracker.parcel(fromJSONP: "callback([1]);", number: "1") }

        let empty = FakeTransport()
        empty.on("GET", "/parcel/api-status", status: 204)
        #expect(try await OrlenNumberTracker().track(number: "1", keys: noKeys, http: makeSession(empty)) == nil)

        let limited = FakeTransport()
        limited.on("GET", "/parcel/api-status", status: 429)
        await #expect(throws: CarrierError.rateLimited) {
            _ = try await OrlenNumberTracker().track(number: "1", keys: noKeys, http: makeSession(limited))
        }
    }
}

// MARK: - FedEx krajowy

@Suite struct FedExPolandNumberTrackerTests {
    @Test func mapsDomesticHistory() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/fds2-tracking/trck-v1/info", body: TrackerFixtures.fedexPolandHistory)
        let parcel = try #require(try await FedExPolandNumberTracker().track(number: "1234 5678 9012", keys: noKeys, http: makeSession(transport)))

        let request = try #require(transport.requests.first)
        #expect(transport.requests.count == 1)
        #expect(request.method == "GET")
        #expect(request.url.absoluteString == "https://api1.emea.fedex.com/fds2-tracking/trck-v1/info?trackingKey=123456789012")
        #expect(request.headers["apikey"] == "l7xx492b4e2b8682483c979222bdd33216cf")
        #expect(request.headers["Accept"] == "application/json")

        #expect(parcel.carrier == .fedex)
        #expect(parcel.trackingNumber == "123456789012")
        #expect(parcel.status == .delivered)
        #expect(parcel.statusText == "Przesyłka doręczona do odbiorcy.")
        #expect(parcel.rawStatus == "DOR")
        #expect(parcel.originPlace == "Warszawa")
        #expect(parcel.destinationPlace == "Kraków")
        #expect(parcel.events.map(\.title) == [
            "Przesyłka doręczona do odbiorcy.", "Przesyłka wydana do doręczenia kurierowi FedEx.", "Przesyłka w oddziale FedEx.",
        ])
        #expect(parcel.events.map(\.status) == [.delivered, .outForDelivery, .inTransit])
        #expect(parcel.events.map(\.place) == ["Kraków", "Kraków", "Warszawa"])
        #expect(parcel.events[0].date == instant("2026-11-20T10:05:31Z"))
        #expect(parcel.deliveredAt == instant("2026-11-20T10:05:31Z"))
        #expect(parcel.shippedAt == instant("2026-11-18T18:22:05Z"))
    }

    @Test func toleratesCapitalizedFieldNames() throws {
        let json = try JSONValue.parse(#"""
        {"ShipmentDepot":"Łódź","DeliveryDepot":"Gdańsk","ShipmentDate":"2026-11-18",
         "Events":[{"EventDate":"2026-11-19T08:00:00+0100","Depot":"Łódź","EventName":"Przesyłka w oddziale FedEx."}]}
        """#)
        let parcel = try #require(try FedExPolandNumberTracker.parcel(from: json, number: "1"))
        #expect(parcel.status == .inTransit)
        #expect(parcel.originPlace == "Łódź")
        #expect(parcel.destinationPlace == "Gdańsk")
        #expect(parcel.events.first?.place == "Łódź")
        #expect(parcel.events.first?.date == instant("2026-11-19T07:00:00Z"))
    }

    @Test func noContentMeansNotFound() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/fds2-tracking/trck-v1/info", status: 204)
        #expect(try await FedExPolandNumberTracker().track(number: "000000000000", keys: noKeys, http: makeSession(transport)) == nil)

        let emptyBody = FakeTransport()
        emptyBody.on("GET", "/fds2-tracking/trck-v1/info", status: 200, body: "  ")
        #expect(try await FedExPolandNumberTracker().track(number: "000000000000", keys: noKeys, http: makeSession(emptyBody)) == nil)

        #expect(try FedExPolandNumberTracker.parcel(from: ["events": []], number: "1") == nil)
        #expect(throws: CarrierError.self) { _ = try FedExPolandNumberTracker.parcel(from: "x", number: "1") }

        let rejected = FakeTransport()
        rejected.on("GET", "/fds2-tracking/trck-v1/info", status: 401, body: "Unauthorized")
        await #expect(throws: HTTPError.status(401, prefix: "Unauthorized")) {
            _ = try await FedExPolandNumberTracker().track(number: "1", keys: noKeys, http: makeSession(rejected))
        }
    }
}

// MARK: - DHL

@Suite struct DHLUnifiedNumberTrackerTests {
    private let keys = APIKeys(dhlAPIKey: " dhl-key ")

    @Test func availabilityFollowsKey() async {
        let tracker = DHLUnifiedNumberTracker()
        #expect(tracker.carrier == .dhl)
        #expect(!tracker.isAvailable(keys: noKeys))
        #expect(!tracker.isAvailable(keys: APIKeys(dhlAPIKey: "   ")))
        #expect(tracker.isAvailable(keys: keys))

        let transport = FakeTransport()
        do {
            _ = try await tracker.track(number: "12345678901", keys: noKeys, http: makeSession(transport))
            Issue.record("brak klucza powinien rzucić błąd")
        } catch let error as CarrierError {
            guard case .unsupported(let message) = error else {
                Issue.record("oczekiwano .unsupported, jest \(error)")
                return
            }
            #expect(message.contains("DHL"))
            #expect(message.contains("klucza API"))
        } catch {
            Issue.record("nieoczekiwany błąd \(error)")
        }
        #expect(transport.requests.isEmpty)
    }

    @Test func mapsShipment() async throws {
        let transport = FakeTransport()
        transport.on("GET", "api-eu.dhl.com/track/shipments", body: TrackerFixtures.dhlShipment)
        let parcel = try #require(try await DHLUnifiedNumberTracker().track(number: "123 4567 8901", keys: keys, http: makeSession(transport)))

        let request = try #require(transport.requests.first)
        #expect(transport.requests.count == 1)
        #expect(request.method == "GET")
        #expect(request.url.absoluteString == "https://api-eu.dhl.com/track/shipments?trackingNumber=12345678901&language=pl")
        #expect(request.headers["DHL-API-Key"] == "dhl-key")
        #expect(request.headers["Accept"] == "application/json")

        #expect(parcel.carrier == .dhl)
        #expect(parcel.isInternational == false)
        #expect(parcel.trackingNumber == "12345678901")
        // „transit” + opis „…do doręczenia” → w doręczeniu.
        #expect(parcel.status == .outForDelivery)
        #expect(parcel.rawStatus == "transit")
        #expect(parcel.statusText == "przesyłka przekazana kurierowi do doręczenia")
        #expect(parcel.statusChangedAt == instant("2026-11-20T07:15:00Z"))
        #expect(parcel.originPlace == "Warszawa")
        #expect(parcel.destinationPlace == "Kraków")
        // Okno godzinowe z `estimatedDeliveryTimeFrame` wygrywa z samym terminem (północ).
        #expect(parcel.etaFrom == instant("2026-11-20T09:00:00Z"))
        #expect(parcel.etaTo == instant("2026-11-20T13:00:00Z"))

        #expect(parcel.events.count == 3)
        #expect(parcel.events.map(\.status) == [.outForDelivery, .inTransit, .created])
        #expect(parcel.events.map(\.code) == ["transit", "transit", "pre-transit"])
        #expect(parcel.events.map(\.place) == ["Kraków", "Warszawa", nil])
        #expect(parcel.events[1].title == "przesyłka przyjęta w terminalu nadawczym DHL")
        #expect(parcel.events[2].date == instant("2026-11-19T11:05:00Z"))
        #expect(parcel.shippedAt == instant("2026-11-19T22:40:00Z"))
    }

    @Test func statusCodeMapping() {
        typealias T = DHLUnifiedNumberTracker
        #expect(T.status(code: "pre-transit", description: "DHL otrzymał dane elektroniczne przesyłki.") == .created)
        #expect(T.status(code: "transit", description: "przesyłka przyjęta w terminalu nadawczym DHL") == .inTransit)
        #expect(T.status(code: "transit", description: "przesyłka oczekuje na odbiór w DHL POP") == .readyForPickup)
        #expect(T.status(code: "transit", description: "The shipment is out for delivery") == .outForDelivery)
        // Opis sugerujący doręczenie nie nadpisuje „transit” — tylko dwa stany pośrednie.
        #expect(T.status(code: "transit", description: "przesyłka doręczona do sortowni") == .inTransit)
        #expect(T.status(code: "TRANSIT", description: nil) == .inTransit)
        #expect(T.status(code: "delivered", description: "przesyłka doręczona do odbiorcy") == .delivered)
        #expect(T.status(code: "delivered", description: nil) == .delivered)
        #expect(T.status(code: "failure", description: "przesyłka w drodze") == .exception)
        #expect(T.status(code: "unknown", description: "przesyłka doręczona") == .delivered)
        #expect(T.status(code: "unknown", description: "???") == .unknown)
        #expect(T.status(code: nil, description: nil) == .unknown)
    }

    @Test func estimatedDeliveryAsObjectAndStatusOnlyShipment() throws {
        let json = try JSONValue.parse(#"""
        {"shipments":[{"id":"1","status":{"timestamp":"2026-11-20T12:00:00+01:00","statusCode":"delivered","description":"Delivered"},
          "estimatedTimeOfDelivery":{"estimatedFrom":"2026-11-20T09:00:00+01:00","estimatedThrough":"2026-11-20T17:00:00+01:00"}}]}
        """#)
        let parcel = try #require(DHLUnifiedNumberTracker.parcel(from: json, number: "1"))
        #expect(parcel.etaFrom == instant("2026-11-20T08:00:00Z"))
        #expect(parcel.etaTo == instant("2026-11-20T16:00:00Z"))
        // Bez `events[]` bieżący status staje się jedynym zdarzeniem historii.
        #expect(parcel.events.count == 1)
        #expect(parcel.events.first?.title == "Delivered")
        #expect(parcel.status == .delivered)
        #expect(parcel.deliveredAt == instant("2026-11-20T11:00:00Z"))

        let frameOnly = try JSONValue.parse(#"""
        {"shipments":[{"status":{"statusCode":"transit","description":"w drodze"},
          "estimatedDeliveryTimeFrame":{"estimatedFrom":"2026-11-21T08:00:00Z","estimatedThrough":"2026-11-21T16:00:00Z"}}]}
        """#)
        let framed = try #require(DHLUnifiedNumberTracker.parcel(from: frameOnly, number: "1"))
        #expect(framed.etaFrom == instant("2026-11-21T08:00:00Z"))
        #expect(framed.etaTo == instant("2026-11-21T16:00:00Z"))

        // Sam termin jako napis: początek znany, końca przedziału nie ma.
        let stringOnly = try JSONValue.parse(#"{"shipments":[{"status":{"statusCode":"transit","description":"w drodze"},"estimatedTimeOfDelivery":"2026-11-21T00:00:00"}]}"#)
        let single = try #require(DHLUnifiedNumberTracker.parcel(from: stringOnly, number: "1"))
        #expect(single.etaFrom == instant("2026-11-20T23:00:00Z"))
        #expect(single.etaTo == nil)
    }

    @Test func notFoundAndRejections() async throws {
        let missing = FakeTransport()
        missing.on("GET", "/track/shipments", status: 404, body: TrackerFixtures.dhlNotFound)
        #expect(try await DHLUnifiedNumberTracker().track(number: "1", keys: keys, http: makeSession(missing)) == nil)

        let empty = FakeTransport()
        empty.on("GET", "/track/shipments", body: #"{"shipments":[]}"#)
        #expect(try await DHLUnifiedNumberTracker().track(number: "1", keys: keys, http: makeSession(empty)) == nil)

        for status in [401, 403] {
            let rejected = FakeTransport()
            rejected.on("GET", "/track/shipments", status: status, body: #"{"title":"Unauthorized"}"#)
            await #expect(throws: CarrierError.unsupported("Klucz API DHL został odrzucony")) {
                _ = try await DHLUnifiedNumberTracker().track(number: "1", keys: keys, http: makeSession(rejected))
            }
        }

        let limited = FakeTransport()
        limited.on("GET", "/track/shipments", status: 429, body: #"{"title":"Too many requests"}"#)
        await #expect(throws: CarrierError.rateLimited) {
            _ = try await DHLUnifiedNumberTracker().track(number: "1", keys: keys, http: makeSession(limited))
        }

        let broken = FakeTransport()
        broken.on("GET", "/track/shipments", status: 503, body: "down")
        await #expect(throws: HTTPError.status(503, prefix: "down")) {
            _ = try await DHLUnifiedNumberTracker().track(number: "1", keys: keys, http: makeSession(broken))
        }
    }
}

// MARK: - UPS

@Suite struct UPSNumberTrackerTests {
    private let keys = APIKeys(upsClientID: "ups-client", upsClientSecret: "ups-secret")

    private func makeTransport(details: String, status: Int = 200) -> FakeTransport {
        let transport = FakeTransport()
        transport.on("POST", "onlinetools.ups.com/security/v1/oauth/token", body: TrackerFixtures.upsToken)
        transport.on("GET", "onlinetools.ups.com/api/track/v1/details/", status: status, body: details)
        return transport
    }

    @Test func availabilityFollowsKeys() async {
        let tracker = UPSNumberTracker()
        #expect(tracker.carrier == .ups)
        #expect(!tracker.isAvailable(keys: noKeys))
        #expect(!tracker.isAvailable(keys: APIKeys(upsClientID: "only-id")))
        #expect(tracker.isAvailable(keys: keys))

        let transport = FakeTransport()
        do {
            _ = try await tracker.track(number: "1Z999AA10123456784", keys: APIKeys(upsClientID: "only-id"), http: makeSession(transport))
            Issue.record("brak danych powinien rzucić błąd")
        } catch let error as CarrierError {
            guard case .unsupported(let message) = error else {
                Issue.record("oczekiwano .unsupported, jest \(error)")
                return
            }
            #expect(message.contains("UPS"))
        } catch {
            Issue.record("nieoczekiwany błąd \(error)")
        }
        #expect(transport.requests.isEmpty)
    }

    @Test func requestsTokenThenDetails() async throws {
        let transport = makeTransport(details: TrackerFixtures.upsOutForDelivery)
        let tracker = UPSNumberTracker(transactionID: { "trans-1" })
        _ = try await tracker.track(number: "1z 999 aa1 01 2345 6784", keys: keys, http: makeSession(transport))

        #expect(transport.requests.count == 2)
        let token = transport.requests[0]
        #expect(token.method == "POST")
        #expect(token.url.absoluteString == "https://onlinetools.ups.com/security/v1/oauth/token")
        // Basic base64("ups-client:ups-secret")
        #expect(token.headers["Authorization"] == "Basic dXBzLWNsaWVudDp1cHMtc2VjcmV0")
        #expect(token.headers["Content-Type"] == "application/x-www-form-urlencoded")
        #expect(token.bodyText == "grant_type=client_credentials")

        let details = transport.requests[1]
        #expect(details.method == "GET")
        #expect(details.url.absoluteString
            == "https://onlinetools.ups.com/api/track/v1/details/1Z999AA10123456784?locale=pl_PL&returnSignature=false")
        #expect(details.headers["Authorization"] == "Bearer ups-access-token")
        #expect(details.headers["transId"] == "trans-1")
        #expect(details.headers["transactionSrc"] == "MyMultiParcels")
        #expect(details.headers["Accept"] == "application/json")
    }

    @Test func publicInitGeneratesUniqueTransactionIDs() async throws {
        let transport = makeTransport(details: TrackerFixtures.upsOutForDelivery)
        let tracker = UPSNumberTracker()
        _ = try await tracker.track(number: "1Z999AA10123456784", keys: keys, http: makeSession(transport))
        _ = try await tracker.track(number: "1Z999AA10123456784", keys: keys, http: makeSession(transport))
        let ids = transport.requests(containing: "/details/").compactMap { $0.headers["transId"] }
        #expect(ids.count == 2)
        #expect(Set(ids).count == 2)
        #expect(ids.allSatisfy { !$0.isEmpty })
        // Token nie jest zapamiętywany między wywołaniami.
        #expect(transport.requests(containing: "/oauth/token").count == 2)
    }

    @Test func mapsOutForDelivery() async throws {
        let transport = makeTransport(details: TrackerFixtures.upsOutForDelivery)
        let parcel = try #require(try await UPSNumberTracker().track(number: "1Z999AA10123456784", keys: keys, http: makeSession(transport)))

        #expect(parcel.carrier == .ups)
        #expect(parcel.trackingNumber == "1Z999AA10123456784")
        #expect(parcel.status == .outForDelivery)
        #expect(parcel.rawStatus == "O")
        #expect(parcel.statusText == "Wydano do doręczenia")
        #expect(parcel.originPlace == "KOELN")
        #expect(parcel.destinationPlace == "KRAKOW")
        #expect(parcel.isInternational == true)
        // Planowany termin (SDD) z oknem godzinowym.
        #expect(parcel.etaFrom == instant("2026-11-21T09:00:00Z"))
        #expect(parcel.etaTo == instant("2026-11-21T13:00:00Z"))
        #expect(parcel.deliveredAt == nil)

        #expect(parcel.events.count == 5)
        #expect(parcel.events.map(\.code) == ["OT", "AR", "DP", "OR", "MP"])
        #expect(parcel.events.map(\.status) == [.outForDelivery, .inTransit, .inTransit, .inTransit, .created])
        // Za granicą miejscowość dostaje kod kraju — po nim mapa trasy rozpoznaje miejsca spoza Polski.
        #expect(parcel.events.map(\.place) == ["Kraków", "Kraków", "Koeln, DE", "Koeln, DE", nil])
        #expect(parcel.events[0].title == "Wydano do doręczenia")
        // yyyyMMdd + HHmmss jako czas polski.
        #expect(parcel.events[0].date == instant("2026-11-21T05:15:00Z"))
        #expect(parcel.events[4].date == instant("2026-11-19T09:12:00Z"))
        #expect(parcel.shippedAt == instant("2026-11-19T16:45:00Z"))
    }

    @Test func mapsDeliveredWithActualDeliveryDate() async throws {
        let transport = makeTransport(details: TrackerFixtures.upsDelivered)
        let parcel = try #require(try await UPSNumberTracker().track(number: "1Z999AA10123456784", keys: keys, http: makeSession(transport)))
        #expect(parcel.status == .delivered)
        #expect(parcel.rawStatus == "D")
        #expect(parcel.statusText == "Doręczono")
        #expect(parcel.deliveredAt == instant("2026-11-21T10:42:07Z"))
        #expect(parcel.etaFrom == nil)
        #expect(parcel.etaTo == nil)
        #expect(parcel.events.map(\.status) == [.delivered, .exception])
        #expect(parcel.originPlace == nil)
    }

    @Test func rescheduledDateOverridesEarlierScheduleAndUsesSummerTime() throws {
        let json = try JSONValue.parse(#"""
        {"trackResponse":{"shipment":[{"package":[{
          "currentStatus":{"type":"I"},
          "deliveryDate":[{"type":"SDD","date":"20260713"},{"type":"RDD","date":"20260715"}],
          "deliveryTime":{"type":"EDW","startTime":"083000","endTime":"123000"}
        }]}]}}
        """#)
        let parcel = try #require(UPSNumberTracker.parcel(from: json, number: "DEMO"))
        #expect(parcel.isInternational == nil)
        #expect(parcel.etaFrom == instant("2026-07-15T08:30:00+02:00"))
        #expect(parcel.etaTo == instant("2026-07-15T12:30:00+02:00"))
    }

    @Test func endOfDayDoesNotStartDeliveryWindowAtMidnight() throws {
        let json = try JSONValue.parse(#"""
        {"trackResponse":{"shipment":[{"package":[{
          "currentStatus":{"type":"I"},
          "deliveryDate":[{"type":"RDD","date":"20260231"},{"type":"SDD","date":"20260227"}],
          "deliveryTime":{"type":"EOD","endTime":"235900"}
        }]}]}}
        """#)
        let parcel = try #require(UPSNumberTracker.parcel(from: json, number: "DEMO"))
        #expect(parcel.etaFrom == instant("2026-02-27T00:00:00+01:00"))
        #expect(parcel.etaTo == nil)
    }

    @Test func upsDoubleEscapedDescriptionsAndPlacesInAPI() throws {
        let json = try JSONValue.parse(#"""
        {"trackResponse":{"shipment":[{"package":[{
          "currentStatus":{"type":"X","description":"Op&amp;oacute;źniona"},
          "activity":[{"status":{"type":"X","description":"Op&amp;#243;źnienie"},
                       "location":{"address":{"city":"Wroc&amp;lstrok;aw","countryCode":"PL"}}}]
        }]}]}}
        """#)
        let parcel = try #require(UPSNumberTracker.parcel(from: json, number: "DEMO"))
        #expect(parcel.statusText == "Opóźniona")
        #expect(parcel.events.first?.title == "Opóźnienie")
        #expect(parcel.events.first?.place == "Wrocław")
    }

    @Test func explicitCustomsClearanceCorrectsGenericExceptionInAPI() throws {
        let json = try JSONValue.parse(#"""
        {"trackResponse":{"shipment":[{"package":[{
          "currentStatus":{"type":"X","description":"Exception"},
          "activity":[{"status":{"type":"X","description":"Przesyłka przeszła odpraw&#281; celną."}}]
        }]}]}}
        """#)
        let parcel = try #require(UPSNumberTracker.parcel(from: json, number: "DEMO"))
        #expect(parcel.status == .inTransit)
        #expect(parcel.statusText == "Przesyłka przeszła odprawę celną.")
        #expect(parcel.events.first?.status == .inTransit)
        #expect(parcel.rawStatus == "X")
    }

    @Test func statusFallsBackToDescriptionWhenTypeIsUnknown() throws {
        let json = try JSONValue.parse(#"""
        {"trackResponse":{"shipment":[{"package":[{"activity":[
          {"status":{"type":"ZZ","description":"Out For Delivery Today","code":"OF"},"date":"20261121","time":"0615"},
          {"status":{"description":"Arrived at Facility"},"date":"20261120"}
        ]}]}]}}
        """#)
        let parcel = try #require(UPSNumberTracker.parcel(from: json, number: "1"))
        #expect(parcel.events.map(\.status) == [.outForDelivery, .inTransit])
        #expect(parcel.status == .outForDelivery)
        #expect(parcel.rawStatus == "ZZ")
        #expect(parcel.statusText == "Out For Delivery Today")
        #expect(parcel.events[0].date == instant("2026-11-21T05:15:00Z"))
        #expect(parcel.events[1].date == instant("2026-11-19T23:00:00Z"))
    }

    @Test func notFoundVariants() async throws {
        let missing = makeTransport(details: TrackerFixtures.upsNotFound, status: 404)
        #expect(try await UPSNumberTracker().track(number: "1Z0000000000000000", keys: keys, http: makeSession(missing)) == nil)

        // Błędny numer: 400 z listą błędów.
        let invalid = makeTransport(details: #"{"response":{"errors":[{"code":"TV1002","message":"Invalid inquiry number"}]}}"#, status: 400)
        #expect(try await UPSNumberTracker().track(number: "X", keys: keys, http: makeSession(invalid)) == nil)

        // 200 z ostrzeżeniem zamiast paczki.
        let warning = makeTransport(details: #"{"trackResponse":{"shipment":[{"inquiryNumber":"1Z0000000000000000","warnings":[{"code":"TW0001","message":"Tracking Information Not Found"}]}]}}"#)
        #expect(try await UPSNumberTracker().track(number: "1Z0000000000000000", keys: keys, http: makeSession(warning)) == nil)
    }

    @Test func rejectedCredentialsAndServerErrors() async {
        let badToken = FakeTransport()
        badToken.on("POST", "/security/v1/oauth/token", status: 401, body: TrackerFixtures.upsInvalidCredentials)
        await #expect(throws: CarrierError.unsupported("Dane dostępowe API UPS zostały odrzucone")) {
            _ = try await UPSNumberTracker().track(number: "1Z999AA10123456784", keys: keys, http: makeSession(badToken))
        }
        // Po odrzuceniu tokenu nie pytamy o przesyłkę.
        #expect(badToken.requests.count == 1)

        let expired = makeTransport(details: TrackerFixtures.upsInvalidCredentials, status: 401)
        await #expect(throws: CarrierError.unsupported("Dane dostępowe API UPS zostały odrzucone")) {
            _ = try await UPSNumberTracker().track(number: "1Z999AA10123456784", keys: keys, http: makeSession(expired))
        }

        // Limit i awaria serwera też niosą listę błędów, ale to nie „nie znaleziono”.
        let limited = makeTransport(details: #"{"response":{"errors":[{"code":"10429","message":"Too Many Requests"}]}}"#, status: 429)
        await #expect(throws: CarrierError.rateLimited) {
            _ = try await UPSNumberTracker().track(number: "1Z999AA10123456784", keys: keys, http: makeSession(limited))
        }

        let down = makeTransport(details: #"{"response":{"errors":[{"code":"TW0500","message":"Internal error"}]}}"#, status: 500)
        await #expect(throws: HTTPError.self) {
            _ = try await UPSNumberTracker().track(number: "1Z999AA10123456784", keys: keys, http: makeSession(down))
        }

        let noToken = FakeTransport()
        noToken.on("POST", "/security/v1/oauth/token", body: #"{"status":"approved"}"#)
        await #expect(throws: CarrierError.unexpectedResponse("brak access_token w odpowiedzi UPS")) {
            _ = try await UPSNumberTracker().track(number: "1Z999AA10123456784", keys: keys, http: makeSession(noToken))
        }
    }
}

// MARK: - FedEx (oficjalne API)

@Suite struct FedExNumberTrackerTests {
    private let keys = APIKeys(fedexClientID: "fedex-client", fedexClientSecret: "fedex/secret+1")

    private func makeTransport(track: String, status: Int = 200) -> FakeTransport {
        let transport = FakeTransport()
        transport.on("POST", "apis.fedex.com/oauth/token", body: TrackerFixtures.fedexToken)
        transport.on("POST", "apis.fedex.com/track/v1/trackingnumbers", status: status, body: track)
        return transport
    }

    @Test func availabilityFollowsKeys() async {
        let tracker = FedExNumberTracker()
        #expect(tracker.carrier == .fedex)
        #expect(!tracker.isAvailable(keys: noKeys))
        #expect(tracker.isAvailable(keys: keys))
        #expect(FedExPolandNumberTracker().isAvailable(keys: noKeys))

        let transport = FakeTransport()
        do {
            _ = try await tracker.track(number: "123456789012", keys: noKeys, http: makeSession(transport))
            Issue.record("brak danych powinien rzucić błąd")
        } catch let error as CarrierError {
            guard case .unsupported(let message) = error else {
                Issue.record("oczekiwano .unsupported, jest \(error)")
                return
            }
            #expect(message.contains("FedEx"))
        } catch {
            Issue.record("nieoczekiwany błąd \(error)")
        }
        #expect(transport.requests.isEmpty)
    }

    @Test func requestsTokenThenTrack() async throws {
        let transport = makeTransport(track: TrackerFixtures.fedexInTransit)
        _ = try await FedExNumberTracker().track(number: "1234 5678 9012", keys: keys, http: makeSession(transport))

        #expect(transport.requests.count == 2)
        let token = transport.requests[0]
        #expect(token.method == "POST")
        #expect(token.url.absoluteString == "https://apis.fedex.com/oauth/token")
        #expect(token.headers["Content-Type"] == "application/x-www-form-urlencoded")
        #expect(token.headers["Authorization"] == nil)
        #expect(token.bodyText == "grant_type=client_credentials&client_id=fedex-client&client_secret=fedex%2Fsecret%2B1")
        #expect(token.formFields == ["grant_type": "client_credentials", "client_id": "fedex-client", "client_secret": "fedex/secret+1"])

        let track = transport.requests[1]
        #expect(track.method == "POST")
        #expect(track.url.absoluteString == "https://apis.fedex.com/track/v1/trackingnumbers")
        #expect(track.headers["Authorization"] == "Bearer fedex-access-token")
        #expect(track.headers["X-locale"] == "pl_PL")
        #expect(track.headers["Content-Type"] == "application/json")
        #expect(track.bodyJSON == [
            "includeDetailedScans": true,
            "trackingInfo": [["trackingNumberInfo": ["trackingNumber": "123456789012"]]],
        ])
    }

    @Test func mapsInTransit() async throws {
        let transport = makeTransport(track: TrackerFixtures.fedexInTransit)
        let parcel = try #require(try await FedExNumberTracker().track(number: "123456789012", keys: keys, http: makeSession(transport)))

        #expect(parcel.carrier == .fedex)
        #expect(parcel.trackingNumber == "123456789012")
        #expect(parcel.status == .inTransit)
        #expect(parcel.rawStatus == "IT")
        #expect(parcel.statusText == "W drodze")
        #expect(parcel.originPlace == "MEMPHIS")
        #expect(parcel.destinationPlace == "WARSZAWA")
        // Okno doręczenia 9:00–18:00 wygrywa z pojedynczym terminem ESTIMATED_DELIVERY (18:00).
        #expect(parcel.etaFrom == instant("2026-11-21T08:00:00Z"))
        #expect(parcel.etaTo == instant("2026-11-21T17:00:00Z"))
        // ACTUAL_PICKUP ma pierwszeństwo przed SHIP.
        #expect(parcel.shippedAt == instant("2026-11-17T22:20:00Z"))
        #expect(parcel.isInternational == true)
        #expect(parcel.collectedFromSenderAt == parcel.shippedAt)
        #expect(parcel.deliveredAt == nil)

        #expect(parcel.events.count == 4)
        #expect(parcel.events.map(\.code) == ["IT", "IT", "PU", "IN"])
        #expect(parcel.events.map(\.status) == [.inTransit, .inTransit, .inTransit, .created])
        #expect(parcel.events.map(\.title) == [
            "Dotarła do placówki FedEx", "Opuściła placówkę FedEx", "Odebrano", "Informacje o przesyłce wysłane do FedEx",
        ])
        #expect(parcel.events.map(\.place) == ["ROISSY CHARLES DE GAULLE CEDEX, FR", "MEMPHIS, US", "MEMPHIS, US", nil])
        #expect(parcel.events.map(\.detail) == [nil, nil, nil, nil])
        #expect(parcel.events[0].date == instant("2026-11-19T06:35:00Z"))
        #expect(parcel.events[1].date == instant("2026-11-18T09:12:00Z"))
    }

    @Test func mapsExceptionAndDeliveredDates() throws {
        let exception = try #require(FedExNumberTracker.parcel(from: try JSONValue.parse(TrackerFixtures.fedexDeliveryException), number: "123456789012"))
        #expect(exception.status == .exception)
        #expect(exception.rawStatus == "DE")
        #expect(exception.statusText == "Wyjątek w doręczeniu")
        #expect(exception.events.first?.detail == "Odbiorca nieobecny lub firma zamknięta")
        #expect(exception.events.first?.status == .exception)
        #expect(exception.shippedAt == instant("2026-11-16T23:00:00Z"))
        #expect(exception.etaFrom == nil)

        let delivered = try JSONValue.parse(#"""
        {"output":{"completeTrackResults":[{"trackResults":[{
          "latestStatusDetail":{"code":"DL","description":"Delivered"},
          "dateAndTimes":[{"type":"ACTUAL_DELIVERY","dateTime":"2026-11-20T11:05:00+01:00"},{"type":"ACTUAL_TENDER","dateTime":"2026-11-17T10:00:00+01:00"}],
          "scanEvents":[{"date":"2026-11-20T11:05:00+01:00","eventType":"DL","eventDescription":"Delivered"}]
        }]}]}}
        """#)
        let parcel = try #require(FedExNumberTracker.parcel(from: delivered, number: "1"))
        #expect(parcel.status == .delivered)
        #expect(parcel.rawStatus == "DL")
        #expect(parcel.statusText == "Delivered")
        #expect(parcel.deliveredAt == instant("2026-11-20T10:05:00Z"))
        // Zdarzenie bez `derivedStatusCode`: kod z `eventType`.
        #expect(parcel.events.first?.code == "DL")
        #expect(parcel.events.first?.status == .delivered)

        // Nieznane kody — status z opisu po polsku; sam termin ESTIMATED_DELIVERY bez okna.
        let described = try JSONValue.parse(#"""
        {"output":{"completeTrackResults":[{"trackResults":[{
          "latestStatusDetail":{"code":"??","statusByLocale":"Gotowa do odbioru w punkcie"},
          "dateAndTimes":[{"type":"ESTIMATED_DELIVERY","dateTime":"2026-11-21T18:00:00+01:00"}]
        }]}]}}
        """#)
        let pickup = try #require(FedExNumberTracker.parcel(from: described, number: "1"))
        #expect(pickup.status == .readyForPickup)
        #expect(pickup.events.isEmpty)
        #expect(pickup.etaFrom == instant("2026-11-21T17:00:00Z"))
        #expect(pickup.etaTo == nil)
    }

    @Test func notFoundVariants() async throws {
        let missing = makeTransport(track: TrackerFixtures.fedexNotFound)
        #expect(try await FedExNumberTracker().track(number: "000000000000", keys: keys, http: makeSession(missing)) == nil)

        let invalid = makeTransport(track: #"{"errors":[{"code":"TRACKING.TRACKINGNUMBER.EMPTY","message":"Please provide tracking number."}]}"#, status: 400)
        #expect(try await FedExNumberTracker().track(number: "X", keys: keys, http: makeSession(invalid)) == nil)

        let gone = makeTransport(track: "{}", status: 404)
        #expect(try await FedExNumberTracker().track(number: "X", keys: keys, http: makeSession(gone)) == nil)

        let emptyOutput = makeTransport(track: #"{"output":{"completeTrackResults":[]}}"#)
        #expect(try await FedExNumberTracker().track(number: "X", keys: keys, http: makeSession(emptyOutput)) == nil)
    }

    @Test func rejectedCredentialsAndErrors() async {
        let badToken = FakeTransport()
        badToken.on("POST", "/oauth/token", status: 401, body: TrackerFixtures.fedexInvalidCredentials)
        await #expect(throws: CarrierError.unsupported("Dane dostępowe API FedEx zostały odrzucone")) {
            _ = try await FedExNumberTracker().track(number: "123456789012", keys: keys, http: makeSession(badToken))
        }
        #expect(badToken.requests.count == 1)

        let forbidden = makeTransport(track: #"{"errors":[{"code":"FORBIDDEN.ERROR","message":"We could not authorize your credentials."}]}"#, status: 403)
        await #expect(throws: CarrierError.unsupported("Dane dostępowe API FedEx zostały odrzucone")) {
            _ = try await FedExNumberTracker().track(number: "123456789012", keys: keys, http: makeSession(forbidden))
        }

        let limited = makeTransport(track: "{}", status: 429)
        await #expect(throws: CarrierError.rateLimited) {
            _ = try await FedExNumberTracker().track(number: "123456789012", keys: keys, http: makeSession(limited))
        }

        // 400 z innym błędem niż numer przesyłki to nie „nie znaleziono”.
        let badRequest = makeTransport(track: #"{"errors":[{"code":"INVALID.INPUT.EXCEPTION","message":"Invalid field value in the input"}]}"#, status: 400)
        await #expect(throws: HTTPError.self) {
            _ = try await FedExNumberTracker().track(number: "123456789012", keys: keys, http: makeSession(badRequest))
        }
    }
}

// MARK: - Rejestr i wspólne

@Suite struct NumberTrackersRegistryTests {
    @Test func picksTrackerPerCarrier() {
        func tracker(_ carrier: Carrier, keys: APIKeys = noKeys) -> (any NumberTracker)? {
            NumberTrackers.tracker(for: carrier, number: "123", keys: keys)
        }
        #expect(tracker(.inpost) is InPostNumberTracker)
        #expect(tracker(.dpd) is DPDNumberTracker)
        #expect(tracker(.pocztex) is PocztaPolskaNumberTracker)
        #expect(tracker(.orlen) is OrlenNumberTracker)
        #expect(tracker(.dhl) is DHLUnifiedNumberTracker)
        #expect(tracker(.ups) is UPSNumberTracker)
        #expect(tracker(.fedex) is FedExPolandNumberTracker)
        #expect(tracker(.fedex, keys: APIKeys(fedexClientID: "id", fedexClientSecret: "secret")) is FedExNumberTracker)
        // Sam identyfikator bez sekretu to jeszcze nie komplet danych.
        #expect(tracker(.fedex, keys: APIKeys(fedexClientID: "id")) is FedExPolandNumberTracker)
        #expect(tracker(.gls) == nil)
        #expect(tracker(.allegro) == nil)
        #expect(tracker(.other) == nil)
    }

    @Test func trackersReportTheirCarrierAndAvailability() {
        let allKeys = APIKeys(dhlAPIKey: "k", upsClientID: "i", upsClientSecret: "s", fedexClientID: "i", fedexClientSecret: "s")
        for carrier in Carrier.allCases {
            guard let tracker = NumberTrackers.tracker(for: carrier, number: "123", keys: noKeys) else { continue }
            #expect(tracker.carrier == carrier)
            // Bez kluczy dostępne są tylko klienty bezkluczowe; DHL i UPS są zwracane, ale niedostępne.
            #expect(tracker.isAvailable(keys: noKeys) == ![.dhl, .ups].contains(carrier))
            #expect(tracker.isAvailable(keys: allKeys))
        }
    }

    @Test func historyOrderingAndCurrentEvent() {
        func event(_ title: String, _ iso: String?, _ status: ParcelStatus? = nil) -> TrackingEvent {
            TrackingEvent(date: iso.flatMap(TolerantDate.parse), title: title, status: status)
        }
        // Lista rosnąca z remisem: przy tej samej minucie późniejszy wpis jest nowszy.
        let ascending = [event("a", "2026-01-01T10:00:00Z"), event("b", "2026-01-02T10:00:00Z"), event("c", "2026-01-02T10:00:00Z"), event("bez daty", nil)]
        #expect(TrackerSupport.newestFirst(ascending).map(\.title) == ["c", "b", "a", "bez daty"])
        // Lista malejąca z remisem: wcześniejszy wpis jest nowszy.
        let descending = [event("c", "2026-01-02T10:00:00Z"), event("b", "2026-01-02T10:00:00Z"), event("bez daty", nil), event("a", "2026-01-01T10:00:00Z")]
        #expect(TrackerSupport.newestFirst(descending).map(\.title) == ["c", "b", "a", "bez daty"])
        #expect(TrackerSupport.newestFirst([]).isEmpty)

        let history = [event("info", "2026-01-03T10:00:00Z"), event("nieznane", "2026-01-02T10:00:00Z", .unknown), event("doręczona", "2026-01-01T10:00:00Z", .delivered)]
        #expect(TrackerSupport.currentEvent(of: history)?.title == "doręczona")
        #expect(TrackerSupport.currentEvent(of: [event("info", nil)])?.title == "info")
        #expect(TrackerSupport.currentEvent(of: []) == nil)

        var parcel = Parcel(carrier: .dpd, trackingNumber: "1")
        TrackerSupport.applyHistory(history.reversed(), to: &parcel)
        #expect(parcel.events.map(\.title) == ["info", "nieznane", "doręczona"])
        #expect(parcel.status == .delivered)
        #expect(parcel.statusText == "doręczona")
    }

    @Test func supportHelpers() {
        #expect(TrackerSupport.tableStatus("p_nad", carrier: .pocztex) == .inTransit)
        #expect(TrackerSupport.tableStatus("Nadanie", carrier: .pocztex) == nil)
        #expect(TrackerSupport.tableStatus(nil, carrier: .ups) == nil)
        #expect(TrackerSupport.describedStatus("Przesyłka doręczona") == .delivered)
        #expect(TrackerSupport.describedStatus("???") == nil)
        #expect(TrackerSupport.describedStatus("  ") == nil)
        #expect(TrackerSupport.known(.unknown) == nil)
        #expect(TrackerSupport.known(.created) == .created)
        #expect(TrackerSupport.splitPostalLine("30-552 Kraków") == ("30-552", "Kraków"))
        #expect(TrackerSupport.splitPostalLine("00-001 Warszawa Śródmieście") == ("00-001", "Warszawa Śródmieście"))
        #expect(TrackerSupport.splitPostalLine("Kraków") == (nil, "Kraków"))
        #expect(TrackerSupport.splitPostalLine("30-552") == ("30-552", nil))
        #expect(TrackerSupport.splitPostalLine("  ") == (nil, nil))
        #expect(TrackerSupport.splitPostalLine(nil) == (nil, nil))
    }
}
