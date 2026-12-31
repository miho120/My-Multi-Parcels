import Foundation
import ParcelKit

/// Dane demonstracyjne: do zrzutów ekranu, pierwszego uruchomienia „na sucho” i testów interfejsu.
/// Wszystkie numery, nazwy i kody są zmyślone.
public enum DemoData {
    public static let privateProfileID = "demo-profile-private"
    public static let businessProfileID = "demo-profile-business"

    public struct Bundle: Sendable {
        public var config: SyncedConfig
        public var parcels: [TrackedParcel]
        public var syncStates: [String: AccountSyncState]
        public var log: [SyncLogEntry]
    }

    public static func make(now: Date, failedGLS: Bool = false) -> Bundle {
        let hour: TimeInterval = 3600
        let day: TimeInterval = 86_400
        func ago(_ interval: TimeInterval) -> Date { now.addingTimeInterval(-interval) }
        func ahead(_ interval: TimeInterval) -> Date { now.addingTimeInterval(interval) }

        var config = SyncedConfig()
        let profiles = [
            PhoneProfile(id: privateProfileID, phone: "600100200", alias: L("Prywatny"), colorHex: "#0A84FF", sortIndex: 0),
            PhoneProfile(id: businessProfileID, phone: "512345678", alias: L("Firma"), colorHex: "#FF9F0A", sortIndex: 1),
        ]
        for profile in profiles {
            config.profiles.upsert(profile, at: ago(30 * day))
        }

        func account(_ carrier: Carrier, _ profileID: String, login: String, state: AccountState = .active) -> CarrierAccount {
            CarrierAccount(id: "demo-\(carrier.rawValue)-\(profileID.suffix(8))", carrier: carrier, profileID: profileID, login: login,
                           state: state, createdAt: ago(30 * day))
        }
        let inpostPrivate = account(.inpost, privateProfileID, login: "600100200")
        let inpostBusiness = account(.inpost, businessProfileID, login: "512345678")
        let dpdPrivate = account(.dpd, privateProfileID, login: "600100200")
        let dhlBusiness = account(.dhl, businessProfileID, login: "512345678")
        let orlenPrivate = account(.orlen, privateProfileID, login: "600100200")
        var glsBusiness = account(.gls, businessProfileID, login: "512345678")
        // Zwykłe identyfikatory demo pomijają ścieżkę czyszczenia sesji WebKit przy wylogowaniu.
        if failedGLS { glsBusiness.id = UUID().uuidString }
        let pocztexPrivate = account(.pocztex, privateProfileID, login: "jan@example.com", state: .needsLogin)
        let allegroPrivate = account(.allegro, privateProfileID, login: "jan_kowalski")
        let accounts = [inpostPrivate, inpostBusiness, dpdPrivate, dhlBusiness, orlenPrivate, glsBusiness, pocztexPrivate,
                        allegroPrivate]
        var syncStates: [String: AccountSyncState] = [:]
        for item in accounts {
            config.accounts.upsert(item, at: ago(30 * day))
            var state = AccountSyncState()
            state.hasBaseline = true
            state.hasSentBaseline = true
            state.lastAttemptAt = ago(140)
            if failedGLS, item.id == glsBusiness.id {
                state.lastError = "HTTP 403: Forbidden"
                state.failureCount = 1
            } else if item.state == .active {
                state.lastSuccessAt = ago(140)
            } else {
                state.lastError = L("Sesja wygasła — zaloguj się ponownie")
                state.failureCount = 1
            }
            syncStates[item.id] = state
        }

        func event(_ carrier: Carrier, _ code: String?, _ title: String, at date: Date, place: String? = nil, detail: String? = nil,
                   status: ParcelStatus? = nil) -> TrackingEvent {
            let label = StatusNormalizer.rawLabel(code, carrier: carrier) ?? title
            let normalized = status ?? (code.map { StatusNormalizer.normalize($0, carrier: carrier) })
            return TrackingEvent(date: date, code: code, title: label, detail: detail, place: place, status: normalized)
        }

        var parcels: [TrackedParcel] = []
        func add(_ parcel: Parcel, accounts: [CarrierAccount] = [], manual: Bool = false, seen: Bool = true, changed: Date? = nil) {
            var copy = parcel
            copy.finalize()
            var tracked = TrackedParcel(parcel: copy, accountIDs: accounts.map(\.id), isManual: manual, firstSeenAt: ago(6 * day),
                                        lastSeenAt: ago(140))
            tracked.changedAt = changed ?? copy.statusChangedAt
            tracked.seenAt = seen ? now : nil
            parcels.append(tracked)
        }

        // 1. InPost — czeka w paczkomacie.
        var p1 = Parcel(carrier: .inpost, trackingNumber: "620012345678901234567890", status: .readyForPickup)
        p1.recipient = "Anna Nowak"
        p1.rawStatus = "READY_TO_PICKUP"
        p1.sender = "Allegro"
        p1.recipientPhone = "600100200"
        p1.deliveryMethod = .locker
        p1.pickupPoint = PickupPoint(name: "WAW123M", street: "Marszałkowska 100", postalCode: "00-026", city: "Warszawa",
                                     hint: L("Przy wejściu do pasażu"), location: GeoPoint(latitude: 52.2306, longitude: 21.0118))
        p1.pickupCode = "482913"
        p1.qrCode = "P|600100200|482913"
        p1.sizeLabel = "M"
        p1.storedAt = ago(5 * hour)
        p1.pickupDeadline = ahead(43 * hour)
        p1.events = [
            event(.inpost, "READY_TO_PICKUP", LS("Gotowa do odbioru"), at: ago(5 * hour)),
            event(.inpost, "OUT_FOR_DELIVERY", LS("Przekazano do doręczenia"), at: ago(9 * hour)),
            event(.inpost, "ADOPTED_AT_TARGET_BRANCH", LS("Przyjęta w Oddziale Docelowym"), at: ago(13 * hour)),
            event(.inpost, "SENT_FROM_SORTING_CENTER", LS("Wysłana z Sortowni"), at: ago(20 * hour)),
            event(.inpost, "ADOPTED_AT_SORTING_CENTER", LS("Przyjęta w Sortowni"), at: ago(26 * hour)),
            event(.inpost, "TAKEN_BY_COURIER", LS("Odebrana od Nadawcy"), at: ago(33 * hour)),
            event(.inpost, "CONFIRMED", LS("Przygotowana przez Nadawcę"), at: ago(40 * hour)),
        ]
        add(p1, accounts: [inpostPrivate], seen: false, changed: ago(5 * hour))

        // 2. ORLEN Paczka — termin odbioru kończy się dziś.
        var p2 = Parcel(carrier: .orlen, trackingNumber: "0025012345678", status: .readyForPickup)
        p2.recipient = "Michał Kowalski"
        p2.rawStatus = "DEPOSITED"
        p2.sender = "Vinted"
        p2.deliveryMethod = .locker
        p2.pickupPoint = PickupPoint(name: "Automat ORLEN 105432", street: "Puławska 45", postalCode: "02-508", city: "Warszawa",
                                     location: GeoPoint(latitude: 52.2012, longitude: 21.0233))
        p2.pickupCode = "731 905"
        p2.storedAt = ago(40 * hour)
        p2.pickupDeadline = ahead(7 * hour)
        p2.events = [
            event(.orlen, "DEPOSITED", LS("Paczka czeka na odbiór"), at: ago(40 * hour), place: "Warszawa"),
            event(.orlen, "DELIVERYBRANCH", LS("W oddziale doręczającym"), at: ago(48 * hour), place: "Warszawa"),
            event(.orlen, "SORTINGCENTER", LS("W sortowni"), at: ago(62 * hour), place: "Stryków"),
            event(.orlen, "SENT", LS("Nadana"), at: ago(76 * hour), place: "Poznań"),
        ]
        add(p2, accounts: [orlenPrivate])

        // 3. DPD — kurier jedzie, okno czasowe na dziś.
        var p3 = Parcel(carrier: .dpd, trackingNumber: "0000123456789U", status: .outForDelivery)
        p3.rawStatus = "HANDED_OVER_FOR_DELIVERY"
        p3.sender = "Zalando"
        p3.deliveryMethod = .door
        p3.courierName = "Marek"
        p3.courierPhone = "500 600 700"
        p3.etaFrom = ahead(1 * hour)
        p3.etaTo = ahead(4 * hour)
        p3.originPlace = "Gliwice"
        p3.destinationPlace = "Warszawa"
        p3.events = [
            event(.dpd, "HANDED_OVER_FOR_DELIVERY", LS("Wydana kurierowi do doręczenia"), at: ago(2 * hour), place: "Warszawa"),
            event(.dpd, "RECEIVED_IN_DEPOT", LS("Przyjęta w oddziale DPD"), at: ago(7 * hour), place: "Warszawa"),
            event(.dpd, "IN_TRANSPORT", LS("W transporcie"), at: ago(15 * hour), place: "Stryków"),
            event(.dpd, "RECEIVED_FROM_SENDER", LS("Odebrana od nadawcy"), at: ago(24 * hour), place: "Gliwice"),
        ]
        add(p3, accounts: [dpdPrivate], seen: false, changed: ago(2 * hour))

        // 4. DHL — w drodze, termin od przewoźnika, własna nazwa.
        var p4 = Parcel(carrier: .dhl, trackingNumber: "12345678901", status: .inTransit)
        p4.rawStatus = "TT_MAG"
        p4.sender = "x-kom"
        p4.deliveryMethod = .door
        p4.etaFrom = startOfDay(ahead(day), now: now).addingTimeInterval(10 * hour)
        p4.etaTo = startOfDay(ahead(day), now: now).addingTimeInterval(14 * hour)
        p4.shippedAt = ago(20 * hour)
        p4.originPlace = "Częstochowa"
        p4.destinationPlace = "Kraków"
        p4.codAmount = "1 299,00 zł"
        p4.events = [
            event(.dhl, nil, LS("W drodze"), at: ago(11 * hour), place: "Katowice", status: .inTransit),
            event(.dhl, nil, LS("Nadana"), at: ago(20 * hour), place: "Częstochowa", status: .inTransit),
        ]
        add(p4, accounts: [dhlBusiness])

        // 5. GLS — w drodze, termin szacowany.
        var p5 = Parcel(carrier: .gls, trackingNumber: "51234567890", status: .inTransit)
        p5.rawStatus = "INTRANSIT"
        p5.sender = "Castorama"
        p5.deliveryMethod = .pickupPoint
        p5.pickupPoint = PickupPoint(name: "Żabka – punkt GLS", street: "Grzegórzecka 12", postalCode: "31-530", city: "Kraków",
                                     location: GeoPoint(latitude: 50.0597, longitude: 19.9521))
        p5.shippedAt = ago(18 * hour)
        p5.events = [
            event(.gls, nil, LS("Paczka w sortowni"), at: ago(6 * hour), place: "Stryków", status: .inTransit),
            event(.gls, nil, LS("Paczka opuściła filię"), at: ago(14 * hour), place: "Wrocław", status: .inTransit),
            event(.gls, nil, LS("Paczka nadana"), at: ago(18 * hour), place: "Wrocław", status: .inTransit),
        ]
        add(p5, accounts: [glsBusiness])

        // 6. InPost (firma) — dopiero nadana.
        var p6 = Parcel(carrier: .inpost, trackingNumber: "620098765432109876543210", status: .inTransit)
        p6.rawStatus = "ADOPTED_AT_SOURCE_BRANCH"
        p6.sender = "Media Expert"
        p6.recipientPhone = "512345678"
        p6.deliveryMethod = .locker
        p6.pickupPoint = PickupPoint(name: "KRA45A", street: "Dietla 50", postalCode: "31-039", city: "Kraków",
                                     location: GeoPoint(latitude: 50.0519, longitude: 19.9442))
        p6.sizeLabel = "L"
        p6.events = [
            event(.inpost, "ADOPTED_AT_SOURCE_BRANCH", LS("Przyjęta w oddziale InPost"), at: ago(3 * hour)),
            event(.inpost, "DISPATCHED_BY_SENDER", LS("Nadana"), at: ago(8 * hour)),
            event(.inpost, "CONFIRMED", LS("Przygotowana przez Nadawcę"), at: ago(22 * hour)),
        ]
        add(p6, accounts: [inpostBusiness])

        // 7. Pocztex — nieudana próba doręczenia.
        var p7 = Parcel(carrier: .pocztex, trackingNumber: "PX1234567890", status: .exception)
        p7.rawStatus = "P_NDOR"
        p7.statusText = LS("Nieudana próba doręczenia")
        p7.sender = "Empik"
        p7.deliveryMethod = .door
        p7.originPlace = "Warszawa"
        p7.destinationPlace = "Gdańsk"
        p7.events = [
            event(.pocztex, "P_NDOR", LS("Nieudana próba doręczenia"), at: ago(4 * hour), place: "Gdańsk",
                  detail: LS("Adresat nieobecny — kolejna próba następnego dnia roboczego"), status: .exception),
            event(.pocztex, "P_WDML", LS("Wydana do doręczenia"), at: ago(9 * hour), place: "Gdańsk", status: .outForDelivery),
            event(.pocztex, "P_PWER", LS("Przyjęta w węźle"), at: ago(22 * hour), place: "Pruszcz Gdański", status: .inTransit),
            event(.pocztex, "P_NAD", LS("Nadana"), at: ago(44 * hour), place: "Warszawa", status: .inTransit),
        ]
        add(p7, accounts: [pocztexPrivate], seen: false, changed: ago(4 * hour))

        // 8. UPS — dodana ręcznie, z zagranicy.
        var p8 = Parcel(carrier: .ups, trackingNumber: "1Z999AA10123456784", status: .inTransit)
        p8.rawStatus = "I"
        p8.statusText = LS("W drodze — odprawa celna zakończona")
        p8.sender = "B&H Photo"
        p8.shippedAt = ago(3 * day)
        p8.etaFrom = startOfDay(ahead(2 * day), now: now)
        p8.originPlace = "Nowy Jork"
        p8.destinationPlace = "Warszawa"
        p8.events = [
            event(.ups, "I", LS("Odprawa celna zakończona"), at: ago(8 * hour), place: "Warszawa", status: .inTransit),
            event(.ups, "I", LS("Przesyłka dotarła do sortowni"), at: ago(20 * hour), place: "Kolonia", status: .inTransit),
            event(.ups, "I", LS("Przesyłka nadana"), at: ago(3 * day), place: "Nowy Jork", status: .inTransit),
        ]
        add(p8, manual: true)

        // 9. InPost — etykieta, jeszcze nie nadana.
        var p9 = Parcel(carrier: .inpost, trackingNumber: "620055556666777788889999", status: .created)
        p9.rawStatus = "CONFIRMED"
        p9.sender = "OLX — Karolina"
        p9.recipientPhone = "600100200"
        p9.deliveryMethod = .locker
        p9.events = [event(.inpost, "CONFIRMED", LS("Przygotowana przez Nadawcę"), at: ago(26 * hour))]
        add(p9, accounts: [inpostPrivate])

        // 10. FedEx — dodana ręcznie, bez automatycznego śledzenia.
        let p10 = Parcel(carrier: .fedex, trackingNumber: "794612345678", status: .unknown)
        add(p10, manual: true)

        // 11. InPost — doręczona wczoraj.
        var p11 = Parcel(carrier: .inpost, trackingNumber: "620011112222333344445555", status: .delivered)
        p11.rawStatus = "DELIVERED"
        p11.sender = "Decathlon"
        p11.recipientPhone = "600100200"
        p11.deliveryMethod = .locker
        p11.pickupPoint = PickupPoint(name: "WAW123M", street: "Marszałkowska 100", postalCode: "00-026", city: "Warszawa",
                                      location: GeoPoint(latitude: 52.2306, longitude: 21.0118))
        p11.deliveredAt = ago(22 * hour)
        p11.events = [
            event(.inpost, "DELIVERED", LS("Dostarczona"), at: ago(22 * hour)),
            event(.inpost, "READY_TO_PICKUP", LS("Gotowa do odbioru"), at: ago(30 * hour)),
            event(.inpost, "SENT_FROM_SOURCE_BRANCH", LS("W trasie"), at: ago(50 * hour)),
        ]
        add(p11, accounts: [inpostPrivate])

        // 12. DPD — doręczona kilka dni temu (historia).
        var p12 = Parcel(carrier: .dpd, trackingNumber: "0000987654321A", status: .delivered)
        p12.rawStatus = "DELIVERED"
        p12.sender = "IKEA"
        p12.deliveredAt = ago(5 * day)
        p12.events = [
            event(.dpd, "DELIVERED", LS("Doręczona"), at: ago(5 * day), place: "Warszawa"),
            event(.dpd, "HANDED_OVER_FOR_DELIVERY", LS("Wydana kurierowi do doręczenia"), at: ago(5 * day + 5 * hour), place: "Warszawa"),
        ]
        add(p12, accounts: [dpdPrivate])

        // 13. DHL — zwrot do nadawcy (historia).
        var p13 = Parcel(carrier: .dhl, trackingNumber: "98765432109", status: .returned)
        p13.rawStatus = "TT_ZWN"
        p13.sender = L("Sklep fotograficzny")
        p13.statusChangedAt = ago(9 * day)
        add(p13, accounts: [dhlBusiness])

        // 14. InPost — ukryta przez użytkownika.
        var p14 = Parcel(carrier: .inpost, trackingNumber: "620000001111222233334444", status: .inTransit)
        p14.rawStatus = "SENT_FROM_SOURCE_BRANCH"
        p14.sender = "AliExpress"
        p14.recipientPhone = "512345678"
        p14.events = [event(.inpost, "SENT_FROM_SOURCE_BRANCH", LS("W trasie"), at: ago(4 * day))]
        add(p14, accounts: [inpostBusiness])

        // 15. Allegro — zamówienie, którego sprzedawca jeszcze nie nadał.
        var p15 = Parcel(carrier: .allegro, trackingNumber: "5f3a9c1e-7b2d-4e8a-9c41-2d6f8b0a7e35", status: .created)
        p15.id = Parcel.orderPrefix + Parcel.normalizeNumber(p15.trackingNumber)
        p15.rawStatus = "IN_PREPARATION"
        p15.statusText = LS("Sprzedawca pakuje zamówienie")
        p15.sender = "audio_strefa"
        p15.carrierTitle = L("Słuchawki bezprzewodowe z redukcją szumów")
        p15.deliveryMethod = .locker
        p15.events = [TrackingEvent(date: ago(7 * hour), code: "ORDERED", title: LS("Zamówienie złożone"),
                                    detail: LS("Przewidywana dostawa: pojutrze"), place: L("Sprzedawca: \("audio_strefa")"), status: .created)]
        add(p15, accounts: [allegroPrivate], seen: false, changed: ago(7 * hour))

        // --- Paczki nadane przez użytkownika (lista „Wysłane”) ---

        // W1. InPost — etykieta gotowa, paczka czeka na nadanie w automacie (kod nadania).
        var s1 = Parcel(carrier: .inpost, trackingNumber: "620077771111222233330001", status: .created)
        s1.direction = .outgoing
        s1.rawStatus = "CONFIRMED"
        s1.recipient = "Marta Wiśniewska"
        s1.deliveryMethod = .locker
        s1.pickupPoint = PickupPoint(name: "GDA08M", street: "Grunwaldzka 82", postalCode: "80-244", city: "Gdańsk",
                                     location: GeoPoint(latitude: 54.3811, longitude: 18.6065))
        s1.destinationPlace = "Gdańsk"
        s1.originPlace = "Warszawa"
        s1.pickupCode = "731905"
        s1.sizeLabel = "S"
        s1.statusChangedAt = ago(3 * hour)
        s1.events = [event(.inpost, "CONFIRMED", LS("Przygotowana przez Nadawcę"), at: ago(3 * hour))]
        add(s1, accounts: [inpostPrivate], seen: false, changed: ago(3 * hour))

        // W2. DPD — w drodze do odbiorcy.
        var s2 = Parcel(carrier: .dpd, trackingNumber: "0000555666777B", status: .inTransit)
        s2.direction = .outgoing
        s2.rawStatus = "IN_TRANSPORT"
        s2.recipient = "Serwis RTV Kraków"
        s2.deliveryMethod = .door
        s2.destinationPlace = "Kraków"
        s2.originPlace = "Warszawa"
        s2.shippedAt = ago(22 * hour)
        s2.etaFrom = startOfDay(ahead(day), now: now)
        s2.events = [
            event(.dpd, "IN_TRANSPORT", LS("W transporcie"), at: ago(6 * hour), place: "Stryków"),
            event(.dpd, "RECEIVED_FROM_SENDER", LS("Odebrana od nadawcy"), at: ago(22 * hour), place: "Warszawa"),
        ]
        add(s2, accounts: [dpdPrivate], changed: ago(6 * hour))

        // W3. InPost — czeka w automacie na odbiorcę.
        var s3 = Parcel(carrier: .inpost, trackingNumber: "620077771111222233330003", status: .readyForPickup)
        s3.direction = .outgoing
        s3.rawStatus = "READY_TO_PICKUP"
        s3.recipient = "Tomasz Nowak"
        s3.deliveryMethod = .locker
        s3.pickupPoint = PickupPoint(name: "POZ31A", street: "Głogowska 14", postalCode: "60-734", city: "Poznań",
                                     location: GeoPoint(latitude: 52.4003, longitude: 16.9065))
        s3.destinationPlace = "Poznań"
        s3.storedAt = ago(19 * hour)
        s3.events = [
            event(.inpost, "READY_TO_PICKUP", LS("Gotowa do odbioru"), at: ago(19 * hour)),
            event(.inpost, "SENT_FROM_SORTING_CENTER", LS("Wysłana z Sortowni"), at: ago(34 * hour)),
            event(.inpost, "DISPATCHED_BY_SENDER", LS("Nadana"), at: ago(50 * hour)),
        ]
        add(s3, accounts: [inpostBusiness], changed: ago(19 * hour))

        // W4. DPD — zwrot dodany ręcznie po numerze.
        var s4 = Parcel(carrier: .dpd, trackingNumber: "0000444333222C", status: .outForDelivery)
        s4.direction = .outgoing
        s4.rawStatus = "HANDED_OVER_FOR_DELIVERY"
        s4.destinationPlace = "Łódź"
        s4.events = [
            event(.dpd, "HANDED_OVER_FOR_DELIVERY", LS("Wydana do doręczenia"), at: ago(2 * hour), place: "Łódź"),
            event(.dpd, "RECEIVED_FROM_SENDER", LS("Odebrana od nadawcy"), at: ago(30 * hour), place: "Warszawa"),
        ]
        add(s4, manual: true, seen: false, changed: ago(2 * hour))

        // W5. DHL — doręczona odbiorcy.
        var s5 = Parcel(carrier: .dhl, trackingNumber: "45678901234", status: .delivered)
        s5.direction = .outgoing
        s5.rawStatus = "TT_DOR"
        s5.recipient = "Biuro rachunkowe Abakus"
        s5.deliveryMethod = .door
        s5.destinationPlace = "Wrocław"
        s5.deliveredAt = ago(26 * hour)
        s5.events = [
            event(.dhl, "TT_DOR", LS("Doręczona"), at: ago(26 * hour), place: "Wrocław"),
            event(.dhl, "TT_MAG", LS("W magazynie DHL"), at: ago(48 * hour), place: "Warszawa"),
        ]
        add(s5, accounts: [dhlBusiness])

        config.manual.upsert(ManualParcel(carrier: .dpd, number: s4.trackingNumber, profileID: privateProfileID, addedAt: ago(30 * hour),
                                          direction: .outgoing), at: ago(30 * hour))
        config.overrides.upsert(ParcelOverride(id: s4.id, customName: L("Zwrot butów")), at: ago(30 * hour))

        for manual in [
            ManualParcel(carrier: .ups, number: p8.trackingNumber, profileID: businessProfileID, addedAt: ago(3 * day)),
            ManualParcel(carrier: .fedex, number: p10.trackingNumber, profileID: nil, addedAt: ago(2 * hour)),
        ] {
            config.manual.upsert(manual, at: manual.addedAt)
        }
        config.overrides.upsert(ParcelOverride(id: p4.id, customName: L("Monitor do biura")), at: ago(10 * hour))
        config.overrides.upsert(ParcelOverride(id: p8.id, customName: L("Obiektyw z USA")), at: ago(3 * day))
        config.overrides.upsert(ParcelOverride(id: p10.id, customName: L("Dokumenty od księgowej")), at: ago(2 * hour))
        config.overrides.upsert(ParcelOverride(id: p14.id, isHidden: true), at: ago(2 * day))

        for item in accounts where item.state == .active {
            syncStates[item.id]?.parcelCount = parcels.filter { $0.accountIDs.contains(item.id) }.count
        }

        let log = [
            SyncLogEntry(id: "demo-log-1", date: ago(140), carrier: .inpost, title: "InPost · \(L("Prywatny"))", message: Phrases.parcels(3) + " · " + L("wysłane: \(1)"), durationMs: 412),
            SyncLogEntry(id: "demo-log-2", date: ago(140), carrier: .inpost, title: "InPost · \(L("Firma"))", message: Phrases.parcels(2), durationMs: 388),
            SyncLogEntry(id: "demo-log-3", date: ago(140), carrier: .dpd, title: "DPD · \(L("Prywatny"))", message: Phrases.parcels(2) + " · " + L("wysłane: \(1)"), durationMs: 954),
            SyncLogEntry(id: "demo-log-4", date: ago(140), carrier: .dhl, title: "DHL · \(L("Firma"))", message: Phrases.parcels(2), durationMs: 1203),
            SyncLogEntry(id: "demo-log-5", date: ago(140), carrier: .pocztex, title: "Pocztex · \(L("Prywatny"))",
                         message: L("Sesja wygasła — zaloguj się ponownie"), isError: true, durationMs: 230),
        ]
        return Bundle(config: config, parcels: parcels, syncStates: syncStates, log: log)
    }

    private static func startOfDay(_ date: Date, now: Date) -> Date {
        TolerantDate.warsawCalendar.startOfDay(for: date)
    }
}

extension AppStore {
    /// Magazyn z danymi demonstracyjnymi: bez sieci, bez zapisu na dysk.
    public static func demo(now: @escaping @Sendable () -> Date = { Date() }, calendar: Calendar = .current,
                            failedGLS: Bool = false, multiCompartment: Bool = false,
                            pocztexPickup: Bool = false) -> AppStore {
        let secrets = MemorySecretStore()
        let engine = RefreshEngine(transport: OfflineTransport(), secretStore: secrets, providerFor: { _ in nil },
                                   trackerFor: { _, _, _ in nil }, now: now)
        let deps = AppDependencies(files: MemoryFileStore(), secrets: secrets, cloud: nil,
                                   notifications: RecordingNotificationPoster(), engine: engine, now: now, calendar: calendar)
        let store = AppStore(deps: deps, isDemo: true)
        var bundle = DemoData.make(now: now(), failedGLS: failedGLS)
        if pocztexPickup, var item = bundle.parcels.first(where: { $0.parcel.carrier == .pocztex }) {
            var parcel = Parcel(carrier: .pocztex, trackingNumber: "PX0000000001", status: .readyForPickup)
            parcel.sender = "Sklep Test"
            parcel.pickupPoint = PickupPoint(name: "Sklep Żabka", street: "Zielona 1A", postalCode: "00-001", city: "Warszawa")
            parcel.deliveryMethod = .pickupPoint
            parcel.pickupCode = "001234"
            parcel.pickupBarcode = "PP001234"
            let poland = TolerantDate.warsawCalendar
            parcel.pickupDeadline = poland.date(byAdding: .day, value: 3, to: poland.startOfDay(for: now()))
            parcel.pickupDeadlineIsDay = true
            item.parcel = parcel
            bundle.parcels = [item]
        }
        if multiCompartment, let first = bundle.parcels.first(where: { $0.parcel.carrier == .inpost && $0.isWaitingForPickup }) {
            let other = "620012345678901234567891"
            // Tylko druga paczka dostała informację o wspólnej skrytce.
            var second = first
            second.parcel.multiCompartment = MultiCompartment(shipmentNumber: other,
                                                               shipmentNumbers: [first.parcel.trackingNumber])
            second.parcel.pickupCode = "654321"
            second.parcel.qrCode = "P|600100200|654321"
            second.parcel.trackingNumber = other
            second.parcel.id = Parcel.makeID(carrier: .inpost, number: other)
            second.parcel.sender = "Vinted"
            bundle.parcels = [first, second]
        }
        store.loadDemo(config: bundle.config, parcels: bundle.parcels, syncStates: bundle.syncStates, log: bundle.log)
        return store
    }
}

/// Transport, który nigdy nie wychodzi do sieci (tryb demo).
struct OfflineTransport: HTTPTransport {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        throw HTTPError.transport(L("Tryb demonstracyjny — brak połączeń sieciowych"))
    }
}
