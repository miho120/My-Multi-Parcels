import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

@Suite struct AppLockTests {
    @Test func lockedAtLaunchOnlyWhenEnabled() {
        #expect(AppLockState(enabled: true).isLocked)
        #expect(AppLockState(enabled: true).isCovered)
        #expect(!AppLockState(enabled: false).isLocked)
        #expect(!AppLockState(enabled: false).isCovered)
    }

    @Test func unlockThenShortAbsenceStaysUnlocked() {
        var state = AppLockState(enabled: true)
        state.apply(.success)
        #expect(!state.isLocked && !state.isCovered)

        // Przełącznik aplikacji: treść zasłonięta, ale bez blokady.
        state.becameInactive(enabled: true)
        #expect(state.isCovered && !state.isLocked)
        state.becameActive(enabled: true, delay: 60, now: testNow)
        #expect(!state.isCovered && !state.isLocked)

        state.becameInactive(enabled: true)
        state.enteredBackground(enabled: true, now: testNow)
        state.becameActive(enabled: true, delay: 60, now: testNow.addingTimeInterval(59))
        #expect(!state.isLocked && !state.isCovered)
    }

    @Test func locksAfterDelayAndImmediately() {
        var state = AppLockState(enabled: true)
        state.unlock()
        state.enteredBackground(enabled: true, now: testNow)
        // Drugie zdarzenie tła nie przesuwa chwili wyjścia.
        state.enteredBackground(enabled: true, now: testNow.addingTimeInterval(50))
        state.becameActive(enabled: true, delay: 60, now: testNow.addingTimeInterval(60))
        #expect(state.isLocked && state.isCovered)

        state.unlock()
        state.enteredBackground(enabled: true, now: testNow)
        state.becameActive(enabled: true, delay: 0, now: testNow)
        #expect(state.isLocked)

        // Cofnięcie zegara nie omija blokady.
        state.unlock()
        state.enteredBackground(enabled: true, now: testNow)
        state.becameActive(enabled: true, delay: 900, now: testNow.addingTimeInterval(-3600))
        #expect(state.isLocked)
    }

    @Test func systemPromptDoesNotRelock() {
        // Okno Face ID robi z aplikacji „nieaktywną”, ale nie przenosi jej do tła.
        var state = AppLockState(enabled: true)
        state.becameInactive(enabled: true)
        state.apply(.success)
        state.becameActive(enabled: true, delay: 0, now: testNow)
        #expect(!state.isLocked && !state.isCovered)
    }

    @Test func outcomes() {
        var state = AppLockState(enabled: true)
        state.apply(.cancelled)
        #expect(state.isLocked)
        state.apply(.failed("x"))
        #expect(state.isLocked)
        // Urządzenie bez kodu nie może zamknąć użytkownika na zewnątrz.
        state.apply(.unavailable)
        #expect(!state.isLocked)
    }

    @Test func disablingClearsEverything() {
        var state = AppLockState(enabled: true)
        state.settingChanged(enabled: false)
        #expect(!state.isLocked && !state.isCovered)
        state.becameInactive(enabled: false)
        state.enteredBackground(enabled: false, now: testNow)
        state.becameActive(enabled: false, delay: 0, now: testNow.addingTimeInterval(999))
        #expect(!state.isLocked && !state.isCovered)
        state.lock(enabled: false)
        #expect(!state.isLocked)

        // Włączenie w ustawieniach nie blokuje od razu — użytkownik właśnie się potwierdził.
        state.settingChanged(enabled: true)
        #expect(!state.isLocked)
        state.lock(enabled: true)
        #expect(state.isLocked && state.isCovered)
    }

    @Test func labels() {
        #expect(AppLockDelay.allCases.map(\.rawValue) == [0, 60, 300, 900])
        #expect(AppLockDelay.immediately.label == "Od razu")
        #expect(BiometryKind.faceID.toggleTitle == "Blokada Face ID")
        #expect(BiometryKind.touchID.unlockTitle == "Odblokuj przez Touch ID")
        #expect(BiometryKind.passcode.toggleTitle == "Blokada kodem urządzenia")
        #expect(BiometryKind.passcode.unlockTitle == "Odblokuj")
        #expect(BiometryKind.passcode.isAvailable)
        #expect(!BiometryKind.unavailable.isAvailable)
        #expect(BiometryKind.faceID.symbol == "faceid")
    }
}

@MainActor
@Suite struct DeviceSettingsTests {
    @Test func countrySelectionIsIndependentOfLanguage() throws {
        let legacy = try AppJSON.decode(DeviceSettings.self, from: Data(#"{"languageCode":"de"}"#.utf8))
        #expect(legacy.country == .poland)
        #expect(legacy.language == .de)
        let future = try AppJSON.decode(DeviceSettings.self, from: Data(#"{"country":"XX","appLockEnabled":true}"#.utf8))
        #expect(future.country == .poland)
        #expect(future.appLockEnabled)
        let json = try AppJSON.encode(legacy)
        let payload = try JSONSerialization.jsonObject(with: json)
        let fields = try #require(payload as? [String: Any])
        #expect(fields["country"] as? String == "PL")
        let label = L10n.$override.withValue(.en) { legacy.country.label }
        #expect(label == "🇵🇱 Poland")
    }

    @Test func defaultsAndTolerantDecoding() throws {
        let fresh = DeviceSettings()
        #expect(fresh.language == nil)
        #expect(!fresh.appLockEnabled && !fresh.onboardingCompleted && !fresh.carPlayShowsCodes)
        #expect(fresh.lockDelay == .immediately)

        let partial = try AppJSON.decode(DeviceSettings.self, from: Data(#"{"appLockEnabled":true}"#.utf8))
        #expect(partial.appLockEnabled)
        #expect(partial.languageCode == nil)

        // Nieznany język i dziwny czas blokady wracają do wartości domyślnych.
        let odd = try AppJSON.decode(DeviceSettings.self, from: Data(#"{"languageCode":"xx","appLockDelay":7,"appLockEnabled":"tak"}"#.utf8))
        #expect(odd.language == nil)
        #expect(odd.lockDelay == .immediately)
        #expect(!odd.appLockEnabled)

        var chosen = DeviceSettings()
        chosen.language = .uk
        chosen.lockDelay = .fiveMinutes
        let encoded = try AppJSON.encode(chosen)
        let round = try AppJSON.decode(DeviceSettings.self, from: encoded)
        #expect(round == chosen)
        #expect(round.languageCode == "uk")
        #expect(round.appLockDelay == 300)
    }

    @Test func storePersistsDeviceSettingsLocallyOnly() throws {
        let harness = Harness()
        var store = harness.makeStore()
        #expect(store.device == DeviceSettings())
        store.updateDevice { device in
            device.appLockEnabled = true
            device.lockDelay = .oneMinute
            device.language = .de
            device.onboardingCompleted = true
            device.carPlayShowsCodes = true
        }
        #expect(DeviceSettings.load(from: harness.files).appLockEnabled)

        store = harness.makeStore()
        #expect(store.device.appLockEnabled)
        #expect(store.device.lockDelay == .oneMinute)
        #expect(store.device.language == .de)
        #expect(store.device.onboardingCompleted)

        // Ustawienia urządzenia nie trafiają do iCloud ani do eksportu konfiguracji.
        store.syncWithCloud()
        let exported = try #require(store.exportConfig())
        let text = String(decoding: exported, as: UTF8.self)
        #expect(!text.contains("appLockEnabled"))
        #expect(!text.contains("languageCode"))
        #expect(!text.contains("\"country\""))
        for value in harness.cloud.allValues {
            #expect(!String(decoding: value, as: UTF8.self).contains("appLockEnabled"))
        }

        // Usunięcie danych zeruje blokadę i samouczek, ale zostawia język telefonu.
        store.eraseAll()
        #expect(!store.device.appLockEnabled)
        #expect(!store.device.onboardingCompleted)
        #expect(!store.device.carPlayShowsCodes)
        #expect(store.device.language == .de)
        #expect(harness.makeStore().device.language == .de)
    }

    @Test func languageChoice() {
        #expect(LanguageChoice.resolve(stored: "cs", preferred: ["pl-PL"]) == .cs)
        #expect(LanguageChoice.resolve(stored: nil, preferred: ["uk-UA", "pl-PL"]) == .uk)
        #expect(LanguageChoice.resolve(stored: "xx", preferred: ["de-AT"]) == .de)
        #expect(LanguageChoice.resolve(stored: nil, preferred: ["ja-JP"]) == .en)
        #expect(LanguageChoice.resolve(stored: nil, preferred: []) == .en)
        let ordered = LanguageChoice.ordered
        #expect(ordered.prefix(2) == [.pl, .en])
        #expect(Set(ordered) == Set(AppLanguage.allCases))
        #expect(ordered.count == AppLanguage.allCases.count)
    }

    @Test func widgetFollowsAppLanguage() throws {
        let input = ListInput(parcels: [], now: testNow, calendar: testCalendar)
        #expect(WidgetData.make(from: input).language == "pl")
        let english = L10n.$override.withValue(.en) { WidgetData.make(from: input) }
        #expect(english.language == "en")
        #expect(WidgetData.language(of: english, preferred: ["pl-PL"]) == .en)
        #expect(WidgetData.language(of: nil, preferred: ["sk-SK"]) == .sk)
        // Plik zapisany przez starszą wersję nie ma pola języka.
        let old = try AppJSON.decode(WidgetData.self, from: Data(#"{"parcels":[],"overrides":[],"profiles":[],"accounts":[],"manual":[],"settings":{}}"#.utf8))
        #expect(old.language == nil)
        #expect(WidgetData.language(of: old, preferred: ["fr-FR"]) == .fr)
    }
}

@Suite struct OnboardingTests {
    typealias Step = OnboardingFlow.Step
    let full = OnboardingFlow.Context(hasNumber: true, placesAvailable: true)
    let bare = OnboardingFlow.Context(hasNumber: false, placesAvailable: false)

    @Test func stepsDependOnContext() {
        #expect(OnboardingFlow.steps(full) == [.welcome, .tryIt, .number, .carriers, .notifications, .places, .done])
        #expect(OnboardingFlow.steps(bare) == [.welcome, .tryIt, .number, .notifications, .done])
        // Blokada aplikacji nie jest krokiem samouczka — włącza się ją w ustawieniach.
        #expect(!Step.allCases.contains { $0.rawValue == "security" })
    }

    @Test func walksForwardAndBack() {
        var flow = OnboardingFlow()
        #expect(flow.isFirst && flow.progress(bare) == 0)
        var visited: [Step] = [flow.step]
        while flow.advance(bare) {
            visited.append(flow.step)
        }
        #expect(visited == [.welcome, .tryIt, .number, .notifications, .done])
        #expect(flow.isLast && flow.progress(bare) == 1)
        let movedPastEnd = flow.advance(bare)
        #expect(!movedPastEnd)

        flow.back(bare)
        #expect(flow.step == .notifications)
        // Numer dodany w trakcie: pojawia się ekran przewoźników — także przy cofaniu.
        flow.back(full)
        #expect(flow.step == .carriers)
        flow.back(full)
        flow.back(full)
        flow.back(full)
        flow.back(full)
        #expect(flow.step == .welcome)
    }

    @Test func addingNumberMidwayOpensCarriers() {
        var flow = OnboardingFlow()
        flow.advance(bare)
        flow.advance(bare)
        #expect(flow.step == .number)
        #expect(flow.index(bare) == 2 && flow.count(bare) == 5)
        flow.advance(full)
        #expect(flow.step == .carriers)
        #expect(flow.index(full) == 3 && flow.count(full) == 7)
        flow.advance(full)
        flow.advance(full)
        #expect(flow.step == .places)
        // Lokalizacja zablokowana na urządzeniu: ekran przypomnień o miejscu jest pomijany.
        var restricted = OnboardingFlow()
        let noPlaces = OnboardingFlow.Context(hasNumber: true, placesAvailable: false)
        while restricted.step != .notifications {
            restricted.advance(noPlaces)
        }
        restricted.advance(noPlaces)
        #expect(restricted.step == .done)
    }

    @Test func placeReminderPreviewIsTheRealReminder() throws {
        let reminder = try #require(OnboardingDemo.placeReminder(now: testNow, calendar: testCalendar))
        #expect(reminder.kind == .placeReminder)
        #expect(reminder.title == LN("parcels.waiting.nearby", 1))
        let lines = reminder.body.split(separator: "\n").map(String.init)
        #expect(lines.count == 3 && lines[0] == "InPost · WAW123M" && lines[1] == L("Buty zimowe"))
        #expect(lines[2].contains("18:00"))
        #expect(reminder.region?.radius == Double(AppSettings().nearPickupRadius))
        let english = try #require(L10n.$override.withValue(.en) {
            OnboardingDemo.placeReminder(now: testNow, calendar: testCalendar)
        })
        #expect(english.title != reminder.title && english.body.contains("Winter"))
    }

    @Test func shownOnlyOnFirstLaunch() {
        var device = DeviceSettings()
        #expect(OnboardingFlow.shouldShow(device: device, hasData: false, isDemo: false))
        #expect(!OnboardingFlow.shouldShow(device: device, hasData: true, isDemo: false))
        #expect(!OnboardingFlow.shouldShow(device: device, hasData: false, isDemo: true))
        device.onboardingCompleted = true
        #expect(!OnboardingFlow.shouldShow(device: device, hasData: false, isDemo: false))
    }

    @Test func demoParcelWalksThroughStages() {
        let stages = OnboardingDemo.stages(now: testNow, calendar: testCalendar)
        #expect(stages.map(\.id) == [0, 1, 2, 3])
        #expect(stages.map(\.row.status) == [.inTransit, .outForDelivery, .readyForPickup, .delivered])
        #expect(stages.map(\.row.stage) == [1, 2, 2, 3])
        #expect(stages.allSatisfy { $0.row.title == "Buty zimowe" && !$0.caption.isEmpty })
        #expect(Set(stages.map(\.row.id)).count == 1)
        #expect(stages[0].row.pickupCode == nil)
        #expect(stages[2].row.pickupCode == "482913")
        #expect(stages[2].row.pickupPointName == "WAW123M")
        #expect(stages[3].row.pickupCode == nil)
        #expect(stages[0].row.tags.map(\.name) == ["Prywatny"])
        // W innym języku przykład też jest przetłumaczony (tu: brak tabeli, więc tekst źródłowy), a nie pusty.
        let english = L10n.$override.withValue(.en) { OnboardingDemo.stages(now: testNow, calendar: testCalendar) }
        #expect(english.count == 4)
    }
}

@MainActor
@Suite struct CarPlayTests {
    private func parcels() -> [Parcel] {
        var ready = makeParcel(.inpost, "620000000000000000482913", .readyForPickup, raw: "READY_TO_PICKUP", sender: "Sklep Biegacza")
        ready.pickupCode = "482913"
        ready.pickupDeadline = warsaw(2026, 12, 9, 18)
        ready.pickupPoint = PickupPoint(name: "WAW123M", street: "Polna 5", postalCode: "00-001", city: "Warszawa",
                                        location: GeoPoint(latitude: 52.2297, longitude: 21.0122))
        let courier = makeParcel(.inpost, "620000000000000000111111", .outForDelivery, raw: "OUT_FOR_DELIVERY", sender: "Księgarnia")
        let moving = makeParcel(.inpost, "620000000000000000222222", .inTransit, raw: "SENT_FROM_SOURCE_BRANCH", sender: "Apteka")
        let done = makeParcel(.inpost, "620000000000000000333333", .delivered, raw: "DELIVERED", changed: testNow.addingTimeInterval(-10 * 86_400))
        return [moving, done, courier, ready]
    }

    private func loadedStore() async throws -> AppStore {
        var urgent = makeParcel(.dpd, "13370000000001", .readyForPickup, raw: "READY", sender: "Drogeria")
        urgent.pickupDeadline = testNow.addingTimeInterval(3 * 3600)
        urgent.pickupPoint = PickupPoint(name: "DPD Pickup Kiosk", street: "Rynek 1", postalCode: "00-002", city: "Warszawa")
        let provider = FakeSentProvider(.inpost, parcels: parcels())
        provider.setSent([makeSent(.inpost, "620000000000000000444444", .inTransit, raw: "SENT_FROM_SOURCE_BRANCH", recipient: "Anna")])
        let harness = Harness(providers: [provider, FakeProvider(.dpd, parcels: [urgent])])
        let store = harness.makeStore()
        try harness.addAccount(store, carrier: .inpost)
        try harness.addAccount(store, carrier: .dpd)
        _ = await store.refresh(reason: .manual)
        return store
    }

    @Test func listShowsActiveParcelsPickupFirst() async throws {
        let store = try await loadedStore()

        // Filtry, grupowanie i szukanie z listy w telefonie nie zmieniają tego, co widać w aucie.
        store.updateListPrefs { prefs in
            prefs.scope = .finished
            prefs.direction = .outgoing
            prefs.grouping = .carrier
            prefs.collapsedSections = ["status:0", "status:3"]
        }
        store.setSearchText("nic takiego")

        // W aucie jest to samo co na liście „Aktywne”: do odbioru, w doręczeniu i w drodze — bez doręczonych
        // dawno temu i bez paczek wysłanych.
        let content = store.carPlayContent()
        #expect(content.title == "Paczki")
        #expect(content.sections.map(\.id) == ["status:0", "status:2", "status:3"])
        #expect(content.sections.map(\.title) == ["Do odbioru", "W doręczeniu", "W drodze"])
        #expect(content.rowCount == 4)
        let all = content.sections.flatMap(\.rows)
        #expect(all.map(\.status) == [.readyForPickup, .readyForPickup, .outForDelivery, .inTransit])
        #expect(!all.contains { $0.title == "Anna" })
        #expect(Set(all.map(\.id)).count == all.count)

        let rows = try #require(content.sections.first?.rows)
        // Pilna (termin za kilka godzin) stoi nad tą z terminem jutro.
        #expect(rows.first?.isUrgent == true)
        if let firstCalm = rows.firstIndex(where: { !$0.isUrgent }) {
            #expect(rows[firstCalm...].allSatisfy { !$0.isUrgent })
        }
        let pickup = try #require(rows.first { $0.title == "Sklep Biegacza" })
        #expect(pickup.detail.hasPrefix("InPost · WAW123M"))
        // Paczka w drodze ma w drugiej linii swój status, a nie punkt odbioru.
        let courier = try #require(all.first { $0.title == "Księgarnia" })
        #expect(courier.status == .outForDelivery)
        #expect(courier.detail.hasPrefix("InPost · "))
        #expect(courier.detail.count > "InPost · ".count)
        // Kod odbioru nigdy nie trafia na listę.
        #expect(all.allSatisfy { !$0.detail.contains("482913") && !$0.title.contains("482913") })
    }

    /// Adres punktu odbioru w wierszu listy: zajmuje miejsce nazwy przewoźnika, którą pokazuje logo.
    @Test func pickupRowsShowTheAddressOfThePoint() async throws {
        let store = try await loadedStore()
        let icons: Set<Carrier> = [.inpost, .dpd]
        let ready = Parcel.makeID(carrier: .inpost, number: "620000000000000000482913")
        // Termin w krótkiej formie: „Odbierz” mówi już nagłówek sekcji, a linia na ekranie auta jest krótka.
        #expect(store.row(for: ready)?.timeText == "Odbierz do jutra, 18:00")
        let deadline = "do jutra, 18:00"

        // Logo przy wierszu: punkt, ulica, termin. Oba punkty są w Warszawie, więc miasto nie zabiera miejsca.
        var rows = store.carPlayContent(iconCarriers: icons).sections.flatMap(\.rows)
        var pickup = try #require(rows.first { $0.id == ready })
        #expect(pickup.detail == "WAW123M · Polna 5 · \(deadline)")
        let kiosk = try #require(rows.first { $0.title == "Drogeria" })
        #expect(kiosk.detail == "DPD Pickup Kiosk · Rynek 1 · dziś do 13:00")
        // Paczki w drodze nie mają adresu do pokazania: nazwa przewoźnika zostaje.
        #expect(rows.first { $0.title == "Księgarnia" }?.detail.hasPrefix("InPost · ") == true)
        #expect(rows.first { $0.title == "Apteka" }?.detail.hasPrefix("InPost · ") == true)
        // Kod odbioru i kod pocztowy nie trafiają na listę.
        #expect(rows.allSatisfy { !$0.detail.contains("482913") && !$0.detail.contains("00-001") })

        // Bez logo (wyłączone znaki marek) nazwa przewoźnika zostaje, a adres i tak jest.
        rows = store.carPlayContent().sections.flatMap(\.rows)
        pickup = try #require(rows.first { $0.id == ready })
        #expect(pickup.detail == "InPost · WAW123M · Polna 5 · \(deadline)")
        rows = store.carPlayContent(iconCarriers: [.dpd]).sections.flatMap(\.rows)
        #expect(rows.first { $0.id == ready }?.detail.hasPrefix("InPost · WAW123M · Polna 5") == true)
        #expect(rows.first { $0.title == "Drogeria" }?.detail.hasPrefix("DPD Pickup Kiosk · Rynek 1") == true)
    }

    @Test func deadlineOnTheCarScreenIsShort() {
        let formatter = DayFormatter(calendar: testCalendar)
        // testNow to wtorek 8 grudnia 2026, 10:00.
        #expect(formatter.pickupDeadlineShort(warsaw(2026, 12, 8, 17), now: testNow) == "dziś do 17:00")
        #expect(formatter.pickupDeadlineShort(warsaw(2026, 12, 9, 18), now: testNow) == "do jutra, 18:00")
        #expect(formatter.pickupDeadlineShort(warsaw(2026, 12, 10, 6), now: testNow) == "do czw. 06:00")
        #expect(formatter.pickupDeadlineShort(warsaw(2026, 12, 13, 9), now: testNow) == "do niedz. 09:00")
        #expect(formatter.pickupDeadlineShort(warsaw(2026, 12, 14, 9), now: testNow) == "do pon. 09:00")
        // Za tydzień i dalej sam dzień tygodnia byłby dwuznaczny: zostaje pełna forma z datą.
        #expect(formatter.pickupDeadlineShort(warsaw(2026, 12, 15, 9), now: testNow)
                == formatter.pickupDeadline(warsaw(2026, 12, 15, 9), now: testNow))

        // Po terminie i bez terminu wiersz ma zwykły tekst z listy.
        func row(deadline: Date?) -> ParcelRowModel {
            var parcel = makeParcel(.inpost, "1", .readyForPickup, sender: "Sklep")
            parcel.pickupDeadline = deadline
            parcel.pickupPoint = PickupPoint(name: "WAW123M", street: "Polna 5", city: "Warszawa")
            let input = ListInput(parcels: [track(parcel, accounts: ["a"])], now: testNow, calendar: testCalendar)
            return ListOrganizer.organize(input).sections.flatMap(\.rows)[0]
        }
        #expect(row(deadline: warsaw(2026, 12, 9, 18)).shortTimeText == "do jutra, 18:00")
        #expect(CarPlayModel.row(row(deadline: warsaw(2026, 12, 9, 18)), hasCarrierIcon: true).detail
                == "WAW123M · Polna 5 · do jutra, 18:00")
        let late = row(deadline: testNow.addingTimeInterval(-3600))
        #expect(late.shortTimeText == nil)
        #expect(CarPlayModel.row(late, hasCarrierIcon: true).detail == "WAW123M · Polna 5 · Termin odbioru minął")
        #expect(row(deadline: nil).shortTimeText == nil)
    }

    @Test func pickupAddressAdaptsToWhatIsKnown() {
        func ready(_ number: String, point: PickupPoint?, status: ParcelStatus = .readyForPickup) -> ParcelRowModel {
            var parcel = makeParcel(.inpost, number, status, sender: "Sklep \(number)")
            parcel.pickupPoint = point
            let input = ListInput(parcels: [track(parcel, accounts: ["a"])], now: testNow, calendar: testCalendar)
            return ListOrganizer.organize(input).sections.flatMap(\.rows)[0]
        }
        let warsaw = ready("1", point: PickupPoint(name: "WAW123M", street: "Polna 5", postalCode: "00-001", city: "Warszawa"))
        let cracow = ready("2", point: PickupPoint(name: "KRA45A", street: "Dietla 50", postalCode: "31-039", city: "Kraków"))
        #expect(warsaw.pickupStreet == "Polna 5")
        #expect(warsaw.pickupCity == "Warszawa")

        // Jedno miasto: sama ulica. Różne miasta: ulica z miastem.
        #expect(CarPlayModel.pickupCities([warsaw, warsaw]).count == 1)
        #expect(CarPlayModel.pickupCities([warsaw, cracow]).count == 2)
        #expect(CarPlayModel.pickupAddress(warsaw, showsCity: false) == "Polna 5")
        #expect(CarPlayModel.pickupAddress(warsaw, showsCity: true) == "Polna 5, Warszawa")
        #expect(CarPlayModel.row(cracow, hasCarrierIcon: true, showsCity: true).detail.hasPrefix("KRA45A · Dietla 50, Kraków"))
        // To samo miasto zapisane inaczej (wielkość liter) to nadal jedno miasto.
        let shouting = ready("3", point: PickupPoint(name: "WAW9", street: "Prosta 1", city: "WARSZAWA"))
        #expect(CarPlayModel.pickupCities([warsaw, shouting]).count == 1)
        // Paczka w drodze nie liczy się do miast i nie dostaje adresu, nawet gdy punkt jest już znany.
        let moving = ready("4", point: PickupPoint(name: "GDA08M", street: "Grunwaldzka 82", city: "Gdańsk"), status: .inTransit)
        #expect(CarPlayModel.pickupCities([warsaw, moving]).count == 1)
        #expect(CarPlayModel.row(moving, hasCarrierIcon: true, showsCity: true).detail.hasPrefix("InPost · "))
        #expect(!CarPlayModel.row(moving, hasCarrierIcon: true, showsCity: true).detail.contains("Grunwaldzka"))

        // Sam punkt bez adresu: wiersz jak dotąd, z nazwą przewoźnika.
        let nameOnly = ready("5", point: PickupPoint(name: "WAW123M"))
        #expect(CarPlayModel.pickupAddress(nameOnly, showsCity: false) == nil)
        #expect(CarPlayModel.row(nameOnly, hasCarrierIcon: true).detail.hasPrefix("InPost · WAW123M"))
        // Sam adres bez nazwy punktu.
        let streetOnly = ready("6", point: PickupPoint(street: "Polna 5", city: "Warszawa"))
        #expect(CarPlayModel.row(streetOnly, hasCarrierIcon: true).detail.hasPrefix("Polna 5"))
        #expect(CarPlayModel.row(streetOnly).detail.hasPrefix("InPost · Polna 5"))
        // Ulica już w nazwie punktu nie powtarza się.
        let shop = ready("7", point: PickupPoint(name: "Kiosk, ul. Polna 5", street: "ul. Polna 5", city: "Warszawa"))
        #expect(CarPlayModel.pickupAddress(shop, showsCity: false) == nil)
        #expect(CarPlayModel.pickupAddress(shop, showsCity: true) == "Warszawa")
        // Nic nie wiadomo o punkcie: status, jak dla każdej innej paczki.
        let unknown = ready("8", point: nil)
        #expect(CarPlayModel.row(unknown, hasCarrierIcon: true).detail.hasPrefix("InPost · \(unknown.statusText)"))
        // Numer telefonu stoi przed punktem i adresem.
        var tagged = warsaw
        tagged.tags = [ProfileTag(id: "p", name: "Firma", colorHex: "#000000")]
        #expect(CarPlayModel.row(tagged, showsNumbers: true, hasCarrierIcon: true).detail.hasPrefix("Firma · WAW123M · Polna 5"))
    }

    @Test func listFitsTheLimitsOfTheCarScreen() async throws {
        let store = try await loadedStore()

        // Za mało wierszy: odpadają paczki od końca, czyli najmniej pilne.
        var trimmed = store.carPlayContent(maxRows: 3)
        #expect(trimmed.sections.map(\.id) == ["status:0", "status:2"])
        #expect(trimmed.sections.map(\.rows.count) == [2, 1])
        trimmed = store.carPlayContent(maxRows: 1)
        #expect(trimmed.sections.map(\.id) == ["status:0"])
        #expect(trimmed.rowCount == 1)
        #expect(trimmed.sections.first?.rows.first?.isUrgent == true)
        #expect(store.carPlayContent(maxRows: 0).sections.isEmpty)
        #expect(store.carPlayContent(maxRows: -3).sections.isEmpty)

        // Za mało sekcji: końcowe łączą się w jedną, żadna paczka nie znika.
        let full = store.carPlayContent().sections.flatMap(\.rows).map(\.id)
        var merged = store.carPlayContent(maxSections: 2)
        #expect(merged.sections.map(\.id) == ["status:0", CarPlayModel.restSectionID])
        #expect(merged.sections.map(\.title) == ["Do odbioru", "Pozostałe"])
        #expect(merged.sections.last?.rows.map(\.status) == [.outForDelivery, .inTransit])
        #expect(merged.sections.flatMap(\.rows).map(\.id) == full)
        merged = store.carPlayContent(maxSections: 1)
        #expect(merged.sections.map(\.id) == [CarPlayModel.restSectionID])
        #expect(merged.sections.first?.title == "")
        #expect(merged.sections.flatMap(\.rows).map(\.id) == full)
        merged = store.carPlayContent(maxSections: 0)
        #expect(merged.sections.count == 1)
        #expect(merged.rowCount == 4)
        // Limit równy liczbie sekcji niczego nie łączy.
        #expect(store.carPlayContent(maxSections: 3).sections.map(\.id) == ["status:0", "status:2", "status:3"])
        // Oba limity naraz.
        merged = store.carPlayContent(maxRows: 3, maxSections: 1)
        #expect(merged.sections.count == 1)
        #expect(merged.sections.first?.rows.map(\.status) == [.readyForPickup, .readyForPickup, .outForDelivery])
    }

    @Test func emptyStates() async throws {
        let harness = Harness(providers: [FakeProvider(.inpost, parcels: parcels().filter { $0.status == .delivered })])
        let store = harness.makeStore()
        var content = store.carPlayContent()
        #expect(content.sections.isEmpty)
        #expect(content.emptyTitle == "Brak paczek")
        #expect(content.emptySubtitle == "Brak kont przewoźników")

        // Jest konto, ale jedyna paczka została doręczona dawno temu — lista aktywnych jest pusta.
        try harness.addAccount(store, carrier: .inpost)
        _ = await store.refresh(reason: .manual)
        content = store.carPlayContent()
        #expect(content.sections.isEmpty)
        #expect(content.emptyTitle == "Brak paczek w drodze")
        #expect(content.emptySubtitle == "Nowe przesyłki pojawią się tu same.")

        // Ekran samochodu nie może odsyłać kierowcy do telefonu (zasady Apple dla CarPlay).
        for text in [content.emptyTitle, content.emptySubtitle, "Brak kont przewoźników", "Brak paczek"] {
            #expect(!text.localizedCaseInsensitiveContains("iPhon"))
            #expect(!text.localizedCaseInsensitiveContains("telefon"))
        }
    }

    @Test func rowsAndCardSayWhichNumberOwnsTheParcel() async throws {
        var business = makeParcel(.dpd, "13370000000001", .readyForPickup, raw: "READY", sender: "Drogeria")
        business.pickupPoint = PickupPoint(name: "DPD Pickup Kiosk", street: "Rynek 1", postalCode: "00-002", city: "Warszawa")
        let harness = Harness(providers: [FakeProvider(.inpost, parcels: parcels()), FakeProvider(.dpd, parcels: [business])])
        let store = harness.makeStore()
        try harness.addAccount(store, carrier: .inpost)

        // Jeden numer: nie ma czego rozróżniać, więc jego nazwa nie zabiera miejsca.
        _ = await store.refresh(reason: .manual)
        var rows = store.carPlayContent().sections.flatMap(\.rows)
        #expect(rows.allSatisfy { $0.owner == nil })
        #expect(rows.first { $0.title == "Sklep Biegacza" }?.detail.hasPrefix("InPost · WAW123M") == true)
        let privateID = Parcel.makeID(carrier: .inpost, number: "620000000000000000482913")
        #expect(store.carPlayDetail(for: privateID, isLocked: false)?.facts.contains { $0.id == "owner" } == false)

        // Drugi numer (bez nazwy — widać sam numer): każdy wiersz zaczyna się od tego, czyja to paczka.
        try harness.addAccount(store, carrier: .dpd, phone: "600300400", alias: "")
        harness.clock.advance(300)
        _ = await store.refresh(reason: .manual)
        rows = store.carPlayContent().sections.flatMap(\.rows)
        let mine = try #require(rows.first { $0.title == "Sklep Biegacza" })
        #expect(mine.owner == "Prywatny")
        #expect(mine.detail.hasPrefix("Prywatny · InPost · WAW123M"))
        let work = try #require(rows.first { $0.title == "Drogeria" })
        #expect(work.owner == "600 300 400")
        #expect(work.detail.hasPrefix("600 300 400 · DPD · DPD Pickup Kiosk"))
        let moving = try #require(rows.first { $0.title == "Apteka" })
        #expect(moving.detail.hasPrefix("Prywatny · InPost · "))
        #expect(rows.allSatisfy { $0.owner != nil })
        // Kod odbioru nadal nie trafia na listę.
        #expect(rows.allSatisfy { !$0.detail.contains("482913") })

        // Karta paczki: numer stoi przed przewoźnikiem i nadawcą; przy komplecie wierszy odpada numer przesyłki.
        let card = try #require(store.carPlayDetail(for: privateID, isLocked: false))
        #expect(card.facts.first { $0.id == "owner" }?.label == "Numer telefonu")
        #expect(card.facts.first { $0.id == "owner" }?.value == "Prywatny")
        #expect(card.facts.count == CarPlayModel.maxFacts)
        let order = card.facts.map(\.id)
        #expect(order == ["status", "deadline", "point", "address", "code", "owner", "carrier", "sender"])
        let workCard = try #require(store.carPlayDetail(for: Parcel.makeID(carrier: .dpd, number: "13370000000001"), isLocked: false))
        #expect(workCard.facts.first { $0.id == "owner" }?.value == "600 300 400")
        #expect(workCard.facts.contains { $0.id == "number" })
    }

    @Test func sharedParcelAlwaysSaysWhoSharedIt() throws {
        // Jeden własny numer, ale paczka od kogoś innego: to nie jest żaden z numerów użytkownika.
        let harness = Harness()
        let store = harness.makeStore()
        try store.addProfile(phone: "512345678", alias: "Mój")
        let shared = SharedParcel(carrier: .dpd, number: "0000123456789A", name: "Lampa", status: .inTransit,
                                  phone: "600100200", sharedAt: testNow)
        #expect(store.importShared(shared) == .added(shared.id))
        let label = try #require(store.row(for: shared.id)?.tags.first?.name)
        let row = try #require(store.carPlayContent().sections.flatMap(\.rows).first)
        #expect(row.title == "Lampa")
        #expect(row.owner == label)
        #expect(row.detail.hasPrefix("\(label) · DPD · "))
        let card = try #require(store.carPlayDetail(for: shared.id, isLocked: false))
        #expect(card.facts.first { $0.id == "owner" }?.label == "Udostępniona przez")
        #expect(card.facts.first { $0.id == "owner" }?.value == label)
    }

    @Test func parcelSeenByTwoNumbersNamesBoth() async throws {
        let harness = Harness(providers: [FakeProvider(.inpost, parcels: parcels())])
        let store = harness.makeStore()
        try harness.addAccount(store, carrier: .inpost)
        try harness.addAccount(store, carrier: .inpost, phone: "600300400", alias: "Firma")
        _ = await store.refresh(reason: .manual)
        let row = try #require(store.carPlayContent().sections.flatMap(\.rows).first { $0.title == "Sklep Biegacza" })
        #expect(row.owner == "Prywatny, Firma")
        #expect(row.detail.hasPrefix("Prywatny, Firma · InPost · WAW123M"))
        #expect(CarPlayModel.owner([], showsNumbers: true) == nil)
        #expect(CarPlayModel.owner([ProfileTag(id: "a", name: "  ", colorHex: "#000000")], showsNumbers: true) == nil)
    }

    @Test func detailHidesCodeUnlessAllowedAndUnlocked() async throws {
        let provider = FakeProvider(.inpost, parcels: parcels())
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        try harness.addAccount(store, carrier: .inpost)
        _ = await store.refresh(reason: .manual)
        let id = Parcel.makeID(carrier: .inpost, number: "620000000000000000482913")

        var detail = try #require(store.carPlayDetail(for: id, isLocked: false))
        #expect(detail.title == "Sklep Biegacza")
        #expect(detail.facts.count <= CarPlayModel.maxFacts)
        #expect(detail.facts.first { $0.id == "status" }?.value == "Gotowa do odbioru")
        #expect(detail.facts.first { $0.id == "point" }?.value == "WAW123M")
        #expect(detail.facts.first { $0.id == "address" }?.value == "Polna 5, 00-001 Warszawa")
        #expect(detail.facts.first { $0.id == "deadline" } != nil)
        #expect(detail.facts.first { $0.id == "number" }?.value == "…00482913")
        #expect(detail.facts.first { $0.id == "code" }?.value.contains("482913") == false)
        #expect(detail.canNavigate)
        #expect(detail.destinationName == "WAW123M")
        #expect(detail.openConfirmation.contains("WAW123M"))
        #expect(detail.openConfirmationShort == "Otworzyć skrytkę w automacie WAW123M?")
        #expect(detail.openConfirmationShort.count < detail.openConfirmation.count)
        #expect(detail.pickupDestination?.location == GeoPoint(latitude: 52.2297, longitude: 21.0122))
        #expect(detail.pickupDestination?.name == "WAW123M")
        #expect(detail.facts.first { $0.id == "code" }?.value == "Ukryty")

        store.updateDevice { $0.carPlayShowsCodes = true }
        detail = try #require(store.carPlayDetail(for: id, isLocked: false))
        #expect(detail.facts.first { $0.id == "code" }?.value == "482913")

        // Zablokowana aplikacja: bez kodu i bez otwierania skrytki.
        detail = try #require(store.carPlayDetail(for: id, isLocked: true))
        #expect(detail.facts.first { $0.id == "code" }?.value == "Aplikacja jest zablokowana")
        #expect(!detail.canOpenRemotely)

        let moving = try #require(store.carPlayDetail(for: Parcel.makeID(carrier: .inpost, number: "620000000000000000222222"), isLocked: false))
        #expect(!moving.canNavigate)
        #expect(moving.pickupDestination == nil)
        #expect(moving.facts.first { $0.id == "code" } == nil)
        #expect(store.carPlayDetail(for: "nie-ma", isLocked: false) == nil)
    }

    @Test func lockedDetailNeverOffersOpening() {
        var model = DetailBuilder.make(tracked: track(parcels()[3], accounts: ["a"]), override: nil, profiles: [],
                                       settings: AppSettings(), canAutoTrack: true, now: testNow, calendar: testCalendar)
        model.canOpenRemotely = true
        #expect(CarPlayModel.detail(model, showsCodes: false, isLocked: false).canOpenRemotely)
        #expect(!CarPlayModel.detail(model, showsCodes: true, isLocked: true).canOpenRemotely)
    }
}
