import Foundation
import Testing
@testable import ParcelKit

@Suite struct InPostOriginTests {
    @Test func bothDirectionsUseOnlyTheDropOffPointForDispatch() throws {
        let json: JSONValue = [
            "shipmentNumber": "A1",
            "dropOffPoint": ["addressDetails": ["postCode": " 01024 ", "city": "Warszawa"]],
            "pickUpPoint": ["addressDetails": ["postCode": "58-207"]],
        ]
        let incoming = try #require(InPostProvider.parcel(from: json))
        let outgoing = try #require(InPostProvider.sentParcel(from: json))
        #expect(incoming.originPostalCode == "01-024")
        #expect(outgoing.originPostalCode == "01-024")
        #expect(outgoing.pickupPoint?.postalCode == "58-207")
        let stored = try JSONEncoder().encode(incoming)
        let restored = try JSONDecoder().decode(Parcel.self, from: stored)
        #expect(restored.originPostalCode == "01-024")
    }

    @Test func noFallbackToPersonalOrDeliveryAddresses() throws {
        let json: JSONValue = [
            "shipmentNumber": "B2",
            "sender": ["addressDetails": ["postCode": "92-410"]],
            "receiver": ["addressDetails": ["postCode": "01-024"]],
            "dropOffPoint": ["addressDetails": ["postCode": "brak"]],
            "deliveryPoint": ["addressDetails": ["postCode": "58-207"]],
        ]
        let parcel = try #require(InPostProvider.sentParcel(from: json))
        #expect(parcel.originPostalCode == nil)
        #expect(parcel.pickupPoint?.postalCode == "58-207")
    }

    @Test func legacySnapshotHasNoDispatchPostcode() throws {
        let data = Data(#"{"id":"inpost:A1","carrier":"inpost","trackingNumber":"A1","status":"inTransit","events":[],"archivedByCarrier":false}"#.utf8)
        let parcel = try JSONDecoder().decode(Parcel.self, from: data)
        #expect(parcel.originPostalCode == nil)
    }
}
