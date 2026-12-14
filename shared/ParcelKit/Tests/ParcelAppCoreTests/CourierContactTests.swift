import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

@Suite struct CourierContactTests {
    private func parcel(_ phone: String? = "600 100 234") -> Parcel {
        var p = Parcel(carrier: .dpd, trackingNumber: "123", status: .outForDelivery)
        p.deliveryMethod = .door
        p.rawStatus = "HANDED_OVER_FOR_DELIVERY"
        p.courierPhone = phone
        return p
    }

    private func record(_ parcel: Parcel) -> TrackedParcel {
        TrackedParcel(parcel: parcel, accountIDs: ["a"], firstSeenAt: testNow)
    }

    @Test func strictTelephoneNumbersOnly() {
        for raw in ["600 100 234", "48600100234", "0048 (600) 100-234", "+48 600 100 234"] {
            #expect(record(parcel(raw)).courierDialNumber(at: testNow) == "+48600100234")
        }
        for raw in ["+49600100234", "600***234", "1234", "+48 700 111 222", "000000000", "600,100234",
                    "tel:600100234", "600100234#", "600100234;0", "*600100234", "666666666"] {
            #expect(record(parcel(raw)).courierDialNumber(at: testNow) == nil)
        }
        var own = parcel()
        own.recipientPhone = "+48 600 100 234"
        #expect(record(own).courierDialNumber(at: testNow) == nil)
    }

    @Test func noContactForPickupOrClosedDeliveries() {
        var p = parcel()
        p.deliveryMethod = .locker
        #expect(record(p).courierDialNumber(at: testNow) == nil)
        p.deliveryMethod = nil
        p.rawStatus = "HANDED_OVER_FOR_DELIVERY_PUDO"
        #expect(record(p).courierDialNumber(at: testNow) == nil)
        p = parcel()
        p.direction = .outgoing
        #expect(record(p).courierDialNumber(at: testNow) == nil)
        var r = record(parcel())
        r.markedPickedUpAt = testNow
        #expect(r.courierDialNumber(at: testNow) == nil)
        r.markedPickedUpAt = nil
        for status in [ParcelStatus.readyForPickup, .inTransit, .delivered, .exception, .returned, .cancelled] {
            r.parcel.status = status
            #expect(r.courierDialNumber(at: testNow) == nil)
        }
    }

    @Test func sameDayMissedAttemptCanRetainTheContactButCannotLeakItAcrossRounds() throws {
        let original = record(parcel())
        var missed = parcel(nil)
        missed.status = .exception
        missed.rawStatus = "UNSUCCESSFUL_DELIVERY"
        func refreshed(_ old: TrackedParcel, _ fresh: Parcel, account: String = "a", now: Date = testNow) throws -> TrackedParcel {
            let result = ParcelMerger.merge(existing: [old], accounts: [
                AccountFetch(accountID: account, carrier: .dpd, parcels: [fresh])
            ], now: now)
            return try #require(result.parcels.first)
        }
        let attempt = try refreshed(original, missed)
        #expect(attempt.courierDialNumber(at: testNow) == "+48600100234")
        let tomorrow = testNow.addingTimeInterval(86_400)
        #expect(attempt.courierDialNumber(at: tomorrow) == nil)
        #expect(try refreshed(attempt, missed, now: tomorrow).parcel.courierPhone == nil)
        #expect(try refreshed(attempt, parcel(nil)).parcel.courierPhone == nil)
        #expect(try refreshed(original, missed, account: "b").parcel.courierPhone == nil)
        missed.courierName = "Nowy kurier"
        #expect(try refreshed(original, missed).parcel.courierPhone == nil)
        missed.courierPhone = "601 121 212"
        #expect(try refreshed(original, missed).courierDialNumber(at: testNow) == "+48601121212")
    }

    @Test func actionableNotificationsRespectPreferencesAndHideNumbers() throws {
        func planned(_ p: Parcel, muted: Bool = false) -> LocalNotification? {
            let change = ParcelChange(kind: .statusChanged(from: .inTransit, rawFrom: nil), parcel: p, accountIDs: ["a"])
            var settings = AppSettings()
            settings.notificationsEnabled = !muted
            settings.notificationLevel = .important
            return NotificationPlanner.notifications(for: [change], overrides: [:],
                resolver: ProfileResolver(profiles: [], accounts: [], manual: []),
                tracked: [p.id: record(p)], settings: settings, now: testNow, calendar: testCalendar).first
        }
        var p = parcel()
        let running = try #require(planned(p))
        #expect(running.offersCourierCall && !running.isMissedDeliveryAttempt)
        #expect(!running.body.contains("600"))
        p.status = .exception
        p.rawStatus = "UNSUCCESSFUL_DELIVERY"
        let missed = try #require(planned(p))
        #expect(missed.isTimeSensitive && !missed.showsInCar)
        #expect(missed.isMissedDeliveryAttempt && missed.offersCourierCall)
        #expect(missed.title.contains("Nieudana próba doręczenia"))
        #expect(missed.body.contains("Zadzwonić do kuriera?") && !missed.body.contains("600"))
        #expect(planned(p, muted: true) == nil)
        p.courierPhone = nil
        #expect(planned(p)?.offersCourierCall == false)
        #expect(planned(p)?.body.contains("Zadzwonić") == false)
        p.courierPhone = "600100234"
        p.rawStatus = "DELAY"
        #expect(planned(p)?.offersCourierCall == false)
    }
}
