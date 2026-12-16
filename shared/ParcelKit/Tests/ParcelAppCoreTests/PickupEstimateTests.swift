import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

@Suite struct PickupEstimateTests {
    private let friday = warsaw(2026, 12, 18, 19, 30)

    private func ready(_ carrier: Carrier, method: DeliveryMethod = .pickupPoint,
                       name: String = "Sklep", at date: Date? = nil) -> Parcel {
        var parcel = makeParcel(carrier, "1234", .readyForPickup, changed: date ?? friday)
        parcel.deliveryMethod = method
        parcel.pickupPoint = PickupPoint(name: name)
        return parcel
    }

    @Test func calendarAndWorkingDaysStartAfterThePickupScan() {
        func date(_ carrier: Carrier, _ name: String = "Sklep") -> Date? {
            PickupEstimate(parcel: ready(carrier, name: name), now: friday)?.date
        }
        #expect(date(.gls) == warsaw(2026, 12, 25))
        #expect(date(.dpd) == warsaw(2026, 12, 22))
        #expect(date(.dhl) == warsaw(2026, 12, 21))
        #expect(date(.orlen) == warsaw(2026, 12, 23))
        #expect(date(.pocztex) == warsaw(2026, 12, 21))
        #expect(date(.pocztex, "Urząd Pocztowy Warszawa") == warsaw(2026, 12, 25))
        #expect(date(.allegro, "Allegro One Punkt") == warsaw(2026, 12, 22))
        #expect(date(.allegro) == nil)
        #expect(date(.ups) == nil)
        let beforeHolidays = warsaw(2026, 12, 23, 16)
        let parcel = ready(.orlen, at: beforeHolidays)
        #expect(PickupEstimate(parcel: parcel, now: beforeHolidays)?.date == warsaw(2026, 12, 30))
    }

    @Test func hoursAreElapsedEvenAcrossTheSwitchToSummerTime() {
        let start = warsaw(2026, 3, 27, 16)
        let point = ready(.inpost, at: start)
        let locker = ready(.inpost, method: .locker, at: start)
        #expect(PickupEstimate(parcel: point, now: start)?.date == warsaw(2026, 3, 30, 17))
        #expect(PickupEstimate(parcel: locker, now: start)?.date == warsaw(2026, 3, 29, 17))
        #expect(PickupEstimate(parcel: ready(.gls, method: .locker), now: friday)?.date == warsaw(2026, 12, 21, 19, 30))
    }

    @Test func remindersDoNotMoveTheDeadlineAndRedirectionStartsNewPeriod() {
        var parcel = ready(.dpd)
        parcel.storedAt = warsaw(2026, 12, 12)
        parcel.events = [
            TrackingEvent(date: friday, title: "Przypomnienie", status: .readyForPickup),
            TrackingEvent(date: warsaw(2026, 12, 16, 14), title: "W punkcie", status: .readyForPickup),
            TrackingEvent(date: warsaw(2026, 12, 15, 11), title: "Przekierowanie", status: .inTransit),
            TrackingEvent(date: parcel.storedAt, title: "Poprzedni punkt", status: .readyForPickup)
        ]
        #expect(PickupEstimate(parcel: parcel, now: friday)?.date == warsaw(2026, 12, 18))
    }

    @Test func noGuessWithoutAValidScanOrKnownService() {
        var parcel = ready(.dpd)
        #expect(PickupEstimate(parcel: parcel, now: testNow) == nil)
        parcel.statusChangedAt = nil
        #expect(PickupEstimate(parcel: parcel, now: friday) == nil)
        parcel.statusChangedAt = friday
        parcel.isInternational = true
        #expect(PickupEstimate(parcel: parcel, now: friday) == nil)
        parcel.isInternational = false
        parcel.direction = .outgoing
        #expect(PickupEstimate(parcel: parcel, now: friday) == nil)
        #expect(PickupEstimate(parcel: ready(.dhl, method: .door), now: friday) == nil)
    }

    @Test func onlyConfirmedDeadlineHasCountdownAndCanExpire() {
        func detail(_ parcel: Parcel, now: Date, show: Bool = true) -> ParcelDetailModel {
            var settings = AppSettings()
            settings.showEstimates = show
            return DetailBuilder.make(tracked: track(parcel), override: nil, profiles: [], settings: settings,
                                      canAutoTrack: true, now: now, calendar: testCalendar)
        }
        var parcel = ready(.dpd)
        let evening = warsaw(2026, 12, 22, 23, 59)
        let view = detail(parcel, now: evening)
        #expect(view.summary?.contains("szac. dziś") == true)
        #expect(view.estimatedPickupText == "dziś")
        #expect(view.deadlineText == nil && view.countdown == nil)
        #expect(!view.isUrgent)
        #expect(detail(parcel, now: friday, show: false).estimatedPickupText == nil)
        let nextDay = warsaw(2026, 12, 23, 1)
        #expect(detail(parcel, now: nextDay).estimatedPickupText == "Sprawdź termin u przewoźnika")
        parcel.pickupDeadline = warsaw(2026, 12, 23, 9)
        let confirmed = detail(parcel, now: nextDay)
        #expect(confirmed.estimatedPickupText == nil)
        #expect(confirmed.deadlineText?.contains("09:00") == true)
        #expect(confirmed.countdown != nil && confirmed.isUrgent)
    }
}
