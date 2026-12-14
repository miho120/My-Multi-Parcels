import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

/// Atrapa publikacji danych widżetu: zapamiętuje każde wywołanie.
final class RecordingWidgetPublisher: WidgetPublisher, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [WidgetData] = []

    var published: [WidgetData] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func publish(_ data: WidgetData) {
        lock.lock()
        stored.append(data)
        lock.unlock()
    }
}

@Suite struct WidgetDataTests {
    let privateProfile = PhoneProfile(id: "p1", phone: "600100200", alias: "Prywatny", colorHex: "#0A84FF", sortIndex: 0)
    let businessProfile = PhoneProfile(id: "p2", phone: "512345678", alias: "Firma", colorHex: "#FF9F0A", sortIndex: 1)

    var accounts: [CarrierAccount] {
        [
            CarrierAccount(id: "a1", carrier: .inpost, profileID: "p1", login: "600100200"),
            CarrierAccount(id: "a2", carrier: .dpd, profileID: "p2", login: "512345678"),
            CarrierAccount(id: "a3", carrier: .gls, profileID: "p2", login: "512345678"),
        ]
    }

    func input(_ parcels: [TrackedParcel], overrides: [String: ParcelOverride] = [:], settings: AppSettings = AppSettings(),
               prefs: ListPreferences = ListPreferences(), now: Date = testNow) -> ListInput {
        ListInput(parcels: parcels, overrides: overrides, profiles: [businessProfile, privateProfile], accounts: accounts,
                  prefs: prefs, settings: settings, now: now, calendar: testCalendar)
    }

    func readyParcel() -> TrackedParcel {
        var parcel = makeParcel(.inpost, "600000000000000000000001", .readyForPickup, sender: "Sklep", changed: warsaw(2026, 12, 7, 9))
        parcel.pickupCode = "847291"
        parcel.qrCode = "P|600100200|847291"
        parcel.courierPhone = "500600700"
        parcel.pickupDeadline = warsaw(2026, 12, 9, 9)
        parcel.pickupPoint = PickupPoint(name: "WAW01A", street: "Polna 5", city: "Warszawa", hint: "Przy wejściu",
                                         location: GeoPoint(latitude: 52.2, longitude: 21.0))
        parcel.events = [TrackingEvent(date: warsaw(2026, 12, 7, 9), code: "READY", title: "Gotowa do odbioru",
                                       detail: "Kod 847291", place: "Warszawa", status: .readyForPickup)]
        var tracked = track(parcel, accounts: ["a1"])
        tracked.misses = ["a1": 1]
        tracked.changedAt = testNow
        return tracked
    }

    @Test func keepsOnlyActiveListWithoutSecrets() {
        var ready = readyParcel()
        ready.parcel.recipient = "Anna Nowak"
        let transit = track(makeParcel(.dpd, "1234567890123A", .inTransit, changed: warsaw(2026, 12, 7, 12)), accounts: ["a2"])
        let old = track(makeParcel(.inpost, "600000000000000000000002", .delivered, changed: warsaw(2026, 11, 20)), accounts: ["a1"])
        let hidden = track(makeParcel(.dpd, "1234567890124A", .inTransit, changed: warsaw(2026, 12, 7, 12)), accounts: ["a2"])
        let overrides = [
            hidden.id: ParcelOverride(id: hidden.id, isHidden: true),
            transit.id: ParcelOverride(id: transit.id, customName: "Buty"),
        ]
        let data = WidgetData.make(from: input([transit, old, hidden, ready], overrides: overrides))

        #expect(data.parcels.map(\.id) == [ready.id, transit.id])
        #expect(data.overrides.map(\.id) == [transit.id])
        #expect(data.accounts.map(\.id) == ["a1", "a2"])
        #expect(data.accounts.allSatisfy { $0.login.isEmpty })
        #expect(data.profiles.map(\.id) == ["p1", "p2"])

        let stored = data.parcels[0]
        #expect(stored.parcel.pickupCode == nil)
        #expect(stored.parcel.qrCode == nil)
        #expect(stored.parcel.courierPhone == nil)
        #expect(stored.parcel.pickupPoint?.name == "WAW01A")
        #expect(stored.parcel.pickupPoint?.location == nil)
        #expect(stored.parcel.events.first?.detail == nil)
        #expect(stored.misses.isEmpty)
        #expect(stored.changedAt == nil)

        let json = String(decoding: (try? AppJSON.encode(data)) ?? Data(), as: UTF8.self)
        #expect(!json.contains("847291"))
        #expect(!json.contains("500600700"))
        #expect(!json.contains("Anna Nowak"))
    }

    @Test func ignoresListFiltersAndUnrelatedSettings() {
        let ready = readyParcel()
        let transit = track(makeParcel(.dpd, "1234567890123A", .inTransit, changed: warsaw(2026, 12, 7, 12)), accounts: ["a2"])
        var prefs = ListPreferences()
        prefs.scope = .finished
        prefs.carriers = [.gls]
        prefs.sort = .name
        var settings = AppSettings()
        settings.theme = .dark
        settings.foregroundRefreshMinutes = 1
        let plain = WidgetData.make(from: input([ready, transit]))
        let filtered = WidgetData.make(from: input([ready, transit], settings: settings, prefs: prefs))
        #expect(plain == filtered)
    }

    @Test func refreshWithoutChangesGivesIdenticalData() {
        var ready = readyParcel()
        let before = WidgetData.make(from: input([ready]))
        ready.lastSeenAt = testNow.addingTimeInterval(900)
        ready.misses = [:]
        ready.seenAt = testNow.addingTimeInterval(60)
        let after = WidgetData.make(from: input([ready], now: testNow.addingTimeInterval(900)))
        #expect(before == after)
        #expect((try? AppJSON.encode(before)) == (try? AppJSON.encode(after)))
    }

    @Test func contentMatchesTheParcelList() {
        let ready = readyParcel()
        let transit = track(makeParcel(.dpd, "1234567890123A", .inTransit, changed: warsaw(2026, 12, 7, 12)), accounts: ["a2"])
        let overrides = [transit.id: ParcelOverride(id: transit.id, customName: "Buty")]
        let source = input([transit, ready], overrides: overrides)
        let list = ListOrganizer.organize(source).rows
        let content = WidgetContent.make(data: WidgetData.make(from: source), now: testNow, calendar: testCalendar)

        #expect(content.state == .parcels)
        #expect(content.rows.map(\.id) == list.map(\.id))
        #expect(content.rows.map(\.title) == list.map(\.title))
        #expect(content.rows.map(\.timeText) == list.map(\.timeText))
        #expect(content.rows.map(\.isUrgent) == list.map(\.isUrgent))
        #expect(content.rows[0].tag?.name == "Prywatny")
        #expect(content.rows[1].title == "Buty")
        #expect(content.rows[1].tag?.name == "Firma")
        #expect(content.toPickupCount == 1)
        #expect(content.onTheWayCount == 1)
        #expect(content.summary == "1 do odbioru · 1 w drodze")
        #expect(content.primaryCount == 1)
        #expect(content.primarySymbol == ParcelStatus.readyForPickup.symbol)
    }

    @Test func emptyStates() {
        let none = WidgetContent.make(data: nil, now: testNow, calendar: testCalendar)
        #expect(none.state == .noData)
        #expect(none.summary == "Otwórz aplikację")

        let setUp = WidgetContent.make(data: WidgetData(), now: testNow, calendar: testCalendar)
        #expect(setUp.state == .setUp)

        let empty = WidgetContent.make(data: WidgetData.make(from: input([])), now: testNow, calendar: testCalendar)
        #expect(empty.state == .empty)
        #expect(empty.summary == "Brak paczek w drodze")
        #expect(empty.primaryCount == 0)
    }

    @Test func onlyDeliveredParcelsAreSummarisedByCount() {
        let delivered = track(makeParcel(.inpost, "600000000000000000000003", .delivered, changed: warsaw(2026, 12, 8, 8)), accounts: ["a1"])
        let content = WidgetContent.make(data: WidgetData.make(from: input([delivered])), now: testNow, calendar: testCalendar)
        #expect(content.state == .parcels)
        #expect(content.summary == "1 paczka")
        #expect(content.primaryCount == 0)
    }

    @Test func timelineFollowsTheClockWithoutTheApp() {
        let ready = readyParcel()
        // Doręczona wczoraj o 20:00 — przy domyślnych 2 dniach zniknie jutro o 20:00.
        let delivered = track(makeParcel(.dpd, "1234567890125A", .delivered, changed: warsaw(2026, 12, 7, 20)), accounts: ["a2"])
        let data = WidgetData.make(from: input([ready, delivered]))
        let timeline = WidgetContent.timeline(data: data, from: testNow.addingTimeInterval(17 * 60), hours: 36, calendar: testCalendar)

        #expect(timeline.first?.date == testNow.addingTimeInterval(17 * 60))
        #expect(timeline.first?.rows.count == 2)
        #expect(timeline.count < 36)
        // Kolejne wpisy wypadają na pełne godziny i różnią się treścią.
        for (previous, next) in zip(timeline, timeline.dropFirst()) {
            #expect(previous.date < next.date)
            #expect(testCalendar.component(.minute, from: next.date) == 0)
            #expect(!previous.isSameContent(as: next))
        }
        // Termin odbioru mija jutro o 9:00.
        let expired = timeline.first { $0.date >= warsaw(2026, 12, 9, 9) }
        #expect(expired?.rows.first?.timeText == "Termin odbioru minął")
        // Doręczona znika po dwóch dniach.
        #expect(timeline.last?.rows.map(\.id) == [ready.id])
        #expect(timeline.last?.date == warsaw(2026, 12, 9, 20))

        let reload = WidgetContent.reloadDate(from: testNow.addingTimeInterval(17 * 60), hours: 36, calendar: testCalendar)
        #expect(reload == warsaw(2026, 12, 9, 22))
    }

    @Test func timelineHidesDeliveredParcelBetweenFullHours() {
        let ready = readyParcel()
        // Doręczona dziś o 9:30; przy ustawieniu „1 godz.” schodzi z listy o 10:30, nie dopiero o 11:00.
        let delivered = track(makeParcel(.dpd, "1234567890126A", .delivered, changed: warsaw(2026, 12, 8, 9, 30)), accounts: ["a2"])
        var settings = AppSettings()
        settings.keepDeliveredMinutes = 60
        let data = WidgetData.make(from: input([ready, delivered], settings: settings))
        let timeline = WidgetContent.timeline(data: data, from: testNow, hours: 2, calendar: testCalendar)

        #expect(timeline.first?.rows.count == 2)
        let next = timeline.dropFirst().first
        #expect(next?.date == warsaw(2026, 12, 8, 10, 30))
        #expect(next?.rows.map(\.id) == [ready.id])
    }

    @Test func timelineWithoutDataHasOneEntry() {
        let timeline = WidgetContent.timeline(data: nil, from: testNow, calendar: testCalendar)
        #expect(timeline.count == 1)
        #expect(timeline[0].state == .noData)
    }

    @Test func limitsTheNumberOfParcels() {
        let parcels = (0..<80).map { index in
            track(makeParcel(.dpd, String(format: "12345678901%02dA", index), .inTransit, changed: warsaw(2026, 12, 7, 12)), accounts: ["a2"])
        }
        let data = WidgetData.make(from: input(parcels))
        #expect(data.parcels.count == WidgetData.parcelLimit)
    }

    @Test func links() {
        let url = WidgetLink.parcel("inpost:600000000000000000000001")
        #expect(url.scheme == "mymultiparcels")
        #expect(WidgetLink.target(of: url) == .parcel("inpost:600000000000000000000001"))
        #expect(WidgetLink.target(of: WidgetLink.parcel("allegro:order-ab/c d&e")) == .parcel("allegro:order-ab/c d&e"))
        #expect(WidgetLink.target(of: WidgetLink.list) == .list)
        #expect(WidgetLink.target(of: URL(string: "mymultiparcels://parcel")!) == .list)
        #expect(WidgetLink.target(of: URL(string: "https://example.com/parcel?id=1")!) == nil)
    }
}

@Suite @MainActor struct WidgetPublishingTests {
    @Test func storePublishesOnlyWhenTheListChanges() async throws {
        let provider = FakeProvider(.inpost, parcels: [makeParcel(.inpost, "600000000000000000000001", .inTransit, changed: warsaw(2026, 12, 7, 9))])
        let harness = Harness(providers: [provider])
        let publisher = RecordingWidgetPublisher()
        var deps = harness.deps
        deps.widget = publisher
        let store = AppStore(deps: deps)
        #expect(publisher.published.count == 1)
        #expect(publisher.published[0].parcels.isEmpty)

        try harness.addAccount(store, carrier: .inpost)
        let afterAccount = publisher.published.count
        _ = await store.refresh(reason: .manual)
        #expect(publisher.published.count == afterAccount + 1)
        #expect(publisher.published.last?.parcels.count == 1)

        // Odświeżenie bez zmian i upływ czasu nie ruszają widżetu.
        harness.clock.advance(3600)
        _ = await store.refresh(reason: .manual)
        store.rebuild()
        store.updateSettings { $0.theme = .dark }
        #expect(publisher.published.count == afterAccount + 1)

        let id = try #require(store.parcels.first?.id)
        store.rename(id, to: "Prezent")
        #expect(publisher.published.count == afterAccount + 2)
        #expect(publisher.published.last?.overrides.first?.customName == "Prezent")

        store.setHidden(id, true)
        #expect(publisher.published.last?.parcels.isEmpty == true)
    }

    @Test func demoStoreNeverPublishes() {
        let harness = Harness()
        let publisher = RecordingWidgetPublisher()
        var deps = harness.deps
        deps.widget = publisher
        let store = AppStore(deps: deps, isDemo: true)
        store.rebuild()
        #expect(publisher.published.isEmpty)
    }
}
