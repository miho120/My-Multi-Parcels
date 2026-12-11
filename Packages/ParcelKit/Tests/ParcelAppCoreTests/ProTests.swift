import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

@Suite struct ProGateTests {
    private func snapshot(open: Bool = true, subscribed: Bool = false, expires: Date? = nil, trial: Bool = false,
                          willRenew: Bool? = nil) -> ProSnapshot {
        var snapshot = ProSnapshot()
        snapshot.storeOpen = open
        snapshot.isSubscribed = subscribed
        snapshot.expires = expires
        snapshot.isTrial = trial
        snapshot.willRenew = willRenew
        return snapshot
    }

    private let profiles = [
        PhoneProfile(id: "a", phone: "600100200", alias: "Prywatny", colorHex: "#0A84FF", sortIndex: 0),
        PhoneProfile(id: "b", phone: "600300400", alias: "Firma", colorHex: "#FF9F0A", sortIndex: 1),
        PhoneProfile(id: "c", phone: "600500600", alias: "Mama", colorHex: "#30D158", sortIndex: 2),
    ]

    @Test func nothingIsLockedUntilTheStoreShowsPlans() {
        // Subskrypcja niewystawiona w sklepie albo pierwszy start bez sieci: nie zamykamy tego, czego nie da się kupić.
        let gate = ProGate(snapshot: ProSnapshot(), now: testNow)
        #expect(gate.hasPro)
        #expect(!gate.isEnforced)
        #expect(ProFeature.allCases.allSatisfy(gate.allows))
        #expect(gate.canAddProfile(existing: 7))
        #expect(gate.pausedProfileIDs(sorted: profiles).isEmpty)
        #expect(ProPaywall.status(snapshot: ProSnapshot(), now: testNow) == .notOffered)
    }

    @Test func freePlanKeepsOneNumber() {
        let gate = ProGate(snapshot: snapshot(), now: testNow)
        #expect(!gate.hasPro)
        #expect(gate.isEnforced)
        #expect(ProFeature.allCases.allSatisfy { !gate.allows($0) })
        #expect(gate.canAddProfile(existing: 0))
        #expect(!gate.canAddProfile(existing: 1))
        // Działa pierwszy numer z listy; kolejność ustala użytkownik.
        #expect(gate.pausedProfileIDs(sorted: profiles) == ["b", "c"])
        #expect(gate.pausedProfileIDs(sorted: Array(profiles.reversed())) == ["b", "a"])
        #expect(gate.pausedProfileIDs(sorted: []).isEmpty)
    }

    @Test func subscriptionLastsUntilItsEndPlusAShortGrace() {
        let day: TimeInterval = 24 * 3600
        #expect(ProGate(snapshot: snapshot(subscribed: true, expires: testNow.addingTimeInterval(day)), now: testNow).hasPro)
        // Odnowienie mogło nastąpić, zanim aplikacja znów zapytała sklep — kilka dni zapasu.
        #expect(ProGate(snapshot: snapshot(subscribed: true, expires: testNow.addingTimeInterval(-day)), now: testNow).hasPro)
        #expect(!ProGate(snapshot: snapshot(subscribed: true, expires: testNow.addingTimeInterval(-4 * day)), now: testNow).hasPro)
        #expect(ProGate(snapshot: snapshot(subscribed: true), now: testNow).hasPro)
        // Sama data bez aktywnej subskrypcji niczego nie daje.
        #expect(!ProGate(snapshot: snapshot(expires: testNow.addingTimeInterval(day)), now: testNow).hasPro)
    }

    @Test func demoIsNeverLocked() {
        let gate = ProGate(snapshot: snapshot(), now: testNow, isDemo: true)
        #expect(gate.hasPro)
        #expect(!gate.isEnforced)
    }

    @Test func snapshotSurvivesOlderAndNewerFiles() throws {
        // Plik urządzenia sprzed wersji z Pro.
        let old = try AppJSON.decode(DeviceSettings.self, from: Data(#"{"appLockEnabled":true}"#.utf8))
        #expect(old.appLockEnabled)
        #expect(old.pro == ProSnapshot())

        var device = DeviceSettings()
        device.pro = snapshot(subscribed: true, expires: testNow, trial: true, willRenew: false)
        device.pro.productID = ProProducts.yearly
        let decoded = try AppJSON.decode(DeviceSettings.self, from: try AppJSON.encode(device))
        #expect(decoded.pro == device.pro)

        // Nieznane i uszkodzone pola nie wywracają odczytu.
        let odd = try AppJSON.decode(ProSnapshot.self, from: Data(#"{"storeOpen":true,"expires":"x","nowe":1}"#.utf8))
        #expect(odd.storeOpen)
        #expect(odd.expires == nil)
        #expect(!odd.isSubscribed)
    }

    @Test func paywallShowsYearlyFirstWithHonestSavings() {
        let plans = ProProducts.demoPlans.reversed()
        let rows = ProPaywall.rows(for: Array(plans))
        #expect(rows.map(\.id) == [ProProducts.yearly, ProProducts.monthly])
        #expect(rows.map(\.title) == ["Rocznie", "Miesięcznie"])
        #expect(rows[0].price == "29,99 zł za rok")
        #expect(rows[0].detail == "2,50 zł miesięcznie")
        // 12 × 5,99 zł = 71,88 zł; 29,99 zł to 58,3% mniej — w dół, bez zawyżania.
        #expect(rows[0].badge == "-58%")
        #expect(rows[1].price == "5,99 zł za miesiąc")
        #expect(rows[1].detail == nil)
        #expect(rows[1].badge == nil)
        #expect(ProPaywall.defaultPlanID(Array(plans)) == ProProducts.yearly)
        #expect(ProPaywall.defaultPlanID([]) == nil)

        // Roczny nie tańszy od dwunastu miesięcznych albo brak miesięcznego: bez plakietki.
        let yearly = ProPlan(id: "y", period: .year, price: 72, priceText: "72,00 zł")
        let monthly = ProPlan(id: "m", period: .month, price: Decimal(string: "5.99") ?? 6, priceText: "5,99 zł")
        #expect(ProPaywall.rows(for: [yearly, monthly])[0].badge == nil)
        #expect(ProPaywall.rows(for: [yearly])[0].badge == nil)
        #expect(ProPaywall.rows(for: [yearly])[0].detail == nil)
        // Różnica poniżej 5% nie jest warta plakietki.
        let close = ProPlan(id: "y", period: .year, price: 70, priceText: "70,00 zł")
        #expect(ProPaywall.rows(for: [close, monthly])[0].badge == nil)
    }

    @Test func buttonAndTermsSayWhatWillBeCharged() {
        let yearly = ProProducts.demoPlans[0]
        #expect(ProPaywall.callToAction(for: yearly) == "Wypróbuj 14 dni za darmo")
        #expect(ProPaywall.terms(for: yearly) == "14 dni za darmo, potem 29,99 zł za rok. Anulujesz w każdej chwili.")

        // Kto wykorzystał okres próbny, widzi zwykły zakup — i cenę od razu.
        var monthly = ProProducts.demoPlans[1]
        monthly.trialDays = nil
        #expect(ProPaywall.callToAction(for: monthly) == "Subskrybuj")
        #expect(ProPaywall.terms(for: monthly) == "5,99 zł za miesiąc. Anulujesz w każdej chwili.")
        monthly.trialDays = 0
        #expect(ProPaywall.callToAction(for: monthly) == "Subskrybuj")
        monthly.trialDays = 1
        #expect(ProPaywall.callToAction(for: monthly) == "Wypróbuj 1 dzień za darmo")
        monthly.trialDays = 3
        #expect(ProPaywall.terms(for: monthly).hasPrefix("3 dni za darmo, potem 5,99 zł za miesiąc."))
    }

    @Test func statusTexts() {
        let end = warsaw(2026, 12, 22, 9)
        let free = ProPaywall.status(snapshot: snapshot(), now: testNow)
        #expect(free == .free)
        #expect(!free.isSubscribed)
        #expect(ProPaywall.rowValue(free) == "Plan darmowy")
        #expect(ProPaywall.statusLine(free, now: testNow, calendar: testCalendar) == nil)
        #expect(ProPaywall.rowValue(.notOffered) == "")

        let trial = ProPaywall.status(snapshot: snapshot(subscribed: true, expires: end, trial: true), now: testNow)
        #expect(trial == .trial(until: end))
        #expect(trial.isSubscribed)
        #expect(ProPaywall.rowValue(trial) == "Okres próbny")
        #expect(ProPaywall.statusLine(trial, now: testNow, calendar: testCalendar) == "Okres próbny do wt., 22 gru")

        let renewing = ProPaywall.status(snapshot: snapshot(subscribed: true, expires: end, willRenew: true), now: testNow)
        #expect(ProPaywall.rowValue(renewing) == "Aktywna")
        #expect(ProPaywall.statusLine(renewing, now: testNow, calendar: testCalendar) == "Odnowi się wt., 22 gru")
        let ending = ProPaywall.status(snapshot: snapshot(subscribed: true, expires: end, willRenew: false), now: testNow)
        #expect(ProPaywall.statusLine(ending, now: testNow, calendar: testCalendar) == "Wygasa wt., 22 gru")
        let unknown = ProPaywall.status(snapshot: snapshot(subscribed: true, expires: end), now: testNow)
        #expect(ProPaywall.statusLine(unknown, now: testNow, calendar: testCalendar) == "Opłacona do wt., 22 gru")
        #expect(ProPaywall.statusLine(.active(until: nil, willRenew: nil), now: testNow) == "Aktywna")
        #expect(ProPaywall.statusLine(.trial(until: nil), now: testNow) == "Okres próbny")

        // Subskrypcja, która skończyła się dawno temu, to znów plan darmowy.
        let lapsed = snapshot(subscribed: true, expires: testNow.addingTimeInterval(-30 * 24 * 3600), trial: true)
        #expect(ProPaywall.status(snapshot: lapsed, now: testNow) == .free)
    }

    @Test func everyFeatureHasItsTexts() {
        for feature in ProFeature.allCases {
            #expect(!feature.title.isEmpty)
            #expect(!feature.summary.isEmpty)
            #expect(!feature.symbol.isEmpty)
            #expect(feature.lockedTitle.contains("Pro"))
        }
        #expect(Set(ProFeature.allCases.map(\.title)).count == ProFeature.allCases.count)
        #expect(ProProducts.all == [ProProducts.yearly, ProProducts.monthly])
        #expect(URL(string: ProPaywall.termsAddress)?.scheme == "https")
    }
}

@MainActor
@Suite struct ProStoreTests {
    private let free: ProSnapshot = {
        var snapshot = ProSnapshot()
        snapshot.storeOpen = true
        return snapshot
    }()

    private var subscribed: ProSnapshot {
        var snapshot = free
        snapshot.isSubscribed = true
        snapshot.expires = testNow.addingTimeInterval(20 * 24 * 3600)
        return snapshot
    }

    private func waiting(_ carrier: Carrier, _ number: String, sender: String) -> Parcel {
        var parcel = makeParcel(carrier, number, .readyForPickup, raw: "READY", sender: sender)
        parcel.pickupDeadline = testNow.addingTimeInterval(30 * 3600)
        parcel.pickupPoint = PickupPoint(name: "WAW123M", street: "Polna 5", postalCode: "00-001", city: "Warszawa",
                                        location: GeoPoint(latitude: 52.2297, longitude: 21.0122))
        return parcel
    }

    @Test func secondNumberNeedsPro() throws {
        let harness = Harness()
        let store = harness.makeStore()
        store.setProSnapshot(free)
        #expect(!store.pro.hasPro)
        try store.addProfile(phone: "600100200", alias: "Prywatny")
        #expect(throws: StoreError.proRequired) {
            try store.addProfile(phone: "600300400", alias: "Firma")
        }
        #expect(store.profiles.count == 1)
        #expect(StoreError.proRequired.description == "Kolejny numer wymaga Pro")
        // Zły numer nadal zgłasza swój błąd, a nie odsyła do zakupu.
        #expect(throws: StoreError.invalidPhone) {
            try store.addProfile(phone: "123", alias: "")
        }

        store.setProSnapshot(subscribed)
        try store.addProfile(phone: "600300400", alias: "Firma")
        #expect(store.profiles.count == 2)
        #expect(store.pausedProfileIDs.isEmpty)
        // Stan przeżywa ponowne uruchomienie — o dostępie trzeba wiedzieć także w tle.
        #expect(harness.makeStore().pro.hasPro)
    }

    @Test func extraNumbersPauseWithoutProAndComeBackUnchanged() async throws {
        let inpost = FakeProvider(.inpost, parcels: [waiting(.inpost, "620000000000000000482913", sender: "Sklep Biegacza")])
        let dpd = FakeProvider(.dpd, parcels: [waiting(.dpd, "13370000000001", sender: "Drogeria")])
        let harness = Harness(providers: [inpost, dpd])
        let store = harness.makeStore()
        store.setProSnapshot(subscribed)
        try harness.addAccount(store, carrier: .inpost)
        try harness.addAccount(store, carrier: .dpd, phone: "600300400", alias: "Firma")
        await store.refresh(reason: .manual)
        #expect(store.snapshot.rows.map(\.title).sorted() == ["Drogeria", "Sklep Biegacza"])
        #expect(store.carPlayContent().rowCount == 2)
        let second = try #require(store.profiles.last)

        // Subskrypcja się skończyła: działa pierwszy numer, drugi jest wstrzymany.
        store.setProSnapshot(free)
        #expect(store.pausedProfileIDs == [second.id])
        #expect(store.snapshot.rows.map(\.title) == ["Sklep Biegacza"])
        #expect(store.widgetContent() != WidgetContent.make(data: WidgetData(), now: testNow, calendar: testCalendar))
        // Zapisana konfiguracja zostaje nietknięta: numer nie jest wyłączony ani usunięty.
        #expect(store.profiles.count == 2)
        #expect(store.profiles.allSatisfy(\.isEnabled))
        #expect(store.accounts.count == 2)

        // Konto wstrzymanego numeru nie jest odpytywane.
        let calls = (inpost.calls, dpd.calls)
        harness.clock.advance(300)
        await store.refresh(reason: .manual)
        #expect(inpost.calls == calls.0 + 1)
        #expect(dpd.calls == calls.1)

        // Zmiana kolejności wybiera, który numer działa.
        store.moveProfiles(fromOffsets: IndexSet(integer: 1), toOffset: 0)
        #expect(store.pausedProfileIDs != [second.id])
        #expect(store.pausedProfileIDs.count == 1)
        #expect(store.snapshot.rows.map(\.title) == ["Drogeria"])
        store.moveProfiles(fromOffsets: IndexSet(integer: 1), toOffset: 0)

        // Powrót do Pro: wszystko jak przedtem, bez ponownego logowania.
        store.setProSnapshot(subscribed)
        #expect(store.pausedProfileIDs.isEmpty)
        #expect(store.snapshot.rows.map(\.title).sorted() == ["Drogeria", "Sklep Biegacza"])
        harness.clock.advance(300)
        await store.refresh(reason: .manual)
        #expect(dpd.calls == calls.1 + 1)
    }

    @Test func placeRemindersNeedProButDeadlineRemindersDoNot() async throws {
        let harness = Harness(providers: [FakeProvider(.inpost, parcels: [waiting(.inpost, "620000000000000000482913",
                                                                                  sender: "Sklep Biegacza")])])
        let store = harness.makeStore()
        store.setProSnapshot(subscribed)
        try harness.addAccount(store, carrier: .inpost)
        await store.refresh(reason: .manual)
        store.updateSettings { $0.nearPickupReminderEnabled = true }
        await store.updateRemindersAndBadge()
        #expect(harness.poster.pending.contains { $0.kind == .placeReminder })
        let deadlines = harness.poster.pending.filter { $0.kind != .placeReminder }.map(\.id)
        #expect(!deadlines.isEmpty)

        store.setProSnapshot(free)
        await store.updateRemindersAndBadge()
        #expect(!harness.poster.pending.contains { $0.kind == .placeReminder })
        // Przypomnienie o kończącym się terminie jest w planie darmowym.
        #expect(harness.poster.pending.map(\.id) == deadlines)
        // Ustawienie zostaje — po powrocie do Pro przypomnienie wraca samo.
        #expect(store.settings.nearPickupReminderEnabled)

        store.setProSnapshot(subscribed)
        await store.updateRemindersAndBadge()
        #expect(harness.poster.pending.contains { $0.kind == .placeReminder })
    }

    @Test func carPlayIsLockedWithoutPro() async throws {
        let harness = Harness(providers: [FakeProvider(.inpost, parcels: [waiting(.inpost, "620000000000000000482913",
                                                                                  sender: "Sklep Biegacza")])])
        let store = harness.makeStore()
        try harness.addAccount(store, carrier: .inpost)
        await store.refresh(reason: .manual)
        let id = Parcel.makeID(carrier: .inpost, number: "620000000000000000482913")
        #expect(store.carPlayContent().rowCount == 1)
        #expect(store.carPlayDetail(for: id, isLocked: false) != nil)

        store.setProSnapshot(free)
        let content = store.carPlayContent()
        #expect(content == CarPlayModel.locked)
        #expect(content.sections.isEmpty)
        #expect(content.emptyTitle == "Multi Parcels Pro")
        #expect(store.carPlayDetail(for: id, isLocked: false) == nil)
        // Ekran samochodu nie odsyła kierowcy do telefonu, także gdy mówi o subskrypcji.
        for text in [content.emptyTitle, content.emptySubtitle] {
            #expect(!text.localizedCaseInsensitiveContains("iPhon"))
            #expect(!text.localizedCaseInsensitiveContains("telefon"))
        }
        // Lista w telefonie działa dalej.
        #expect(store.snapshot.rows.count == 1)
    }

    @Test func erasingDataKeepsTheSubscription() throws {
        let harness = Harness()
        let store = harness.makeStore()
        store.setProSnapshot(subscribed)
        try store.addProfile(phone: "600100200", alias: "Prywatny")
        store.eraseAll()
        #expect(store.profiles.isEmpty)
        // Subskrypcja należy do konta App Store, nie do danych aplikacji.
        #expect(store.device.pro == subscribed)
        #expect(store.pro.hasPro)
    }

    @Test func demoStoreShowsEverything() {
        let store = AppStore.demo(now: { testNow }, calendar: testCalendar)
        store.setProSnapshot(free)
        #expect(store.pro.hasPro)
        #expect(store.pausedProfileIDs.isEmpty)
        #expect(store.carPlayContent().rowCount > 0)
    }
}
