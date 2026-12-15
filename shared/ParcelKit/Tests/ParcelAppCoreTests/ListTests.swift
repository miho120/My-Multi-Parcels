import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

@Suite struct PolishTextTests {
    @Test func plurals() {
        #expect(Phrases.parcels(1) == "1 paczka")
        #expect(Phrases.parcels(2) == "2 paczki")
        #expect(Phrases.parcels(5) == "5 paczek")
        #expect(Phrases.parcels(12) == "12 paczek")
        #expect(Phrases.parcels(22) == "22 paczki")
        #expect(Phrases.parcels(0) == "0 paczek")
        #expect(Phrases.accounts(3) == "3 konta")
        #expect(Phrases.interval(minutes: 5) == "co 5 min")
        #expect(Phrases.interval(minutes: 60) == "co godzinę")
        #expect(Phrases.interval(minutes: 120) == "co 2 godz.")
        #expect(Phrases.interval(minutes: 0) == "Wyłączone")
    }

    @Test func relativeDays() {
        let f = DayFormatter(calendar: testCalendar)
        #expect(f.relativeDay(warsaw(2026, 12, 8, 23), now: testNow) == "dziś")
        #expect(f.relativeDay(warsaw(2026, 12, 9, 1), now: testNow) == "jutro")
        #expect(f.relativeDay(warsaw(2026, 12, 10), now: testNow) == "pojutrze")
        #expect(f.relativeDay(warsaw(2026, 12, 7, 23), now: testNow) == "wczoraj")
        #expect(f.relativeDay(warsaw(2026, 12, 11), now: testNow) == "pt., 11 gru")
        #expect(f.shortDate(warsaw(2027, 1, 4), now: testNow) == "pon., 4 sty 2027")
        #expect(f.fullDate(warsaw(2026, 12, 11)) == "piątek, 11 grudnia 2026")
        #expect(f.time(warsaw(2026, 12, 8, 7, 5)) == "07:05")
    }

    @Test func agoAndRemaining() {
        let f = DayFormatter(calendar: testCalendar)
        #expect(f.ago(testNow.addingTimeInterval(-20), now: testNow) == "przed chwilą")
        #expect(f.ago(testNow.addingTimeInterval(-300), now: testNow) == "5 min temu")
        #expect(f.ago(testNow.addingTimeInterval(-3 * 3600), now: testNow) == "3 godz. temu")
        #expect(f.ago(warsaw(2026, 12, 7, 18, 30), now: testNow) == "wczoraj, 18:30")
        #expect(f.ago(warsaw(2026, 12, 5, 12), now: testNow) == "3 dni temu")
        #expect(f.remaining(until: testNow.addingTimeInterval(40 * 60), now: testNow) == "za 40 min")
        #expect(f.remaining(until: testNow.addingTimeInterval(5 * 3600), now: testNow) == "za 5 godz.")
        #expect(f.remaining(until: testNow.addingTimeInterval(3 * 86_400), now: testNow) == "za 3 dni")
        #expect(f.remaining(until: testNow.addingTimeInterval(-5), now: testNow) == "po terminie")
    }

    @Test func etaTexts() {
        let f = DayFormatter(calendar: testCalendar)
        #expect(f.etaText(ETAEstimate(from: warsaw(2026, 12, 9), source: .estimated), now: testNow) == "szac. jutro")
        let window = ETAEstimate(from: warsaw(2026, 12, 8, 12), to: warsaw(2026, 12, 8, 15), source: .carrier, hasTime: true)
        #expect(f.etaText(window, now: testNow) == "dziś 12:00–15:00")
    }
}

@Suite struct ListOrganizerTests {
    let privateProfile = PhoneProfile(id: "p1", phone: "600100200", alias: "Prywatny", colorHex: "#0A84FF", sortIndex: 0)
    let businessProfile = PhoneProfile(id: "p2", phone: "512345678", alias: "Firma", colorHex: "#FF9F0A", sortIndex: 1)

    var accounts: [CarrierAccount] {
        [
            CarrierAccount(id: "a1", carrier: .inpost, profileID: "p1", login: "600100200"),
            CarrierAccount(id: "a2", carrier: .dpd, profileID: "p2", login: "512345678"),
        ]
    }

    func sampleParcels() -> [TrackedParcel] {
        var ready = makeParcel(.inpost, "111", .readyForPickup, sender: "Allegro")
        ready.pickupDeadline = testNow.addingTimeInterval(30 * 3600)
        ready.pickupCode = "123456"
        var transit = makeParcel(.dpd, "222", .inTransit, sender: "Zalando", changed: testNow.addingTimeInterval(-3600))
        transit.etaFrom = warsaw(2026, 12, 10)
        var out = makeParcel(.dpd, "333", .outForDelivery, sender: "IKEA")
        out.etaFrom = warsaw(2026, 12, 8)
        var delivered = makeParcel(.inpost, "444", .delivered, sender: "Decathlon")
        delivered.deliveredAt = testNow.addingTimeInterval(-20 * 3600)
        var old = makeParcel(.inpost, "555", .delivered, sender: "Stara")
        old.deliveredAt = testNow.addingTimeInterval(-10 * 86_400)
        let created = makeParcel(.inpost, "666", .created, sender: "OLX", changed: testNow.addingTimeInterval(-3600))
        return [
            track(transit, accounts: ["a2"]), track(delivered, accounts: ["a1"]), track(ready, accounts: ["a1"]),
            track(old, accounts: ["a1"]), track(out, accounts: ["a2"]), track(created, accounts: ["a1"]),
        ]
    }

    func input(_ prefs: ListPreferences = ListPreferences(), overrides: [String: ParcelOverride] = [:],
               profiles: [PhoneProfile]? = nil, search: String = "") -> ListInput {
        ListInput(parcels: sampleParcels(), overrides: overrides, profiles: profiles ?? [privateProfile, businessProfile],
                  accounts: accounts, prefs: prefs, searchText: search, now: testNow, calendar: testCalendar)
    }

    @Test func internationalUPSWindowAppearsInListAndFullDeliveryDate() throws {
        var parcel = makeParcel(.ups, "DEMO", .inTransit)
        parcel.isInternational = true
        parcel.etaFrom = warsaw(2026, 12, 11, 8, 30)
        parcel.etaTo = warsaw(2026, 12, 11, 12, 30)
        let tracked = track(parcel, manual: true)
        var data = ListInput(parcels: [tracked], now: testNow, calendar: testCalendar)
        data.settings.showETALabel = true
        let row = try #require(ListOrganizer.organize(data).rows.first)
        #expect(row.etaLabel == "Pt., 11 gru 08:30–12:30")
        #expect(row.timeText == row.etaLabel)
        let detail = DetailBuilder.make(tracked: tracked, override: nil, profiles: [], settings: data.settings,
                                        canAutoTrack: true, now: testNow, calendar: testCalendar)
        #expect(detail.summaryCaption == "Planowana dostawa")
        #expect(detail.summaryValue == "piątek, 11 grudnia 2026 08:30–12:30")
    }

    @Test func recipientsOnOnePhoneAreOptionalAndSearchable() throws {
        var data = input()
        var first = makeParcel(.inpost, "111", .readyForPickup, sender: "Sklep")
        first.recipient = "Barbara Dąbrowska"
        var second = makeParcel(.dpd, "222", .inTransit, sender: "Sklep")
        second.recipient = "Adam Nowak"
        data.accounts[1].profileID = "p1"
        data.accounts[1].login = privateProfile.phone
        data.parcels = [track(first, accounts: ["a1"]), track(second, accounts: ["a2"])]
        func detail(_ data: ListInput) -> String? {
            DetailBuilder.make(tracked: data.parcels[0], override: nil, profiles: [privateProfile], settings: data.settings,
                               canAutoTrack: true, now: testNow, calendar: testCalendar).facts.first { $0.id == "recipient" }?.value
        }

        data.settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!data.settings.showRecipient)
        #expect(ListOrganizer.organize(data).rows.allSatisfy { $0.recipient == nil })
        #expect(detail(data) == nil)
        data.searchText = "dabrowska"
        #expect(ListOrganizer.organize(data).rows.isEmpty)
        data.settings.showRecipient = true
        data.settings = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(data.settings))
        #expect(ListOrganizer.organize(data).rows.map(\.trackingNumber) == ["111"])
        #expect(detail(data) == "Barbara Dąbrowska")
        data.searchText = "adam"
        #expect(ListOrganizer.organize(data).rows.map(\.recipient) == ["Adam Nowak"])
        data.settings.showRecipient = false
        #expect(ListOrganizer.organize(data).rows.isEmpty)
        #expect(detail(data) == nil)
    }

    @Test func recipientNeedsCarrierDataAndAnAttachedAccount() {
        var data = input()
        data.settings.showRecipient = true
        var manual = makeParcel(.dhl, "777", .inTransit)
        manual.recipient = "Old name"
        data.parcels = [track(manual, accounts: []), track(makeParcel(.inpost, "778", .readyForPickup), accounts: ["a1"])]
        #expect(ListOrganizer.organize(data).rows.count == 2)
        #expect(ListOrganizer.organize(data).rows.allSatisfy { $0.recipient == nil })
    }

    @Test func defaultOrderPutsActionableFirst() {
        // Domyślnie lista jest pogrupowana według statusu — każda z pięciu paczek jest tu na innym etapie.
        let snapshot = ListOrganizer.organize(input())
        #expect(snapshot.sections.map(\.rows.count) == [1, 1, 1, 1, 1])
        #expect(snapshot.rows.map(\.trackingNumber) == ["111", "333", "222", "666", "444"])
        // Bez grupowania kolejność jest ta sama, tylko w jednej sekcji.
        var flat = ListPreferences()
        flat.grouping = .none
        let ungrouped = ListOrganizer.organize(input(flat))
        #expect(ungrouped.sections.count == 1)
        #expect(ungrouped.rows.map(\.trackingNumber) == ["111", "333", "222", "666", "444"])
        #expect(snapshot.visibleCount == 5)
        #expect(snapshot.toPickupCount == 1)
        #expect(snapshot.scopeCounts[.finished] == 2)
        #expect(snapshot.scopeCounts[.all] == 6)
    }

    @Test func rowTexts() {
        let rows = ListOrganizer.organize(input()).rows
        let ready = rows[0]
        #expect(ready.title == "Allegro")
        #expect(ready.timeKind == .deadline)
        #expect(ready.timeText == "Odbierz do jutra, 16:00")
        #expect(ready.pickupCode == "123456")
        #expect(ready.tags.map(\.name) == ["Prywatny"])
        #expect(!ready.isUrgent)
        #expect(rows[1].timeText == "Dziś")
        #expect(rows[2].timeText == "Pojutrze")
        #expect(rows[2].timeKind == .eta)
        #expect(rows[3].timeText == "Czeka na nadanie")
        #expect(rows[4].timeText == "Doręczona wczoraj")
        #expect(rows[4].stage == 3)
    }

    @Test func etaLabelCarriesTheDeliveryDate() {
        let rows = ListOrganizer.organize(input()).rows
        // Kod odbioru, paczka bez terminu i paczka doręczona nie mają etykiety; termin w linii statusu zostaje bez zmian.
        #expect(rows.map(\.etaLabel) == [nil, "Dziś", "Pojutrze", nil, nil])
        #expect(rows.map(\.timeText) == ["Odbierz do jutra, 16:00", "Dziś", "Pojutrze", "Czeka na nadanie", "Doręczona wczoraj"])
        #expect(rows[0].pickupCode == "123456")
    }

    @Test func etaLabelCanBeTurnedOff() {
        var base = input()
        base.settings.showETALabel = false
        let rows = ListOrganizer.organize(base).rows
        #expect(rows.allSatisfy { $0.etaLabel == nil })
        #expect(rows[1].timeText == "Dziś")
        #expect(rows[2].timeKind == .eta)
        #expect(rows[2].eta != nil)
    }

    @Test func etaLabelMarksEstimatesAndFollowsTheirSetting() {
        var base = input()
        // Nieudana próba doręczenia bez terminu od przewoźnika: aplikacja szacuje następny dzień roboczy.
        base.parcels = [track(makeParcel(.dpd, "900", .exception, sender: "Empik"), accounts: ["a2"])]
        var row = ListOrganizer.organize(base).rows[0]
        #expect(row.etaLabel == "Szac. jutro")
        #expect(row.timeKind == .estimated)
        #expect(row.eta?.isEstimated == true)
        #expect(row.isUrgent)
        base.settings.showEstimates = false
        row = ListOrganizer.organize(base).rows[0]
        #expect(row.etaLabel == nil)
        #expect(row.eta == nil)
    }

    @Test func etaLabelShowsTheCarrierDateBeforeDispatchButYieldsToTheCode() {
        var base = input()
        // Etykieta nadawcza z terminem od przewoźnika: status mówi „Czeka na nadanie”, etykieta — kiedy dotrze.
        var announced = makeParcel(.inpost, "901", .created, sender: "OLX", changed: testNow.addingTimeInterval(-3600))
        announced.etaFrom = warsaw(2026, 12, 11)
        // Paczka do nadania z kodem: miejsce po prawej zajmuje kod.
        var toSend = makeSent(.inpost, "902", .created, recipient: "Jan", changed: testNow.addingTimeInterval(-3600))
        toSend.etaFrom = warsaw(2026, 12, 11)
        toSend.pickupCode = "654321"
        base.parcels = [track(announced, accounts: ["a1"]), track(toSend, accounts: ["a1"])]
        let incoming = ListOrganizer.organize(base).rows
        #expect(incoming.map(\.trackingNumber) == ["901"])
        #expect(incoming[0].etaLabel == "Pt., 11 gru")
        #expect(incoming[0].timeText == "Czeka na nadanie")
        #expect(incoming[0].timeKind == .info)
        base.prefs.direction = .outgoing
        let outgoing = ListOrganizer.organize(base).rows
        #expect(outgoing.map(\.trackingNumber) == ["902"])
        #expect(outgoing[0].pickupCode == "654321")
        #expect(outgoing[0].etaLabel == nil)
    }

    @Test func scopes() {
        var prefs = ListPreferences()
        prefs.scope = .finished
        #expect(ListOrganizer.organize(input(prefs)).rows.map(\.trackingNumber) == ["444", "555"])
        prefs.scope = .toPickup
        #expect(ListOrganizer.organize(input(prefs)).rows.map(\.trackingNumber) == ["111"])
        prefs.scope = .onTheWay
        #expect(ListOrganizer.organize(input(prefs)).rows.map(\.trackingNumber) == ["333", "222", "666"])
        prefs.scope = .all
        #expect(ListOrganizer.organize(input(prefs)).visibleCount == 6)
    }

    @Test func keepDeliveredSetting() {
        var base = input()
        func shows(_ number: String) -> Bool {
            ListOrganizer.organize(base).rows.contains { $0.trackingNumber == number }
        }
        base.settings.keepDeliveredMinutes = 0
        #expect(!shows("444"))
        base.settings.keepDeliveredMinutes = -1
        #expect(shows("555"))
        // „444” doręczono 20 godzin temu: 12 godzin już minęło, doba jeszcze nie.
        base.settings.keepDeliveredMinutes = 720
        #expect(!shows("444"))
        base.settings.keepDeliveredMinutes = 1440
        #expect(shows("444"))
        #expect(!shows("555"))
    }

    @Test func keepDeliveredForMinutes() {
        var fresh = makeParcel(.gls, "777", .delivered, sender: "Świeża")
        fresh.deliveredAt = testNow.addingTimeInterval(-20 * 60)
        var base = ListInput(parcels: [track(fresh)], now: testNow, calendar: testCalendar)
        base.settings.keepDeliveredMinutes = 10
        #expect(ListOrganizer.organize(base).rows.isEmpty)
        base.settings.keepDeliveredMinutes = 30
        #expect(ListOrganizer.organize(base).rows.map(\.trackingNumber) == ["777"])
        // Dokładnie po upływie czasu paczka schodzi z listy aktywnych.
        base.now = testNow.addingTimeInterval(10 * 60)
        #expect(ListOrganizer.organize(base).rows.isEmpty)
    }

    @Test func keepDeliveredOptionsAndLabels() {
        #expect(AppSettings.keepDeliveredOptions.contains(AppSettings().keepDeliveredMinutes))
        #expect(AppSettings.keepDeliveredOptions.filter { $0 > 0 }.map { Phrases.duration(minutes: $0) }
            == ["10 min", "30 min", "1 godz.", "3 godz.", "6 godz.", "12 godz.", "1 dzień", "2 dni", "3 dni", "7 dni", "14 dni"])
        #expect(Phrases.duration(minutes: 90) == "90 min")
    }

    @Test func hiddenParcels() {
        let id = Parcel.makeID(carrier: .dpd, number: "222")
        let overrides = [id: ParcelOverride(id: id, isHidden: true)]
        var snapshot = ListOrganizer.organize(input(overrides: overrides))
        #expect(snapshot.hiddenCount == 1)
        #expect(!snapshot.rows.contains { $0.id == id })
        var prefs = ListPreferences()
        prefs.showHidden = true
        snapshot = ListOrganizer.organize(input(prefs, overrides: overrides))
        #expect(snapshot.rows.first { $0.id == id }?.isHidden == true)
    }

    /// Stopka „Ukryte: N” liczy tylko paczki z bieżącego widoku i nie zmienia się po ich pokazaniu.
    @Test func hiddenCountFollowsTheView() {
        let id = Parcel.makeID(carrier: .dpd, number: "222")
        let overrides = [id: ParcelOverride(id: id, isHidden: true)]
        func counts(_ change: (inout ListPreferences) -> Void = { _ in }, search: String = "") -> [Int] {
            var result: [Int] = []
            for shown in [false, true] {
                var prefs = ListPreferences()
                change(&prefs)
                prefs.showHidden = shown
                var base = input(prefs, overrides: overrides)
                base.searchText = search
                let snapshot = ListOrganizer.organize(base)
                #expect(snapshot.hiddenCount == 1)
                #expect(snapshot.rows.contains { $0.id == id } == (shown && snapshot.hiddenInViewCount == 1))
                result.append(snapshot.hiddenInViewCount)
            }
            return result
        }
        // Paczka w drodze: widoczna w „Aktywnych” i „W drodze”, nie w „Do odbioru”, „Historii” ani w „Wysłanych”.
        #expect(counts() == [1, 1])
        #expect(counts({ $0.scope = .onTheWay }) == [1, 1])
        #expect(counts({ $0.scope = .toPickup }) == [0, 0])
        #expect(counts({ $0.scope = .finished }) == [0, 0])
        #expect(counts({ $0.direction = .outgoing }) == [0, 0])
        // Filtry numeru i przewoźnika oraz wyszukiwanie zawężają tak samo jak listę.
        #expect(counts({ $0.carriers = [.inpost] }) == [0, 0])
        #expect(counts({ $0.carriers = [.dpd] }) == [1, 1])
        #expect(counts({ $0.profileIDs = ["p1"] }) == [0, 0])
        #expect(counts({ $0.profileIDs = ["p2"] }) == [1, 1])
        #expect(counts(search: "zalando") == [1, 1])
        #expect(counts(search: "ikea") == [0, 0])
    }

    /// Schowanie ukrytych nie zmienia liczników chipów ani kolejności pozostałych wierszy.
    @Test func concealedParcelsStayOutOfCounters() {
        let id = Parcel.makeID(carrier: .dpd, number: "222")
        let overrides = [id: ParcelOverride(id: id, isHidden: true)]
        let with = ListOrganizer.organize(input(overrides: overrides))
        var parcels = sampleParcels()
        parcels.removeAll { $0.id == id }
        var without = input()
        without.parcels = parcels
        let reference = ListOrganizer.organize(without)
        #expect(with.rows.map(\.id) == reference.rows.map(\.id))
        #expect(with.scopeCounts == reference.scopeCounts)
        #expect(with.directionCounts == reference.directionCounts)
        #expect(with.carrierCounts == reference.carrierCounts)
        #expect(with.profileCounts == reference.profileCounts)
        #expect(with.hiddenInViewCount == 1)
        #expect(reference.hiddenInViewCount == 0)
    }

    @Test func deadLabelsAreAutoHidden() {
        var base = input()
        var label = makeParcel(.inpost, "777", .created)
        label.events = [TrackingEvent(date: testNow.addingTimeInterval(-9 * 86_400), title: "Utworzona", status: .created)]
        label.finalize()
        base.parcels.append(track(label, accounts: ["a1"]))
        #expect(ListOrganizer.organize(base).hiddenCount == 1)
        base.settings.hideDeadLabels = false
        #expect(ListOrganizer.organize(base).rows.contains { $0.trackingNumber == "777" })
    }

    @Test func disabledProfileHidesItsParcels() {
        var business = businessProfile
        business.isEnabled = false
        let snapshot = ListOrganizer.organize(input(profiles: [privateProfile, business]))
        #expect(snapshot.rows.allSatisfy { $0.carrier == .inpost })
        #expect(snapshot.hiddenCount == 0)
    }

    @Test func profileAndCarrierFilters() {
        var prefs = ListPreferences()
        prefs.profileIDs = ["p2"]
        #expect(ListOrganizer.organize(input(prefs)).rows.map(\.trackingNumber) == ["333", "222"])
        prefs = ListPreferences()
        prefs.carriers = [.inpost]
        #expect(ListOrganizer.organize(input(prefs)).rows.map(\.trackingNumber) == ["111", "666", "444"])
        let counts = ListOrganizer.organize(input()).profileCounts
        #expect(counts["p1"] == 3)
        #expect(counts["p2"] == 2)
    }

    @Test func search() {
        #expect(ListOrganizer.organize(input(search: "zaLAN")).rows.map(\.trackingNumber) == ["222"])
        #expect(ListOrganizer.organize(input(search: "firma")).rows.count == 2)
        #expect(ListOrganizer.organize(input(search: "nic takiego")).isEmpty)
    }

    @Test func customNameWins() {
        let id = Parcel.makeID(carrier: .dpd, number: "222")
        let snapshot = ListOrganizer.organize(input(overrides: [id: ParcelOverride(id: id, customName: "Buty")]))
        let row = snapshot.rows.first { $0.id == id }
        #expect(row?.title == "Buty")
        #expect(row?.hasCustomName == true)
        #expect(row?.subtitle == "od Zalando · 222")
    }

    @Test func sortOrders() {
        var prefs = ListPreferences()
        prefs.grouping = .none
        prefs.sort = .name
        #expect(ListOrganizer.organize(input(prefs)).rows.map(\.title) == ["Allegro", "Decathlon", "IKEA", "OLX", "Zalando"])
        prefs.sortDescending = true
        #expect(ListOrganizer.organize(input(prefs)).rows.first?.title == "Zalando")
        prefs = ListPreferences()
        prefs.grouping = .none
        prefs.sort = .carrier
        #expect(ListOrganizer.organize(input(prefs)).rows.map(\.carrier) == [.dpd, .dpd, .inpost, .inpost, .inpost])
    }

    @Test func groupingByProfileCarrierDateStatus() {
        var prefs = ListPreferences()
        prefs.grouping = .profile
        var sections = ListOrganizer.organize(input(prefs)).sections
        #expect(sections.map(\.title) == ["Prywatny", "Firma"])
        #expect(sections[0].colorHex == "#0A84FF")
        #expect(sections[1].rows.map(\.trackingNumber) == ["333", "222"])

        prefs.grouping = .carrier
        sections = ListOrganizer.organize(input(prefs)).sections
        #expect(sections.map(\.title) == ["InPost", "DPD"])
        #expect(sections[0].carrier == .inpost)

        prefs.grouping = .date
        sections = ListOrganizer.organize(input(prefs)).sections
        #expect(sections.map(\.title) == ["Do odbioru", "Dziś", "Najbliższe dni", "Bez terminu", "Zakończone"])

        prefs.grouping = .status
        prefs.collapsedSections = ["status:3"]
        sections = ListOrganizer.organize(input(prefs)).sections
        #expect(sections.map(\.title) == ["Do odbioru", "W doręczeniu", "W drodze", "Czeka na nadanie", "Doręczone"])
        #expect(sections[2].isCollapsed)
        #expect(!sections[0].isCollapsed)
    }

    @Test func urgentDeadline() {
        var base = input()
        var parcel = makeParcel(.orlen, "888", .readyForPickup)
        parcel.pickupDeadline = testNow.addingTimeInterval(5 * 3600)
        base.parcels = [track(parcel)]
        let row = ListOrganizer.organize(base).rows[0]
        #expect(row.isUrgent)
        #expect(row.timeText == "Odbierz dziś do 15:00")
        #expect(row.title == "Paczka ORLEN Paczka")
    }

    @Test func badgeIgnoresFiltersButRespectsHidden() {
        var prefs = ListPreferences()
        prefs.scope = .finished
        prefs.carriers = [.dpd]
        #expect(ListOrganizer.badgeCount(input(prefs)) == 1)
        let id = Parcel.makeID(carrier: .inpost, number: "111")
        #expect(ListOrganizer.badgeCount(input(overrides: [id: ParcelOverride(id: id, isHidden: true)])) == 0)
    }
}

@Suite struct CarrierSkinTests {
    @Test func everyCarrierHasShortUniqueCode() {
        let codes = Carrier.allCases.filter { $0 != .other }.map { CarrierSkin.skin(for: $0).code }
        #expect(Set(codes).count == codes.count)
        #expect(codes.allSatisfy { (2...3).contains($0.count) && $0 == $0.uppercased() })
        #expect(CarrierSkin.skin(for: .other).code.isEmpty)
        #expect(CarrierSkin.skin(for: .gls).codeInkHex == "#FFD101")
        #expect(CarrierSkin.skin(for: .dpd).codeInkHex == "#FFFFFF")
    }
}

@Suite struct PickupCountdownTests {
    let hour: TimeInterval = 3600

    func ready(stored: Date? = nil, deadline: Date?) -> Parcel {
        var parcel = makeParcel(.inpost, "900", .readyForPickup, sender: "Allegro")
        parcel.storedAt = stored
        parcel.pickupDeadline = deadline
        return parcel
    }

    func row(_ tracked: TrackedParcel) -> ParcelRowModel {
        let input = ListInput(parcels: [], now: testNow, calendar: testCalendar)
        return ListOrganizer.makeItem(tracked, override: nil, profiles: [], hidden: false, input: input,
                                      formatter: DayFormatter(calendar: testCalendar)).row
    }

    @Test func barShrinksFromFullToEmpty() {
        let countdown = PickupCountdown(start: testNow, deadline: testNow.addingTimeInterval(48 * hour))
        #expect(countdown.fraction(at: testNow) == 1)
        #expect(countdown.fraction(at: testNow.addingTimeInterval(12 * hour)) == 0.75)
        #expect(countdown.fraction(at: testNow.addingTimeInterval(24 * hour)) == 0.5)
        #expect(countdown.fraction(at: testNow.addingTimeInterval(48 * hour)) == 0)
        // Zegar telefonu cofnięty przed wstawienie paczki albo dawno po terminie: pasek zostaje w granicach.
        #expect(countdown.fraction(at: testNow.addingTimeInterval(-5 * hour)) == 1)
        #expect(countdown.fraction(at: testNow.addingTimeInterval(90 * hour)) == 0)
        #expect(countdown.remaining(at: testNow.addingTimeInterval(47 * hour)) == hour)
        #expect(countdown.remaining(at: testNow.addingTimeInterval(49 * hour)) == 0)
    }

    @Test func colourChangesInTheLastDayAndAfterTheDeadline() {
        let countdown = PickupCountdown(start: testNow, deadline: testNow.addingTimeInterval(48 * hour))
        #expect(countdown.phase(at: testNow) == .plenty)
        #expect(countdown.phase(at: testNow.addingTimeInterval(24 * hour - 1)) == .plenty)
        #expect(countdown.phase(at: testNow.addingTimeInterval(24 * hour)) == .ending)
        #expect(countdown.phase(at: testNow.addingTimeInterval(47 * hour)) == .ending)
        #expect(countdown.phase(at: testNow.addingTimeInterval(48 * hour)) == .expired)
        #expect(countdown.phase(at: testNow.addingTimeInterval(60 * hour)) == .expired)
    }

    /// Skala kolorów paska: zielony na początku, bursztynowy, gdy zostaje doba, czerwony przy terminie.
    @Test func colourScaleRunsFromGreenToRed() {
        let countdown = PickupCountdown(start: testNow, deadline: testNow.addingTimeInterval(72 * hour))
        #expect(countdown.heat(at: testNow) == 0)
        #expect(countdown.heat(at: testNow.addingTimeInterval(-5 * hour)) == 0)
        #expect(abs(countdown.heat(at: testNow.addingTimeInterval(24 * hour)) - 0.25) < 0.0001)
        // Doba przed terminem to środek skali, niezależnie od tego, jak długie jest całe okno.
        #expect(abs(countdown.heat(at: testNow.addingTimeInterval(48 * hour)) - 0.5) < 0.0001)
        #expect(abs(countdown.heat(at: testNow.addingTimeInterval(60 * hour)) - 0.75) < 0.0001)
        #expect(abs(countdown.heat(at: testNow.addingTimeInterval(72 * hour) - 1) - 1) < 0.001)
        #expect(countdown.heat(at: testNow.addingTimeInterval(72 * hour)) == 1)
        #expect(countdown.heat(at: testNow.addingTimeInterval(90 * hour)) == 1)

        // Kolor tylko cieplejszy z czasem, nigdy z powrotem w stronę zieleni.
        var last = -1.0
        for step in 0...144 {
            let heat = countdown.heat(at: testNow.addingTimeInterval(Double(step) * hour / 2))
            #expect(heat >= last)
            #expect((0...1).contains(heat))
            last = heat
        }

        // Okno krótsze niż doba (paczka trafiła do punktu tuż przed terminem): od razu cieplejsza połowa skali.
        let short = PickupCountdown(start: testNow, deadline: testNow.addingTimeInterval(12 * hour))
        #expect(abs(short.heat(at: testNow) - 0.75) < 0.0001)
        let day = PickupCountdown(start: testNow, deadline: testNow.addingTimeInterval(24 * hour))
        #expect(abs(day.heat(at: testNow) - 0.5) < 0.0001)
    }

    @Test func windowStartsWhenTheParcelWasStored() {
        let stored = testNow.addingTimeInterval(-10 * hour)
        let deadline = testNow.addingTimeInterval(38 * hour)
        let countdown = PickupCountdown(parcel: ready(stored: stored, deadline: deadline))
        #expect(countdown == PickupCountdown(start: stored, deadline: deadline))
    }

    @Test func withoutStoredDateTheWindowStartsAtTheFirstReadyEvent() {
        let deadline = testNow.addingTimeInterval(60 * hour)
        var parcel = ready(deadline: deadline)
        parcel.statusChangedAt = testNow.addingTimeInterval(-2 * hour)
        // Historia jest od najnowszego zdarzenia: przypomnienie o odbiorze, wstawienie do automatu, droga.
        parcel.events = [
            TrackingEvent(date: testNow.addingTimeInterval(-2 * hour), title: "Przypomnienie", status: .readyForPickup),
            TrackingEvent(date: testNow.addingTimeInterval(-12 * hour), title: "W automacie", status: .readyForPickup),
            TrackingEvent(date: testNow.addingTimeInterval(-30 * hour), title: "W drodze", status: .inTransit),
        ]
        #expect(PickupCountdown(parcel: parcel)?.start == testNow.addingTimeInterval(-12 * hour))
        // Bez historii zostaje chwila ostatniej zmiany statusu.
        parcel.events = []
        #expect(PickupCountdown(parcel: parcel)?.start == testNow.addingTimeInterval(-2 * hour))
    }

    @Test func unknownOrBrokenStartFallsBackToTheTypicalWindow() {
        let deadline = testNow.addingTimeInterval(20 * hour)
        // Nic nie wiadomo o początku: typowe 48 godzin przed terminem.
        #expect(PickupCountdown(parcel: ready(deadline: deadline))?.start == deadline.addingTimeInterval(-48 * hour))
        // Data wstawienia po terminie albo tuż przed nim to błąd w danych, nie okno na odbiór.
        let late = ready(stored: deadline.addingTimeInterval(hour), deadline: deadline)
        #expect(PickupCountdown(parcel: late)?.start == deadline.addingTimeInterval(-48 * hour))
        let tooClose = ready(stored: deadline.addingTimeInterval(-60), deadline: deadline)
        #expect(PickupCountdown(parcel: tooClose)?.start == deadline.addingTimeInterval(-48 * hour))
    }

    @Test func onlyParcelsWaitingForTheUserGetTheBar() {
        let deadline = testNow.addingTimeInterval(30 * hour)
        #expect(PickupCountdown(parcel: ready(deadline: deadline)) != nil)
        // Bez terminu nie ma czego odliczać.
        #expect(PickupCountdown(parcel: ready(deadline: nil)) == nil)
        // Paczka w drodze może mieć zapisany stary termin, ale jeszcze nie czeka.
        var transit = makeParcel(.inpost, "901", .inTransit)
        transit.pickupDeadline = deadline
        #expect(PickupCountdown(parcel: transit) == nil)
        // Na paczkę nadaną przez użytkownika czeka odbiorca.
        var sent = makeSent(.inpost, "902", .readyForPickup, recipient: "Jan")
        sent.pickupDeadline = deadline
        #expect(PickupCountdown(parcel: sent) == nil)
    }

    @Test func listRowCarriesTheCountdown() {
        let stored = testNow.addingTimeInterval(-18 * hour)
        let deadline = testNow.addingTimeInterval(30 * hour)
        let waiting = row(track(ready(stored: stored, deadline: deadline)))
        #expect(waiting.countdown == PickupCountdown(start: stored, deadline: deadline))
        #expect(!waiting.isUrgent)
        #expect(waiting.countdown?.phase(at: testNow) == .plenty)

        // Ostatnia doba: termin robi się pilny dokładnie wtedy, gdy pasek zmienia kolor.
        let ending = row(track(ready(stored: stored, deadline: testNow.addingTimeInterval(24 * hour))))
        #expect(ending.isUrgent)
        #expect(ending.countdown?.phase(at: testNow) == .ending)

        // Po terminie pasek zostaje, pusty.
        let expired = row(track(ready(stored: stored, deadline: testNow.addingTimeInterval(-hour))))
        #expect(expired.timeText == "Termin odbioru minął")
        #expect(expired.countdown?.phase(at: testNow) == .expired)
        #expect(expired.countdown?.fraction(at: testNow) == 0)

        #expect(row(track(ready(deadline: nil))).countdown == nil)
        var transit = makeParcel(.dpd, "903", .inTransit, changed: testNow.addingTimeInterval(-hour))
        transit.pickupDeadline = deadline
        #expect(row(track(transit)).countdown == nil)
        var sent = makeSent(.inpost, "904", .readyForPickup, recipient: "Jan")
        sent.pickupDeadline = deadline
        #expect(row(track(sent)).countdown == nil)
        // Paczka, która zniknęła u przewoźnika, niczego już nie odlicza.
        var gone = track(ready(stored: stored, deadline: deadline))
        gone.goneAt = testNow.addingTimeInterval(-hour)
        #expect(row(gone).countdown == nil)
    }

    @Test func detailCarriesTheSameCountdown() {
        let stored = testNow.addingTimeInterval(-18 * hour)
        let deadline = testNow.addingTimeInterval(30 * hour)
        func detail(_ parcel: Parcel) -> ParcelDetailModel {
            DetailBuilder.make(tracked: track(parcel), override: nil, profiles: [], settings: AppSettings(),
                               canAutoTrack: true, now: testNow, calendar: testCalendar)
        }
        let waiting = detail(ready(stored: stored, deadline: deadline))
        #expect(waiting.deadlineText != nil)
        #expect(waiting.countdown == PickupCountdown(start: stored, deadline: deadline))
        // Paczka nadana: termin odbiorcy jest opisany słowami, bez paska.
        var sent = makeSent(.inpost, "905", .readyForPickup, recipient: "Jan")
        sent.pickupDeadline = deadline
        #expect(detail(sent).deadlineText != nil)
        #expect(detail(sent).countdown == nil)
    }
}
