import Foundation
import ParcelKit
import Testing
@testable import ParcelBridge

struct HistoryTextTests {
    @Test func savedInPostHistoryFollowsEveryAppLanguageEvenWithoutLogCodes() throws {
        let events = [
            TrackingEvent(title: "Delivered",
                          detail: "The journey of the shipment from the Sender to the Recipient has ended, but this does not have to mark the end."),
            TrackingEvent(title: "Stored Parcel - Temporary Parcel Locker",
                          detail: "What does it mean that the Parcel Locker is temporary? Click and learn more."),
            TrackingEvent(title: "Handed over for delivery",
                          detail: "Almost there! The shipment will probably be delivered to you today.")
        ]
        let data = try JSONEncoder().encode(events)
        let stored = try JSONDecoder().decode([TrackingEvent].self, from: data)
        let keys = ["Dostarczona", "Paczka magazynowana w tymczasowym automacie Paczkomat", "Przekazano do doręczenia"]
        for language in AppLanguage.allCases {
            L10n.$override.withValue(language) {
                let timeline = stored.map { HistoryText($0, carrier: .inpost) }
                let expected = keys.map { L10n.translation(of: $0, in: language) ?? $0 }
                #expect(timeline.map(\.title) == expected)
                #expect(timeline.compactMap(\.summary) == ["received", "temporaryLocker", "withCourier"])
                #expect(timeline.allSatisfy { $0.detail == nil })
                #expect(timeline[1].original?.contains("Locker is temporary") == true)
            }
        }
        #expect(events == stored)
    }

    @Test func codesAndLocalizableMessagesTakePrecedenceOverCarrierProse() {
        L10n.$override.withValue(.pl) {
            let item = TrackingEvent(code: "stack_in_box_machine", title: "Unknown wording",
                                     detail: "Collect from locker 42 until 13:15", status: .readyForPickup)
            let mapped = HistoryText(item, carrier: .inpost)
            #expect(mapped.title == "Paczka magazynowana w tymczasowym automacie Paczkomat")
            #expect(mapped.original?.contains("locker 42 until 13:15") == true)
            #expect(mapped.summary == nil)
            let unknown = HistoryText(TrackingEvent(code: "NEW", title: "NEW"), carrier: .inpost)
            #expect(unknown.original == "NEW")
            let status = HistoryText(TrackingEvent(title: "Shipment on the move", status: .inTransit), carrier: .ups)
            #expect(status.title == "W drodze")
            var parcel = Parcel(carrier: .inpost, trackingNumber: "123", status: .outForDelivery)
            parcel.statusText = "Handed over for delivery"
            #expect(HistoryText.rowLabel(parcel, fallback: "Handed over for delivery") == "Przekazano do doręczenia")
        }
        L10n.$override.withValue(.de) {
            let localized = HistoryText(TrackingEvent(title: "W drodze", detail: "Nadana"), carrier: .dpd)
            #expect(localized.title == LT("W drodze"))
            #expect(localized.detail == LT("Nadana"))
            #expect(localized.original == nil)
        }
    }
}
