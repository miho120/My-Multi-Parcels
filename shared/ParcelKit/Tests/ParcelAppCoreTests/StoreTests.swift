import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

@MainActor
@Suite struct AppStoreTests {
    @Test func profilesCrudAndValidation() throws {
        let harness = Harness()
        let store = harness.makeStore()
        let first = try store.addProfile(phone: "+48 600 100 200", alias: " Prywatny ")
        #expect(first.phone == "600100200")
        #expect(first.alias == "Prywatny")
        #expect(first.colorHex == PhoneProfile.palette[0])
        let second = try store.addProfile(phone: "512345678", alias: "Firma")
        #expect(second.colorHex == PhoneProfile.palette[1])
        #expect(second.sortIndex == 1)
        #expect(throws: StoreError.duplicatePhone) { try store.addProfile(phone: "600-100-200", alias: "x") }
        #expect(throws: StoreError.invalidPhone) { try store.addProfile(phone: "123", alias: "x") }

        store.moveProfiles(fromOffsets: IndexSet(integer: 1), toOffset: 0)
        #expect(store.profiles.map(\.alias) == ["Firma", "Prywatny"])

        store.setProfileEnabled(first.id, false)
        #expect(store.profile(first.id)?.isEnabled == false)
        store.deleteProfile(second.id)
        #expect(store.profiles.map(\.alias) == ["Prywatny"])
    }

    @Test func stateSurvivesRestart() throws {
        let harness = Harness()
        var store = harness.makeStore()
        let profile = try store.addProfile(phone: "600100200", alias: "Prywatny")
        store.updateListPrefs { prefs in
            prefs.sort = .name
            prefs.grouping = .carrier
            prefs.scope = .all
        }
        store.updateSettings { $0.theme = .dark }
        let id = try store.addManualParcel(carrier: .ups, number: "1z 999-aa1", profileID: profile.id, name: "Obiektyw")
        store.setHidden(id, true)
        store.toggleSection("carrier:ups")

        store = harness.makeStore()
        #expect(store.profiles.count == 1)
        #expect(store.listPrefs.sort == .name)
        #expect(store.listPrefs.grouping == .carrier)
        #expect(store.listPrefs.scope == .all)
        #expect(store.listPrefs.collapsedSections == ["carrier:ups"])
        #expect(store.settings.theme == .dark)
        #expect(store.override(for: id).isHidden)
        #expect(store.override(for: id).customName == "Obiektyw")
        #expect(store.tracked(id)?.parcel.trackingNumber == "1Z999AA1")
        #expect(store.snapshot.hiddenCount == 1)
    }

    @Test func refreshBaselineThenNotifiesOnChange() async throws {
        let provider = FakeProvider(.inpost, parcels: [makeParcel(.inpost, "111", .inTransit, raw: "SENT_FROM_SOURCE_BRANCH", sender: "Allegro")])
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .inpost)

        var summary = await store.refresh(reason: .manual)
        #expect(summary.accountsChecked == 1)
        #expect(summary.changes == 0)
        #expect(harness.poster.delivered.isEmpty)
        #expect(store.snapshot.rows.map(\.title) == ["Allegro"])
        #expect(store.syncState(account.id).hasBaseline)
        #expect(store.log.first?.message == "1 paczka")

        // Za wcześnie na kolejne odpytanie.
        summary = await store.refresh(reason: .foreground)
        #expect(summary.skipped)
        #expect(provider.calls == 1)

        var ready = makeParcel(.inpost, "111", .readyForPickup, raw: "READY_TO_PICKUP", sender: "Allegro")
        ready.pickupDeadline = testNow.addingTimeInterval(40 * 3600)
        ready.pickupCode = "123456"
        provider.set([ready, makeParcel(.inpost, "222", .created, raw: "CONFIRMED", sender: "OLX")])
        harness.clock.advance(6 * 60)
        summary = await store.refresh(reason: .foreground)
        #expect(summary.changes == 2)
        #expect(harness.poster.delivered.map(\.title) == ["InPost · Gotowa do odbioru", "InPost · Nowa paczka"])
        #expect(harness.poster.badge == 1)
        #expect(harness.poster.pending.count == 1)
        #expect(store.snapshot.rows.first?.isUnread == true)

        store.markSeen(Parcel.makeID(carrier: .inpost, number: "111"))
        #expect(store.snapshot.rows.first?.isUnread == false)

        // Ten sam stan przy kolejnym odświeżeniu nie daje nowych powiadomień.
        harness.clock.advance(6 * 60)
        summary = await store.refresh(reason: .foreground)
        #expect(summary.changes == 0)
        #expect(harness.poster.delivered.count == 2)
    }

    @Test func parcelsSurviveRestartAndNotifyAfterwards() async throws {
        let provider = FakeProvider(.dpd, parcels: [makeParcel(.dpd, "0000123456789U", .inTransit, raw: "IN_TRANSPORT")])
        let harness = Harness(providers: [provider])
        var store = harness.makeStore()
        try harness.addAccount(store, carrier: .dpd)
        await store.refresh(reason: .manual)

        store = harness.makeStore()
        #expect(store.parcels.count == 1)
        provider.set([makeParcel(.dpd, "0000123456789U", .outForDelivery, raw: "HANDED_OVER_FOR_DELIVERY")])
        harness.clock.advance(300)
        let summary = await store.refresh(reason: .background)
        #expect(summary.notifications == 1)
        #expect(harness.poster.delivered.first?.title == "DPD · W doręczeniu")
    }

    @Test func expiredSessionMarksAccountAndNotifiesOnce() async throws {
        let provider = FakeProvider(.inpost)
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .inpost)
        await store.refresh(reason: .manual)

        provider.fail(CarrierError.needsLogin("Sesja wygasła"))
        harness.clock.advance(600)
        let summary = await store.refresh(reason: .manual)
        #expect(summary.failures == 1)
        #expect(store.account(account.id)?.state == .needsLogin)
        #expect(store.accountsNeedingLogin.count == 1)
        #expect(harness.poster.delivered.map(\.title) == ["InPost · Zaloguj się ponownie"])
        #expect(store.log.first?.isError == true)

        // Konto wymagające logowania nie jest dalej odpytywane.
        harness.clock.advance(600)
        #expect(await store.refresh(reason: .manual).skipped)
        #expect(provider.calls == 2)

        // Ponowne logowanie przywraca odpytywanie.
        let pending = try store.deps.engine.beginLogin(carrier: .inpost, profileID: account.profileID, login: account.login,
                                                      existingAccountID: account.id)
        try store.completeLogin(pending)
        provider.set([])
        #expect(store.account(account.id)?.state == .active)
        #expect(store.accounts.count == 1)
        #expect(!(await store.refresh(reason: .manual)).skipped)
    }

    @Test func errorsBackOff() async throws {
        let provider = FakeProvider(.gls)
        provider.fail(CarrierError.rateLimited)
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .gls)
        await store.refresh(reason: .manual)
        let state = store.syncState(account.id)
        #expect(state.failureCount == 1)
        #expect(state.nextAllowedAt == testNow.addingTimeInterval(300))
        harness.clock.advance(200)
        #expect(await store.refresh(reason: .foreground).skipped)
        // Ręczne odświeżenie pomija odczekiwanie.
        #expect(!(await store.refresh(reason: .manual)).skipped)
        #expect(store.syncState(account.id).nextAllowedAt == harness.clock.now.addingTimeInterval(600))
    }

    @Test func sentLimitPausesAccountWithoutLosingIncomingParcels() async throws {
        let parcel = makeParcel(.dpd, "111", .inTransit)
        let provider = FakeSentProvider(.dpd, parcels: [parcel])
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .dpd)
        provider.failSent(CarrierError.rateLimited)
        await store.refresh(reason: .manual)
        #expect(store.tracked(parcel.id)?.parcel.status == .inTransit)
        #expect(store.syncState(account.id).nextAllowedAt == testNow.addingTimeInterval(300))
        harness.clock.advance(200)
        #expect(await store.refresh(reason: .appOpened).skipped)
        #expect(provider.sentCalls == 1)
        provider.failSent(HTTPError.status(429, prefix: ""))
        harness.clock.advance(100)
        await store.refresh(reason: .appOpened)
        #expect(store.syncState(account.id).nextAllowedAt == harness.clock.now.addingTimeInterval(600))
        provider.setSent([])
        harness.clock.advance(600)
        await store.refresh(reason: .appOpened)
        #expect(store.syncState(account.id).nextAllowedAt == nil)
    }

    @Test func manualLimitPausesOnlyThatCarrierAcrossNumbers() async throws {
        let limited = FakeTracker(.dpd)
        let other = FakeTracker(.ups)
        let harness = Harness(trackers: [limited, other])
        let store = harness.makeStore()
        let first = try store.addManualParcel(carrier: .dpd, number: "0000123456789U")
        let second = try store.addManualParcel(carrier: .dpd, number: "0000123456788U")
        let third = try store.addManualParcel(carrier: .ups, number: "1Z999AA10123456784")
        limited.fail(HTTPError.status(429, prefix: ""))
        await store.refreshManualParcel(first)
        await store.refreshManualParcel(second)
        await store.refreshManualParcel(third)
        #expect(limited.calls == 1)
        #expect(other.calls == 1)
        harness.clock.advance(300)
        limited.fail(nil)
        await store.refreshManualParcel(second)
        #expect(limited.calls == 2)
    }

    @Test func manualParcelLifecycle() async throws {
        let tracker = FakeTracker(.dpd)
        let harness = Harness(trackers: [tracker])
        let store = harness.makeStore()
        let id = try store.addManualParcel(carrier: .dpd, number: "0000 1234 56789U")
        #expect(id == "dpd:0000123456789U")
        #expect(throws: StoreError.duplicateParcel(id)) { try store.addManualParcel(carrier: .dpd, number: "0000123456789u") }
        #expect(throws: StoreError.invalidNumber) { try store.addManualParcel(carrier: .dpd, number: " 12 ") }
        #expect(store.snapshot.rows.first?.isManual == true)
        #expect(store.snapshot.rows.first?.status == .unknown)

        // Numer jeszcze nieznany przewoźnikowi.
        await store.refreshManualParcel(id)
        #expect(store.tracked(id)?.parcel.status == .unknown)

        tracker.set(makeParcel(.dpd, "0000123456789U", .inTransit, sender: "Sklep"))
        await store.refreshManualParcel(id)
        #expect(store.tracked(id)?.parcel.status == .inTransit)
        #expect(harness.poster.delivered.isEmpty)

        tracker.set(makeParcel(.dpd, "0000123456789U", .delivered))
        harness.clock.advance(20 * 60)
        await store.refresh(reason: .foreground)
        #expect(harness.poster.delivered.map(\.title) == ["DPD · Doręczona"])
        #expect(store.tracked(id)?.parcel.sender == "Sklep")

        store.removeManualParcel(id)
        #expect(store.parcels.isEmpty)
        #expect(store.manualParcels.isEmpty)
    }

    @Test func parcelsCheckedOnTheCarrierSiteDoNotHoldUpTheRefresh() async throws {
        let gate = Gate()
        let ups = FakeTracker(.ups, parcel: makeParcel(.ups, "1Z999AA10123456784", .inTransit), usesBrowser: true, gate: gate)
        let dpd = FakeTracker(.dpd, parcel: makeParcel(.dpd, "0000123456789U", .inTransit))
        let harness = Harness(trackers: [ups, dpd])
        let store = harness.makeStore()
        let upsID = try store.addManualParcel(carrier: .ups, number: "1Z999AA10123456784")
        let dpdID = try store.addManualParcel(carrier: .dpd, number: "0000123456789U")

        // Zwykłe odświeżanie kończy się, zanim strona przewoźnika odpowie.
        let summary = await store.refresh(reason: .manual)
        #expect(!summary.skipped)
        #expect(!store.isRefreshing)
        #expect(store.tracked(dpdID)?.parcel.status == .inTransit)
        #expect(store.tracked(upsID)?.parcel.status == .unknown)

        // Ponowne odświeżenie w trakcie nie otwiera strony drugi raz.
        harness.clock.advance(30)
        await store.refresh(reason: .manual)
        #expect(dpd.calls == 2)

        await gate.open()
        await store.waitForCarrierSites()
        #expect(store.tracked(upsID)?.parcel.status == .inTransit)
        #expect(ups.calls == 1)
        #expect(store.log.filter(\.isError).isEmpty)

        // Gdy do sprawdzenia jest tylko strona przewoźnika, odświeżanie też nie jest „pominięte”.
        store.removeManualParcel(dpdID)
        harness.clock.advance(30)
        ups.set(makeParcel(.ups, "1Z999AA10123456784", .outForDelivery))
        #expect(!(await store.refresh(reason: .manual)).skipped)
        await store.waitForCarrierSites()
        #expect(store.tracked(upsID)?.parcel.status == .outForDelivery)
        #expect(ups.calls == 2)
        // Za wcześnie na kolejną próbę.
        #expect(await store.refresh(reason: .manual).skipped)
        await store.waitForCarrierSites()
        #expect(ups.calls == 2)
    }

    @Test func carrierSiteIsLeftForTheNextOpeningWhenTheAppIsInBackground() async throws {
        let ups = FakeTracker(.ups, parcel: makeParcel(.ups, "1Z999AA10123456784", .inTransit), usesBrowser: true)
        let harness = Harness(trackers: [ups])
        let store = harness.makeStore()
        let id = try store.addManualParcel(carrier: .ups, number: "1Z999AA10123456784")

        // W tle strona nie jest otwierana: bez błędu w dzienniku i bez liczenia porażki.
        ups.fail(WebCaptureError.unavailable)
        let background = await store.refresh(reason: .background)
        #expect(background.failures == 0)
        #expect(store.log.isEmpty)
        #expect(store.tracked(id)?.parcel.status == .unknown)
        #expect(ups.calls == 1)

        // Otwarcie aplikacji sprawdza paczkę od razu, bez czekania na zwykły odstęp.
        ups.fail(nil)
        await store.refresh(reason: .appOpened)
        await store.waitForCarrierSites()
        #expect(store.tracked(id)?.parcel.status == .inTransit)
        #expect(ups.calls == 2)
    }

    @Test func carrierSiteFailureIsLogged() async throws {
        let ups = FakeTracker(.ups, usesBrowser: true)
        ups.fail(WebCaptureError.noData("Strona UPS nie pobrała danych śledzenia"))
        let harness = Harness(trackers: [ups])
        let store = harness.makeStore()
        _ = try store.addManualParcel(carrier: .ups, number: "1Z999AA10123456784")

        await store.refresh(reason: .manual)
        await store.waitForCarrierSites()
        let entry = try #require(store.log.first)
        #expect(entry.isError)
        #expect(entry.carrier == .ups)
        #expect(entry.message == "Strona UPS nie pobrała danych śledzenia")
        #expect(store.log.count == 1)
    }

    @Test func manualWithoutTrackerNeedsCarrierSite() throws {
        let store = Harness().makeStore()
        let id = try store.addManualParcel(carrier: .gls, number: "51234567890")
        let detail = store.detail(for: id)
        #expect(detail?.needsCarrierSite == true)
        #expect(detail?.trackingURL?.absoluteString.contains("51234567890") == true)
    }

    @Test func removingAccountDropsItsParcelsAndSecrets() async throws {
        let provider = FakeProvider(.inpost, parcels: [makeParcel(.inpost, "111", .inTransit)])
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .inpost)
        await store.refresh(reason: .manual)
        #expect(store.parcels.count == 1)
        store.removeAccount(account.id)
        #expect(store.parcels.isEmpty)
        #expect(store.accounts.isEmpty)
        #expect(harness.secrets.secrets(for: account.id) == nil)
    }

    @Test func overridesAndNotificationsLevels() async throws {
        let provider = FakeProvider(.inpost, parcels: [makeParcel(.inpost, "111", .inTransit, raw: "A")])
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        try harness.addAccount(store, carrier: .inpost)
        await store.refresh(reason: .manual)
        let id = Parcel.makeID(carrier: .inpost, number: "111")
        store.rename(id, to: "  Buty  ")
        #expect(store.snapshot.rows.first?.title == "Buty")
        store.rename(id, to: "")
        #expect(store.snapshot.rows.first?.title == "Paczka InPost")
        #expect(store.notificationsEffective(for: id))
        store.setParcelNotifications(id, .off)
        #expect(!store.notificationsEffective(for: id))

        provider.set([makeParcel(.inpost, "111", .readyForPickup, raw: "READY_TO_PICKUP")])
        harness.clock.advance(600)
        let summary = await store.refresh(reason: .manual)
        #expect(summary.changes == 1)
        #expect(summary.notifications == 0)
    }

    @Test func cloudSyncBetweenInstalls() throws {
        let first = Harness(providers: [FakeProvider(.dpd)])
        let storeA = first.makeStore()
        let profile = try storeA.addProfile(phone: "600100200", alias: "Prywatny")
        try first.addAccount(storeA, carrier: .dpd)
        storeA.updateSettings { $0.backgroundRefreshMinutes = 60 }
        let manualID = try storeA.addManualParcel(carrier: .ups, number: "1Z999AA10123456784", name: "Obiektyw")

        // „Nowy telefon”: ten sam iCloud, pusty dysk i pusty Keychain.
        let second = Harness()
        for key in ["profiles", "accounts", "manual", "overrides", "settings", "listPrefs"] {
            second.cloud.set(first.cloud.data(forKey: key), forKey: key)
        }
        let storeB = second.makeStore()
        #expect(storeB.profiles.isEmpty)
        storeB.syncWithCloud()
        #expect(storeB.profiles.map(\.id) == [profile.id])
        #expect(storeB.settings.backgroundRefreshMinutes == 60)
        #expect(storeB.accounts.count == 1)
        #expect(storeB.accounts[0].state == .needsLogin)
        #expect(storeB.tracked(manualID) != nil)
        #expect(storeB.snapshot.rows.first?.title == "Obiektyw")

        // Usunięcie na drugim urządzeniu wraca do pierwszego.
        second.clock.advance(60)
        storeB.removeManualParcel(manualID)
        for key in ["profiles", "accounts", "manual", "overrides", "settings", "listPrefs"] {
            first.cloud.set(second.cloud.data(forKey: key), forKey: key)
        }
        first.clock.advance(120)
        storeA.cloudDidChange()
        #expect(storeA.manualParcels.isEmpty)
        #expect(storeA.tracked(manualID) == nil)
        #expect(storeA.accounts[0].state == .active)
    }

    @Test func tokensNeverReachCloudOrExport() throws {
        let harness = Harness(providers: [FakeProvider(.inpost)])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .inpost)
        harness.secrets.save(AccountSecrets(accessToken: "SEKRET-ACCESS", refreshToken: "SEKRET-REFRESH", deviceID: "dev"), for: account.id)
        store.setAPIKeys(APIKeys(dhlAPIKey: "SEKRET-KLUCZ"))
        store.updateSettings { $0.theme = .light }
        var blob = ""
        for key in ["profiles", "accounts", "manual", "overrides", "settings", "listPrefs"] {
            blob += String(decoding: harness.cloud.data(forKey: key) ?? Data(), as: UTF8.self)
        }
        blob += String(decoding: store.exportConfig() ?? Data(), as: UTF8.self)
        blob += String(decoding: harness.files.read(AppStore.stateFile) ?? Data(), as: UTF8.self)
        #expect(!blob.contains("SEKRET"))
        #expect(blob.contains("600100200"))
    }

    @Test func exportImportAndErase() throws {
        let harness = Harness(providers: [FakeProvider(.orlen)])
        let store = harness.makeStore()
        try store.addProfile(phone: "600100200", alias: "Prywatny")
        try harness.addAccount(store, carrier: .orlen)
        let data = try #require(store.exportConfig())
        store.eraseAll()
        #expect(store.profiles.isEmpty)
        #expect(store.accounts.isEmpty)
        #expect(harness.secrets.keys.isEmpty)

        let fresh = Harness()
        let other = fresh.makeStore()
        try other.importConfig(data)
        #expect(other.profiles.map(\.alias) == ["Prywatny"])
        #expect(other.accounts.first?.state == .needsLogin)
        #expect(throws: StoreError.importFailed) { try other.importConfig(Data("{}".utf8)) }
    }

    @Test func numbersCountersSkipHiddenParcelsUnlessAsked() async throws {
        var label = makeParcel(.inpost, "333", .created)
        label.events = [TrackingEvent(date: testNow.addingTimeInterval(-9 * 86_400), title: "Utworzona", status: .created)]
        label.finalize()
        let provider = FakeSentProvider(.inpost, parcels: [
            makeParcel(.inpost, "111", .inTransit), makeParcel(.inpost, "222", .readyForPickup), label,
        ])
        provider.setSent([makeSent(.inpost, "444", .inTransit), makeSent(.inpost, "555", .inTransit)])
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .inpost)
        await store.refresh(reason: .manual)
        #expect(store.parcels.count == 5)

        // Martwą etykietę (333) aplikacja ukrywa sama; dwie paczki chowa użytkownik.
        for number in ["222", "555"] {
            let tracked = try #require(store.parcels.first { $0.parcel.trackingNumber == number })
            store.setHidden(tracked.id, true)
        }
        #expect(store.activeParcelCount(forAccount: account.id) == 2)
        #expect(store.activeSentCount(forAccount: account.id) == 1)

        store.updateSettings { $0.countHiddenInNumbers = true }
        #expect(store.activeParcelCount(forAccount: account.id) == 5)
        #expect(store.activeSentCount(forAccount: account.id) == 2)

        // Bez automatycznego ukrywania martwa etykieta wraca do licznika.
        store.updateSettings { settings in
            settings.countHiddenInNumbers = false
            settings.hideDeadLabels = false
        }
        #expect(store.activeParcelCount(forAccount: account.id) == 3)
        #expect(store.activeSentCount(forAccount: account.id) == 1)
    }

    @Test func numbersBadgeFollowsTheSetting() {
        let store = AppStore.demo(now: { testNow }, calendar: testCalendar)
        #expect(store.numbersBadgeCount == 1)
        store.updateSettings { $0.numbersTabBadge = false }
        #expect(store.numbersBadgeCount == 0)
        // Samo konto dalej wymaga logowania — znika tylko plakietka.
        #expect(store.accountsNeedingLogin.count == 1)
    }

    @Test func filtersPersistAndClear() throws {
        let store = Harness().makeStore()
        let profile = try store.addProfile(phone: "600100200", alias: "Prywatny")
        store.toggleProfileFilter(profile.id)
        store.toggleCarrierFilter(.dpd)
        #expect(store.listPrefs.hasActiveFilters)
        store.deleteProfile(profile.id)
        #expect(store.listPrefs.profileIDs.isEmpty)
        store.clearFilters()
        #expect(!store.listPrefs.hasActiveFilters)
    }

    @Test func demoStore() async {
        let store = AppStore.demo(now: { testNow }, calendar: testCalendar)
        #expect(store.isDemo)
        #expect(store.profiles.map(\.alias) == ["Prywatny", "Firma"])
        #expect(store.snapshot.visibleCount >= 9)
        #expect(store.snapshot.hiddenCount == 1)
        #expect(store.snapshot.toPickupCount == 2)
        #expect(store.snapshot.rows.first?.status == .readyForPickup)
        #expect(store.snapshot.rows.first?.isUrgent == true)
        #expect(store.accountsNeedingLogin.map(\.carrier) == [.pocztex])
        let summary = await store.refresh(reason: .manual)
        #expect(summary.changes == 0)
        let ids = Set(store.parcels.map(\.id))
        #expect(ids.count == store.parcels.count)
    }
}

@MainActor
@Suite struct DetailTests {
    @Test func routeFromEventPlaces() {
        var parcel = makeParcel(.dpd, "1", .inTransit)
        parcel.originPlace = "Gliwice"
        parcel.destinationPlace = "Warszawa"
        parcel.events = [
            TrackingEvent(date: testNow, title: "W transporcie", place: "Sortownia Stryków"),
            TrackingEvent(date: testNow.addingTimeInterval(-3600), title: "Przyjęta", place: "Oddział Gliwice"),
        ]
        let route = RouteBuilder.route(for: parcel)
        #expect(route?.stops.map(\.name) == ["Gliwice", "Stryków", "Warszawa"])
        #expect(route?.stops.map(\.role) == [.origin, .current, .destination])
        #expect(route?.travelled.count == 2)
        #expect(route?.remaining.count == 2)
        let progress = route?.progress ?? 0
        #expect(progress > 0.4 && progress < 0.8)
    }

    @Test func routeForLockerOnly() {
        var parcel = makeParcel(.inpost, "1", .readyForPickup)
        parcel.pickupPoint = PickupPoint(name: "WAW123M", city: "Warszawa", location: GeoPoint(latitude: 52.23, longitude: 21.01))
        let route = RouteBuilder.route(for: parcel)
        #expect(route?.stops.map(\.name) == ["WAW123M"])
        #expect(route?.stops.first?.role == .destination)
        #expect(route?.progress == 1)
        #expect(RouteBuilder.route(for: makeParcel(.inpost, "2", .inTransit)) == nil)
    }

    @Test func routeDeliveredEndsAtDestination() {
        var parcel = makeParcel(.gls, "1", .delivered)
        parcel.destinationPlace = "Kraków"
        parcel.events = [
            TrackingEvent(date: testNow, title: "Doręczona", place: "Kraków"),
            TrackingEvent(date: testNow.addingTimeInterval(-7200), title: "Sortownia", place: "Stryków"),
            TrackingEvent(date: testNow.addingTimeInterval(-9000), title: "Nadana", place: "Wrocław"),
        ]
        let route = RouteBuilder.route(for: parcel)
        #expect(route?.stops.map(\.name) == ["Wrocław", "Stryków", "Kraków"])
        #expect(route?.stops.last?.role == .destination)
        #expect(route?.remaining.isEmpty == true)
        #expect(route?.travelled.count == 3)
        #expect(route?.progress == 1)
    }

    @Test func detailModelFromDemo() throws {
        let store = AppStore.demo(now: { testNow }, calendar: testCalendar)
        let ready = try #require(store.detail(for: "inpost:620012345678901234567890"))
        #expect(ready.pickupCode == "482913")
        #expect(ready.qrPayload == "P|600100200|482913")
        #expect(ready.deadlineText == "jutro, 05:00 (za 43 godz.)" || ready.deadlineText?.contains("za 43 godz.") == true)
        #expect(ready.summary?.hasPrefix("WAW123M · Odbierz do") == true)
        #expect(ready.timeline.count == 7)
        #expect(ready.timeline.first?.isLatest == true)
        #expect(ready.facts.first { $0.id == "sender" }?.value == "Allegro")
        #expect(ready.facts.first { $0.id == "number" }?.isCopyable == true)
        #expect(ready.tags.map(\.name) == ["Prywatny"])
        #expect(ready.route?.stops.count == 1)
        let readySource = try #require(ready.facts.first { $0.id == "source" })
        #expect(readySource.label == "Numer telefonu")
        #expect(readySource.value.hasPrefix("Prywatny ("))

        let dhl = try #require(store.detail(for: "dhl:12345678901"))
        #expect(dhl.title == "Monitor do biura")
        #expect(dhl.hasCustomName)
        #expect(dhl.summary == "Planowana dostawa: jutro 10:00–14:00")
        #expect(dhl.summaryCaption == "Planowana dostawa")
        #expect(dhl.summaryValue == "jutro 10:00–14:00")
        #expect(dhl.pickupCode == nil)
        #expect(dhl.route?.stops.map(\.name) == ["Częstochowa", "Katowice", "Kraków"])

        let fedex = try #require(store.detail(for: "fedex:794612345678"))
        #expect(fedex.needsCarrierSite)
        #expect(fedex.isManual)
        // Etykieta źródła opisuje wartość: numer telefonu tylko wtedy, gdy paczka jest do jakiegoś przypisana.
        let fedexSource = try #require(fedex.facts.first { $0.id == "source" })
        if fedex.tags.isEmpty {
            #expect(fedexSource.label == "Źródło")
            #expect(fedexSource.value == "Dodana ręcznie")
        } else {
            #expect(fedexSource.label == "Numer telefonu")
        }
    }
}
