import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

@Suite struct PlaceReminderTests {
    let profile = PhoneProfile(id: "p1", phone: "600100200", alias: "Prywatny", colorHex: "#0A84FF")
    var resolver: ProfileResolver {
        ProfileResolver(profiles: [profile], accounts: [
            CarrierAccount(id: "a1", carrier: .inpost, profileID: "p1", login: "600100200"),
            CarrierAccount(id: "a2", carrier: .dhl, profileID: "p1", login: "600100200"),
        ], manual: [])
    }

    let lockerA = GeoPoint(latitude: 52.22977, longitude: 21.01178)
    let lockerB = GeoPoint(latitude: 52.40637, longitude: 16.92517)
    let home = GeoPoint(latitude: 52.2500, longitude: 21.0000)

    func ready(_ number: String, carrier: Carrier = .inpost, at location: GeoPoint?, name: String? = "WAW123M",
               sender: String? = "Allegro", deadline: Date? = nil) -> TrackedParcel {
        var parcel = makeParcel(carrier, number, .readyForPickup, sender: sender)
        parcel.pickupPoint = PickupPoint(name: name, street: "Polna 5", city: "Warszawa", location: location)
        parcel.pickupDeadline = deadline
        return track(parcel, accounts: [carrier == .dhl ? "a2" : "a1"])
    }

    func plan(_ parcels: [TrackedParcel], near: Bool = true, home homeOn: Bool = false, place: GeoPoint? = nil,
              overrides: [String: ParcelOverride] = [:], resolver: ProfileResolver? = nil, now: Date = testNow,
              adjust: (inout AppSettings) -> Void = { _ in }) -> [LocalNotification] {
        var settings = AppSettings()
        settings.nearPickupReminderEnabled = near
        settings.homeReminderEnabled = homeOn
        adjust(&settings)
        return NotificationPlanner.placeReminders(parcels: parcels, overrides: overrides, resolver: resolver ?? self.resolver,
                                                  settings: settings, home: place, now: now, calendar: testCalendar)
    }

    @Test func bothOptionsAreOffByDefault() {
        let settings = AppSettings()
        #expect(!settings.nearPickupReminderEnabled)
        #expect(!settings.homeReminderEnabled)
        #expect(AppSettings.nearPickupRadiusOptions.contains(settings.nearPickupRadius))
        #expect(AppSettings.homeRadiusOptions.contains(settings.homeRadius))
        // Dom sięga tak daleko jak punkt odbioru (2 km), a wcześniejsze wybory nadal są wśród skoków suwaka.
        #expect(AppSettings.homeRadiusOptions.last == AppSettings.nearPickupRadiusOptions.last)
        #expect(Set([100, 200, 500, 1000, 2000]).isSubset(of: Set(AppSettings.homeRadiusOptions)))
        #expect(AppSettings.homeRadiusOptions == AppSettings.homeRadiusOptions.sorted())
        let parcels = [ready("1", at: lockerA)]
        #expect(NotificationPlanner.placeReminders(parcels: parcels, overrides: [:], resolver: resolver, settings: settings,
                                                   home: home, now: testNow, calendar: testCalendar).isEmpty)
    }

    @Test func radiusSliderSnapsToTheNearestStep() {
        let options = AppSettings.homeRadiusOptions
        for (index, meters) in options.enumerated() {
            #expect(HomePlacePicker.radiusIndex(for: meters) == index)
            #expect(HomePlacePicker.radius(at: index) == meters)
        }
        // Wartość spoza skoków (np. ze starszego zapisu) trafia na najbliższy, a pozycje spoza suwaka na skrajne.
        #expect(HomePlacePicker.radius(at: HomePlacePicker.radiusIndex(for: 180)) == 200)
        #expect(HomePlacePicker.radius(at: HomePlacePicker.radiusIndex(for: 5)) == 100)
        #expect(HomePlacePicker.radius(at: HomePlacePicker.radiusIndex(for: 90_000)) == 2000)
        #expect(HomePlacePicker.radius(at: -3) == 100)
        #expect(HomePlacePicker.radius(at: 99) == 2000)
    }

    @Test func mapFramesTheWholeCircleAndRefusesCoarsePlacement() {
        for meters in AppSettings.homeRadiusOptions {
            // Okrąg (średnica) mieści się w kadrze z zapasem, a kadr nadal pozwala ustawić pinezkę.
            #expect(HomePlacePicker.span(forRadius: meters) >= Double(meters) * 2 * 1.5)
            #expect(HomePlacePicker.canPlace(visibleSpan: HomePlacePicker.span(forRadius: meters)))
        }
        // Kadr dobrany do okręgu nie wymaga poprawki; za ciasny albo za szeroki — tak.
        for meters in AppSettings.homeRadiusOptions {
            #expect(!HomePlacePicker.shouldReframe(visibleSpan: HomePlacePicker.span(forRadius: meters), radius: meters))
        }
        #expect(HomePlacePicker.shouldReframe(visibleSpan: 700, radius: 500))
        #expect(HomePlacePicker.shouldReframe(visibleSpan: 10_000, radius: 100))
        #expect(HomePlacePicker.canPlace(visibleSpan: HomePlacePicker.approachSpan))
        #expect(HomePlacePicker.canPlace(visibleSpan: HomePlacePicker.maxPlacementSpan))
        #expect(!HomePlacePicker.canPlace(visibleSpan: HomePlacePicker.maxPlacementSpan + 1))
        #expect(!HomePlacePicker.canPlace(visibleSpan: HomePlacePicker.fallbackSpan))
        #expect(!HomePlacePicker.canPlace(visibleSpan: 0))
        #expect(HomePlacePicker.fallbackCenter.isValid)
    }

    @Test func onlyRealMovesAndRadiusChangesNeedSaving() {
        let saved = SavedPlace(location: home, label: "Polna 5", savedAt: testNow)
        let nudged = GeoPoint(latitude: home.latitude + 0.00001, longitude: home.longitude)
        let moved = GeoPoint(latitude: home.latitude + 0.0005, longitude: home.longitude)
        #expect(!HomePlacePicker.hasChanges(saved: saved, savedRadius: 200, center: home, radius: 200))
        #expect(!HomePlacePicker.hasChanges(saved: saved, savedRadius: 200, center: nudged, radius: 200))
        #expect(HomePlacePicker.hasChanges(saved: saved, savedRadius: 200, center: moved, radius: 200))
        #expect(HomePlacePicker.hasChanges(saved: saved, savedRadius: 200, center: home, radius: 300))
        #expect(HomePlacePicker.hasChanges(saved: nil, savedRadius: 200, center: home, radius: 200))

        // Opis adresu zostaje przy pinezce po drobnym przesunięciu, a po większym trzeba go ustalić od nowa.
        #expect(HomePlacePicker.labelStillFits(anchor: home, center: nudged))
        #expect(!HomePlacePicker.labelStillFits(anchor: home, center: moved))
        #expect(!HomePlacePicker.labelStillFits(anchor: nil, center: home))
    }

    @Test func settingsFromOlderVersionDecodeWithDefaults() throws {
        let old = Data(#"{"pickupReminderEnabled": true}"#.utf8)
        let settings = try AppJSON.decode(AppSettings.self, from: old)
        #expect(!settings.nearPickupReminderEnabled)
        #expect(settings.nearPickupRadius == 500)
        #expect(!settings.homeReminderEnabled)
        #expect(settings.homeRadius == 200)
        var changed = settings
        changed.homeReminderEnabled = true
        changed.homeRadius = 500
        let back = try AppJSON.decode(AppSettings.self, from: AppJSON.encode(changed))
        #expect(back == changed)
    }

    @Test func oneReminderPerPickupPoint() {
        let notes = plan([
            ready("1", at: lockerA, deadline: warsaw(2026, 12, 10, 9, 30)),
            ready("2", at: lockerA, sender: "Zalando"),
            ready("3", carrier: .dhl, at: lockerB, name: "POZ01A", sender: nil),
        ])
        #expect(notes.count == 2)
        #expect(notes.allSatisfy { $0.kind == LocalNotification.Kind.placeReminder && $0.id.hasPrefix(NotificationPlanner.placePrefix) })
        #expect(notes.allSatisfy { $0.fireDate == nil })
        // Punkt odbioru w pobliżu to powiadomienie dla kierowcy — pokazuje się także w CarPlay.
        #expect(notes.allSatisfy { $0.showsInCar })
        #expect(notes[0].title == "2 paczki czekają w pobliżu")
        #expect(notes[0].body == "InPost · WAW123M\nPaczka od Allegro\nPaczka od Zalando\nOdbierz do: czw., 10 gru, 09:30")
        #expect(notes[0].region == NotificationRegion(center: lockerA, radius: 500))
        #expect(notes[0].parcelID == nil)
        #expect(notes[0].isTimeSensitive)
        #expect(notes[1].title == "1 paczka czeka w pobliżu")
        #expect(notes[1].body.hasPrefix("DHL · POZ01A\n"))
        #expect(notes[1].region?.center == lockerB)
        #expect(notes[1].parcelID != nil)
    }

    @Test func radiusComesFromSettings() {
        let notes = plan([ready("1", at: lockerA)]) { $0.nearPickupRadius = 2000 }
        #expect(notes[0].region?.radius == 2000)
        let wideHome = plan([ready("1", at: lockerA)], near: false, home: true, place: home) { $0.homeRadius = 2000 }
        #expect(wideHome[0].region == NotificationRegion(center: home, radius: 2000))
        let other = plan([ready("1", at: lockerA)])
        #expect(other[0].id != notes[0].id)
    }

    @Test func onlyParcelsWaitingForMeCount() {
        var transit = makeParcel(.inpost, "5", .inTransit)
        transit.pickupPoint = PickupPoint(name: "WAW9", location: lockerA)
        var sent = makeSent(.inpost, "6", .readyForPickup)
        sent.pickupPoint = PickupPoint(name: "WAW9", location: lockerA)
        var collected = makeParcel(.inpost, "7", .delivered)
        collected.pickupPoint = PickupPoint(name: "WAW9", location: lockerA)
        let noPlace = ready("8", at: nil)
        let nowhere = ready("9", at: GeoPoint(latitude: 0, longitude: 0))
        let notes = plan([track(transit, accounts: ["a1"]), track(sent, accounts: ["a1"]), track(collected, accounts: ["a1"]),
                          noPlace, nowhere])
        #expect(notes.isEmpty)
    }

    @Test func mutedParcelAndDisabledNumberAreSkipped() {
        let parcel = ready("1", at: lockerA)
        let muted = ParcelOverride(id: parcel.id, notifications: .off)
        #expect(plan([parcel], overrides: [parcel.id: muted]).isEmpty)
        var off = profile
        off.isEnabled = false
        let silent = ProfileResolver(profiles: [off], accounts: [CarrierAccount(id: "a1", carrier: .inpost, profileID: "p1", login: "x")],
                                     manual: [])
        #expect(plan([parcel], resolver: silent).isEmpty)
    }

    @Test func idDoesNotDependOnTheClock() {
        let parcels = [ready("1", at: lockerA, deadline: warsaw(2026, 12, 10, 9, 30))]
        let morning = plan(parcels)
        let evening = plan(parcels, now: testNow.addingTimeInterval(9 * 3600))
        #expect(morning == evening)
        let more = plan(parcels + [ready("2", at: lockerA)])
        #expect(more[0].id != morning[0].id)
    }

    @Test func nearestDeadlinesWinWhenThereAreTooManyPoints() {
        var parcels: [TrackedParcel] = []
        for index in 0..<(NotificationPlanner.maxPickupPlaces + 3) {
            let location = GeoPoint(latitude: 50 + Double(index) * 0.01, longitude: 20)
            parcels.append(ready("\(100 + index)", at: location, name: "P\(index)",
                                 deadline: testNow.addingTimeInterval(Double(100 - index) * 3600)))
        }
        let notes = plan(parcels)
        #expect(notes.count == NotificationPlanner.maxPickupPlaces)
        // Ostatnie na liście mają najbliższy termin, więc to one muszą się zmieścić.
        #expect(notes[0].body.hasPrefix("InPost · P\(NotificationPlanner.maxPickupPlaces + 2)\n"))
        #expect(!notes.contains { $0.body.hasPrefix("InPost · P0\n") })
    }

    @Test func homeReminderSummarisesAllWaitingParcels() {
        let parcels = [
            ready("1", at: lockerA),
            ready("2", at: lockerA),
            ready("3", carrier: .dhl, at: nil, name: nil),
        ]
        let notes = plan(parcels, near: false, home: true, place: home) { $0.homeRadius = 100 }
        #expect(notes.count == 1)
        #expect(notes[0].title == "Masz 3 paczki do odbioru")
        // Bez terminów kolejność jest stała: według identyfikatora paczki.
        #expect(notes[0].body == "DHL · Polna 5, Warszawa\nInPost · WAW123M · 2 paczki")
        #expect(notes[0].region == NotificationRegion(center: home, radius: 100))
        #expect(notes[0].parcelID == nil)
        #expect(!notes[0].isTimeSensitive)
        #expect(notes[0].showsInCar)

        let single = plan([parcels[0]], near: false, home: true, place: home)
        #expect(single[0].title == "Masz 1 paczkę do odbioru")
        #expect(single[0].parcelID == parcels[0].id)
        let five = plan((1...5).map { ready("5\($0)", at: lockerA) }, near: false, home: true, place: home)
        #expect(five[0].title == "Masz 5 paczek do odbioru")
    }

    @Test func homeReminderNeedsAPlaceAndWaitingParcels() {
        #expect(plan([ready("1", at: lockerA)], near: false, home: true, place: nil).isEmpty)
        #expect(plan([], near: false, home: true, place: home).isEmpty)
        let both = plan([ready("1", at: lockerA)], near: true, home: true, place: home)
        #expect(both.count == 2)
        #expect(Set(both.map(\.id)).count == 2)
    }

    @Test @MainActor func storeSchedulesAndKeepsHomeOnlyOnThisDevice() async throws {
        let harness = Harness(providers: [FakeProvider(.inpost, parcels: [ready("1", at: lockerA).parcel])])
        let store = harness.makeStore()
        try harness.addAccount(store, carrier: .inpost)
        await store.refresh(reason: .manual)
        #expect(!harness.poster.pending.contains { $0.kind == .placeReminder })

        store.updateSettings {
            $0.nearPickupReminderEnabled = true
            $0.homeReminderEnabled = true
        }
        store.setHomePlace(SavedPlace(location: home, label: "  Polna 5, Warszawa ", savedAt: testNow))
        await store.updateRemindersAndBadge()
        let places = harness.poster.pending.filter { $0.kind == .placeReminder }
        #expect(places.count == 2)
        #expect(places.contains { $0.region?.center == lockerA })
        #expect(places.contains { $0.region?.center == home })
        #expect(store.homePlace?.label == "Polna 5, Warszawa")

        store.setProAccess(false)
        await store.updateRemindersAndBadge()
        #expect(!harness.poster.pending.contains { $0.kind == .placeReminder })
        #expect(store.settings.homeReminderEnabled)
        store.setProAccess(true)
        await store.updateRemindersAndBadge()
        #expect(harness.poster.pending.filter { $0.kind == .placeReminder }.count == 2)

        // Dom zostaje na urządzeniu: nie ma go w iCloud ani w eksporcie, ale przeżywa ponowne uruchomienie.
        let exported = String(decoding: try #require(store.exportConfig()), as: UTF8.self)
        #expect(!exported.contains("52.25"))
        #expect(!exported.contains("Polna"))
        let restarted = harness.makeStore()
        #expect(restarted.homePlace?.location == home)

        store.setHomePlace(nil)
        await store.updateRemindersAndBadge()
        #expect(harness.poster.pending.filter { $0.kind == .placeReminder }.count == 1)
        #expect(harness.makeStore().homePlace == nil)
    }

    @Test @MainActor func overlappingUpdatesRunOneAfterAnother() async throws {
        let harness = Harness(providers: [FakeProvider(.inpost, parcels: [ready("1", at: lockerA).parcel])])
        let poster = GatedPoster()
        var deps = harness.deps
        deps.notifications = poster
        let store = AppStore(deps: deps, hasPro: true)
        try harness.addAccount(store, carrier: .inpost)
        await store.refresh(reason: .manual)
        poster.reset()

        poster.block()
        let first = Task { await store.updateRemindersAndBadge() }
        await poster.entered.wait()
        // Drugie planowanie zlecone, gdy pierwsze stoi w połowie: nie może zacząć, dopóki tamto nie skończy.
        store.updateSettings {
            $0.nearPickupReminderEnabled = true
        }
        let second = Task { await store.updateRemindersAndBadge() }
        for _ in 0..<50 {
            await Task.yield()
        }
        #expect(poster.events == ["begin pickup-reminder."])
        await poster.gate.open()
        await first.value
        await second.value
        let events = poster.events
        #expect(events.count >= 8)
        for index in stride(from: 0, to: events.count - 1, by: 2) {
            #expect(events[index].hasPrefix("begin "))
            #expect(events[index + 1] == events[index].replacingOccurrences(of: "begin ", with: "end "))
        }
        // Ostatni przebieg widział już włączoną opcję.
        #expect(poster.lastPlaces.count == 1)
    }

    @Test @MainActor func eraseForgetsHome() async throws {
        let harness = Harness()
        let store = harness.makeStore()
        store.setHomePlace(SavedPlace(location: home, savedAt: testNow))
        #expect(harness.files.read(AppStore.placesFile) != nil)
        store.eraseAll()
        #expect(store.homePlace == nil)
        #expect(harness.files.read(AppStore.placesFile) == nil)
    }
}

/// Atrapa powiadomień, która potrafi zatrzymać się w środku wymiany zaplanowanych przypomnień.
final class GatedPoster: NotificationPoster, @unchecked Sendable {
    let gate = Gate()
    let entered = Gate()
    private let lock = NSLock()
    private var log: [String] = []
    private var shouldBlock = false
    private var places: [LocalNotification] = []

    var events: [String] {
        lock.lock()
        defer { lock.unlock() }
        return log
    }

    var lastPlaces: [LocalNotification] {
        lock.lock()
        defer { lock.unlock() }
        return places
    }

    func reset() {
        lock.lock()
        log = []
        lock.unlock()
    }

    /// Następna wymiana zatrzyma się do otwarcia `gate`.
    func block() {
        lock.lock()
        shouldBlock = true
        lock.unlock()
    }

    func deliver(_ notifications: [LocalNotification]) async {}

    func replacePending(withPrefix prefix: String, by notifications: [LocalNotification]) async {
        let blocks = begin(prefix, notifications)
        if blocks {
            await entered.open()
            await gate.wait()
        }
        finish(prefix)
    }

    func setBadge(_ count: Int) async {}

    private func begin(_ prefix: String, _ notifications: [LocalNotification]) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        log.append("begin \(prefix)")
        if prefix == NotificationPlanner.placePrefix {
            places = notifications
        }
        let blocks = shouldBlock
        shouldBlock = false
        return blocks
    }

    private func finish(_ prefix: String) {
        lock.lock()
        log.append("end \(prefix)")
        lock.unlock()
    }
}
