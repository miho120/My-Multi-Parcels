import Foundation
import Testing
import ParcelKit
@testable import ParcelAppCore

@MainActor
@Suite struct PickupMarkTests {
    @Test func onlyIncomingParcelsAtThePickupStageCanBeMarked() {
        var item = TrackedParcel(parcel: makeParcel(.orlen, "12345678", .readyForPickup), firstSeenAt: testNow)
        #expect(item.canMarkPickedUp)
        item.parcel.direction = .outgoing
        #expect(!item.canMarkPickedUp)
        item.parcel.direction = .incoming
        item.parcel.archivedByCarrier = true
        #expect(!item.canMarkPickedUp)
        item.parcel.archivedByCarrier = false
        item.goneAt = testNow
        #expect(!item.canMarkPickedUp)
        item.goneAt = nil
        item.parcel.deliveryMethod = .locker
        for status in ParcelStatus.allCases where status != .readyForPickup {
            item.parcel.status = status
            #expect(!item.canMarkPickedUp)
        }
        item.parcel.status = .outForDelivery
        item.parcel.deliveryMethod = .door
        #expect(item.canMarkPickedUp)
    }

    @Test func markingOneParcelSilencesItsRemindersAndCanBeUndoneAfterRestart() async throws {
        var ready = makeParcel(.inpost, "12345678", .readyForPickup)
        ready.pickupDeadline = testNow.addingTimeInterval(24 * 3600)
        ready.pickupCode = "123456"
        ready.pickupPoint = PickupPoint(name: "TEST01", location: GeoPoint(latitude: 52.2, longitude: 21.1))
        ready.canOpenRemotely = true
        let other = makeParcel(.inpost, "22345678", .readyForPickup)
        let provider = FakeProvider(.inpost, parcels: [ready, other])
        let harness = Harness(providers: [provider])
        var store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .inpost)
        store.updateSettings { $0.nearPickupReminderEnabled = true }
        await store.refresh(reason: .manual)
        #expect(harness.poster.badge == 2)
        #expect(harness.poster.pending.count == 2)
        #expect(store.canOpenRemotely(ready.id))
        store.setPickedUp(ready.id, pickedUp: true)
        await store.updateRemindersAndBadge()
        #expect(harness.poster.pending.isEmpty)
        #expect(harness.poster.badge == 1)
        #expect(store.activeParcelCount(forAccount: account.id) == 1)
        #expect(!store.canOpenRemotely(ready.id))
        #expect(store.sharedParcel(ready.id) == nil)
        #expect(store.sharedParcel(other.id) != nil)
        #expect(provider.calls == 1)
        #expect(harness.poster.delivered.isEmpty)

        store = harness.makeStore()
        harness.clock.advance(30)
        store.setPickedUp(ready.id, pickedUp: true)
        let marked = try #require(store.tracked(ready.id))
        #expect(marked.parcel == ready)
        #expect(marked.markedPickedUpAt == testNow)
        #expect(marked.isPickupPending && !marked.canMarkPickedUp && !marked.isFinished)
        #expect(store.tracked(other.id)?.isPickupPending == false)
        let config = try #require(store.exportConfig())
        #expect(!String(decoding: config, as: UTF8.self).contains("markedPickedUpAt"))

        store.setPickedUp(ready.id, pickedUp: false)
        await store.updateRemindersAndBadge()
        #expect(store.tracked(ready.id)?.canMarkPickedUp == true)
        #expect(store.sharedParcel(ready.id) != nil)
        #expect(store.canOpenRemotely(ready.id))
        #expect(harness.poster.pending.count == 2)
        #expect(harness.poster.badge == 2)
        #expect(harness.makeStore().tracked(ready.id)?.markedPickedUpAt == nil)
    }

    @Test func lateOrlenUpdatesCannotRestorePickupAlertsBeforeConfirmation() async throws {
        var parcel = makeParcel(.orlen, "12345678", .readyForPickup, raw: "A")
        let provider = FakeProvider(.orlen, parcels: [parcel])
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .orlen)
        await store.refreshAccount(account.id)
        store.setPickedUp(parcel.id, pickedUp: true)
        provider.fail(CarrierError.rateLimited)
        await store.refreshAccount(account.id)
        for status in [ParcelStatus.readyForPickup, .inTransit, .readyForPickup] {
            parcel.status = status
            parcel.rawStatus = "B"
            provider.set([parcel])
            harness.clock.advance(60)
            await store.refreshAccount(account.id)
            let waiting = try #require(store.tracked(parcel.id))
            #expect(waiting.isPickupPending && !waiting.isUnread)
            #expect(waiting.parcel.status == status)
            #expect(harness.poster.delivered.isEmpty)
            #expect(harness.poster.badge == 0)
        }
        parcel.status = .delivered
        provider.set([parcel])
        harness.clock.advance(60)
        await store.refreshAccount(account.id)
        store.setPickedUp(parcel.id, pickedUp: false)
        store.setPickedUp(parcel.id, pickedUp: true)
        let confirmed = try #require(store.tracked(parcel.id))
        #expect(confirmed.parcel.status == .delivered)
        #expect(confirmed.markedPickedUpAt == nil)
        #expect(confirmed.isFinished && confirmed.isUnread)
        #expect(harness.poster.delivered.count == 1)
    }

    @Test func manualTrackingContinuesAndReportsConflictingUpdates() async throws {
        for status in [ParcelStatus.returned, .cancelled, .exception, .delivered] {
            var parcel = makeParcel(.dpd, "0000123456789U", .readyForPickup)
            let tracker = FakeTracker(.dpd, parcel: parcel)
            let harness = Harness(trackers: [tracker])
            let store = harness.makeStore()
            let id = try store.addManualParcel(carrier: .dpd, number: parcel.trackingNumber)
            await store.refreshManualParcel(id)
            store.setPickedUp(id, pickedUp: true)
            #expect(store.tracked(id)?.isPickupPending == true)
            parcel.status = status
            tracker.set(parcel)
            harness.clock.advance(20 * 60)
            let summary = await store.refresh(reason: .foreground)
            #expect(summary.notifications == 1)
            #expect(tracker.calls == 2)
            #expect(store.tracked(id)?.markedPickedUpAt == nil)
            #expect(store.tracked(id)?.parcel.status == status)
        }
    }

    @Test func aNewShipmentDoesNotInheritThePickupMark() throws {
        var parcel = makeParcel(.orlen, "12345678", .readyForPickup)
        var previous = TrackedParcel(parcel: parcel, accountIDs: ["a"], firstSeenAt: testNow)
        previous.markedPickedUpAt = testNow
        let later = testNow.addingTimeInterval(7 * 86_400)
        #expect(ParcelMerger.prune([previous], historyDays: 1, manualIDs: [], now: later) == [previous])
        parcel.shippedAt = testNow.addingTimeInterval(3 * 86_400)
        let update = AccountFetch(accountID: "a", carrier: .orlen, parcels: [parcel])
        let merged = ParcelMerger.merge(existing: [previous], accounts: [update], now: later)
        let active = try #require(merged.parcels.first)
        #expect(active.canMarkPickedUp)
        #expect(active.markedPickedUpAt == nil)
    }
}
