import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

/// Allegro zwraca paczki przewoźników — konto przewoźnika ma pierwszeństwo, Allegro tylko dopowiada.
@Suite struct MarketplaceMergeTests {
    private func allegroParcel(_ carrier: Carrier, _ number: String, _ status: ParcelStatus, raw: String,
                               title: String? = "Lampka biurkowa", seller: String? = "dom_i_ogrod") -> Parcel {
        var parcel = makeParcel(carrier, number, status, raw: raw, sender: seller)
        parcel.carrierTitle = title
        return parcel
    }

    private func order(_ id: String, _ status: ParcelStatus = .created) -> Parcel {
        var parcel = allegroParcel(.allegro, id, status, raw: "IN_PREPARATION")
        parcel.id = "allegro:order-\(Parcel.normalizeNumber(id))"
        return parcel
    }

    @Test func glsKeepsStatusesSeenBetweenOrderAndDeliveryWithoutInferringDispatch() throws {
        let ordered = TrackingEvent(date: testNow.addingTimeInterval(-3600), code: "ORDERED",
                                    title: "Zamówienie złożone", status: .created)
        let moving = TrackingEvent(date: testNow.addingTimeInterval(-1800), code: "IN_TRANSIT",
                                   title: "W drodze", status: .inTransit)
        let delivered = TrackingEvent(date: testNow, code: "DELIVERED", title: "Doręczona", status: .delivered)
        var old = allegroParcel(.gls, "123", .inTransit, raw: "IN_TRANSIT")
        old.events = [moving, ordered]
        var fresh = allegroParcel(.gls, "123", .delivered, raw: "DELIVERED")
        fresh.events = [delivered, ordered]
        let account = AccountFetch(accountID: "allegro-1", carrier: .allegro, parcels: [fresh])
        let result = ParcelMerger.merge(existing: [track(old, accounts: ["allegro-1"])], accounts: [account], now: testNow)
        let tracked = try #require(result.parcels.first)
        #expect(tracked.parcel.events == [delivered, moving, ordered])
        #expect(tracked.parcel.shippedAt == nil)
    }

    @Test func carrierAccountWinsAndGetsTheItemName() {
        let inpost = AccountFetch(accountID: "inpost-1", carrier: .inpost,
                                  parcels: [makeParcel(.inpost, "620000000000000000000011", .readyForPickup, raw: "READY_TO_PICKUP")])
        let allegro = AccountFetch(accountID: "allegro-1", carrier: .allegro,
                                   parcels: [allegroParcel(.inpost, "620000000000000000000011", .inTransit, raw: "IN_TRANSIT")])
        // Kolejność kont nie ma znaczenia: serwis zakupowy zawsze jest scalany po przewoźnikach.
        for accounts in [[inpost, allegro], [allegro, inpost]] {
            let result = ParcelMerger.merge(existing: [], accounts: accounts, now: testNow)
            #expect(result.parcels.count == 1)
            let tracked = result.parcels[0]
            #expect(tracked.accountIDs == ["inpost-1"])
            #expect(tracked.parcel.status == .readyForPickup)
            #expect(tracked.parcel.rawStatus == "READY_TO_PICKUP")
            #expect(tracked.parcel.carrierTitle == "Lampka biurkowa")
            #expect(tracked.parcel.sender == "dom_i_ogrod")
            #expect(result.changes.count == 1)
        }
    }

    @Test func noStatusFlappingBetweenSources() {
        let inpost = AccountFetch(accountID: "inpost-1", carrier: .inpost,
                                  parcels: [makeParcel(.inpost, "620000000000000000000011", .readyForPickup, raw: "READY_TO_PICKUP",
                                                       sender: "Sklep sp. z o.o.")])
        let allegro = AccountFetch(accountID: "allegro-1", carrier: .allegro,
                                   parcels: [allegroParcel(.inpost, "620000000000000000000011", .readyForPickup, raw: "AVAILABLE_FOR_PICKUP")])
        let first = ParcelMerger.merge(existing: [], accounts: [inpost, allegro], now: testNow)
        // Kolejne przebiegi — także takie, w których odpowiada tylko jedno ze źródeł — nie zgłaszają zmian.
        let both = ParcelMerger.merge(existing: first.parcels, accounts: [inpost, allegro], now: testNow.addingTimeInterval(900))
        #expect(both.changes.isEmpty)
        let onlyAllegro = ParcelMerger.merge(existing: both.parcels, accounts: [allegro], now: testNow.addingTimeInterval(1800))
        #expect(onlyAllegro.changes.isEmpty)
        #expect(onlyAllegro.parcels[0].parcel.rawStatus == "READY_TO_PICKUP")
        #expect(onlyAllegro.parcels[0].parcel.sender == "Sklep sp. z o.o.")
        #expect(onlyAllegro.parcels[0].accountIDs == ["inpost-1"])
    }

    @Test func parcelWithoutCarrierAccountComesFromAllegro() {
        let allegro = AccountFetch(accountID: "allegro-1", carrier: .allegro,
                                   parcels: [allegroParcel(.ups, "1Z999AA10123456784", .inTransit, raw: "IN_TRANSIT")])
        let result = ParcelMerger.merge(existing: [], accounts: [allegro], now: testNow)
        #expect(result.parcels.map(\.id) == ["ups:1Z999AA10123456784"])
        #expect(result.parcels[0].accountIDs == ["allegro-1"])
        #expect(result.changes.map(\.kind) == [.added])

        var moved = allegroParcel(.ups, "1Z999AA10123456784", .delivered, raw: "DELIVERED")
        moved.statusChangedAt = testNow
        let next = ParcelMerger.merge(existing: result.parcels,
                                      accounts: [AccountFetch(accountID: "allegro-1", carrier: .allegro, parcels: [moved])],
                                      now: testNow.addingTimeInterval(900))
        #expect(next.changes.map(\.kind) == [.statusChanged(from: .inTransit, rawFrom: "IN_TRANSIT")])
    }

    @Test func orderIsReplacedByItsShipment() {
        let before = ParcelMerger.merge(existing: [], accounts: [
            AccountFetch(accountID: "allegro-1", carrier: .allegro, parcels: [order("aaaa-1111")], isBaseline: true),
        ], now: testNow)
        #expect(before.parcels.map(\.id) == ["allegro:order-AAAA1111"])

        let shipped = AccountFetch(accountID: "allegro-1", carrier: .allegro,
                                   parcels: [allegroParcel(.dpd, "0000123456789A", .inTransit, raw: "SENT")])
        let after = ParcelMerger.merge(existing: before.parcels, accounts: [shipped], now: testNow.addingTimeInterval(900))
        #expect(after.parcels.map(\.id) == ["dpd:0000123456789A"])
        #expect(after.changes.map(\.kind) == [.added])
    }

    @Test func carrierTakesOverUnderItsOwnIdentifier() {
        // Allegro zna paczkę pod numerem „AD…”, DPD pokazuje ten numer, ale identyfikuje ją własnym listem.
        let allegroOnly = ParcelMerger.merge(existing: [], accounts: [
            AccountFetch(accountID: "allegro-1", carrier: .allegro,
                         parcels: [allegroParcel(.allegro, "AD00ZX9KQ1", .inTransit, raw: "IN_TRANSIT")]),
        ], now: testNow)
        #expect(allegroOnly.parcels.map(\.id) == ["allegro:AD00ZX9KQ1"])

        var dpdParcel = makeParcel(.dpd, "AD00ZX9KQ1", .outForDelivery, raw: "HANDED_OVER_FOR_DELIVERY")
        dpdParcel.id = Parcel.makeID(carrier: .dpd, number: "0000123456789A")
        let accounts = [
            AccountFetch(accountID: "allegro-1", carrier: .allegro,
                         parcels: [allegroParcel(.allegro, "AD00ZX9KQ1", .inTransit, raw: "IN_TRANSIT")]),
            AccountFetch(accountID: "dpd-1", carrier: .dpd, parcels: [dpdParcel]),
        ]
        let result = ParcelMerger.merge(existing: allegroOnly.parcels, accounts: accounts, now: testNow.addingTimeInterval(900))
        #expect(result.parcels.map(\.id) == ["dpd:0000123456789A"])
        #expect(result.parcels[0].accountIDs == ["dpd-1"])
        #expect(result.parcels[0].parcel.carrierTitle == "Lampka biurkowa")
        #expect(result.changes.map(\.parcelID) == ["dpd:0000123456789A"])
    }

    @Test func manualParcelIsNotDuplicated() {
        let existing = [track(makeParcel(.fedex, "123456789012", .inTransit), manual: true)]
        let allegro = AccountFetch(accountID: "allegro-1", carrier: .allegro,
                                   parcels: [allegroParcel(.allegro, "123456789012", .inTransit, raw: "IN_TRANSIT")])
        let result = ParcelMerger.merge(existing: existing, accounts: [allegro], now: testNow)
        #expect(result.parcels.map(\.id) == ["fedex:123456789012"])
        #expect(result.parcels[0].parcel.carrierTitle == "Lampka biurkowa")
        #expect(result.changes.isEmpty)
    }

    @Test func finishedOrderLeavingTheListStaysInHistory() {
        var delivered = allegroParcel(.ups, "1Z999AA10123456784", .delivered, raw: "DELIVERED")
        delivered.deliveredAt = testNow
        let existing = [track(delivered, accounts: ["allegro-1"]), track(order("bbbb-2222"), accounts: ["allegro-1"])]
        let empty = AccountFetch(accountID: "allegro-1", carrier: .allegro, parcels: [])
        let later = testNow.addingTimeInterval(3600)
        let result = ParcelMerger.merge(existing: existing, accounts: [empty], now: later)
        // Doręczona zostaje w historii; zamówienie w toku, którego Allegro już nie pokazuje, znika od razu.
        #expect(result.parcels.map(\.id) == ["ups:1Z999AA10123456784"])
        #expect(result.parcels[0].goneAt == later)
        #expect(result.parcels[0].accountIDs.isEmpty)
        #expect(result.changes.isEmpty)
    }

    @Test func failedAllegroFetchChangesNothing() {
        let existing = [track(order("cccc-3333"), accounts: ["allegro-1"])]
        let failed = AccountFetch(accountID: "allegro-1", carrier: .allegro, parcels: nil)
        let result = ParcelMerger.merge(existing: existing, accounts: [failed], now: testNow)
        #expect(result.parcels == existing)
    }

    @Test func shortNumbersNeverMatch() {
        #expect(ParcelMerger.numbers(of: makeParcel(.other, "12-34", .unknown)).isEmpty)
        var dpd = makeParcel(.dpd, "AD00ZX9KQ1", .inTransit)
        dpd.id = Parcel.makeID(carrier: .dpd, number: "0000123456789A")
        #expect(ParcelMerger.numbers(of: dpd) == ["AD00ZX9KQ1", "0000123456789A"])
    }
}
