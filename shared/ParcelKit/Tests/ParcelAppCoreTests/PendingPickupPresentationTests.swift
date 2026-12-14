import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

@Suite struct PendingPickupPresentationTests {
    private func markedLocker() -> TrackedParcel {
        var parcel = makeParcel(.orlen, "111", .readyForPickup, sender: "Sklep")
        parcel.deliveryMethod = .locker
        parcel.pickupPoint = PickupPoint(name: "WAW01", location: GeoPoint(latitude: 52.2, longitude: 21.0))
        parcel.pickupDeadline = testNow.addingTimeInterval(1200)
        parcel.pickupCode = "123456"
        parcel.qrCode = "QR"
        parcel.events = [TrackingEvent(date: testNow, title: "Gotowa do odbioru", status: .readyForPickup)]
        var record = track(parcel, accounts: ["a1"])
        record.markedPickedUpAt = testNow
        return record
    }

    private func detail(_ record: TrackedParcel) -> ParcelDetailModel {
        DetailBuilder.make(tracked: record, override: nil, profiles: [], settings: AppSettings(),
                           canAutoTrack: true, now: testNow, calendar: testCalendar)
    }

    @Test func pendingIsDiscoverableWithoutCountingAsWaiting() {
        let marked = markedLocker()
        let waiting = track(makeParcel(.orlen, "222", .readyForPickup))
        var input = ListInput(parcels: [marked, waiting], now: testNow, calendar: testCalendar)
        input.settings.keepDeliveredMinutes = 0
        for grouping in [GroupKey.status, .date] {
            input.prefs.grouping = grouping
            let list = ListOrganizer.organize(input)
            #expect(list.sections.map(\.title) == ["Do odbioru", "Czeka na potwierdzenie"])
            #expect(list.rows.map(\.id) == [waiting.id, marked.id])
            #expect(list.toPickupCount == 1)
            #expect(list.scopeCounts[.finished] == 1)
            #expect(ListOrganizer.badgeCount(input) == 1)
        }
        input.prefs.scope = .toPickup
        #expect(ListOrganizer.organize(input).rows.map(\.id) == [waiting.id])
        input.prefs.scope = .finished
        #expect(ListOrganizer.organize(input).rows.map(\.id) == [marked.id])
        input.prefs.scope = .all
        input.searchText = "potwierdzenie"
        #expect(ListOrganizer.organize(input).rows.map(\.id) == [marked.id])
    }

    @Test func pickupActionsAndDeadlineStayHiddenUntilUndo() throws {
        var marked = markedLocker()
        let input = ListInput(parcels: [marked], now: testNow, calendar: testCalendar)
        let row = try #require(ListOrganizer.organize(input).rows.first)
        #expect(row.isPickupPending && !row.canMarkPickedUp)
        #expect(row.status == .readyForPickup)
        #expect(row.statusText == "Odebrano · czeka na potwierdzenie")
        #expect(!row.isUrgent && row.pickupCode == nil && row.timeText == nil)
        #expect(row.pickupPointName == nil && row.countdown == nil)
        let pending = detail(marked)
        #expect(pending.statusText == row.statusText)
        #expect(pending.isPickupPending && !pending.canMarkPickedUp)
        #expect(!pending.canOpenRemotely && !pending.orlenLocker)
        #expect(pending.summary == nil && pending.deadlineText == nil && pending.countdown == nil)
        #expect(pending.pickupCode == nil && pending.qrPayload == nil && pending.pickupPoint == nil)
        #expect(pending.timeline.first?.status == .readyForPickup)
        #expect(!CarPlayModel.detail(pending, showsCodes: true, isLocked: false).canNavigate)

        marked.markedPickedUpAt = nil
        let restored = detail(marked)
        #expect(!restored.isPickupPending && restored.canMarkPickedUp)
        #expect(restored.isUrgent && restored.countdown != nil)
        #expect(restored.pickupCode == "123456" && restored.qrPayload == "QR")
    }

    @Test func orlenHandoffOnlyForAnIncomingParcelAtAnActiveLocker() {
        var record = markedLocker()
        #expect(!detail(record).orlenLocker)
        record.markedPickedUpAt = nil
        #expect(detail(record).orlenLocker)
        #expect(!detail(record).canOpenRemotely)
        #expect(RemoteOpenPolicy.target(of: record) == nil)
        record.parcel.canOpenRemotely = false
        #expect(!record.canUseOrlenApp)
        record.parcel.canOpenRemotely = nil
        record.parcel.deliveryMethod = .pickupPoint
        #expect(!record.canUseOrlenApp)
        record.parcel.deliveryMethod = .locker
        record.parcel.direction = .outgoing
        #expect(!record.canUseOrlenApp)
        record.parcel.direction = .incoming
        record.parcel.archivedByCarrier = true
        #expect(!record.canUseOrlenApp)
        record.parcel.archivedByCarrier = false
        record.parcel.status = .delivered
        #expect(!record.canUseOrlenApp)
        record.parcel.status = .readyForPickup
        record.parcel.carrier = .inpost
        #expect(!record.canUseOrlenApp)
    }

    @Test func noStaleAttentionOnCarPlayOrWidget() {
        let marked = markedLocker()
        var door = track(makeParcel(.dpd, "222", .outForDelivery))
        door.parcel.deliveryMethod = .door
        door.parcel.etaFrom = testNow.addingTimeInterval(600)
        door.markedPickedUpAt = testNow
        let input = ListInput(parcels: [marked, door], now: testNow, calendar: testCalendar)
        let list = ListOrganizer.organize(input)
        #expect(list.rows.count == 2)
        #expect(list.rows.allSatisfy { $0.etaLabel == nil && $0.eta == nil })
        #expect(list.scopeCounts[.onTheWay] == 0)
        #expect(ListOrganizer.badgeCount(input) == 0)
        #expect(CarPlayModel.content(sections: list.sections, hasNumbers: true).rowCount == 0)
        #expect(WidgetData.make(from: input).parcels.isEmpty)
        let widget = WidgetContent.make(data: WidgetData(parcels: input.parcels), now: testNow, calendar: testCalendar)
        #expect(widget.rows.isEmpty && widget.primaryCount == 0)
    }
}
