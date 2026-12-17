import Foundation
import Testing
@testable import ParcelKit

@Suite struct CourierTests {
    @Test func earlyAssignmentsRequireAnInboundAddressDeliveryAndAnExplicitCourierField() {
        let dhl: JSONValue = ["shipmentNumber": "JD1", "status": "TT_MAG",
                              "courierDeliveryShipmentInfo": ["courierPhoneNumber": " ", "phoneNumber": "500000001"],
                              "courier": ["phoneNumber": ["prefix": "+48", "value": "600123457"]]]
        #expect(DHLProvider.parcel(from: dhl, now: Date())?.courierPhone == "600123457")
        #expect(DHLProvider.parcel(from: dhl, now: Date(), outgoing: true)?.courierPhone == nil)
        let inpost: JSONValue = ["shipmentNumber": "2", "shipmentType": "courier",
                                 "status": "ADOPTED_AT_TARGET_BRANCH", "courierPhoneNumber": "600123458"]
        #expect(InPostProvider.parcel(from: inpost)?.courierPhone == "600123458")
        #expect(InPostProvider.sentParcel(from: inpost)?.courierPhone == nil)
        let redirected: JSONValue = ["shipmentNumber": "3", "shipmentType": "courier",
                                     "status": "REDIRECT_TO_BOX", "courierPhoneNumber": "600123459"]
        #expect(InPostProvider.parcel(from: redirected)?.courierPhone == nil)
        let abroad: JSONValue = ["shipmentNumber": "4", "shipmentType": "courier", "status": "OUT_FOR_DELIVERY",
                                 "courier": ["phoneNumber": ["prefix": "+49", "value": "600123459"]]]
        #expect(InPostProvider.parcel(from: abroad)?.courierPhone == nil)
    }

    @Test func onlyExplicitDriverFieldsAreConsidered() {
        let dhl: JSONValue = ["shipmentNumber": "JD1", "status": "TT_DWP",
                              "courierDeliveryShipmentInfo": ["courierPhoneNumber": "501 502 503"]]
        #expect(DHLProvider.parcel(from: dhl, now: Date())?.courierPhone == "501 502 503")
        #expect(DHLProvider.parcel(from: dhl, now: Date(), outgoing: true)?.courierPhone == nil)
        let recipientOnly: JSONValue = ["shipmentNumber": "JD1", "status": "TT_DWP",
                                        "courierDeliveryShipmentInfo": ["phoneNumber": "500000001"]]
        #expect(DHLProvider.parcel(from: recipientOnly, now: Date())?.courierPhone == nil)
        let door: JSONValue = ["shipmentNumber": "1", "shipmentType": "courier", "status": "DELIVERY_ATTEMPT_FAILED",
                               "receiver": ["phoneNumber": ["value": "500000001"]],
                               "courier": ["phoneNumber": ["value": "600123457"]]]
        #expect(InPostProvider.parcel(from: door)?.courierPhone == "600123457")
        let locker: JSONValue = ["shipmentNumber": "2", "shipmentType": "locker",
                                 "status": "OUT_FOR_DELIVERY", "courierPhoneNumber": "600123457"]
        #expect(InPostProvider.parcel(from: locker)?.courierPhone == nil)
    }

    @Test func missedDeliveryIsDistinctFromDelayAndPickup() {
        for text in ["Nie zastano odbiorcy", "Adresat nieobecny", "Nieudana próba doręczenia",
                     "RECIPIENT_ABSENT", "Delivery attempt failed"] {
            #expect(StatusNormalizer.generic(text) == .exception)
        }
        for (carrier, code) in [(Carrier.gls, "NOTDELIVERED"), (.dpd, "UNSUCCESSFUL_DELIVERY"),
                                (.dhl, "SECONDUNSUCCESSFULATTEMPTATDELIVERY"), (.inpost, "DELIVERY_ATTEMPT_FAILED")] {
            var parcel = Parcel(carrier: carrier, trackingNumber: "1", status: StatusNormalizer.normalize(code, carrier: carrier))
            parcel.rawStatus = code
            #expect(parcel.isMissedDeliveryAttempt)
            parcel.deliveryMethod = .pickupPoint
            #expect(!parcel.isMissedDeliveryAttempt)
        }
    }
}
