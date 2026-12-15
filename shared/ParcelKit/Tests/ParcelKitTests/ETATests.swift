import Foundation
import Testing
@testable import ParcelKit

private func warsaw(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    var parts = DateComponents()
    parts.year = year
    parts.month = month
    parts.day = day
    parts.hour = hour
    parts.minute = minute
    return TolerantDate.warsawCalendar.date(from: parts)!
}

@Suite struct BusinessCalendarTests {
    @Test func easterDates() {
        #expect(BusinessCalendar.easterSunday(2024) == MonthDay(3, 31))
        #expect(BusinessCalendar.easterSunday(2025) == MonthDay(4, 20))
        #expect(BusinessCalendar.easterSunday(2026) == MonthDay(4, 5))
        #expect(BusinessCalendar.easterSunday(2027) == MonthDay(3, 28))
    }

    @Test func movableHolidays() {
        let days = BusinessCalendar.holidays(in: 2026)
        #expect(days.contains(MonthDay(4, 6)))    // Poniedziałek Wielkanocny
        #expect(days.contains(MonthDay(5, 24)))   // Zielone Świątki
        #expect(days.contains(MonthDay(6, 4)))    // Boże Ciało
        #expect(days.contains(MonthDay(12, 24)))  // Wigilia wolna od 2025
        #expect(!BusinessCalendar.holidays(in: 2024).contains(MonthDay(12, 24)))
    }

    @Test func businessDayArithmeticSkipsWeekendsAndHolidays() {
        let cal = BusinessCalendar()
        // Piątek 6 listopada 2026 + 1 dzień roboczy = poniedziałek 9 listopada.
        #expect(cal.adding(businessDays: 1, to: warsaw(2026, 11, 6, 15)) == warsaw(2026, 11, 9))
        // Wtorek 10 listopada + 1 = czwartek 12 (11 listopada to święto).
        #expect(cal.adding(businessDays: 1, to: warsaw(2026, 11, 10, 9)) == warsaw(2026, 11, 12))
        // Środa 23 grudnia 2026 + 1 = poniedziałek 28 grudnia (Wigilia, święta, weekend).
        #expect(cal.adding(businessDays: 1, to: warsaw(2026, 12, 23, 9)) == warsaw(2026, 12, 28))
        #expect(!cal.isBusinessDay(warsaw(2026, 12, 24, 12)))
        #expect(cal.businessDay(onOrAfter: warsaw(2026, 12, 26, 12)) == warsaw(2026, 12, 28))
    }

    @Test func saturdayDelivery() {
        let withSaturday = BusinessCalendar(deliversOnSaturday: true)
        #expect(withSaturday.adding(businessDays: 1, to: warsaw(2026, 11, 6, 15)) == warsaw(2026, 11, 7))
        #expect(!withSaturday.isBusinessDay(warsaw(2026, 11, 8)))
    }

    @Test func daylightSavingBoundary() {
        let cal = BusinessCalendar()
        // Zmiana czasu 25 października 2026: piątek 23 + 1 = poniedziałek 26.
        #expect(cal.adding(businessDays: 1, to: warsaw(2026, 10, 23, 23, 30)) == warsaw(2026, 10, 26))
        #expect(cal.calendarDays(from: warsaw(2026, 10, 23, 23), to: warsaw(2026, 10, 26, 1)) == 3)
    }
}

@Suite struct ETAEstimatorTests {
    @Test func upsIntakeAbroadIsNotAnEstimateForDomesticTransit() {
        let now = warsaw(2026, 12, 15, 9)
        var parcel = Parcel(carrier: .ups, trackingNumber: "123", status: .inTransit)
        parcel.shippedAt = warsaw(2026, 12, 11)
        #expect(ETAEstimator.estimate(for: parcel, now: now) == nil)
        parcel.isInternational = true
        parcel.etaFrom = warsaw(2026, 12, 14)
        #expect(ETAEstimator.estimate(for: parcel, now: now) == nil)
        parcel.isInternational = false
        #expect(ETAEstimator.estimate(for: parcel, now: now)?.source == .estimated)
        parcel.isInternational = true
        parcel.status = .outForDelivery
        #expect(ETAEstimator.estimate(for: parcel, now: now)?.from == warsaw(2026, 12, 15))
        parcel.status = .inTransit
        parcel.etaFrom = warsaw(2026, 12, 18, 8, 30)
        parcel.etaTo = warsaw(2026, 12, 18, 12, 30)
        #expect(ETAEstimator.estimate(for: parcel, now: now) == ETAEstimate(
            from: warsaw(2026, 12, 18, 8, 30), to: parcel.etaTo, source: .carrier, hasTime: true))
    }

    private func parcel(_ carrier: Carrier, _ status: ParcelStatus) -> Parcel {
        Parcel(carrier: carrier, trackingNumber: "123", status: status)
    }

    @Test func carrierDateWins() {
        var p = parcel(.dpd, .inTransit)
        p.etaFrom = warsaw(2026, 12, 10)
        let eta = ETAEstimator.estimate(for: p, now: warsaw(2026, 12, 8, 10))
        #expect(eta == ETAEstimate(from: warsaw(2026, 12, 10), source: .carrier, hasTime: false))
    }

    @Test func carrierWindowHasTime() {
        var p = parcel(.dhl, .outForDelivery)
        p.etaFrom = warsaw(2026, 12, 8, 12)
        p.etaTo = warsaw(2026, 12, 8, 15)
        let eta = ETAEstimator.estimate(for: p, now: warsaw(2026, 12, 8, 10))
        #expect(eta?.source == .carrier)
        #expect(eta?.hasTime == true)
        #expect(eta?.to == warsaw(2026, 12, 8, 15))
    }

    @Test func staleCarrierDateFallsBackToEstimate() {
        var p = parcel(.dpd, .inTransit)
        p.etaFrom = warsaw(2026, 12, 4)
        p.shippedAt = warsaw(2026, 12, 3, 16)
        let eta = ETAEstimator.estimate(for: p, now: warsaw(2026, 12, 8, 9))
        #expect(eta == ETAEstimate(from: warsaw(2026, 12, 8), source: .estimated))
    }

    @Test func inTransitUsesTypicalDays() {
        var p = parcel(.pocztex, .inTransit)
        p.shippedAt = warsaw(2026, 12, 7, 14)   // poniedziałek
        let eta = ETAEstimator.estimate(for: p, now: warsaw(2026, 12, 7, 20))
        #expect(eta == ETAEstimate(from: warsaw(2026, 12, 9), source: .estimated))
    }

    @Test func inpostLockerCountsSaturday() {
        var p = parcel(.inpost, .inTransit)
        p.deliveryMethod = .locker
        p.shippedAt = warsaw(2026, 12, 4, 18)   // piątek
        let eta = ETAEstimator.estimate(for: p, now: warsaw(2026, 12, 4, 19))
        #expect(eta?.from == warsaw(2026, 12, 5))
        var door = p
        door.deliveryMethod = .door
        #expect(ETAEstimator.estimate(for: door, now: warsaw(2026, 12, 4, 19))?.from == warsaw(2026, 12, 7))
    }

    @Test func outForDeliveryIsTodayUntilEvening() {
        let p = parcel(.dpd, .outForDelivery)
        #expect(ETAEstimator.estimate(for: p, now: warsaw(2026, 12, 8, 9))?.from == warsaw(2026, 12, 8))
        #expect(ETAEstimator.estimate(for: p, now: warsaw(2026, 12, 8, 22))?.from == warsaw(2026, 12, 9))
    }

    @Test func noEstimateForFinishedOrWaitingParcels() {
        for status in [ParcelStatus.delivered, .returned, .cancelled, .readyForPickup, .created, .unknown] {
            #expect(ETAEstimator.estimate(for: parcel(.inpost, status), now: warsaw(2026, 12, 8, 9)) == nil)
        }
    }

    @Test func deadLabel() {
        var p = parcel(.inpost, .created)
        p.events = [TrackingEvent(date: warsaw(2026, 11, 20, 10), title: "Przesyłka utworzona", status: .created)]
        p.finalize()
        #expect(ETAEstimator.isDeadLabel(p, now: warsaw(2026, 12, 8)))
        #expect(!ETAEstimator.isDeadLabel(p, now: warsaw(2026, 11, 22)))
        var moving = p
        moving.status = .inTransit
        #expect(!ETAEstimator.isDeadLabel(moving, now: warsaw(2026, 12, 8)))
    }
}

@Suite struct PlaceResolverTests {
    @Test func resolvesPlainCity() {
        let match = PlaceResolver.resolve("Warszawa")
        #expect(match?.name == "Warszawa")
        #expect(abs((match?.location.latitude ?? 0) - 52.23) < 0.05)
    }

    @Test func resolvesHubInsideDescription() {
        #expect(PlaceResolver.resolve("Sortownia Wola Bykowska")?.name == "Wola Bykowska")
        #expect(PlaceResolver.resolve("WER KRAKÓW")?.name == "Kraków")
        #expect(PlaceResolver.resolve("Oddział DPD Łódź (LDZ)")?.name == "Łódź")
    }

    @Test func prefersLongestName() {
        #expect(PlaceResolver.resolve("Nowa Wieś Wrocławska")?.name == "Nowa Wieś Wrocławska")
        #expect(PlaceResolver.resolve("Piotrków Trybunalski, sortownia")?.name == "Piotrków Trybunalski")
    }

    @Test func unknownPlace() {
        #expect(PlaceResolver.resolve("Centrum logistyczne") == nil)
        #expect(PlaceResolver.resolve(nil) == nil)
        #expect(PlaceResolver.resolve("  ") == nil)
    }

    @Test func distance() {
        let waw = PlaceResolver.location(of: "Warszawa")!
        let krk = PlaceResolver.location(of: "Kraków")!
        let km = PlaceResolver.distanceKm(waw, krk)
        #expect(km > 240 && km < 265)
    }
}
