import Foundation
import Testing
import ParcelKit
@testable import ParcelAppCore

@MainActor
@Suite struct ProblemResolutionTests {
    @Test func resolutionUsesTheLatestActiveStageEvenOnExistingUPSPackages() throws {
        var parcel = makeParcel(.ups, "100", .exception, raw: "X")
        parcel.statusText = "Przesyłka przeszła odprawę celną"
        parcel.events = [
            TrackingEvent(date: testNow, title: "Twoja paczka jest w drodze."),
            TrackingEvent(title: "Kontrola", status: .exception),
            TrackingEvent(title: "Próba doręczenia", status: .outForDelivery),
        ]
        var record = track(parcel, manual: true)
        record.resolvedProblemAt = testNow
        let input = ListInput(parcels: [record], now: testNow, calendar: testCalendar)
        let list = ListOrganizer.organize(input)
        let row = try #require(list.rows.first)
        #expect(row.status == .inTransit && row.statusText == "W drodze" && row.stage == 1)
        #expect(list.sections.first?.title == "W drodze")
        #expect(record.displayParcel.rawStatus == nil && record.displayParcel.statusText == nil)
        #expect(record.parcel == parcel && record.displayParcel.events == parcel.events)
        #expect(CarPlayModel.row(row).status == .inTransit)
        let widget = WidgetContent.make(data: WidgetData.make(from: input), now: testNow, calendar: testCalendar)
        #expect(widget.rows.first?.status == .inTransit)
        // Po kolejnym odczycie przewoźnik przysyła wyłącznie wyjątek.
        record.parcel.events = [TrackingEvent(title: "Kontrola", status: .exception)]
        record.reconcileLocalMarks(previous: parcel)
        #expect(record.displayParcel.status == .inTransit)
        record.resolvedProblemAt = nil
        #expect(record.displayParcel.status == .exception)
    }

    @Test func aProblemAloneIsNotEvidenceThatTheParcelShipped() {
        var parcel = makeParcel(.dpd, "123", .exception)
        parcel.events = [TrackingEvent(date: testNow, title: "Błąd", status: .exception)]
        parcel.finalize()
        var record = track(parcel)
        record.resolvedProblemAt = testNow
        #expect(record.displayParcel.status == .unknown)
        #expect(record.displayParcel.statusChangedAt == nil)
    }

    @Test func anAccountWithoutHistoryRemembersTheLastStatusAcrossRefreshAndRestart() async throws {
        let original = makeParcel(.dpd, "999", .outForDelivery, changed: testNow)
        let provider = FakeProvider(.dpd, parcels: [original])
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .dpd)
        await store.refreshAccount(account.id)
        let failure = makeParcel(.dpd, "999", .exception, raw: "FAIL")
        provider.set([failure])
        await store.refreshAccount(account.id)
        await store.refreshAccount(account.id)
        let reopened = harness.makeStore()
        reopened.setProblemResolved(original.id, resolved: true)
        let detail = try #require(reopened.detail(for: original.id))
        #expect(detail.status == .outForDelivery && detail.stage == 2 && detail.statusText == "W doręczeniu")
        #expect(detail.isProblemResolved && !detail.canMarkPickedUp)
        #expect(reopened.tracked(original.id)?.parcel.status == .exception)
        reopened.setProblemResolved(original.id, resolved: false)
        #expect(reopened.detail(for: original.id)?.status == .exception)
    }

    @Test func restoredStageMatchesFiltersButDoesNotReenablePickupActions() throws {
        var parcel = makeParcel(.inpost, "122", .exception)
        parcel.pickupCode = "000000"
        parcel.events = [
            TrackingEvent(title: "Problem", status: .exception),
            TrackingEvent(title: "Gotowa do odbioru", status: .readyForPickup),
            TrackingEvent(title: "Transport", status: .inTransit),
        ]
        var record = track(parcel)
        record.resolvedProblemAt = testNow
        var input = ListInput(parcels: [record], now: testNow, calendar: testCalendar)
        input.prefs.scope = .toPickup
        let row = try #require(ListOrganizer.organize(input).rows.first)
        #expect(row.status == .readyForPickup && row.pickupCode == nil && !row.canMarkPickedUp)
        input.prefs.scope = .onTheWay
        #expect(ListOrganizer.organize(input).rows.isEmpty)
    }

    @Test func onlyAnActiveExceptionCanBeResolved() {
        for status in ParcelStatus.allCases {
            var item = track(makeParcel(.dpd, "111", status))
            #expect(item.canResolveProblem == (status == .exception))
            #expect(!item.isProblemResolved)
            item.goneAt = testNow
            #expect(!item.canResolveProblem)
            item.goneAt = nil
            item.parcel.archivedByCarrier = true
            #expect(!item.canResolveProblem)
        }
    }

    @Test func resolvingOneProblemKeepsHistoryAndSurvivesRestartAndRefresh() async throws {
        var parcel = makeParcel(.pocztex, "111", .exception, raw: "FAILED", changed: testNow)
        parcel.events = [TrackingEvent(date: testNow, code: "FAILED", title: "Awizo", status: .exception)]
        let other = makeParcel(.pocztex, "222", .exception)
        let provider = FakeProvider(.pocztex, parcels: [parcel, other])
        let harness = Harness(providers: [provider])
        var store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .pocztex)
        await store.refreshAccount(account.id)
        store.setProblemResolved(parcel.id, resolved: true)
        #expect(provider.calls == 1)
        store = harness.makeStore()
        harness.clock.advance(600)
        await store.refreshAccount(account.id)

        let record = try #require(store.tracked(parcel.id))
        #expect(record.isProblemResolved && !record.isFinished && !record.isUnread)
        #expect(record.parcel.status == .exception && record.parcel.events == parcel.events)
        let attention = try #require(store.snapshot.sections.first { $0.title == "Wymaga uwagi" })
        #expect(attention.rows.map(\.id) == [other.id])
        let row = try #require(store.snapshot.rows.first { $0.id == parcel.id })
        #expect(row.isProblemResolved && !row.isUrgent && !row.isUnread)
        #expect(row.statusText == "Problem rozwiązany")
        let detail = try #require(store.detail(for: parcel.id))
        #expect(detail.isProblemResolved && !detail.isUrgent && detail.statusText == row.statusText)
        #expect(detail.timeline.first?.status == .exception)
        #expect(CarPlayModel.row(row).isProblemResolved)
        let input = ListInput(parcels: [record], now: testNow, calendar: testCalendar)
        let widget = WidgetContent.make(data: WidgetData.make(from: input), now: testNow, calendar: testCalendar)
        #expect(widget.rows.first?.isProblemResolved == true)

        store.setProblemResolved(parcel.id, resolved: false)
        #expect(store.row(for: parcel.id)?.isUrgent == true)
        #expect(harness.makeStore().tracked(parcel.id)?.isProblemResolved == false)
    }

    @Test func aNewProblemOnTheSameManualParcelRequiresAttentionAgain() async throws {
        var parcel = makeParcel(.dpd, "0000123456789U", .exception, raw: "A", changed: testNow)
        let tracker = FakeTracker(.dpd, parcel: parcel)
        let harness = Harness(trackers: [tracker])
        let store = harness.makeStore()
        let id = try store.addManualParcel(carrier: .dpd, number: parcel.trackingNumber)
        await store.refreshManualParcel(id)
        for next in [("A", testNow.addingTimeInterval(600)), ("B", testNow.addingTimeInterval(600))] {
            store.setProblemResolved(id, resolved: true)
            #expect(store.tracked(id)?.isProblemResolved == true)
            harness.clock.advance(600)
            parcel.rawStatus = next.0
            parcel.statusChangedAt = next.1
            tracker.set(parcel)
            await store.refreshManualParcel(id)
            let row = try #require(store.row(for: id))
            #expect(row.canResolveProblem && !row.isProblemResolved && row.isUrgent)
        }
        store.setProblemResolved(id, resolved: true)
        for status in [ParcelStatus.inTransit, .exception, .delivered] {
            parcel.status = status
            tracker.set(parcel)
            harness.clock.advance(600)
            await store.refreshManualParcel(id)
            let item = try #require(store.tracked(id))
            #expect(item.parcel.status == status && !item.isProblemResolved)
            #expect(item.canResolveProblem == (status == .exception))
        }
    }

    @Test func repeatAttemptWithSameCodeCanNotifyAgainButARefreshCannot() throws {
        var parcel = makeParcel(.pocztex, "333", .exception, raw: "FAILED")
        parcel.events = [TrackingEvent(date: testNow, code: "A", title: "Awizo", status: .exception)]
        var record = track(parcel, accounts: ["home"])
        record.resolvedProblemAt = testNow
        let next = testNow.addingTimeInterval(3600)
        func merge(_ fresh: Parcel, baseline: Bool = false) -> MergeResult {
            let fetch = AccountFetch(accountID: "home", carrier: .pocztex, parcels: [fresh], isBaseline: baseline)
            return ParcelMerger.merge(existing: [record], accounts: [fetch], now: next)
        }
        parcel.events = []
        let sparse = merge(parcel)
        #expect(sparse.changes.isEmpty && sparse.parcels.first?.isProblemResolved == true)
        parcel.events = [TrackingEvent(date: next, code: "A", title: "Awizo", status: .exception)]
        let updated = merge(parcel)
        #expect(updated.parcels.first?.isUnread == true)
        let change = try #require(updated.changes.first)
        #expect(NotificationPolicy.passesLevel(change, level: .important, notifyNew: false))
        #expect(merge(parcel, baseline: true).changes.isEmpty)
    }
}
