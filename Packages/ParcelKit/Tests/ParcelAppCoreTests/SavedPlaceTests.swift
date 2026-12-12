import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

extension PlaceReminderTests {
    @Test @MainActor func legacyHomeKeepsItsAddressRadiusAndIdentity() throws {
        let harness = Harness()
        harness.makeStore().updateSettings {
            $0.homeReminderEnabled = true
            $0.homeRadius = 750
        }
        let old = Data(#"{"home":{"location":{"latitude":52.25,"longitude":21},"label":"Polna 5","savedAt":2000}}"#.utf8)
        try harness.files.write(AppStore.placesFile, old)
        let store = AppStore(deps: harness.deps)
        let place = try #require(store.homePlace)
        #expect(place.location == home)
        #expect(place.label == "Polna 5")
        #expect(place.radius == 750)
        #expect(place.displayName == "Dom")
        #expect(store.settings.homeReminderEnabled)
        #expect(!store.canAddPlace)
        #expect(harness.makeStore().homePlace == place)

        store.updateSettings { $0.homeRadius = 300 }
        let restored = try #require(harness.makeStore().homePlace)
        #expect(restored.id == place.id)
        #expect(restored.radius == 300)
    }

    @Test @MainActor func firstPlaceIsFreeAndExtraPlacesSurviveExpiration() async throws {
        let harness = Harness(providers: [FakeProvider(.inpost, parcels: [ready("1", at: lockerA).parcel])])
        let store = AppStore(deps: harness.deps)
        try harness.addAccount(store, carrier: .inpost)
        await store.refresh(reason: .manual)
        let first = SavedPlace(location: home, savedAt: testNow, name: "  Baza  ", radius: 300)
        var extra = SavedPlace(location: lockerB, label: "Prywatna 123", savedAt: testNow, name: "Biuro", radius: 750)
        #expect(store.canAddPlace)
        #expect(store.savePlace(first))
        #expect(!store.settings.homeReminderEnabled)
        #expect(store.homePlace?.name == "Baza")
        #expect(!store.canAddPlace)
        #expect(!store.savePlace(extra))

        store.setProAccess(true)
        #expect(store.canAddPlace)
        #expect(store.savePlace(extra))
        store.updateSettings {
            $0.nearPickupReminderEnabled = true
            $0.homeReminderEnabled = true
        }
        await store.updateRemindersAndBadge()
        let active = harness.poster.pending.filter { $0.kind == .placeReminder }
        #expect(active.count == 3)
        #expect(active.contains { $0.region == NotificationRegion(center: lockerB, radius: 750) })
        #expect(active.contains { $0.region == NotificationRegion(center: home, radius: 300) })
        for note in active {
            let text = note.id + note.title + (note.subtitle ?? "") + note.body
            #expect(!text.contains("Prywatna"))
            #expect(!text.contains("Biuro"))
            #expect(!text.contains("Baza"))
        }
        let exported = try #require(store.exportConfig())
        for data in harness.cloud.allValues + [exported] {
            let text = String(decoding: data, as: UTF8.self)
            #expect(!text.contains("Prywatna"))
            #expect(!text.contains("Biuro"))
            #expect(!text.contains("52.40637"))
            #expect(!text.contains(first.id))
        }

        store.setProAccess(false)
        await store.updateRemindersAndBadge()
        #expect(store.savedPlaces == [first, extra])
        #expect(store.canUsePlace(first.id))
        #expect(!store.canUsePlace(extra.id))
        let free = harness.poster.pending.filter { $0.kind == .placeReminder }
        #expect(free == active.filter { $0.region?.center != lockerB })
        extra.name = "Praca"
        #expect(!store.savePlace(extra))
        #expect(AppStore(deps: harness.deps).savedPlaces == store.savedPlaces)
        store.setProAccess(true)
        #expect(store.savePlace(extra))
        #expect(store.savedPlaces == [first, extra])
        await store.updateRemindersAndBadge()
        #expect(harness.poster.pending.filter { $0.kind == .placeReminder } == active)

        store.setProAccess(false)
        store.removePlace(first.id)
        #expect(store.canUsePlace(extra.id))
        #expect(store.settings.homeRadius == 750)
        #expect(harness.makeStore().savedPlaces == [extra])
        store.removePlace(extra.id)
        #expect(store.savedPlaces.isEmpty)
        #expect(!store.settings.homeReminderEnabled)
        #expect(harness.files.read(AppStore.placesFile) == nil)
        await store.updateRemindersAndBadge()
        #expect(harness.poster.pending.filter { $0.kind == .placeReminder } == active.filter { $0.isTimeSensitive })
    }

    @Test @MainActor func invalidAndDuplicatePlacesDoNotConsumeSlots() {
        let harness = Harness()
        let store = harness.makeStore()
        let first = SavedPlace(location: home, savedAt: testNow)
        #expect(store.savePlace(first))
        #expect(!store.savePlace(SavedPlace(location: home, savedAt: testNow, name: "Inna nazwa")))
        #expect(!store.savePlace(SavedPlace(location: GeoPoint(latitude: 0, longitude: 0), savedAt: testNow)))
        #expect(!store.savePlace(SavedPlace(location: lockerB, savedAt: testNow, radius: -10)))
        #expect(store.savedPlaces == [first])
        for index in 1..<NotificationPlanner.maxSavedPlaces {
            let site = GeoPoint(latitude: 50 + Double(index) * 0.01, longitude: 20)
            #expect(store.savePlace(SavedPlace(location: site, savedAt: testNow)))
        }
        #expect(!store.canAddPlace)
        #expect(!store.savePlace(SavedPlace(location: lockerB, savedAt: testNow)))
        var updated = first
        updated.radius = 500
        #expect(store.savePlace(updated))
        #expect(harness.makeStore().homePlace == updated)
        store.eraseAll()
        #expect(harness.makeStore().savedPlaces.isEmpty)
    }

    @Test func regionBudgetAndDeduplicationCoverBothTypesOfReminder() {
        var settings = AppSettings()
        settings.nearPickupReminderEnabled = true
        settings.homeReminderEnabled = true
        let parcels = (0..<13).map { index in
            ready("P\(index)", at: GeoPoint(latitude: 50 + Double(index) * 0.01, longitude: 20))
        }
        let duplicate = SavedPlace(location: home, savedAt: testNow)
        let shared = SavedPlace(location: GeoPoint(latitude: 50, longitude: 20), savedAt: testNow)
        let others = (0..<10).map { index in
            SavedPlace(location: GeoPoint(latitude: 51 + Double(index) * 0.01, longitude: 21), savedAt: testNow)
        }
        let notes = NotificationPlanner.placeReminders(parcels: parcels, overrides: [:], resolver: resolver,
                                                       settings: settings, savedPlaces: [shared, duplicate, duplicate] + others,
                                                       now: testNow, calendar: testCalendar)
        #expect(notes.count == 20)
        #expect(notes.filter { $0.isTimeSensitive }.count == 12)
        #expect(Set(notes.compactMap { $0.region?.center }).count == notes.count)
        #expect(Set(notes.map(\.id)).count == notes.count)
    }
}
