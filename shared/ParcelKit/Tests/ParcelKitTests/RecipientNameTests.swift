import Foundation
import Testing
@testable import ParcelKit

@Suite struct RecipientNameTests {
    @Test func sameNumberCanReceiveParcelsForDifferentPeople() throws {
        let first = try #require(InPostProvider.parcel(from: [
            "shipmentNumber": "123456", "sender": ["name": "Sklep"],
            "receiver": ["name": " Anna\n  Wiśniewska ", "phoneNumber": ["value": "600100200"]],
        ]))
        let second = try #require(InPostProvider.parcel(from: [
            "shipmentNumber": "123457",
            "receiver": ["firstName": "Piotr", "lastName": "Nowak", "phoneNumber": ["value": "600100200"]],
        ]))
        #expect(first.recipientPhone == second.recipientPhone)
        #expect(first.recipient == "Anna Wiśniewska")
        #expect(second.recipient == "Piotr Nowak")
        #expect(first.counterparty == "Sklep")
        #expect(second.counterparty == nil)
    }

    @Test func incomingNamesFromAccountDetails() {
        let dpd = DPDProvider.parcel(from: [
            "waybill": "123456", "delivery": ["receiver": ["name": "Ewa Nowak"]],
        ])
        let dhl = DHLProvider.parcel(from: ["shipmentNumber": "JD123456", "receiver": "Jan Nowak"], now: Date())
        let gls = GLSProvider.parcel(from: [
            "shipmentNo": "123456", "receiver": ["shipmentName": "Zofia"],
            "parcelShop": ["shipmentName": "Punkt ABC"],
        ])
        let orlen = OrlenProvider.parcel(from: ["barcode": "123456", "receiver": ["name": "Piotr"]])
        let pocztex = PocztexProvider.parcel(from: ["trackingId": "123456", "recipientName": "Łukasz"])
        #expect(dpd?.recipient == "Ewa Nowak")
        #expect(dhl?.recipient == "Jan Nowak")
        #expect(gls?.recipient == "Zofia")
        #expect(orlen?.recipient == "Piotr")
        #expect(pocztex?.recipient == "Łukasz")
    }

    @Test func missingNameNeverUsesPhoneEmailOrPoint() {
        for value: JSONValue in [.null, false, 600100200, "   ", "+48 600 100 200", "a@example.org", "***", "null"] {
            let parcel = InPostProvider.parcel(from: [
                "shipmentNumber": "123456", "sender": ["name": "Sklep"],
                "receiver": ["name": value, "email": "anna@example.org", "phoneNumber": ["value": "600100200"]],
            ])
            #expect(parcel?.recipient == nil)
        }
        let gls = GLSProvider.parcel(from: ["shipmentNo": "123456", "parcelShop": ["shipmentName": "Punkt ABC"]])
        #expect(gls?.recipient == nil)
        let address: JSONValue = ["name": "Punkt ABC", "street": "Wiosenna 1"]
        #expect(address.recipientNameParts == nil)
    }
}
