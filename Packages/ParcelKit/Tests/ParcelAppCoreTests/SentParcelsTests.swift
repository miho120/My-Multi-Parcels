import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

/// Paczki nadane przez użytkownika: scalanie, lista, powiadomienia, szczegóły i magazyn.
@Suite struct SentParcelMergeTests {
    @Test func failedSentListDoesNotCountSentParcelsAsMissing() {
        let existing = [
            track(makeParcel(.inpost, "1", .inTransit), accounts: ["a1"]),
            track(makeSent(.inpost, "2", .inTransit), accounts: ["a1"]),
        ]
        // Lista odbieranych przyszła pusta, lista nadanych zawiodła.
        let partial = AccountFetch(accountID: "a1", carrier: .inpost, parcels: [], includesSent: false)
        var result = ParcelMerger.merge(existing: existing, accounts: [partial], now: testNow)
        result = ParcelMerger.merge(existing: result.parcels, accounts: [partial], now: testNow.addingTimeInterval(900))
        #expect(result.parcels[0].goneAt != nil)
        #expect(result.parcels[1].goneAt == nil)
        #expect(result.parcels[1].misses.isEmpty)
        #expect(result.parcels[1].accountIDs == ["a1"])

        // Gdy lista nadanych wraca i paczki w niej nie ma — liczy się jak każda inna.
        let complete = AccountFetch(accountID: "a1", carrier: .inpost, parcels: [])
        result = ParcelMerger.merge(existing: result.parcels, accounts: [complete], now: testNow.addingTimeInterval(1800))
        #expect(result.parcels[1].misses["a1"] == 1)
    }

    @Test func firstSentListIsBaselineOnlyForSentParcels() {
        let existing = [track(makeParcel(.inpost, "1", .inTransit), accounts: ["a1"])]
        let fetch = AccountFetch(accountID: "a1", carrier: .inpost, parcels: [
            makeParcel(.inpost, "1", .inTransit),
            makeSent(.inpost, "2", .delivered, recipient: "Anna"),
            makeSent(.inpost, "3", .inTransit, recipient: "Jan"),
            makeParcel(.inpost, "4", .created),
        ], isSentBaseline: true)
        let result = ParcelMerger.merge(existing: existing, accounts: [fetch], now: testNow)
        #expect(result.parcels.count == 4)
        // Stare paczki nadane nie zasypują powiadomieniami; nowa paczka odbierana — owszem.
        #expect(result.changes.map(\.parcel.trackingNumber) == ["4"])
        #expect(result.parcels.filter(\.parcel.isOutgoing).allSatisfy { !$0.isUnread })

        let later = AccountFetch(accountID: "a1", carrier: .inpost, parcels: [
            makeParcel(.inpost, "1", .inTransit), makeSent(.inpost, "2", .delivered, recipient: "Anna"),
            makeSent(.inpost, "3", .delivered, recipient: "Jan"), makeParcel(.inpost, "4", .created),
            makeSent(.inpost, "5", .created, recipient: "Ewa"),
        ])
        let next = ParcelMerger.merge(existing: result.parcels, accounts: [later], now: testNow.addingTimeInterval(900))
        #expect(next.changes.map(\.parcel.trackingNumber) == ["3", "5"])
        #expect(next.changes.allSatisfy { $0.parcel.isOutgoing })
    }

    @Test func parcelSeenAsIncomingStaysIncoming() {
        // Paczka wysłana do samego siebie jest na obu listach — wygrywa widok odbiorcy (ma kod odbioru).
        var incoming = makeParcel(.inpost, "1", .readyForPickup, sender: "Ja")
        incoming.pickupCode = "123456"
        let sent = makeSent(.inpost, "1", .readyForPickup, recipient: "Ja")
        for parcels in [[incoming, sent], [sent, incoming]] {
            let fetch = AccountFetch(accountID: "a1", carrier: .inpost, parcels: parcels)
            let result = ParcelMerger.merge(existing: [], accounts: [fetch], now: testNow)
            #expect(result.parcels.count == 1)
            #expect(result.parcels[0].parcel.direction == .incoming)
            #expect(result.parcels[0].parcel.pickupCode == "123456")
        }
    }

    @Test func carriesRecipientForward() {
        let old = makeSent(.dpd, "1", .inTransit, recipient: "Anna Odbiorca")
        var fresh = makeSent(.dpd, "1", .delivered)
        fresh.recipient = nil
        let merged = ParcelMerger.carryingForward(fresh, from: old)
        #expect(merged.recipient == "Anna Odbiorca")
        #expect(merged.isOutgoing)
    }

    @Test func manualSentParcelKeepsDirection() {
        let manual = ManualParcel(carrier: .dpd, number: "0000123456789U", addedAt: testNow, direction: .outgoing)
        #expect(manual.direction == .outgoing)
        var result = ParcelMerger.merge(existing: [], accounts: [], manual: [ManualFetch(manual: manual, parcel: nil)], now: testNow)
        #expect(result.parcels[0].parcel.isOutgoing)
        #expect(result.parcels[0].parcel.status == .unknown)

        var found = makeParcel(.dpd, "0000123456789U", .inTransit)
        found.direction = manual.direction
        result = ParcelMerger.merge(existing: result.parcels, accounts: [],
                                    manual: [ManualFetch(manual: manual, parcel: found, isBaseline: true)], now: testNow)
        #expect(result.parcels[0].parcel.isOutgoing)
        #expect(result.parcels[0].parcel.status == .inTransit)
    }

    @Test func storedModelsDecodeWithoutNewFields() throws {
        let manual = try JSONDecoder().decode(ManualParcel.self, from: Data(#"""
        {"id":"dpd:1","carrier":"dpd","number":"1","addedAt":0,"modifiedAt":0}
        """#.utf8))
        #expect(manual.direction == .incoming)

        let state = try JSONDecoder().decode(AccountSyncState.self, from: Data(#"{"hasBaseline":true,"failureCount":2}"#.utf8))
        #expect(state.hasBaseline)
        #expect(!state.hasSentBaseline)
        #expect(state.failureCount == 2)

        let prefs = try JSONDecoder().decode(ListPreferences.self, from: Data(#"{"scope":"finished"}"#.utf8))
        #expect(prefs.direction == .incoming)
        #expect(prefs.scope == .finished)
        var sent = ListPreferences()
        sent.direction = .outgoing
        // Kierunek to wybór widoku, a nie filtr — nie zapala „wyczyść filtry”.
        #expect(!sent.hasActiveFilters)
        let restored = try JSONDecoder().decode(ListPreferences.self, from: JSONEncoder().encode(sent))
        #expect(restored.direction == .outgoing)

        let settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(settings.notifySentParcels)
    }
}

@Suite struct SentParcelListTests {
    let profile = PhoneProfile(id: "p1", phone: "600100200", alias: "Prywatny", colorHex: "#0A84FF", sortIndex: 0)
    let other = PhoneProfile(id: "p2", phone: "512345678", alias: "Firma", colorHex: "#FF9F0A", sortIndex: 1)
    var accounts: [CarrierAccount] {
        [CarrierAccount(id: "a1", carrier: .inpost, profileID: "p1", login: "600100200")]
    }

    func parcels() -> [TrackedParcel] {
        var ready = makeParcel(.inpost, "111", .readyForPickup, sender: "Allegro")
        ready.pickupCode = "123456"
        var label = makeSent(.inpost, "201", .created, recipient: "Anna Odbiorca")
        label.pickupCode = "445566"
        var transit = makeSent(.inpost, "202", .inTransit, recipient: "Jan Kowalski", changed: testNow.addingTimeInterval(-3600))
        transit.pickupCode = "445567"
        transit.etaFrom = warsaw(2026, 12, 9)
        var waiting = makeSent(.inpost, "203", .readyForPickup, changed: testNow.addingTimeInterval(-26 * 3600))
        waiting.pickupDeadline = testNow.addingTimeInterval(3 * 3600)
        // Numer odbiorcy to drugi numer użytkownika — paczka nadana i tak należy do konta, z którego wyszła.
        waiting.recipientPhone = "512345678"
        var delivered = makeSent(.inpost, "204", .delivered, recipient: "Ewa")
        delivered.deliveredAt = testNow.addingTimeInterval(-20 * 3600)
        return [
            track(waiting, accounts: ["a1"]), track(delivered, accounts: ["a1"]), track(ready, accounts: ["a1"]),
            track(transit, accounts: ["a1"]), track(label, accounts: ["a1"]),
        ]
    }

    func input(_ direction: ParcelDirection = .outgoing, scope: StatusScope = .active, search: String = "") -> ListInput {
        var prefs = ListPreferences()
        prefs.direction = direction
        prefs.scope = scope
        return ListInput(parcels: parcels(), overrides: [:], profiles: [profile, other], accounts: accounts, prefs: prefs,
                         searchText: search, now: testNow, calendar: testCalendar)
    }

    @Test func listsAreSeparateAndBothAreCounted() {
        let incoming = ListOrganizer.organize(input(.incoming))
        #expect(incoming.rows.map(\.trackingNumber) == ["111"])
        #expect(incoming.directionCounts == [.incoming: 1, .outgoing: 4])
        #expect(incoming.toPickupCount == 1)

        let outgoing = ListOrganizer.organize(input(.outgoing))
        // Najpierw to, co wymaga działania nadawcy (nadanie), na końcu zakończone.
        #expect(outgoing.rows.map(\.trackingNumber) == ["201", "202", "203", "204"])
        #expect(outgoing.rows.allSatisfy { $0.direction == .outgoing })
        #expect(outgoing.directionCounts == incoming.directionCounts)
        #expect(outgoing.scopeCounts[.toPickup] == 1)
        #expect(outgoing.scopeCounts[.onTheWay] == 2)
        #expect(outgoing.scopeCounts[.finished] == 1)
        #expect(outgoing.carrierCounts[.inpost] == 4)
    }

    @Test func rowTextsSpeakFromSendersPointOfView() {
        let rows = ListOrganizer.organize(input()).rows
        let label = rows[0]
        #expect(label.title == "Anna Odbiorca")
        #expect(label.recipient == "Anna Odbiorca")
        #expect(label.timeText == "Do nadania")
        #expect(label.pickupCode == "445566")
        #expect(!label.isUrgent)

        let transit = rows[1]
        #expect(transit.title == "Jan Kowalski")
        #expect(transit.timeText == "Jutro")
        // Kod nadania po nadaniu nic już nie otwiera.
        #expect(transit.pickupCode == nil)

        let waiting = rows[2]
        #expect(waiting.title == "Przesyłka InPost")
        #expect(waiting.timeText == "Czeka na odbiorcę od wczoraj")
        // Termin odbioru goni odbiorcę, nie nadawcę.
        #expect(!waiting.isUrgent)
        #expect(waiting.timeKind == .info)
        #expect(waiting.pickupCode == nil)
        #expect(waiting.tags.map(\.name) == ["Prywatny"])

        #expect(rows[3].timeText == "Doręczona wczoraj")
    }

    @Test func scopesFollowSendersActions() {
        #expect(ListOrganizer.organize(input(scope: .toPickup)).rows.map(\.trackingNumber) == ["201"])
        #expect(ListOrganizer.organize(input(scope: .onTheWay)).rows.map(\.trackingNumber) == ["202", "203"])
        #expect(ListOrganizer.organize(input(scope: .finished)).rows.map(\.trackingNumber) == ["204"])
        #expect(StatusScope.toPickup.title(for: .outgoing) == "Do nadania")
        #expect(StatusScope.toPickup.title(for: .incoming) == StatusScope.toPickup.title)
        #expect(StatusScope.onTheWay.title(for: .outgoing) == StatusScope.onTheWay.title)
        #expect(StatusScope.toPickup.symbol(for: .outgoing) == "tray.and.arrow.up")
    }

    @Test func groupingNamesSectionsForSentParcels() {
        var base = input()
        base.prefs.grouping = .status
        let titles = ListOrganizer.organize(base).sections.map(\.title)
        #expect(titles.first == "Do nadania")
        #expect(titles.contains("Czeka na odbiorcę"))
        #expect(!titles.contains("Do odbioru"))
    }

    @Test func searchFindsRecipient() {
        #expect(ListOrganizer.organize(input(search: "kowalski")).rows.map(\.trackingNumber) == ["202"])
    }

    @Test func badgeCountsOnlyParcelsToCollect() {
        // Na plakietce jest paczka do odebrania; etykieta do nadania i paczka czekająca na odbiorcę — nie.
        #expect(ListOrganizer.badgeCount(input(.outgoing)) == 1)
        var onlySent = input(.incoming)
        onlySent.parcels = parcels().filter(\.parcel.isOutgoing)
        #expect(ListOrganizer.badgeCount(onlySent) == 0)
        #expect(ListOrganizer.organize(onlySent).rows.isEmpty)
    }
}

@Suite struct SentParcelNotificationTests {
    let profile = PhoneProfile(id: "p1", phone: "600100200", alias: "Prywatny", colorHex: "#0A84FF")
    var resolver: ProfileResolver {
        ProfileResolver(profiles: [profile], accounts: [CarrierAccount(id: "a1", carrier: .inpost, profileID: "p1", login: "600100200")],
                        manual: [])
    }

    func sent(_ status: ParcelStatus, recipient: String? = "Anna") -> Parcel {
        var parcel = makeSent(.inpost, "620012345678901234567890", status, recipient: recipient)
        parcel.pickupPoint = PickupPoint(name: "WAW123M", city: "Warszawa")
        parcel.pickupCode = "445566"
        parcel.pickupDeadline = warsaw(2026, 12, 10, 9, 30)
        return parcel
    }

    func plan(_ changes: [ParcelChange], settings: AppSettings = AppSettings()) -> [LocalNotification] {
        NotificationPlanner.notifications(for: changes, overrides: [:], resolver: resolver, tracked: [:], settings: settings,
                                          now: testNow, calendar: testCalendar)
    }

    func changed(_ status: ParcelStatus, recipient: String? = "Anna") -> ParcelChange {
        ParcelChange(kind: .statusChanged(from: .inTransit, rawFrom: nil), parcel: sent(status, recipient: recipient), accountIDs: ["a1"])
    }

    @Test func titlesAndBodiesAreForTheSender() {
        let ready = plan([changed(.readyForPickup)])
        #expect(ready.count == 1)
        #expect(ready[0].title == "InPost · Czeka na odbiorcę")
        #expect(ready[0].body == "Paczka do Anna\nCzeka na odbiorcę w: WAW123M")
        // Bez kodu, bez terminu i bez pilności — to sprawy odbiorcy.
        #expect(!ready[0].isTimeSensitive)
        // I nie na ekran samochodu: po tę paczkę jedzie odbiorca, nie nadawca.
        #expect(!ready[0].showsInCar)

        #expect(plan([changed(.delivered)]).first?.title == "InPost · Doręczona odbiorcy")
        #expect(plan([changed(.returned)]).first?.title == "InPost · Wraca do Ciebie")
        let courier = plan([changed(.outForDelivery)])
        #expect(courier.first?.body == "Paczka do Anna\nKurier jest w drodze do odbiorcy")
        #expect(courier.first?.isTimeSensitive == false)
        #expect(plan([changed(.exception)]).first?.isTimeSensitive == true)

        let added = plan([ParcelChange(kind: .added, parcel: sent(.created, recipient: nil), accountIDs: ["a1"])])
        #expect(added.first?.title == "InPost · Nowa przesyłka wysłana")
        #expect(added.first?.body.hasPrefix("Paczka …") == true || added.first?.body.hasPrefix("Paczka ") == true)
    }

    @Test func pickupCodeNeverLeaksIntoSentNotifications() {
        var settings = AppSettings()
        settings.showPickupCodeInNotification = true
        #expect(plan([changed(.readyForPickup)], settings: settings).first?.body.contains("445566") == false)
    }

    @Test func canBeSwitchedOffSeparately() {
        var settings = AppSettings()
        settings.notifySentParcels = false
        #expect(plan([changed(.delivered)], settings: settings).isEmpty)
        // Paczki odbierane nadal powiadamiają.
        var incoming = makeParcel(.inpost, "1", .delivered, sender: "Allegro")
        incoming.statusChangedAt = testNow
        let change = ParcelChange(kind: .statusChanged(from: .inTransit, rawFrom: nil), parcel: incoming, accountIDs: ["a1"])
        #expect(plan([change], settings: settings).count == 1)
    }

    @Test func noPickupRemindersForSentParcels() {
        var waiting = sent(.readyForPickup)
        waiting.pickupDeadline = testNow.addingTimeInterval(30 * 3600)
        let reminders = NotificationPlanner.pickupReminders(parcels: [track(waiting, accounts: ["a1"])], overrides: [:],
                                                            resolver: resolver, settings: AppSettings(), now: testNow,
                                                            calendar: testCalendar)
        #expect(reminders.isEmpty)
    }
}

@MainActor
@Suite struct SentParcelStoreTests {
    @Test func sentListIsFetchedAlongsideAndStartsWithBaseline() async throws {
        let provider = FakeSentProvider(.inpost, parcels: [makeParcel(.inpost, "111", .inTransit, sender: "Allegro")])
        // Dostawca nie musi sam oznaczać kierunku — robi to silnik odświeżania.
        provider.setSent([makeParcel(.inpost, "201", .inTransit)])
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .inpost)

        var summary = await store.refresh(reason: .manual)
        #expect(summary.changes == 0)
        #expect(provider.sentCalls == 1)
        #expect(store.parcels.count == 2)
        #expect(store.tracked("inpost:201")?.parcel.isOutgoing == true)
        #expect(store.syncState(account.id).hasSentBaseline)
        #expect(store.log.contains { $0.message == "1 paczka · wysłane: 1" })
        // Domyślnie widać odbierane; wysłane po przełączeniu widoku.
        #expect(store.snapshot.rows.map(\.trackingNumber) == ["111"])
        #expect(store.snapshot.directionCounts == [.incoming: 1, .outgoing: 1])
        store.updateListPrefs { $0.direction = .outgoing }
        #expect(store.snapshot.rows.map(\.trackingNumber) == ["201"])

        provider.setSent([makeSent(.inpost, "201", .delivered, recipient: "Anna")])
        harness.clock.advance(6 * 60)
        summary = await store.refresh(reason: .foreground)
        #expect(summary.changes == 1)
        #expect(harness.poster.delivered.map(\.title) == ["InPost · Doręczona odbiorcy"])
        // Plakietka liczy tylko paczki do odebrania.
        #expect(harness.poster.badge == 0)
    }

    @Test func failingSentListKeepsIncomingAndIsRetriedQuietly() async throws {
        let provider = FakeSentProvider(.inpost, parcels: [makeParcel(.inpost, "111", .inTransit, sender: "Allegro")])
        provider.failSent(HTTPError.status(404, prefix: ""))
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .inpost)

        var summary = await store.refresh(reason: .manual)
        #expect(summary.failures == 0)
        #expect(store.parcels.map(\.parcel.trackingNumber) == ["111"])
        #expect(store.syncState(account.id).hasBaseline)
        #expect(!store.syncState(account.id).hasSentBaseline)
        #expect(store.syncState(account.id).lastError == nil)
        #expect(store.log.contains { $0.isError && $0.message.hasPrefix("Paczki wysłane: ") })

        // Lista nadanych zaczyna działać później: jej pierwsza zawartość to linia bazowa, bez powiadomień.
        provider.setSent([makeSent(.inpost, "201", .delivered), makeSent(.inpost, "202", .inTransit)])
        harness.clock.advance(6 * 60)
        summary = await store.refresh(reason: .foreground)
        #expect(summary.changes == 0)
        #expect(harness.poster.delivered.isEmpty)
        #expect(store.parcels.count == 3)
        #expect(store.syncState(account.id).hasSentBaseline)

        // Chwilowa awaria listy nadanych nie usuwa znanych paczek nadanych.
        provider.failSent(HTTPError.transport("brak sieci"))
        for _ in 0..<3 {
            harness.clock.advance(6 * 60)
            await store.refresh(reason: .foreground)
        }
        #expect(store.tracked("inpost:202")?.goneAt == nil)
        #expect(store.tracked("inpost:202")?.misses.isEmpty == true)
    }

    @Test func pickupCountIgnoresCurrentListAndSentParcels() async throws {
        let provider = FakeSentProvider(.inpost, parcels: [makeParcel(.inpost, "111", .readyForPickup, sender: "Allegro")])
        provider.setSent([makeSent(.inpost, "201", .readyForPickup), makeSent(.inpost, "202", .created)])
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .inpost)
        await store.refresh(reason: .manual)

        // Do odebrania jest jedna paczka; nadane — także te czekające na odbiorcę — nie są „do odbioru”.
        #expect(store.toPickupCount == 1)
        #expect(store.activeParcelCount(forAccount: account.id) == 3)
        #expect(store.activeSentCount(forAccount: account.id) == 2)

        // Plakietka zakładki nie zależy od tego, co akurat pokazuje lista.
        store.updateListPrefs { prefs in
            prefs.direction = .outgoing
            prefs.scope = .finished
        }
        store.setSearchText("nic takiego")
        #expect(store.snapshot.rows.isEmpty)
        #expect(store.toPickupCount == 1)
    }

    @Test func manualSentParcelLandsOnSentList() async throws {
        let tracker = FakeTracker(.dpd)
        let harness = Harness(trackers: [tracker])
        let store = harness.makeStore()
        let id = try store.addManualParcel(carrier: .dpd, number: "0000123456789U", name: "Zwrot butów", direction: .outgoing)
        #expect(store.manualParcels.first?.direction == .outgoing)
        #expect(store.snapshot.rows.isEmpty)
        #expect(store.snapshot.directionCounts[.outgoing] == 1)
        store.updateListPrefs { $0.direction = .outgoing }
        #expect(store.snapshot.rows.map(\.title) == ["Zwrot butów"])
        #expect(store.snapshot.rows.first?.isManual == true)

        // Śledzenie po numerze nie zna kierunku — zostaje ten wybrany przy dodawaniu.
        tracker.set(makeParcel(.dpd, "0000123456789U", .inTransit))
        await store.refreshManualParcel(id)
        #expect(store.tracked(id)?.parcel.status == .inTransit)
        #expect(store.tracked(id)?.parcel.isOutgoing == true)
        #expect(store.detail(for: id)?.direction == .outgoing)

        // Kierunek przeżywa restart i trafia do chmury razem z resztą konfiguracji.
        let restarted = harness.makeStore()
        #expect(restarted.manualParcels.first?.direction == .outgoing)
        #expect(restarted.listPrefs.direction == .outgoing)
        #expect(restarted.snapshot.rows.map(\.title) == ["Zwrot butów"])
    }

    @Test func detailShowsSendCodeOnlyBeforePosting() throws {
        let profile = PhoneProfile(id: "p1", phone: "600100200", alias: "Prywatny", colorHex: "#0A84FF")
        func detail(_ status: ParcelStatus) -> ParcelDetailModel {
            var parcel = makeSent(.inpost, "620012345678901234567890", status, recipient: "Anna Odbiorca")
            parcel.pickupCode = "445566"
            parcel.pickupPoint = PickupPoint(name: "WAW123M", city: "Warszawa")
            return DetailBuilder.make(tracked: track(parcel, accounts: ["a1"]), override: nil, profiles: [profile],
                                      settings: AppSettings(), canAutoTrack: true, now: testNow, calendar: testCalendar)
        }
        let label = detail(.created)
        #expect(label.direction == .outgoing)
        #expect(label.codeLabel == "Kod nadania")
        #expect(label.pickupCode == "445566")
        #expect(label.facts.first { $0.id == "recipient" }?.value == "Anna Odbiorca")
        #expect(label.facts.first { $0.id == "direction" }?.value == "Nadana przez Ciebie")
        #expect(label.title == "Anna Odbiorca")

        #expect(detail(.inTransit).pickupCode == nil)
        // Kod odbioru paczki czekającej w automacie jest dla odbiorcy.
        #expect(detail(.readyForPickup).pickupCode == nil)

        var incoming = makeParcel(.inpost, "1", .readyForPickup, sender: "Allegro")
        incoming.pickupCode = "123456"
        let model = DetailBuilder.make(tracked: track(incoming), override: nil, profiles: [], settings: AppSettings(),
                                       canAutoTrack: true, now: testNow, calendar: testCalendar)
        #expect(model.codeLabel == "Kod odbioru")
        #expect(model.pickupCode == "123456")
        #expect(model.facts.contains { $0.id == "direction" } == false)
    }
}
