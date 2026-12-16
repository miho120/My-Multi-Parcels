import Foundation
import Testing
@testable import ParcelAppCore
@testable import ParcelKit

/// Trasa na mapie dla paczki, która jedzie przez miejsca spoza wbudowanej tabeli polskich miejscowości.
@Suite struct RoutePlacesTests {
    let accessPoint = GeoPoint(latitude: 52.2301, longitude: 21.0045)
    let cologne = GeoPoint(latitude: 50.9375, longitude: 6.9603)
    let louisville = GeoPoint(latitude: 38.2527, longitude: -85.7585)

    /// Paczka UPS dodana po numerze: historia jak na stronie przewoźnika, od najnowszego zdarzenia.
    func upsParcel() -> Parcel {
        var parcel = makeParcel(.ups, "1Z999AA10123456784", .readyForPickup)
        parcel.pickupPoint = PickupPoint(name: "UPS Access Point", street: "Polna 5", city: "Warszawa", location: accessPoint)
        parcel.events = [
            TrackingEvent(date: warsaw(2026, 12, 8, 8), title: "Gotowa do odbioru", place: "Warsaw, Poland", status: .readyForPickup),
            TrackingEvent(date: warsaw(2026, 12, 7, 6), title: "Opuszczono placówkę", place: "Strykow, Poland", status: .inTransit),
            TrackingEvent(date: warsaw(2026, 12, 6, 23), title: "Skan eksportowy", place: "Koeln, Germany", status: .inTransit),
            TrackingEvent(date: warsaw(2026, 12, 6, 18), title: "Skan przy odbiorze", place: "Koeln, Germany", status: .inTransit),
            TrackingEvent(date: warsaw(2026, 12, 5, 9), title: "Opuszczono placówkę", place: "Louisville, KY, United States", status: .inTransit),
            TrackingEvent(date: warsaw(2026, 12, 4, 15), title: "Nadawca utworzył etykietę", place: "United States", status: .created),
        ]
        return parcel
    }

    func place(_ text: String) -> PlaceResolver.QualifiedPlace {
        PlaceResolver.qualified(text)!
    }

    @Test func upsTruckFollowsTheLastScanIntoTheDestinationCity() throws {
        var book = PlaceBook()
        book.record(place("Wolka Kosowska, Poland"), name: "Wólka Kosowska",
                    location: GeoPoint(latitude: 52.06, longitude: 20.85), at: testNow)
        var parcel = makeParcel(.ups, "1Z999AA10123456784", .inTransit)
        parcel.destinationPlace = "GDANSK"
        parcel.events = [
            TrackingEvent(date: warsaw(2026, 12, 16, 2), title: "Wyjechało z obiektu", place: "Wolka Kosowska, Poland"),
            TrackingEvent(date: warsaw(2026, 12, 15, 23), title: "Dotarło do obiektu", place: "Wolka Kosowska, Poland"),
            TrackingEvent(date: warsaw(2026, 12, 15, 21), title: "W drodze", place: "Warszawa, Poland"),
        ]
        let before = try #require(RouteBuilder.route(for: parcel, places: book))
        #expect(before.current?.name == "Wólka Kosowska")
        #expect(before.destination?.name == "Gdańsk")
        #expect(before.remaining.count == 2)

        parcel.status = .outForDelivery
        parcel.events.insert(TrackingEvent(date: warsaw(2026, 12, 16, 7), title: "W doręczeniu",
                                           place: "Gdansk, Poland", status: .outForDelivery), at: 0)
        let route = try #require(RouteBuilder.route(for: parcel, places: book))
        #expect(route.stops.map(\.name) == ["Warszawa", "Wólka Kosowska", "Gdańsk"])
        #expect(route.stops.map(\.role) == [.origin, .waypoint, .current])
        #expect(route.current?.location == before.destination?.location)
        #expect(route.travelled == route.allPoints)
        #expect(route.remaining.isEmpty)
        #expect(route.progress < 1)

        parcel.status = .delivered
        let delivered = try #require(RouteBuilder.route(for: parcel, places: book))
        #expect(delivered.current == nil)
        #expect(delivered.destination?.name == "Gdańsk")
        #expect(delivered.travelled == route.travelled)
        #expect(delivered.progress == 1)
    }

    @Test func cityScanDoesNotPutTheTruckAtANearbyPickupPoint() throws {
        var parcel = upsParcel()
        parcel.status = .inTransit
        parcel.events = [TrackingEvent(date: testNow, title: "W drodze", place: "Warszawa")]
        let route = try #require(RouteBuilder.route(for: parcel))
        #expect(route.stops.count == 1)
        #expect(route.current?.name == "Warszawa")
        #expect(route.current?.location == PlaceResolver.location(of: "Warszawa"))
        #expect(route.progress < 1)

        parcel.status = .readyForPickup
        let arrived = try #require(RouteBuilder.route(for: parcel))
        #expect(arrived.stops.count == 1)
        #expect(arrived.destination?.location == accessPoint)
        #expect(arrived.current == nil)
    }

    @Test func withoutLookupOnlyThePolishPartIsDrawn() {
        let route = RouteBuilder.route(for: upsParcel())
        #expect(route?.stops.map(\.name) == ["Stryków", "UPS Access Point"])
    }

    @Test func asksForPlacesTheTableDoesNotKnow() {
        let pending = RouteBuilder.placesToLocate(for: upsParcel(), places: PlaceBook(), now: testNow)
        // Od początku trasy; „Strykow, Poland” zna tabela, sam kraj („United States”) nie jest miejscowością,
        // a powtórzone miejsce pytamy raz.
        #expect(pending.map(\.query) == ["Louisville, KY, United States", "Koeln, Germany", "Warsaw, Poland"])
        #expect(pending.map(\.key) == ["louisville ky united states", "koeln germany", "warsaw poland"])
    }

    @Test func foundPlacesCompleteTheRoute() {
        var book = PlaceBook()
        book.record(place("Louisville, KY, United States"), name: "Louisville", location: louisville, at: testNow)
        book.record(place("Koeln, Germany"), name: "Kolonia", location: cologne, at: testNow)
        // Warszawy z angielską nazwą geokoder nie znalazł — trasa i tak jest kompletna.
        book.record(place("Warsaw, Poland"), name: nil, location: nil, at: testNow)

        let route = RouteBuilder.route(for: upsParcel(), places: book)
        #expect(route?.stops.map(\.name) == ["Louisville", "Kolonia", "Stryków", "UPS Access Point"])
        #expect(route?.stops.map(\.role) == [.origin, .waypoint, .waypoint, .destination])
        #expect(route?.travelled.count == 4)
        #expect(route?.progress == 1)
        #expect(RouteBuilder.placesToLocate(for: upsParcel(), places: book, now: testNow).isEmpty)
        // Po tygodniu nieznalezione miejsce sprawdzamy jeszcze raz.
        let later = testNow.addingTimeInterval(8 * 86_400)
        #expect(RouteBuilder.placesToLocate(for: upsParcel(), places: book, now: later).map(\.query) == ["Warsaw, Poland"])
    }

    @Test func foreignNameIsNotLookedUpInThePolishTable() {
        // Cieszyn leży po obu stronach granicy; z dopiskiem innego kraju nie wolno trafić w polską miejscowość.
        #expect(PlaceResolver.resolve("Cieszyn") != nil)
        #expect(RouteBuilder.locate("Cieszyn, Czech Republic", places: PlaceBook()) == nil)
        #expect(RouteBuilder.locate("Cieszyn, Poland", places: PlaceBook())?.name == "Cieszyn")
        // Zapis bez kraju działa jak dotąd.
        #expect(RouteBuilder.locate("Sortownia Wola Bykowska", places: PlaceBook())?.name == "Wola Bykowska")
    }

    @Test func geocoderNameFallsBackToTheCarrierText() {
        var book = PlaceBook()
        book.record(place("Herne-Boernig, Germany"), name: "  ", location: GeoPoint(latitude: 51.55, longitude: 7.26), at: testNow)
        #expect(book.match(place("Herne-Boernig, Germany"))?.name == "Herne-Boernig")
        // Klucz nie zależy od wielkości liter ani znaków diakrytycznych.
        #expect(book.match(place("HERNE-BOERNIG, GERMANY")) != nil)
        // Współrzędne 0,0 to brak wyniku.
        book.record(place("Koeln, Germany"), name: "Kolonia", location: GeoPoint(latitude: 0, longitude: 0), at: testNow)
        #expect(book.match(place("Koeln, Germany")) == nil)
        #expect(!book.needsLookup(place("Koeln, Germany"), now: testNow))
    }

    @Test func bookKeepsTheNewestEntries() {
        var book = PlaceBook()
        // Klucz składa się z samych liter, więc numer miejscowości zapisujemy literami.
        let letters = Array("abcdefghij")
        for index in 0..<(PlaceBook.limit + 20) {
            let suffix = String(String(index).compactMap { $0.wholeNumberValue.map { letters[$0] } })
            book.record(place("Miasto \(suffix), DE"), name: "M", location: cologne, at: testNow.addingTimeInterval(Double(index)))
        }
        #expect(book.entries.count == PlaceBook.limit)
        #expect(book.entries.values.map(\.checkedAt).min() == testNow.addingTimeInterval(20))
    }

    @Test @MainActor func storeRemembersPlacesOnThisDeviceOnly() async throws {
        let harness = Harness(trackers: [FakeTracker(.ups, parcel: upsParcel())])
        let store = harness.makeStore()
        let id = try store.addManualParcel(carrier: .ups, number: "1Z999AA10123456784")
        await store.refresh(reason: .manual)
        #expect(store.detail(for: id)?.route?.stops.map(\.name) == ["Stryków", "UPS Access Point"])

        let pending = store.placesToLocate(for: id)
        #expect(pending.map(\.query) == ["Louisville, KY, United States", "Koeln, Germany", "Warsaw, Poland"])
        store.recordLocatedPlaces([
            AppStore.LocatedPlace(place: pending[0], name: "Louisville", location: louisville),
            AppStore.LocatedPlace(place: pending[1], name: "Kolonia", location: cologne),
            AppStore.LocatedPlace(place: pending[2], name: nil, location: nil),
        ])
        #expect(store.detail(for: id)?.route?.stops.map(\.name) == ["Louisville", "Kolonia", "Stryków", "UPS Access Point"])
        #expect(store.placesToLocate(for: id).isEmpty)

        // Zostaje na urządzeniu (przeżywa ponowne uruchomienie), nie trafia do iCloud ani do eksportu.
        #expect(harness.makeStore().detail(for: id)?.route?.stops.count == 4)
        let exported = String(decoding: try #require(store.exportConfig()), as: UTF8.self)
        #expect(!exported.contains("Kolonia"))
        #expect(!exported.contains("koeln"))

        // Bez mapy niczego nie sprawdzamy.
        store.updateSettings { $0.showMap = false }
        store.recordLocatedPlaces([])
        #expect(store.placesToLocate(for: id).isEmpty)

        store.eraseAll()
        #expect(store.placeBook.isEmpty)
        #expect(harness.makeStore().placeBook.isEmpty)
    }
}
