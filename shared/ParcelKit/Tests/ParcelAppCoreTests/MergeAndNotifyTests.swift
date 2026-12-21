import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

@Suite struct ParcelMergerTests {
    @Test func shorterGLSHistoryPreservesScansInParcelDetailsAcrossRefreshes() throws {
        let registered = TrackingEvent(date: testNow.addingTimeInterval(-3600), code: "PREADVICE",
                                       title: "Dane paczki zarejestrowane", status: .created)
        let depot = TrackingEvent(date: testNow.addingTimeInterval(-2400), code: "INWAREHOUSE",
                                  title: "W magazynie GLS", place: "Poznań", status: .inTransit)
        let courier = TrackingEvent(date: testNow.addingTimeInterval(-1200), code: "INDELIVERY",
                                    title: "W doręczeniu", status: .outForDelivery)
        let delivered = TrackingEvent(date: testNow, code: "DELIVERED", title: "Paczka doręczona", status: .delivered)
        var old = makeParcel(.gls, "123", .outForDelivery)
        old.events = [courier, depot, registered]
        old.finalize()
        var fresh = makeParcel(.gls, "123", .delivered)
        fresh.events = [delivered, registered]
        fresh.finalize()
        let account = AccountFetch(accountID: "a1", carrier: .gls, parcels: [fresh])
        let first = ParcelMerger.merge(existing: [track(old, accounts: ["a1"])], accounts: [account], now: testNow)
        let again = ParcelMerger.merge(existing: first.parcels, accounts: [account], now: testNow)
        let tracked = try #require(again.parcels.first)
        #expect(again.changes.isEmpty)
        #expect(tracked.parcel.events == [delivered, courier, depot, registered])
        #expect(tracked.parcel.shippedAt == depot.date)
        #expect(tracked.parcel.deliveredAt == delivered.date)
        let detail = DetailBuilder.make(tracked: tracked, override: nil, profiles: [], settings: AppSettings(),
                                        canAutoTrack: true, now: testNow)
        #expect(detail.timeline.map(\.status) == [.delivered, .outForDelivery, .inTransit, .created])
        #expect(detail.timeline.map(\.isLatest) == [true, false, false, false])
    }

    @Test func glsDoesNotRestoreReplacedScansOrMixReusedNumbers() {
        let registered = TrackingEvent(date: testNow.addingTimeInterval(-3600), title: "Rejestracja", status: .created)
        let scan = TrackingEvent(date: testNow.addingTimeInterval(-900), title: "W drodze", place: "Poznań")
        var old = makeParcel(.gls, "123", .inTransit)
        old.events = [scan, registered]
        var fresh = makeParcel(.gls, "123", .delivered)
        let delivered = TrackingEvent(date: testNow, title: "Doręczona", status: .delivered)
        var corrected = scan
        corrected.place = "Stryków"
        fresh.events = [delivered, corrected, registered]
        #expect(ParcelMerger.carryingForward(fresh, from: old).events == fresh.events)
        fresh.events = [delivered, TrackingEvent(date: testNow.addingTimeInterval(-1800), title: "Rejestracja", status: .created)]
        #expect(ParcelMerger.carryingForward(fresh, from: old).events == fresh.events)
        fresh.events = [delivered, TrackingEvent(date: registered.date, code: "ORDERED", title: "Zamówienie złożone", status: .created)]
        #expect(ParcelMerger.carryingForward(fresh, from: old).events == fresh.events)
    }

    @Test func baselineAddsWithoutChanges() {
        let fetch = AccountFetch(accountID: "a1", carrier: .inpost, parcels: [makeParcel(.inpost, "1", .inTransit)], isBaseline: true)
        let result = ParcelMerger.merge(existing: [], accounts: [fetch], now: testNow)
        #expect(result.parcels.count == 1)
        #expect(result.changes.isEmpty)
        #expect(result.parcels[0].accountIDs == ["a1"])
        #expect(!result.parcels[0].isUnread)
    }

    @Test func newParcelAndStatusChange() {
        let existing = [track(makeParcel(.inpost, "1", .inTransit, raw: "SENT_FROM_SOURCE_BRANCH"), accounts: ["a1"])]
        let fetch = AccountFetch(accountID: "a1", carrier: .inpost, parcels: [
            makeParcel(.inpost, "1", .readyForPickup, raw: "READY_TO_PICKUP"),
            makeParcel(.inpost, "2", .created, raw: "CONFIRMED"),
        ])
        let later = testNow.addingTimeInterval(600)
        let result = ParcelMerger.merge(existing: existing, accounts: [fetch], now: later)
        #expect(result.changes.count == 2)
        #expect(result.changes[0].kind == .statusChanged(from: .inTransit, rawFrom: "SENT_FROM_SOURCE_BRANCH"))
        #expect(result.changes[0].parcel.status == .readyForPickup)
        #expect(result.changes[1].kind == .added)
        #expect(result.parcels[0].changedAt == later)
        #expect(result.parcels[0].isUnread)
        #expect(result.parcels[0].lastSeenAt == later)
    }

    @Test func rawStatusChangeCountsAsChange() {
        let existing = [track(makeParcel(.inpost, "1", .inTransit, raw: "ADOPTED_AT_SOURCE_BRANCH"), accounts: ["a1"])]
        let same = AccountFetch(accountID: "a1", carrier: .inpost, parcels: [makeParcel(.inpost, "1", .inTransit, raw: "adopted_at_source_branch")])
        #expect(ParcelMerger.merge(existing: existing, accounts: [same], now: testNow).changes.isEmpty)
        let moved = AccountFetch(accountID: "a1", carrier: .inpost, parcels: [makeParcel(.inpost, "1", .inTransit, raw: "SENT_FROM_SOURCE_BRANCH")])
        #expect(ParcelMerger.merge(existing: existing, accounts: [moved], now: testNow).changes.count == 1)
    }

    @Test func failedFetchChangesNothing() {
        let existing = [track(makeParcel(.inpost, "1", .inTransit), accounts: ["a1"])]
        let failed = AccountFetch(accountID: "a1", carrier: .inpost, parcels: nil)
        let result = ParcelMerger.merge(existing: existing, accounts: [failed], now: testNow)
        #expect(result.parcels == existing)
        #expect(result.changes.isEmpty)
    }

    @Test func parcelDisappearsAfterTwoMisses() {
        let existing = [track(makeParcel(.inpost, "1", .inTransit), accounts: ["a1"])]
        let empty = AccountFetch(accountID: "a1", carrier: .inpost, parcels: [])
        let first = ParcelMerger.merge(existing: existing, accounts: [empty], now: testNow)
        #expect(first.parcels[0].goneAt == nil)
        #expect(first.parcels[0].misses["a1"] == 1)
        let second = ParcelMerger.merge(existing: first.parcels, accounts: [empty], now: testNow.addingTimeInterval(900))
        #expect(second.parcels[0].goneAt == testNow.addingTimeInterval(900))
        #expect(second.parcels[0].accountIDs.isEmpty)
        #expect(second.parcels[0].isFinished)
        // Powrót paczki cofa „zniknięcie”.
        let back = AccountFetch(accountID: "a1", carrier: .inpost, parcels: [makeParcel(.inpost, "1", .inTransit)])
        let third = ParcelMerger.merge(existing: second.parcels, accounts: [back], now: testNow.addingTimeInterval(1800))
        #expect(third.parcels[0].goneAt == nil)
        #expect(third.parcels[0].accountIDs == ["a1"])
    }

    @Test func missCounterResetsWhenSeenAgain() {
        let existing = [track(makeParcel(.inpost, "1", .inTransit), accounts: ["a1"])]
        let empty = AccountFetch(accountID: "a1", carrier: .inpost, parcels: [])
        let first = ParcelMerger.merge(existing: existing, accounts: [empty], now: testNow)
        let present = AccountFetch(accountID: "a1", carrier: .inpost, parcels: [makeParcel(.inpost, "1", .inTransit)])
        let second = ParcelMerger.merge(existing: first.parcels, accounts: [present], now: testNow)
        #expect(second.parcels[0].misses.isEmpty)
    }

    @Test func sameParcelFromTwoAccountsIsOneRecord() {
        var rich = makeParcel(.inpost, "1", .readyForPickup, raw: "READY_TO_PICKUP")
        rich.pickupCode = "999000"
        let poor = makeParcel(.inpost, "1", .inTransit, raw: "SENT_FROM_SOURCE_BRANCH", sender: "Sklep")
        let result = ParcelMerger.merge(existing: [], accounts: [
            AccountFetch(accountID: "a1", carrier: .inpost, parcels: [rich]),
            AccountFetch(accountID: "a2", carrier: .inpost, parcels: [poor]),
        ], now: testNow)
        #expect(result.parcels.count == 1)
        #expect(result.parcels[0].accountIDs == ["a1", "a2"])
        #expect(result.parcels[0].parcel.status == .readyForPickup)
        #expect(result.parcels[0].parcel.pickupCode == "999000")
        #expect(result.parcels[0].parcel.sender == "Sklep")
        #expect(result.changes.count == 1)
    }

    @Test func carriesForwardFieldsTheCarrierDrops() {
        var old = makeParcel(.dhl, "1", .inTransit, sender: "x-kom")
        old.pickupPoint = PickupPoint(name: "Automat", city: "Kraków")
        old.shippedAt = testNow.addingTimeInterval(-86_400)
        old.events = [TrackingEvent(date: testNow, title: "W drodze")]
        let fresh = makeParcel(.dhl, "1", .delivered)
        let merged = ParcelMerger.carryingForward(fresh, from: old)
        #expect(merged.sender == "x-kom")
        #expect(merged.pickupPoint?.name == "Automat")
        #expect(merged.shippedAt == old.shippedAt)
        #expect(merged.events.count == 1)
        #expect(merged.status == .delivered)
    }

    @Test func dpdHomeAddressReplacesPersonalPickupMarkerFromOlderVersions() {
        var old = makeParcel(.dpd, "1", .inTransit)
        old.pickupPoint = PickupPoint(name: "Anna Nowak", city: "Gda?sk")
        var fresh = makeParcel(.dpd, "1", .outForDelivery)
        #expect(ParcelMerger.carryingForward(fresh, from: old).pickupPoint == old.pickupPoint)
        fresh.deliveryMethod = .door
        fresh.destinationPlace = "Gdańsk"
        let merged = ParcelMerger.carryingForward(fresh, from: old)
        #expect(merged.pickupPoint == nil)
        #expect(merged.isHomeDelivery)
        #expect(merged.destinationPlace == "Gdańsk")
    }

    @Test func originZoneSurvivesPartialRefreshAndCanBeCorrected() {
        var old = makeParcel(.inpost, "1", .inTransit)
        old.originPostalCode = "58-207"
        var fresh = makeParcel(.inpost, "1", .inTransit)
        fresh.pickupPoint = PickupPoint(postalCode: "92-410")
        #expect(ParcelMerger.carryingForward(fresh, from: old).originPostalCode == "58-207")
        fresh.originPostalCode = "01-024"
        #expect(ParcelMerger.carryingForward(fresh, from: old).originPostalCode == "01-024")
    }

    @Test func manualParcels() {
        let manual = ManualParcel(carrier: .ups, number: "1Z999", addedAt: testNow)
        var result = ParcelMerger.merge(existing: [], accounts: [], manual: [ManualFetch(manual: manual, parcel: nil)], now: testNow)
        #expect(result.parcels.count == 1)
        #expect(result.parcels[0].isManual)
        #expect(result.parcels[0].parcel.status == .unknown)
        #expect(result.changes.isEmpty)
        let found = makeParcel(.ups, "1Z999", .inTransit)
        result = ParcelMerger.merge(existing: result.parcels, accounts: [],
                                    manual: [ManualFetch(manual: manual, parcel: found, isBaseline: true)], now: testNow)
        #expect(result.parcels[0].parcel.status == .inTransit)
        #expect(result.changes.isEmpty)
        let delivered = makeParcel(.ups, "1Z999", .delivered)
        result = ParcelMerger.merge(existing: result.parcels, accounts: [], manual: [ManualFetch(manual: manual, parcel: delivered)], now: testNow)
        #expect(result.changes.count == 1)
    }

    @Test func pruneRemovesOldFinishedParcels() {
        var old = makeParcel(.inpost, "1", .delivered)
        old.deliveredAt = testNow.addingTimeInterval(-100 * 86_400)
        var recent = makeParcel(.inpost, "2", .delivered)
        recent.deliveredAt = testNow.addingTimeInterval(-5 * 86_400)
        let active = makeParcel(.inpost, "3", .inTransit)
        let kept = ParcelMerger.prune([track(old), track(recent), track(active)], historyDays: 90, manualIDs: [], now: testNow)
        #expect(kept.map(\.parcel.trackingNumber) == ["2", "3"])
    }
}

@Suite struct NotificationTests {
    let profile = PhoneProfile(id: "p1", phone: "600100200", alias: "Prywatny", colorHex: "#0A84FF")
    var resolver: ProfileResolver {
        ProfileResolver(profiles: [profile], accounts: [CarrierAccount(id: "a1", carrier: .inpost, profileID: "p1", login: "600100200")],
                        manual: [])
    }

    func change(_ status: ParcelStatus, raw: String? = nil, from: ParcelStatus = .inTransit, sender: String? = "Allegro") -> ParcelChange {
        var parcel = makeParcel(.inpost, "620012345678901234567890", status, raw: raw, sender: sender)
        parcel.pickupPoint = PickupPoint(name: "WAW123M", city: "Warszawa")
        parcel.pickupCode = "482913"
        parcel.pickupDeadline = warsaw(2026, 12, 10, 9, 30)
        return ParcelChange(kind: .statusChanged(from: from, rawFrom: nil), parcel: parcel, accountIDs: ["a1"])
    }

    func plan(_ changes: [ParcelChange], settings: AppSettings = AppSettings(), overrides: [String: ParcelOverride] = [:],
              resolver: ProfileResolver? = nil) -> [LocalNotification] {
        NotificationPlanner.notifications(for: changes, overrides: overrides, resolver: resolver ?? self.resolver, tracked: [:],
                                          settings: settings, now: testNow, calendar: testCalendar)
    }

    @Test func readyForPickupContent() {
        let notes = plan([change(.readyForPickup, raw: "READY_TO_PICKUP")])
        #expect(notes.count == 1)
        #expect(notes[0].title == "InPost · Gotowa do odbioru")
        #expect(notes[0].subtitle == "Prywatny")
        #expect(notes[0].body == "Paczka od Allegro\nCzeka w: WAW123M\nOdbierz do pojutrza, 09:30")
        #expect(notes[0].isTimeSensitive)
        #expect(notes[0].parcelID == "inpost:620012345678901234567890")
    }

    @Test func pickupCodeOnlyWhenEnabled() {
        var settings = AppSettings()
        settings.showPickupCodeInNotification = true
        #expect(plan([change(.readyForPickup)], settings: settings)[0].body.contains("Kod odbioru: 482913"))
        #expect(!plan([change(.readyForPickup)])[0].body.contains("482913"))
    }

    @Test func identifierIsStablePerEvent() {
        let a = plan([change(.readyForPickup, raw: "READY_TO_PICKUP")])[0].id
        let b = plan([change(.readyForPickup, raw: "ready_to_pickup")])[0].id
        let c = plan([change(.delivered, raw: "DELIVERED")])[0].id
        #expect(a == b)
        #expect(a != c)
    }

    @Test func levels() {
        var settings = AppSettings()
        settings.notificationLevel = .important
        let minor = ParcelChange(kind: .statusChanged(from: .inTransit, rawFrom: "A"), parcel: makeParcel(.inpost, "1", .inTransit, raw: "B"),
                                 accountIDs: ["a1"])
        #expect(plan([minor], settings: settings).isEmpty)
        #expect(plan([minor]).count == 1)
        #expect(plan([change(.outForDelivery)], settings: settings).count == 1)
        let added = ParcelChange(kind: .added, parcel: makeParcel(.inpost, "2", .created), accountIDs: ["a1"])
        #expect(plan([added])[0].title == "InPost · Nowa paczka")
        settings.notifyNewParcel = false
        #expect(plan([added], settings: settings).isEmpty)
        let addedDelivered = ParcelChange(kind: .added, parcel: makeParcel(.inpost, "3", .delivered), accountIDs: ["a1"])
        #expect(plan([addedDelivered]).isEmpty)
    }

    @Test func policyPrecedence() {
        var settings = AppSettings()
        let id = "x"
        #expect(NotificationPolicy.isEnabled(override: nil, profiles: [profile], settings: settings))
        settings.notificationsEnabled = false
        #expect(!NotificationPolicy.isEnabled(override: nil, profiles: [profile], settings: settings))
        var loud = profile
        loud.notifications = .on
        #expect(NotificationPolicy.isEnabled(override: nil, profiles: [loud], settings: settings))
        #expect(!NotificationPolicy.isEnabled(override: ParcelOverride(id: id, notifications: .off), profiles: [loud], settings: settings))
        var quiet = profile
        quiet.notifications = .off
        settings.notificationsEnabled = true
        #expect(!NotificationPolicy.isEnabled(override: nil, profiles: [quiet], settings: settings))
        #expect(NotificationPolicy.isEnabled(override: ParcelOverride(id: id, notifications: .on), profiles: [quiet], settings: settings))
        // Ukryta paczka milczy, chyba że powiadomienia włączono dla niej wprost.
        #expect(!NotificationPolicy.isEnabled(override: ParcelOverride(id: id, isHidden: true), profiles: [profile], settings: settings))
        #expect(NotificationPolicy.isEnabled(override: ParcelOverride(id: id, isHidden: true, notifications: .on), profiles: [profile],
                                             settings: settings))
    }

    @Test func disabledProfileIsSilent() {
        var off = profile
        off.isEnabled = false
        let silent = ProfileResolver(profiles: [off], accounts: [CarrierAccount(id: "a1", carrier: .inpost, profileID: "p1", login: "x")],
                                     manual: [])
        #expect(plan([change(.readyForPickup)], resolver: silent).isEmpty)
    }

    /// Na ekran samochodu (CarPlay) trafia tylko to, po co można pojechać: własna paczka czekająca w punkcie.
    @Test func onlyPickupNotificationsGoToTheCar() {
        #expect(plan([change(.readyForPickup, raw: "READY_TO_PICKUP")]).first?.showsInCar == true)
        #expect(plan([change(.outForDelivery)]).first?.showsInCar == false)
        #expect(plan([change(.delivered)]).first?.showsInCar == false)
        #expect(plan([change(.exception)]).first?.showsInCar == false)

        // Kod w treści powiadomienia: ekran samochodu widzą pasażerowie, więc potrzebna jest zgoda na kody w CarPlay.
        var settings = AppSettings()
        settings.showPickupCodeInNotification = true
        let ready = [change(.readyForPickup, raw: "READY_TO_PICKUP")]
        let phoneOnly = NotificationPlanner.notifications(for: ready, overrides: [:], resolver: resolver, tracked: [:],
                                                          settings: settings, now: testNow, calendar: testCalendar)
        #expect(phoneOnly.first?.body.contains("482913") == true)
        #expect(phoneOnly.first?.showsInCar == false)
        let allowed = NotificationPlanner.notifications(for: ready, overrides: [:], resolver: resolver, tracked: [:],
                                                        settings: settings, carShowsCodes: true, now: testNow,
                                                        calendar: testCalendar)
        #expect(allowed.first?.showsInCar == true)
        // Zgoda na kody w samochodzie niczego nie zmienia, gdy kodu w treści nie ma.
        #expect(plan(ready).first?.body.contains("482913") == false)
    }

    @Test func pickupReminders() {
        var parcel = makeParcel(.inpost, "1", .readyForPickup, sender: "Allegro")
        parcel.pickupDeadline = testNow.addingTimeInterval(30 * 3600)
        parcel.pickupPoint = PickupPoint(name: "WAW123M")
        var late = makeParcel(.inpost, "2", .readyForPickup)
        late.pickupDeadline = testNow.addingTimeInterval(2 * 3600)
        let collected = makeParcel(.inpost, "3", .delivered)
        let reminders = NotificationPlanner.pickupReminders(
            parcels: [track(parcel, accounts: ["a1"]), track(late, accounts: ["a1"]), track(collected, accounts: ["a1"])],
            overrides: [:], resolver: resolver, settings: AppSettings(), now: testNow, calendar: testCalendar)
        #expect(reminders.count == 1)
        #expect(reminders[0].fireDate == testNow.addingTimeInterval(24 * 3600))
        #expect(reminders[0].id.hasPrefix(NotificationPlanner.reminderPrefix))
        #expect(reminders[0].title == "InPost · Odbierz paczkę")
        #expect(reminders[0].body == "Paczka od Allegro\nTermin odbioru mija dziś, 16:00 · WAW123M")
        // Kończący się termin to powód, żeby podjechać do punktu — pokazuje się także w samochodzie.
        #expect(reminders[0].showsInCar)
        var settings = AppSettings()
        settings.pickupReminderEnabled = false
        #expect(NotificationPlanner.pickupReminders(parcels: [track(parcel)], overrides: [:], resolver: resolver, settings: settings,
                                                    now: testNow).isEmpty)
    }
}

@Suite struct SyncMergerTests {
    typealias Profiles = SyncedCollection<PhoneProfile>

    func profile(_ id: String, _ alias: String) -> PhoneProfile {
        PhoneProfile(id: id, phone: "60010020\(id)", alias: alias, colorHex: "#0A84FF")
    }

    @Test func newerRecordWins() {
        var local = Profiles()
        local.upsert(profile("1", "Stary"), at: testNow)
        var remote = Profiles()
        remote.upsert(profile("1", "Nowy"), at: testNow.addingTimeInterval(60))
        remote.upsert(profile("2", "Drugi"), at: testNow)
        let merged = SyncMerger.merge(local: local, remote: remote, now: testNow)
        #expect(merged.items.map(\.alias) == ["Nowy", "Drugi"])
        let reverse = SyncMerger.merge(local: remote, remote: local, now: testNow)
        #expect(Set(reverse.items.map(\.alias)) == ["Nowy", "Drugi"])
    }

    @Test func deletionBeatsOlderEdit() {
        var local = Profiles()
        local.upsert(profile("1", "A"), at: testNow)
        var remote = local
        remote.remove(id: "1", at: testNow.addingTimeInterval(60))
        let merged = SyncMerger.merge(local: local, remote: remote, now: testNow.addingTimeInterval(120))
        #expect(merged.items.isEmpty)
        #expect(merged.stamps.deleted["1"] != nil)
    }

    @Test func editAfterDeletionResurrects() {
        var remote = Profiles()
        remote.upsert(profile("1", "A"), at: testNow)
        remote.remove(id: "1", at: testNow.addingTimeInterval(60))
        var local = Profiles()
        local.upsert(profile("1", "Poprawiony"), at: testNow.addingTimeInterval(120))
        let merged = SyncMerger.merge(local: local, remote: remote, now: testNow.addingTimeInterval(180))
        #expect(merged.items.map(\.alias) == ["Poprawiony"])
        #expect(merged.stamps.deleted["1"] == nil)
    }

    @Test func tombstonesExpire() {
        var remote = Profiles()
        remote.upsert(profile("1", "A"), at: testNow)
        remote.remove(id: "1", at: testNow)
        let merged = SyncMerger.merge(local: Profiles(), remote: remote, now: testNow.addingTimeInterval(91 * 86_400))
        #expect(merged.stamps.deleted.isEmpty)
    }

    @Test func settingsLastWriterWins() {
        var newer = AppSettings()
        newer.theme = .dark
        let merged = SyncMerger.merge(local: Stamped(AppSettings(), modifiedAt: testNow),
                                      remote: Stamped(newer, modifiedAt: testNow.addingTimeInterval(1)))
        #expect(merged.value.theme == .dark)
    }

    @Test func cloudRoundTrip() {
        var config = SyncedConfig()
        config.profiles.upsert(profile("1", "A"), at: testNow)
        config.overrides.upsert(ParcelOverride(id: "inpost:1", customName: "Buty", isHidden: true), at: testNow)
        var prefs = ListPreferences()
        prefs.grouping = .carrier
        prefs.carriers = [.dpd]
        config.listPrefs = Stamped(prefs, modifiedAt: testNow)
        let cloud = MemoryKeyValueSync()
        #expect(SyncedConfig.read(from: cloud) == nil)
        config.write(to: cloud)
        #expect(SyncedConfig.read(from: cloud) == config)
    }

    /// Starsze zapisy trzymały czas w dniach; nowe pole w minutach ma pierwszeństwo.
    @Test func keepDeliveredIsReadFromOlderSettings() throws {
        func minutes(_ json: String) throws -> Int {
            try AppJSON.decode(AppSettings.self, from: Data(json.utf8)).keepDeliveredMinutes
        }
        #expect(try minutes(#"{"keepDeliveredDays":7}"#) == 10_080)
        #expect(try minutes(#"{"keepDeliveredDays":0}"#) == 0)
        #expect(try minutes(#"{"keepDeliveredDays":-1}"#) == -1)
        #expect(try minutes(#"{"keepDeliveredDays":3,"keepDeliveredMinutes":30}"#) == 30)
        #expect(try minutes(#"{"keepDeliveredDays":"dwa"}"#) == 2880)

        var settings = AppSettings()
        settings.keepDeliveredMinutes = 180
        let saved = try AppJSON.encode(settings)
        #expect(try AppJSON.decode(AppSettings.self, from: saved) == settings)
        #expect(String(decoding: saved, as: UTF8.self).contains(#""keepDeliveredMinutes":180"#))
    }

    @Test func settingsDecodeWithMissingAndUnknownFields() throws {
        let json = #"{"theme":"dark","foregroundRefreshMinutes":10,"nieznane":true,"notificationLevel":"kosmos"}"#
        let settings = try AppJSON.decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.theme == .dark)
        #expect(settings.foregroundRefreshMinutes == 10)
        #expect(settings.notificationLevel == .all)
        #expect(settings.keepDeliveredMinutes == 2880)
        // Ustawienia zakładki „Konta” dodane później: plakietka włączona, ukryte paczki poza licznikami.
        #expect(settings.numbersTabBadge)
        #expect(!settings.countHiddenInNumbers)
        // Etykieta z terminem dostawy na liście jest domyślnie włączona.
        #expect(settings.showETALabel)
    }
}
