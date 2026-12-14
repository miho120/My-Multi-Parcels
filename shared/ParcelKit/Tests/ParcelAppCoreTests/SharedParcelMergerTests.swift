import Foundation
import Testing
import ParcelKit
@testable import ParcelAppCore

@Suite struct SharedParcelMergerTests {
    private var receiver: Parcel {
        var parcel = makeParcel(.inpost, "123", .readyForPickup)
        parcel.pickupCode = "123456"
        parcel.qrCode = "receive"
        parcel.canOpenRemotely = true
        parcel.pickupDeadline = testNow.addingTimeInterval(3600)
        return parcel
    }

    private var sender: Parcel {
        var parcel = makeSent(.inpost, "123", .readyForPickup)
        parcel.pickupCode = "654321"
        parcel.qrCode = "send"
        parcel.events = [TrackingEvent(title: "Update")]
        return parcel
    }

    private func merge(_ records: [TrackedParcel], _ results: [AccountFetch]) -> MergeResult {
        ParcelMerger.merge(existing: records, accounts: results, now: testNow)
    }

    @Test func senderCannotSupplyPickupCodesEvenWithMoreEvents() throws {
        let a = AccountFetch(accountID: "a", carrier: .inpost, parcels: [receiver])
        let b = AccountFetch(accountID: "b", carrier: .inpost, parcels: [sender])
        for fetches in [[a, b], [b, a]] {
            let result = merge([], fetches)
            let first = try #require(result.parcels.first)
            #expect(first.parcel.pickupCode == receiver.pickupCode)
            #expect(first.parcel.qrCode == receiver.qrCode)
            #expect(result.changes.first?.parcel == first.parcel)
            #expect(result.changes.first?.accountIDs == ["a", "b"])
            let restored = try JSONDecoder().decode(TrackedParcel.self, from: JSONEncoder().encode(first))
            #expect(restored.isOutgoing(for: "b"))
            #expect(!restored.isOutgoing(for: "a"))
            for updates in [[b], [AccountFetch(accountID: "a", carrier: .inpost, parcels: nil), b]] {
                let updated = try #require(merge([restored], updates).parcels.first)
                #expect(!updated.parcel.isOutgoing)
                #expect(updated.parcel.pickupCode == receiver.pickupCode)
                #expect(updated.parcel.qrCode == receiver.qrCode)
            }
            var withoutCode = receiver
            withoutCode.pickupCode = nil
            withoutCode.qrCode = nil
            let nextA = AccountFetch(accountID: "a", carrier: .inpost, parcels: [withoutCode], incomingIsPartial: true)
            for updates in [[b, nextA], [nextA, b]] {
                let updated = try #require(merge([restored], updates).parcels.first)
                #expect(updated.parcel.pickupCode == nil)
                #expect(updated.parcel.qrCode == nil)
            }
        }
    }

    @Test func countOnlyFullListsForThatAccountAndRemoveReceiverDataWhenDetached() throws {
        var records = merge([], [
            AccountFetch(accountID: "a", carrier: .inpost, parcels: [receiver]),
            AccountFetch(accountID: "b", carrier: .inpost, parcels: [sender])
        ]).parcels
        for _ in 0..<2 {
            records = merge(records, [
                AccountFetch(accountID: "a", carrier: .inpost, parcels: [], incomingIsPartial: true),
                AccountFetch(accountID: "b", carrier: .inpost, parcels: [], sentIsPartial: true)
            ]).parcels
            records = merge(records, [AccountFetch(accountID: "b", carrier: .inpost, parcels: [], includesSent: false)]).parcels
        }
        var onlyReceiver = try #require(records.first)
        #expect(onlyReceiver.misses.isEmpty)
        #expect(onlyReceiver.accountIDs == ["a", "b"])
        onlyReceiver.detachAccount("b")
        #expect(!onlyReceiver.parcel.isOutgoing)
        #expect(onlyReceiver.parcel.pickupCode == receiver.pickupCode)
        for _ in 0..<2 {
            records = merge(records, [AccountFetch(accountID: "a", carrier: .inpost, parcels: [], sentIsPartial: true)]).parcels
        }
        let remaining = try #require(records.first)
        #expect(remaining.accountIDs == ["b"])
        #expect(remaining.parcel.isOutgoing)
        #expect(remaining.parcel.pickupCode == nil)
        #expect(remaining.parcel.qrCode == nil)
        #expect(remaining.parcel.canOpenRemotely == nil)
        #expect(remaining.parcel.pickupDeadline == nil)
        let refreshed = merge(records, [AccountFetch(accountID: "b", carrier: .inpost, parcels: [sender])])
        #expect(refreshed.parcels.first?.parcel.pickupCode == sender.pickupCode)
    }

    @Test func legacySharedRecordWaitsForEvidenceOfEachRole() throws {
        let legacy = track(receiver, accounts: ["a", "b"])
        let data = try JSONEncoder().encode(legacy)
        #expect(!String(decoding: data, as: UTF8.self).contains("accountRoles"))
        var records = try [JSONDecoder().decode(TrackedParcel.self, from: data)]
        for _ in 0..<2 {
            records = merge(records, [AccountFetch(accountID: "b", carrier: .inpost, parcels: [], sentIsPartial: true)]).parcels
        }
        #expect(records.first?.accountIDs == ["a", "b"])
        let update = AccountFetch(accountID: "b", carrier: .inpost, parcels: [sender], incomingIsPartial: true)
        var record = try #require(merge(records, [update]).parcels.first)
        #expect(record.parcel.pickupCode == receiver.pickupCode)
        record.detachAccount("a")
        #expect(record.parcel.isOutgoing)
        #expect(record.parcel.pickupCode == nil)
    }

    @Test func bothDirectionsOnOneAccountRemainLinkedOnPartialResponses() throws {
        let both = AccountFetch(accountID: "x", carrier: .inpost, parcels: [sender, receiver])
        var records = merge([], [both]).parcels
        let sentUpdate = AccountFetch(accountID: "x", carrier: .inpost, parcels: [sender], incomingIsPartial: true)
        records = merge(records, [sentUpdate]).parcels
        for _ in 0..<2 {
            records = merge(records, [AccountFetch(accountID: "x", carrier: .inpost, parcels: [], sentIsPartial: true)]).parcels
        }
        let record = try #require(records.first)
        #expect(record.accountIDs == ["x"])
        #expect(record.parcel.pickupCode == receiver.pickupCode)
        #expect(!record.parcel.isOutgoing)
    }
}
