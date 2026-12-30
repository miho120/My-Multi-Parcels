import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

@Suite struct MultiCompartmentTests {
    private func ready(_ name: String, account: String = "one", point: String = "WAW123M") -> TrackedParcel {
        var parcel = makeParcel(.inpost, name, .readyForPickup, sender: name)
        parcel.deliveryMethod = .locker
        parcel.pickupPoint = PickupPoint(name: point)
        parcel.pickupCode = "123456"
        parcel.pickupDeadline = testNow.addingTimeInterval(48 * 3600)
        if name != "Beta" {
            parcel.multiCompartment = MultiCompartment(shipmentNumber: name, shipmentNumbers: ["Alpha", "Gamma"])
        }
        return track(parcel, accounts: [account])
    }

    private func rows(_ parcels: [TrackedParcel], query: String = "") -> [ParcelRowModel] {
        var input = ListInput(parcels: parcels, searchText: query, now: testNow)
        input.prefs.sort = .name
        return ListOrganizer.organize(input).rows
    }

    @Test func joinsOnlyConfirmedMembersWithinVisibleRows() throws {
        let parcels = [ready("Gamma"), ready("Beta"), ready("Alpha")]
        let result = rows(parcels)
        #expect(result.map(\.title) == ["Alpha", "Gamma", "Beta"])
        #expect(result.map(\.startsCompartment) == [true, false, false])
        #expect(result.map(\.endsCompartment) == [false, true, false])
        #expect(result.map(\.compartmentCount) == [2, 2, nil])
        let filtered = rows(parcels, query: "Gamma")
        #expect(filtered.count == 1)
        let row = try #require(filtered.first)
        #expect(row.compartmentCount == 2 && row.startsCompartment && row.endsCompartment)
        #expect(CarPlayModel.row(row).detail.contains("Multiskrytka · 2 paczki"))
    }

    @Test func oneSidedMembershipGroupsTheExactPairAfterIncrementalRefresh() throws {
        var first = ready("Alpha")
        first.parcel.multiCompartment = nil
        var second = ready("Gamma", point: "waw123m")
        second.parcel.pickupCode = "654321"
        // Druga paczka przychodzi osobno. Trzecia ma ten sam termin, automat i kod co pierwsza.
        let delta = AccountFetch(accountID: "one", carrier: .inpost, parcels: [second.parcel], incomingIsPartial: true)
        let merged = ParcelMerger.merge(existing: [first, ready("Beta")], accounts: [delta], now: testNow)
        let cached = try AppJSON.decode([TrackedParcel].self, from: AppJSON.encode(merged.parcels))
        for input in [cached, Array(cached.reversed())] {
            let result = rows(input)
            #expect(result.map(\.title) == ["Alpha", "Gamma", "Beta"])
            #expect(result.map(\.compartmentCount) == [2, 2, nil])
            #expect(result.map(\.startsCompartment) == [true, false, false])
            #expect(result.map(\.endsCompartment) == [false, true, false])
            #expect(result.map(\.pickupCode) == ["123456", "654321", "123456"])
            let filtered = try #require(rows(input, query: "Alpha").first)
            #expect(filtered.compartmentCount == 2 && filtered.startsCompartment && filtered.endsCompartment)
        }
        // Po wycofaniu oznaczenia przez przewoźnika kopia na pierwszej paczce nie może odtworzyć grupy.
        second.parcel.multiCompartment = nil
        let update = AccountFetch(accountID: "one", carrier: .inpost, parcels: [second.parcel], incomingIsPartial: true)
        let cleared = ParcelMerger.merge(existing: cached, accounts: [update], now: testNow)
        #expect(rows(cleared.parcels).allSatisfy { $0.compartmentCount == nil })
    }

    @Test func oneSidedMembershipRequiresTheRightLockerAndReceivingAccounts() {
        var collected = ready("Alpha")
        collected.markedPickedUpAt = testNow
        var staffed = ready("Alpha")
        staffed.parcel.deliveryMethod = .pickupPoint
        for var other in [ready("Beta"), ready("Alpha", account: "two"), ready("Alpha", point: "WAW555M"),
                          collected, staffed] {
            other.parcel.multiCompartment = nil
            let result = rows([other, ready("Gamma")])
            #expect(result.filter { $0.compartmentCount != nil }.map(\.title) == ["Gamma"])
        }
    }

    @Test func conflictingReportsDoNotAssignOneParcelToTwoLockers() {
        var first = ready("Alpha")
        first.parcel.multiCompartment = MultiCompartment(shipmentNumber: "Alpha", shipmentNumbers: ["Beta"])
        var third = ready("Gamma")
        third.parcel.multiCompartment = MultiCompartment(shipmentNumber: "Gamma", shipmentNumbers: ["Beta"])
        let result = rows([first, ready("Beta"), third])
        #expect(result.map(\.title) == ["Alpha", "Beta", "Gamma"])
        #expect(result.map(\.compartmentCount) == [2, nil, 2])
    }

    @Test func completeLargerSetRequiresMatchingNumbers() {
        var alpha = ready("Alpha")
        alpha.parcel.multiCompartment = nil
        var gamma = ready("Gamma")
        gamma.parcel.multiCompartment = MultiCompartment(shipmentNumber: "Gamma", shipmentNumbers: ["Alpha", "Beta"])
        let group = rows([alpha, ready("Beta"), gamma])
        #expect(group.map(\.compartmentCount) == [3, 3, 3])
        #expect(group.map(\.startsCompartment) == [true, false, false])
        #expect(group.map(\.endsCompartment) == [false, false, true])
        gamma.parcel.multiCompartment = MultiCompartment(shipmentNumber: "Gamma", shipmentNumbers: ["Alpha", "Delta"])
        #expect(rows([alpha, ready("Beta"), gamma]).map(\.compartmentCount) == [nil, nil, 3])
    }

    @Test @MainActor func detailsAndCarPlayUseTheSameGroupOutsideTheCurrentFilter() throws {
        let store = AppStore.demo(multiCompartment: true)
        let first = try #require(store.parcels.first { $0.parcel.multiCompartment == nil })
        let second = try #require(store.parcels.first { $0.id != first.id })
        #expect(first.parcel.pickupCode != second.parcel.pickupCode)
        store.setSearchText(second.parcel.trackingNumber)
        #expect(store.snapshot.rows.map(\.id) == [second.id])
        for record in [first, second] {
            #expect(store.row(for: record.id)?.compartmentCount == 2)
            let detail = try #require(store.detail(for: record.id))
            #expect(detail.compartmentCount == 2)
            #expect(detail.pickupCode == record.parcel.pickupCode)
            let car = try #require(store.carPlayDetail(for: record.id, isLocked: false))
            #expect(car.openConfirmation.contains(Phrases.multiCompartment(2)))
        }
        #expect(store.tracked(first.id)?.parcel.multiCompartment == nil)
    }

    @Test func separatesAccountsLocationsAndCollectedParcels() {
        for other in [ready("Gamma", account: "two"), ready("Gamma", point: "WAW555M")] {
            let result = rows([ready("Alpha"), other, ready("Beta")])
            #expect(result.map(\.title) == ["Alpha", "Beta", "Gamma"])
        }
        var marked = ready("Alpha")
        marked.markedPickedUpAt = testNow
        #expect(marked.activeMultiCompartment == nil)
        var detached = ready("Gamma")
        detached.detachAccount("one")
        #expect(detached.parcel.multiCompartment == nil)
    }

    @Test func detailsAndNotificationsShowCountWithoutDisclosingCodes() throws {
        let record = ready("Alpha")
        let model = DetailBuilder.make(tracked: record, override: nil, profiles: [], settings: AppSettings(),
                                       canAutoTrack: true, now: testNow, calendar: testCalendar)
        #expect(model.compartmentCount == 2)
        let car = CarPlayModel.detail(model, showsCodes: false, isLocked: false)
        #expect(car.openConfirmation.contains("Multiskrytka · 2 paczki"))
        #expect(!car.facts.contains { $0.value.contains("123456") })
        var unmarked = record
        unmarked.parcel.multiCompartment = nil
        let peer = ready("Gamma")
        let change = ParcelChange(kind: .statusChanged(from: .inTransit, rawFrom: nil),
                                  parcel: unmarked.parcel, accountIDs: unmarked.accountIDs)
        let resolver = ProfileResolver(profiles: [], accounts: [], manual: [])
        var settings = AppSettings()
        settings.pickupReminderEnabled = true
        let notices = NotificationPlanner.notifications(for: [change], overrides: [:], resolver: resolver,
            tracked: [unmarked.id: unmarked, peer.id: peer], settings: settings, now: testNow)
        let reminders = NotificationPlanner.pickupReminders(parcels: [unmarked, peer], overrides: [:], resolver: resolver,
                                                            settings: settings, now: testNow)
        #expect(notices.count == 1 && reminders.count == 2)
        for notice in notices + reminders {
            #expect(notice.body.contains("Multiskrytka · 2 paczki"))
            #expect(!notice.body.contains("123456"))
        }
    }
}
