import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

@Suite struct ParcelShareCodecTests {
    private func sample() -> SharedParcel {
        SharedParcel(
            carrier: .inpost, number: "620000000000000000482913", name: "Buty dla Oli", status: .readyForPickup,
            statusText: "Gotowa do odbioru", sender: "Sklep Biegacza", pickupCode: "482913", qrCode: "P|600100200|482913",
            pickupDeadline: warsaw(2026, 12, 10, 18),
            pickupPoint: PickupPoint(name: "WAW123M", street: "Polna 5", postalCode: "00-001", city: "Warszawa",
                                     hint: "przy sklepie", location: GeoPoint(latitude: 52.2296756, longitude: 21.0122287)),
            phone: "600100200", sharedAt: testNow)
    }

    @Test func fileRoundTripKeepsEverything() throws {
        let shared = sample()
        let data = try ParcelShareCodec.encode(shared)
        #expect(data.count < ParcelShareCodec.maxBytes)
        let decoded = try ParcelShareCodec.decode(data, now: testNow)
        var expected = shared
        // Współrzędne są zaokrąglane do metra — więcej nie trzeba, a zapis jest krótszy.
        expected.pickupPoint?.location = GeoPoint(latitude: 52.22968, longitude: 21.01223)
        #expect(decoded == expected)
        #expect(decoded.id == shared.id)
    }

    @Test func findsLinkInsidePastedMessage() throws {
        let shared = sample()
        let link = try #require(ParcelShareCodec.link(for: shared))
        let message = ParcelShareCodec.text(for: shared, now: testNow, calendar: testCalendar) + "\nDzięki!"
        let found = try #require(ParcelShareCodec.link(in: message))
        #expect(found == link)
        let decoded = try ParcelShareCodec.decode(link: found, now: testNow)
        #expect(decoded.number == shared.number)

        // Znak tuż za odnośnikiem (kropka, nawias) nie należy do danych.
        let wrapped = try #require(ParcelShareCodec.link(in: "(\(link.absoluteString))."))
        #expect(wrapped == link)
        #expect(ParcelShareCodec.link(in: "620000000000000000482913") == nil)
        #expect(ParcelShareCodec.link(in: "mymultiparcels://share?d=") == nil)
        #expect(ParcelShareCodec.link(in: String(repeating: "a", count: ParcelShareCodec.maxBytes * 5)) == nil)
    }

    @Test func linkRoundTripAndRecognition() throws {
        let shared = sample()
        let link = try #require(ParcelShareCodec.link(for: shared))
        #expect(link.scheme == "mymultiparcels")
        #expect(link.host == "share")
        #expect(ParcelShareCodec.canOpen(link))
        // Odnośnik musi przejść przez SMS i komunikatory: tylko znaki bezpieczne w adresie.
        let payload = try #require(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first?.value)
        #expect(payload.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        let decoded = try ParcelShareCodec.decode(link: link, now: testNow)
        #expect(decoded.number == shared.number)
        #expect(decoded.pickupCode == "482913")
        #expect(decoded.phone == "600100200")

        #expect(ParcelShareCodec.canOpen(URL(fileURLWithPath: "/tmp/Paczka-InPost-482913.MMPARCEL")))
        #expect(!ParcelShareCodec.canOpen(URL(fileURLWithPath: "/tmp/config.json")))
        #expect(!ParcelShareCodec.canOpen(URL(string: "mymultiparcels://parcel?id=inpost:1")!))
        #expect(!ParcelShareCodec.canOpen(URL(string: "https://example.com/parcel?d=abc")!))
        #expect(throws: ParcelShareError.notAShare) {
            try ParcelShareCodec.decode(link: URL(string: "https://example.com/parcel?d=abc")!, now: testNow)
        }
        #expect(throws: ParcelShareError.notAShare) {
            try ParcelShareCodec.decode(link: URL(string: "mymultiparcels://share")!, now: testNow)
        }
        #expect(throws: ParcelShareError.damaged) {
            try ParcelShareCodec.decode(link: URL(string: "mymultiparcels://share?d=%25%25")!, now: testNow)
        }
    }

    @Test func optionalFieldsMayBeMissing() throws {
        let shared = SharedParcel(carrier: .dpd, number: "0000123456789A", sharedAt: testNow)
        let data = try ParcelShareCodec.encode(shared)
        let decoded = try ParcelShareCodec.decode(data, now: testNow)
        #expect(decoded == shared)
        #expect(decoded.pickupPoint == nil)
        #expect(decoded.phone == nil)
        #expect(decoded.status == .unknown)
    }

    @Test func rejectsForeignDamagedAndNewer() throws {
        #expect(throws: ParcelShareError.damaged) { try ParcelShareCodec.decode(Data("to nie json".utf8), now: testNow) }
        #expect(throws: ParcelShareError.damaged) { try ParcelShareCodec.decode(Data("[1,2,3]".utf8), now: testNow) }
        #expect(throws: ParcelShareError.notAShare) {
            try ParcelShareCodec.decode(Data(#"{"app":"inna","v":1,"c":"inpost","n":"123456789012","at":0}"#.utf8), now: testNow)
        }
        #expect(throws: ParcelShareError.newerVersion) {
            try ParcelShareCodec.decode(Data(#"{"app":"mmp","v":2,"c":"inpost","n":"123456789012","at":0}"#.utf8), now: testNow)
        }
        #expect(throws: ParcelShareError.damaged) {
            try ParcelShareCodec.decode(Data(#"{"app":"mmp","v":0,"c":"inpost","n":"123456789012","at":0}"#.utf8), now: testNow)
        }
        #expect(throws: ParcelShareError.damaged) {
            try ParcelShareCodec.decode(Data(#"{"app":"mmp","v":1,"c":"kurier-x","n":"123456789012","at":0}"#.utf8), now: testNow)
        }
        #expect(throws: ParcelShareError.damaged) {
            try ParcelShareCodec.decode(Data(#"{"app":"mmp","v":1,"c":"inpost","n":"12","at":0}"#.utf8), now: testNow)
        }
        let huge = Data(repeating: UInt8(ascii: " "), count: ParcelShareCodec.maxBytes + 1)
        #expect(throws: ParcelShareError.tooLarge) { try ParcelShareCodec.decode(huge, now: testNow) }
        let longLink = URL(string: "mymultiparcels://share?d=" + String(repeating: "A", count: ParcelShareCodec.maxBytes * 2 + 4))!
        #expect(throws: ParcelShareError.tooLarge) { try ParcelShareCodec.decode(link: longLink, now: testNow) }
    }

    @Test func untrustedFieldsAreCleaned() throws {
        let at = Int(testNow.timeIntervalSince1970)
        let json = """
        {"app":"mmp","v":1,"c":"inpost","n":" 6200-0000 0000\\n482913 ","t":"  Prezent\\u0000\\n dla\\u202E Oli  ",
         "s":"nieznany-status","st":"\(String(repeating: "x", count: 500))","fr":"\\t",
         "pc":"48\\u0007 29 13\\n","qr":"ż|abc","pd":99999999999999,
         "pp":{"n":"WAW123M","la":123.0,"lo":21.0},"ph":"+48 600-100-200","at":\(at + 86_400 * 30)}
        """
        let decoded = try ParcelShareCodec.decode(Data(json.utf8), now: testNow)
        #expect(decoded.number == "620000000000482913")
        #expect(decoded.name == "Prezent dla Oli")
        #expect(decoded.status == .unknown)
        #expect(decoded.statusText?.count == 120)
        #expect(decoded.sender == nil)
        #expect(decoded.pickupCode == "48 29 13")
        #expect(decoded.qrCode == "|abc")
        #expect(decoded.pickupDeadline == nil)
        #expect(decoded.pickupPoint?.name == "WAW123M")
        #expect(decoded.pickupPoint?.location == nil)
        #expect(decoded.phone == "600100200")
        // Zegar drugiego telefonu nie przesuwa udostępnienia w przyszłość.
        #expect(decoded.sharedAt == testNow)

        let badPhone = #"{"app":"mmp","v":1,"c":"dpd","n":"1234567890","ph":"12345","at":1}"#
        let other = try ParcelShareCodec.decode(Data(badPhone.utf8), now: testNow)
        #expect(other.phone == nil)
        #expect(other.sharedAt == testNow)
    }

    @Test func textIsReadableWithoutTheApp() throws {
        let text = ParcelShareCodec.text(for: sample(), now: testNow, calendar: testCalendar)
        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines.first == "InPost · Buty dla Oli: Gotowa do odbioru")
        #expect(lines.contains("Punkt odbioru: WAW123M, Polna 5, 00-001 Warszawa"))
        #expect(lines.contains("Kod odbioru: 482913"))
        #expect(lines.contains { $0.hasPrefix("Odbierz do: ") && $0.hasSuffix("18:00") })
        #expect(lines.contains("Numer przesyłki: 620000000000000000482913"))
        let last = try #require(lines.last)
        #expect(last.hasPrefix("Otwórz w Multi Parcels: mymultiparcels://share?d="))
        let link = try #require(URL(string: String(last.dropFirst("Otwórz w Multi Parcels: ".count))))
        let reopened = try ParcelShareCodec.decode(link: link, now: testNow)
        #expect(reopened.pickupCode == "482913")

        var bare = sample()
        bare.name = nil
        bare.pickupCode = nil
        bare.pickupPoint = nil
        bare.pickupDeadline = nil
        let short = ParcelShareCodec.text(for: bare, now: testNow, calendar: testCalendar)
        #expect(short.hasPrefix("InPost: Gotowa do odbioru\nNumer przesyłki: "))
        #expect(!short.contains("Kod odbioru"))
    }

    @Test func fileNameIsSafe() {
        #expect(ParcelShareCodec.fileName(for: sample()) == "Paczka-InPost-482913.mmparcel")
        let orlen = SharedParcel(carrier: .orlen, number: "1234567890123", sharedAt: testNow)
        let name = ParcelShareCodec.fileName(for: orlen)
        #expect(name.hasSuffix("-890123.mmparcel"))
        #expect(!name.contains(" ") && !name.contains("/"))
    }
}

@MainActor
@Suite struct ParcelSharingStoreTests {
    private func readyParcel() -> Parcel {
        var parcel = makeParcel(.inpost, "620000000000000000482913", .readyForPickup, raw: "READY_TO_PICKUP", sender: "Sklep Biegacza")
        parcel.pickupCode = "482913"
        parcel.qrCode = "P|600100200|482913"
        parcel.pickupDeadline = warsaw(2026, 12, 10, 18)
        parcel.pickupPoint = PickupPoint(name: "WAW123M", street: "Polna 5", postalCode: "00-001", city: "Warszawa",
                                         location: GeoPoint(latitude: 52.2297, longitude: 21.0122))
        return parcel
    }

    @Test func sharingOwnParcelCarriesOwnNumberAndCode() async throws {
        let provider = FakeProvider(.inpost, parcels: [readyParcel()])
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        try harness.addAccount(store, carrier: .inpost)
        _ = await store.refresh(reason: .manual)
        let id = try #require(store.parcels.first?.id)
        store.rename(id, to: "Buty dla Oli")

        let full = try #require(store.sharedParcel(id))
        #expect(full.carrier == .inpost)
        #expect(full.name == "Buty dla Oli")
        #expect(full.status == .readyForPickup)
        #expect(full.pickupCode == "482913")
        #expect(full.qrCode == "P|600100200|482913")
        #expect(full.phone == "600100200")
        #expect(full.pickupPoint?.name == "WAW123M")
        #expect(full.sharedAt == testNow)

        let bare = try #require(store.sharedParcel(id, options: ParcelShareOptions(includesPickupCode: false, includesPhone: false)))
        #expect(bare.pickupCode == nil)
        #expect(bare.qrCode == nil)
        #expect(bare.phone == nil)
        #expect(bare.pickupPoint?.name == "WAW123M")
        #expect(store.sharedParcel("nie-ma") == nil)
    }

    @Test func resolvedProblemSharesRestoredStatusInPreviewFileTextAndQR() async throws {
        var parcel = makeParcel(.ups, "1Z999AA10123456784", .exception, raw: "EXCEPTION", changed: testNow)
        parcel.statusText = "Brak dokumentu"
        parcel.events = [
            TrackingEvent(date: testNow, code: "EXCEPTION", title: "Brak dokumentu", status: .exception),
            TrackingEvent(date: testNow.addingTimeInterval(-3600), code: "TRANSIT", title: "W drodze", status: .inTransit)
        ]
        let harness = Harness(trackers: [FakeTracker(.ups, parcel: parcel)])
        let store = harness.makeStore()
        let id = try store.addManualParcel(carrier: .ups, number: parcel.trackingNumber)
        await store.refreshManualParcel(id)
        store.setProblemResolved(id, resolved: true)

        let shared = try #require(store.sharedParcel(id))
        #expect(shared.status == .inTransit)
        #expect(shared.statusText == StatusNormalizer.sourceLabel(for: .inTransit))
        let file = try ParcelShareCodec.encode(shared)
        #expect(try ParcelShareCodec.decode(file, now: testNow) == shared)
        let text = ParcelShareCodec.text(for: shared, now: testNow)
        #expect(text.contains(StatusNormalizer.label(for: .inTransit)))
        #expect(!text.contains("Brak dokumentu"))
        let link = try #require(ParcelShareCodec.link(in: text))
        #expect(link == ParcelShareCodec.link(for: shared))
        #expect(try ParcelShareCodec.decode(link: link, now: testNow) == shared)

        store.setProblemResolved(id, resolved: false)
        #expect(store.sharedParcel(id)?.status == .exception)
        #expect(store.sharedParcel(id)?.statusText == parcel.statusText)
    }

    @Test func importShowsSharersNumberOnListButNotInNumbers() async throws {
        let sender = Harness(providers: [FakeProvider(.inpost, parcels: [readyParcel()])])
        let senderStore = sender.makeStore()
        try sender.addAccount(senderStore, carrier: .inpost, phone: "600100200")
        _ = await senderStore.refresh(reason: .manual)
        let senderID = try #require(senderStore.parcels.first?.id)
        let shared = try #require(senderStore.sharedParcel(senderID))
        let link = try #require(ParcelShareCodec.link(for: shared))

        let receiver = Harness()
        let store = receiver.makeStore()
        try store.addProfile(phone: "512345678", alias: "Mój")
        let received = try ParcelShareCodec.decode(link: link, now: testNow)
        let result = store.importShared(received)
        #expect(result == .added(shared.id))
        #expect(result.parcelID == shared.id)

        // Numer nadawcy jest etykietą na liście paczek…
        let row = try #require(store.row(for: shared.id))
        #expect(row.isShared)
        #expect(row.tags.map(\.name) == [PhoneNumber.formatted("600100200")])
        #expect(row.tags.first?.id == "shared:600100200")
        #expect(row.pickupCode == "482913")
        #expect(row.status == .readyForPickup)
        // …ale nie pojawia się wśród numerów użytkownika ani w licznikach filtrów.
        #expect(store.profiles.map(\.phone) == ["512345678"])
        #expect(store.accounts.isEmpty)
        #expect(store.snapshot.profileCounts.keys.allSatisfy { !$0.hasPrefix("shared:") })
        #expect(store.manualParcel(shared.id)?.sharedFrom == SharedOrigin(phone: "600100200", sharedAt: testNow))
        #expect(store.manualParcel(shared.id)?.profileID == nil)
        #expect(store.tracked(shared.id)?.isManual == true)

        // Grupowanie po numerze: osobna sekcja „Udostępnione”, nie sekcja numeru.
        store.updateListPrefs { $0.grouping = .profile }
        #expect(store.snapshot.sections.map(\.id) == ["profile:shared"])
        #expect(store.snapshot.sections.first?.title == "Udostępnione")

        // Szczegóły mówią, od kogo jest paczka.
        let detail = try #require(store.detail(for: shared.id))
        #expect(detail.pickupCode == "482913")
        #expect(detail.tags.first?.isShared == true)
        #expect(detail.facts.contains { $0.label == "Udostępniona przez" && $0.value.hasPrefix(PhoneNumber.formatted("600100200")) })

        // Po ponownym uruchomieniu nic nie ginie.
        let restarted = receiver.makeStore()
        #expect(restarted.row(for: shared.id)?.tags.first?.id == "shared:600100200")
        #expect(restarted.tracked(shared.id)?.parcel.pickupCode == "482913")
        #expect(restarted.profiles.count == 1)
    }

    @Test func importWithoutPhoneUsesNeutralLabel() throws {
        let harness = Harness()
        let store = harness.makeStore()
        let shared = SharedParcel(carrier: .dpd, number: "0000123456789A", name: "Lampa", status: .inTransit, sharedAt: testNow)
        #expect(store.importShared(shared) == .added(shared.id))
        let row = try #require(store.row(for: shared.id))
        #expect(row.tags.map(\.name) == ["Udostępniona"])
        #expect(row.isShared)
        #expect(row.title == "Lampa")
        #expect(store.override(for: shared.id).customName == "Lampa")
    }

    @Test func importDoesNotOverrideOwnAccountParcel() async throws {
        let provider = FakeProvider(.inpost, parcels: [readyParcel()])
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        try harness.addAccount(store, carrier: .inpost, phone: "512345678")
        _ = await store.refresh(reason: .manual)
        let id = try #require(store.parcels.first?.id)

        var shared = SharedParcel(carrier: .inpost, number: "620000000000000000482913", name: "Cudza nazwa", status: .delivered,
                                  pickupCode: "000000", phone: "600100200", sharedAt: testNow)
        shared.statusText = "Odebrana"
        #expect(store.importShared(shared) == .alreadyTracked(id))
        #expect(store.tracked(id)?.parcel.status == .readyForPickup)
        #expect(store.tracked(id)?.parcel.pickupCode == "482913")
        #expect(store.row(for: id)?.isShared == false)
        #expect(store.row(for: id)?.tags.map(\.name) == ["Prywatny"])
        #expect(store.manualParcel(id) == nil)
        #expect(store.override(for: id).customName == nil)
    }

    @Test func secondShareUpdatesWithoutGoingBackwards() throws {
        let harness = Harness()
        let store = harness.makeStore()
        var first = SharedParcel(carrier: .inpost, number: "620000000000000000482913", name: "Buty", status: .readyForPickup,
                                 pickupCode: "482913", phone: "600100200", sharedAt: testNow)
        first.pickupDeadline = warsaw(2026, 12, 10, 18)
        #expect(store.importShared(first) == .added(first.id))
        store.rename(first.id, to: "Moja nazwa")

        // Ta sama paczka wysłana jeszcze raz, tym razem bez kodu i z wcześniejszym statusem.
        harness.clock.advance(3600)
        let second = SharedParcel(carrier: .inpost, number: "620000000000000000482913", name: "Inna nazwa", status: .inTransit,
                                  phone: "600100200", sharedAt: harness.clock.now)
        #expect(store.importShared(second) == .updated(first.id))
        let parcel = try #require(store.tracked(first.id)?.parcel)
        #expect(parcel.status == .readyForPickup)
        #expect(parcel.pickupCode == "482913")
        #expect(parcel.pickupDeadline == warsaw(2026, 12, 10, 18))
        #expect(store.override(for: first.id).customName == "Moja nazwa")
        #expect(store.manualParcels.count == 1)
        #expect(store.parcels.count == 1)

        // Nowszy stan od drugiej osoby przechodzi.
        let third = SharedParcel(carrier: .inpost, number: "620000000000000000482913", status: .delivered,
                                 phone: "600100200", sharedAt: harness.clock.now)
        #expect(store.importShared(third) == .updated(first.id))
        #expect(store.tracked(first.id)?.parcel.status == .delivered)
    }

    @Test func publicTrackingKeepsCodeFromShare() async throws {
        // Publiczne śledzenie po numerze nie zna kodu odbioru i bywa spóźnione.
        var late = makeParcel(.inpost, "620000000000000000482913", .inTransit, raw: "SENT_FROM_SOURCE_BRANCH")
        late.events = [TrackingEvent(date: warsaw(2026, 12, 7, 9), title: "W drodze", status: .inTransit)]
        let tracker = FakeTracker(.inpost, parcel: late)
        let harness = Harness(trackers: [tracker])
        let store = harness.makeStore()
        var shared = SharedParcel(carrier: .inpost, number: "620000000000000000482913", status: .readyForPickup,
                                  statusText: "Gotowa do odbioru", pickupCode: "482913", phone: "600100200", sharedAt: testNow)
        shared.pickupDeadline = warsaw(2026, 12, 10, 18)
        store.importShared(shared)

        _ = await store.refreshManualParcel(shared.id)
        var parcel = try #require(store.tracked(shared.id)?.parcel)
        #expect(tracker.calls == 1)
        #expect(parcel.status == .readyForPickup)
        #expect(parcel.pickupCode == "482913")
        #expect(parcel.pickupDeadline == warsaw(2026, 12, 10, 18))
        #expect(parcel.events.count == 1)

        // Gdy przewoźnik potwierdzi odbiór, kod znika razem z resztą danych odbioru.
        var done = makeParcel(.inpost, "620000000000000000482913", .delivered, raw: "DELIVERED")
        done.events = late.events + [TrackingEvent(date: warsaw(2026, 12, 8, 12), title: "Odebrana", status: .delivered)]
        tracker.set(done)
        harness.clock.advance(3 * 3600)
        _ = await store.refreshManualParcel(shared.id)
        parcel = try #require(store.tracked(shared.id)?.parcel)
        #expect(parcel.status == .delivered)
        #expect(store.row(for: shared.id)?.pickupCode == nil)
    }

    @Test func sharedParcelIsNotResharedWithSomeoneElsesNumber() throws {
        let harness = Harness()
        let store = harness.makeStore()
        try store.addProfile(phone: "512345678", alias: "Mój")
        let shared = SharedParcel(carrier: .inpost, number: "620000000000000000482913", status: .readyForPickup,
                                  pickupCode: "482913", phone: "600100200", sharedAt: testNow)
        store.importShared(shared)
        // Przekazanie dalej nie ujawnia numeru osoby, od której paczka przyszła.
        let again = try #require(store.sharedParcel(shared.id))
        #expect(again.phone == nil)
        #expect(again.pickupCode == "482913")

        // Usunięcie paczki sprząta także ślad po udostępnieniu.
        store.removeManualParcel(shared.id)
        #expect(store.manualParcel(shared.id) == nil)
        #expect(store.row(for: shared.id) == nil)
    }
}

@Suite struct SharedMergeTests {
    @Test func keepingSharedNeverRegressesAndKeepsCode() {
        var old = makeParcel(.inpost, "111222333444", .readyForPickup, raw: "READY_TO_PICKUP", changed: testNow)
        old.statusText = "Gotowa do odbioru"
        old.pickupCode = "123456"
        old.qrCode = "QR"
        old.pickupDeadline = warsaw(2026, 12, 10, 18)

        let behind = makeParcel(.inpost, "111222333444", .inTransit, raw: "SENT", changed: warsaw(2026, 12, 7, 9))
        let kept = ParcelMerger.keepingShared(behind, from: old)
        #expect(kept.status == .readyForPickup)
        #expect(kept.rawStatus == "READY_TO_PICKUP")
        #expect(kept.statusText == "Gotowa do odbioru")
        #expect(kept.statusChangedAt == testNow)
        #expect(kept.pickupCode == "123456")
        #expect(kept.qrCode == "QR")
        #expect(kept.pickupDeadline == warsaw(2026, 12, 10, 18))

        var same = makeParcel(.inpost, "111222333444", .readyForPickup, raw: "READY_TO_PICKUP")
        same.pickupCode = "654321"
        let updated = ParcelMerger.keepingShared(same, from: old)
        #expect(updated.pickupCode == "654321")
        #expect(updated.qrCode == "QR")

        let done = makeParcel(.inpost, "111222333444", .delivered, raw: "DELIVERED")
        let finished = ParcelMerger.keepingShared(done, from: old)
        #expect(finished.status == .delivered)
        #expect(finished.pickupCode == nil)
        #expect(finished.qrCode == nil)
    }
}
