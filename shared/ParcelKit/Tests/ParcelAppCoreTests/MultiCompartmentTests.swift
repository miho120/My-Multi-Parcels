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
        let change = ParcelChange(kind: .statusChanged(from: .inTransit, rawFrom: nil),
                                  parcel: record.parcel, accountIDs: record.accountIDs)
        let resolver = ProfileResolver(profiles: [], accounts: [], manual: [])
        var settings = AppSettings()
        settings.pickupReminderEnabled = true
        let notices = NotificationPlanner.notifications(for: [change], overrides: [:], resolver: resolver,
            tracked: [record.id: record], settings: settings, now: testNow)
        let reminders = NotificationPlanner.pickupReminders(parcels: [record], overrides: [:], resolver: resolver,
                                                            settings: settings, now: testNow)
        #expect(notices.count == 1 && reminders.count == 1)
        for notice in notices + reminders {
            #expect(notice.body.contains("Multiskrytka · 2 paczki"))
            #expect(!notice.body.contains("123456"))
        }
    }
}
