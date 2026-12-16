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
        var p = parcel(.orlen, .inTransit)
        p.shippedAt = warsaw(2026, 12, 7, 14)   // poniedziałek
        let eta = ETAEstimator.estimate(for: p, now: warsaw(2026, 12, 7, 20))
        #expect(eta == ETAEstimate(from: warsaw(2026, 12, 9), source: .estimated))
    }

    @Test func inpostUsesDispatchZoneNotDestinationAndAcceptsTheCutoffItself() {
        var p = parcel(.inpost, .inTransit)
        p.deliveryMethod = .locker
        p.pickupPoint = PickupPoint(postalCode: "92-410")
        p.originPostalCode = "58-207"
        let now = warsaw(2026, 12, 7, 18)
        p.shippedAt = warsaw(2026, 12, 7, 14)
        #expect(ETAEstimator.estimate(for: p, now: now)?.from == warsaw(2026, 12, 8))
        p.shippedAt = warsaw(2026, 12, 7, 14, 1)
        #expect(ETAEstimator.estimate(for: p, now: now)?.from == warsaw(2026, 12, 9))
        p.originPostalCode = "92-410" // strefa A do 16
        #expect(ETAEstimator.estimate(for: p, now: now)?.from == warsaw(2026, 12, 8))
        p.originPostalCode = nil
        #expect(ETAEstimator.estimate(for: p, now: now)?.from == warsaw(2026, 12, 9))
        p.direction = .outgoing
        #expect(ETAEstimator.estimate(for: p, now: now)?.from == warsaw(2026, 12, 9))
    }

    @Test func unconfirmedLateHandoffMovesEveryDomesticCarrierByOneWorkingDay() {
        for carrier in Carrier.allCases {
            var p = parcel(carrier, .inTransit)
            p.isInternational = false
            let days = ETAEstimator.typicalBusinessDays(for: carrier)
            let now = warsaw(2026, 12, 7, 21)
            p.shippedAt = warsaw(2026, 12, 7, 11)
            #expect(ETAEstimator.estimate(for: p, now: now)?.from == warsaw(2026, 12, 7 + days))
            p.shippedAt = warsaw(2026, 12, 7, 20)
            #expect(ETAEstimator.estimate(for: p, now: now)?.from == warsaw(2026, 12, 8 + days))
            p.events = [TrackingEvent(date: p.shippedAt, title: "Odebrana przez kuriera", status: .inTransit)]
            #expect(ETAEstimator.estimate(for: p, now: now)?.from == warsaw(2026, 12, 7 + days))
        }
    }

    @Test func pocztexStandardAndOversizedUsePostalPointCutoff() {
        var p = parcel(.pocztex, .inTransit)
        let now = warsaw(2026, 12, 7, 18)
        p.shippedAt = warsaw(2026, 12, 7, 15)
        #expect(ETAEstimator.estimate(for: p, now: now)?.from == warsaw(2026, 12, 8))
        p.shippedAt = warsaw(2026, 12, 7, 15, 1)
        #expect(ETAEstimator.estimate(for: p, now: now)?.from == warsaw(2026, 12, 9))
        p.sizeLabel = "2XL"
        #expect(ETAEstimator.estimate(for: p, now: now)?.from == warsaw(2026, 12, 10))
        p.sizeLabel = nil
        p.carrierTitle = "Pocztex Kurier 48"
        #expect(ETAEstimator.estimate(for: p, now: now)?.from == warsaw(2026, 12, 10))
    }

    @Test func collectionAndDeliveryHaveSeparateWeekendCalendars() {
        for carrier in [Carrier.inpost, .dpd, .dhl, .gls, .allegro] {
            var p = parcel(carrier, .inTransit)
            p.deliveryMethod = .locker
            p.shippedAt = warsaw(2026, 12, 4, 12) // piątek
            let now = warsaw(2026, 12, 4, 19)
            let saturday = carrier == .dpd || carrier == .dhl
            #expect(ETAEstimator.estimate(for: p, now: now)?.from == warsaw(2026, 12, saturday ? 5 : 7))
            p.deliveryMethod = .door
            #expect(ETAEstimator.estimate(for: p, now: now)?.from == warsaw(2026, 12, 7))
            p.deliveryMethod = .locker
            p.shippedAt = warsaw(2026, 12, 4, 18)
            #expect(ETAEstimator.estimate(for: p, now: now)?.from == warsaw(2026, 12, 8))
            p.shippedAt = warsaw(2026, 12, 5, 9)
            #expect(ETAEstimator.estimate(for: p, now: warsaw(2026, 12, 5, 14))?.from == warsaw(2026, 12, 8))
        }
        var orlen = parcel(.orlen, .inTransit)
        orlen.deliveryMethod = .pickupPoint
        orlen.shippedAt = warsaw(2026, 12, 3, 10)
        #expect(ETAEstimator.estimate(for: orlen, now: warsaw(2026, 12, 3, 15))?.from == warsaw(2026, 12, 5))
    }

    @Test func laterRealScansCorrectTheDispatchDay() {
        var p = parcel(.inpost, .inTransit)
        let posted = TrackingEvent(date: warsaw(2026, 12, 7, 17), code: "DISPATCHED_BY_SENDER", title: "")
        let sorted = TrackingEvent(date: warsaw(2026, 12, 7, 21), code: "ADOPTED_AT_SORTING_CENTER", title: "")
        p.events = [posted, sorted]
        p.finalize()
        #expect(ETAEstimator.estimate(for: p, now: warsaw(2026, 12, 7, 22))?.from == warsaw(2026, 12, 8))
        p.events = [TrackingEvent(date: warsaw(2026, 12, 9, 17), code: "TAKEN_BY_COURIER", title: ""), posted]
        #expect(ETAEstimator.estimate(for: p, now: warsaw(2026, 12, 9, 18))?.from == warsaw(2026, 12, 10))
        p.events = [TrackingEvent(date: warsaw(2026, 12, 7, 10), code: posted.code, title: ""),
                    TrackingEvent(date: warsaw(2026, 12, 8, 1), code: sorted.code, title: "")]
        #expect(ETAEstimator.estimate(for: p, now: warsaw(2026, 12, 8, 9))?.from == warsaw(2026, 12, 8))
    }

    @Test func warsawCutoffSkipsHolidaysEvenWhenAbroad() {
        var p = parcel(.dpd, .inTransit)
        p.deliveryMethod = .pickupPoint
        p.shippedAt = warsaw(2026, 12, 23, 14, 5)
        var abroad = Calendar(identifier: .gregorian)
        abroad.timeZone = TimeZone(secondsFromGMT: -18_000)!
        let now = warsaw(2026, 12, 23, 17)
        let planned = ETAEstimator.estimate(for: p, now: now, calendar: abroad)
        #expect(planned?.from == abroad.date(from: DateComponents(year: 2026, month: 12, day: 29)))
        p.shippedAt = warsaw(2026, 4, 3, 17)
        #expect(ETAEstimator.estimate(for: p, now: warsaw(2026, 4, 3, 20))?.from == warsaw(2026, 4, 8))
    }

    @Test func confirmedWeekendServiceWins() {
        var p = parcel(.inpost, .inTransit)
        p.shippedAt = warsaw(2026, 12, 4, 18)
        p.etaFrom = warsaw(2026, 12, 6, 10)
        #expect(ETAEstimator.estimate(for: p, now: warsaw(2026, 12, 4, 20))?.source == .carrier)
        p.etaFrom = nil
        p.status = .outForDelivery
        p.statusChangedAt = warsaw(2026, 12, 6, 8)
        #expect(ETAEstimator.estimate(for: p, now: warsaw(2026, 12, 6, 10))?.from == warsaw(2026, 12, 6))
        p.events = [TrackingEvent(date: p.statusChangedAt, title: "Wysłano wiadomość"),
                    TrackingEvent(date: warsaw(2026, 12, 4, 8), title: "Wydana", status: .outForDelivery)]
        #expect(ETAEstimator.estimate(for: p, now: warsaw(2026, 12, 6, 10))?.from == warsaw(2026, 12, 7))
    }

    @Test func inpostLogOverridesTheCutoffWhenCourierActuallyComesLater() throws {
        var json: JSONValue = [
            "shipmentNumber": "123",
            "status": "DISPATCHED_BY_SENDER",
            "dropOffPoint": ["addressDetails": ["postCode": "57-211"]],
            "eventLog": [["date": "2026-12-07T13:05:00+01:00", "name": "DISPATCHED_BY_SENDER"]]
        ]
        let posted = try #require(InPostProvider.parcel(from: json))
        let now = warsaw(2026, 12, 7, 17)
        #expect(ETAEstimator.estimate(for: posted, now: now)?.from == warsaw(2026, 12, 9))
        var fields = try #require(json.object)
        fields["status"] = "TAKEN_BY_COURIER"
        fields["eventLog"] = .array(json["eventLog"].array + [
            ["date": "2026-12-07T16:30:00+01:00", "name": "TAKEN_BY_COURIER"]
        ])
        json = .object(fields)
        let collected = try #require(InPostProvider.parcel(from: json))
        #expect(ETAEstimator.estimate(for: collected, now: now)?.from == warsaw(2026, 12, 8))
    }

    @Test func foreignHandoffDoesNotUsePolishPostingHours() {
        var p = parcel(.dpd, .inTransit)
        p.isInternational = true
        p.shippedAt = warsaw(2026, 12, 7, 19)
        #expect(ETAEstimator.estimate(for: p, now: warsaw(2026, 12, 7, 20)) == nil)
    }

    @Test func confirmedPickupWithoutHistoryDoesNotShiftLateFedExShipment() {
        var p = parcel(.fedex, .inTransit)
        p.shippedAt = warsaw(2026, 12, 7, 19)
        p.collectedFromSenderAt = p.shippedAt
        #expect(ETAEstimator.estimate(for: p, now: warsaw(2026, 12, 7, 20))?.from == warsaw(2026, 12, 9))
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
