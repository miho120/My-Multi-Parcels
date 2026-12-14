import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

@Suite struct RecipientCacheTests {
    private func addressed() -> Parcel {
        var parcel = makeParcel(.inpost, "620000000000000000000001", .inTransit, sender: "Sklep")
        parcel.recipient = "Anna Nowak"
        parcel.recipientPhone = "600100200"
        return parcel
    }

    @Test func preservesNameOnRefreshOfSameAccountOnly() {
        let old = addressed()
        let fresh = makeParcel(.inpost, old.trackingNumber, .delivered)
        let existing = [track(old, accounts: ["a"])]
        func merged(_ account: String) -> Parcel? {
            let fetch = AccountFetch(accountID: account, carrier: .inpost, parcels: [fresh])
            return ParcelMerger.merge(existing: existing, accounts: [fetch], now: testNow).parcels.first?.parcel
        }
        #expect(merged("a")?.recipient == old.recipient)
        #expect(merged("b")?.recipient == nil)
        #expect(merged("b")?.recipientPhone == nil)
        let sent = makeSent(.inpost, old.trackingNumber, .delivered)
        #expect(ParcelMerger.carryingForward(sent, from: old).counterparty == nil)
        #expect(ParcelMerger.richer(sent, old).recipient == old.recipient)
    }

    @Test func removingOneSourceRequiresANameFromTheRemainingAccount() {
        let parcel = addressed()
        var tracked = track(parcel, accounts: ["a", "b"])
        tracked.detachAccount("a")
        #expect(tracked.accountIDs == ["b"])
        #expect(tracked.parcel.recipient == nil)
        let fetch = AccountFetch(accountID: "b", carrier: .inpost, parcels: [parcel])
        let restored = ParcelMerger.merge(existing: [tracked], accounts: [fetch], now: testNow)
        #expect(restored.parcels.first?.parcel.recipient == parcel.recipient)
    }

    @Test @MainActor func recipientStaysLocalAndIsRemovedWhenAccountIsDisconnected() async throws {
        let parcel = addressed()
        let harness = Harness(providers: [FakeProvider(.inpost, parcels: [parcel])])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .inpost)
        await store.refresh(reason: .manual)
        #expect(harness.makeStore().tracked(parcel.id)?.parcel.recipient == "Anna Nowak")
        let share = try #require(store.sharedParcel(parcel.id))
        let sharedFile = try ParcelShareCodec.encode(share)
        let config = try #require(store.exportConfig())
        #expect(!String(decoding: sharedFile, as: UTF8.self).contains("Anna Nowak"))
        #expect(!String(decoding: config, as: UTF8.self).contains("Anna Nowak"))
        #expect(!store.log.contains { $0.message.contains("Anna Nowak") || $0.title.contains("Anna Nowak") })

        _ = try store.addManualParcel(carrier: parcel.carrier, number: parcel.trackingNumber)
        let late = await store.deps.engine.fetch(account)
        store.removeAccount(account.id)
        _ = await store.apply(RefreshReport(accounts: [late], manual: [], startedAt: testNow, finishedAt: testNow))
        let retained = try #require(harness.makeStore().tracked(parcel.id))
        #expect(retained.isManual && retained.accountIDs.isEmpty)
        #expect(retained.parcel.recipient == nil)
        #expect(retained.parcel.recipientPhone == nil)
    }
}
