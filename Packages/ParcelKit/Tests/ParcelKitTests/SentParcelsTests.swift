import Foundation
import Testing
@testable import ParcelKit

/// Paczki nadane z konta: osobne listy InPost, DHL i DPD (ORLEN i Pocztex mają je w jednej liście — testy przy dostawcach).
@Suite struct SentParcelsTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private static func tokens() -> AccountSecrets {
        AccountSecrets(accessToken: "access-1", refreshToken: "refresh-1", expiresAt: now.addingTimeInterval(3600),
                       deviceID: "device-1")
    }

    // MARK: InPost

    private static let inpostSent = #"""
    {"parcels": [
      {"shipmentNumber": "620000000000000000000001", "status": "CONFIRMED", "quickSendCode": "445566", "openCode": "999000",
       "expiryDate": "2026-12-20T10:00:00.000Z", "parcelSize": "A",
       "receiver": {"name": "Anna Odbiorca", "phoneNumber": "+48 600 700 800", "email": "ukryty@example.com"},
       "deliveryPoint": {"name": "WAW123M", "addressDetails": {"street": "Polna", "buildingNumber": "5", "city": "Warszawa",
                                                               "postCode": "00-001"}},
       "dropOffPoint": {"name": "KRA01A", "addressDetails": {"city": "Kraków"}}},
      {"shipmentNumber": "620000000000000000000002", "status": "DELIVERED", "pickUpDate": "2026-12-05T12:00:00.000Z",
       "receiver": {"name": "Jan Kowalski", "phoneNumber": {"prefix": "+48", "value": "600700801"}}},
      {"status": "CONFIRMED"}
    ], "more": false}
    """#

    @Test func inpostReadsSentListAndMapsRecipientAndSendCode() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/v2/parcels/sent", body: Self.inpostSent)
        let context = makeContext(transport, secrets: Self.tokens())

        let parcels = try await InPostProvider().fetchSentParcels(context)

        #expect(transport.requests.map(\.url.absoluteString) == ["https://api-inmobile-pl.easypack24.net/v2/parcels/sent"])
        #expect(transport.requests.first?.headers["Authorization"] == "Bearer access-1")
        #expect(parcels.map(\.trackingNumber) == ["620000000000000000000001", "620000000000000000000002"])
        #expect(parcels.allSatisfy { $0.isOutgoing })

        let label = try #require(parcels.first)
        #expect(label.status == .created)
        #expect(label.recipient == "Anna Odbiorca")
        #expect(label.recipientPhone == "600700800")
        #expect(label.counterparty == "Anna Odbiorca")
        // Kod nadania zamiast kodu odbioru; ważność etykiety to nie termin odbioru.
        #expect(label.pickupCode == "445566")
        #expect(label.pickupDeadline == nil)
        #expect(label.pickupPoint?.name == "WAW123M")
        #expect(label.destinationPlace == "Warszawa")
        #expect(label.originPlace == "Kraków")
        #expect(label.deliveryMethod == .locker)

        let delivered = try #require(parcels.last)
        #expect(delivered.status == .delivered)
        #expect(delivered.recipient == "Jan Kowalski")
        #expect(delivered.recipientPhone == "600700801")
        #expect(delivered.pickupCode == nil)
    }

    @Test func inpostFallsBackToNewerListWhenOlderIsGone() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/v2/parcels/sent", status: 404, body: "{}")
        transport.on("GET", "/v4/parcels/sent", body: #"{"parcels":[{"shipmentNumber":"AAA","status":"CONFIRMED"}],"more":false}"#)
        let context = makeContext(transport, secrets: Self.tokens())

        let parcels = try await InPostProvider().fetchSentParcels(context)

        #expect(parcels.map(\.trackingNumber) == ["AAA"])
        #expect(parcels.first?.direction == .outgoing)
        #expect(transport.requests.map(\.url.path) == ["/v2/parcels/sent", "/v4/parcels/sent"])
    }

    @Test func inpostReportsFailureWhenNoSentListAnswers() async throws {
        let transport = FakeTransport()
        let context = makeContext(transport, secrets: Self.tokens())
        await #expect(throws: (any Error).self) {
            try await InPostProvider().fetchSentParcels(context)
        }
        #expect(transport.requests.map(\.url.path) == ["/v2/parcels/sent", "/v4/parcels/sent"])

        // Błąd inny niż „nie ma takiego adresu” przerywa od razu — nie ma sensu pytać o drugą wersję.
        let failing = FakeTransport()
        failing.on("GET", "/v2/parcels/sent", status: 500, body: "boom")
        await #expect(throws: (any Error).self) {
            try await InPostProvider().fetchSentParcels(makeContext(failing, secrets: Self.tokens()))
        }
        #expect(failing.requests.count == 1)
    }

    @Test func inpostIncomingParcelsStayIncoming() throws {
        let json: JSONValue = ["shipmentNumber": "AAA", "status": "READY_TO_PICKUP", "openCode": "123456",
                               "sender": ["name": "Sklep"]]
        let parcel = try #require(InPostProvider.parcel(from: json))
        #expect(parcel.direction == .incoming)
        #expect(parcel.outgoing == nil)
        #expect(parcel.counterparty == "Sklep")
        #expect(parcel.pickupCode == "123456")
    }

    // MARK: DHL

    @Test func dhlReadsSendTabAndAsksForDetailsOfThatTab() async throws {
        let transport = FakeTransport()
        transport.on("POST", "list/send/active/1", body: #"""
        {"shipments":[{"shipmentNumber":"JD9001","status":"TT_LK","receiver":{"name":"Odbiorca Sp. z o.o."},
          "packageType":"LOCKER","menuTimelineLabel":{"status":"DeliveredToLocker"}},
          {"shipmentNumber":"JD9002","status":"TT_MAG","receiver":"Jan Nowak"}],"hasNextPage":false}
        """#)
        transport.on("POST", "v2/details/JD9001", body: #"{"shipmentNumber":"JD9001","pin":"123456","qrCode":"QR"}"#)
        transport.on("POST", "v2/details/JD9002", body: #"{"shipmentNumber":"JD9002"}"#)
        let context = makeContext(transport, secrets: AccountSecrets(accessToken: "jwt-1", deviceID: "dev-1"), usesCookies: true)

        let parcels = try await DHLProvider().fetchSentParcels(context)

        #expect(transport.requests(containing: "list/incoming").isEmpty)
        #expect(transport.requests(containing: "list/send/active/").count == 1)
        let details = transport.requests(containing: "v2/details/")
        #expect(details.count == 2)
        #expect(details.allSatisfy { $0.url.query == "tab=send" })

        #expect(parcels.map(\.trackingNumber) == ["JD9001", "JD9002"])
        #expect(parcels.allSatisfy { $0.isOutgoing })
        let locker = try #require(parcels.first)
        #expect(locker.recipient == "Odbiorca Sp. z o.o.")
        #expect(locker.status == .readyForPickup)
        // Kod do skrytki jest dla odbiorcy — u nadawcy go nie pokazujemy.
        #expect(locker.pickupCode == nil)
        #expect(locker.qrCode == nil)
        #expect(parcels.last?.recipient == "Jan Nowak")
    }

    @Test func dhlIncomingDetailsCarryNoTabParameter() async throws {
        let transport = FakeTransport()
        transport.on("POST", "list/incoming/active/1",
                     body: #"{"shipments":[{"shipmentNumber":"JD0001","status":"TT_MAG"}],"hasNextPage":false}"#)
        transport.on("POST", "v2/details/JD0001", body: #"{"shipmentNumber":"JD0001"}"#)
        let context = makeContext(transport, secrets: AccountSecrets(accessToken: "jwt-1", deviceID: "dev-1"), usesCookies: true)

        let parcels = try await DHLProvider().fetchParcels(context)

        #expect(parcels.first?.direction == .incoming)
        #expect(transport.requests(containing: "v2/details/").allSatisfy { $0.url.query == nil })
        #expect(transport.requests(containing: "list/send").isEmpty)
    }

    // MARK: DPD

    @Test func dpdAsksForSenderContextAndHidesPickupCode() async throws {
        let transport = FakeTransport()
        transport.on("POST", "/mdupackageservices/api/v1/packages", body: #"""
        [{"waybill": "1000999888777U", "main_status": {"status": "READY_TO_PICK_UP"}, "receiver": {"name": "Ewa Odbiorca"},
          "pick_up_pin": "4321", "sender": {"name": "Ja"}}]
        """#)
        transport.on("GET", "/mdupackageservices/api/v1/packages/1000999888777U", status: 500, body: "boom")
        let context = makeContext(transport, secrets: Self.tokens())

        let parcels = try await DPDProvider().fetchSentParcels(context)

        let list = try #require(transport.requests.first)
        #expect(list.url.absoluteString == "https://mobapp.dpd.com.pl/mdupackageservices/api/v1/packages?userContext=SENDER")
        let parcel = try #require(parcels.first)
        #expect(parcels.count == 1)
        #expect(parcel.isOutgoing)
        #expect(parcel.recipient == "Ewa Odbiorca")
        #expect(parcel.counterparty == "Ewa Odbiorca")
        #expect(parcel.pickupCode == nil)
        #expect(parcel.qrCode == nil)
    }

    // MARK: Model

    @Test func directionIsBackwardCompatibleInStoredParcels() throws {
        // Zapis sprzed paczek wysłanych nie ma pola `outgoing` — paczka jest odbierana.
        var parcel = Parcel(carrier: .inpost, trackingNumber: "AAA", status: .inTransit)
        parcel.sender = "Sklep"
        let data = try JSONEncoder().encode(parcel)
        #expect(String(decoding: data, as: UTF8.self).contains("outgoing") == false)
        let decoded = try JSONDecoder().decode(Parcel.self, from: data)
        #expect(decoded.direction == .incoming)

        parcel.direction = .outgoing
        parcel.recipient = "  "
        parcel.finalize()
        let sent = try JSONDecoder().decode(Parcel.self, from: JSONEncoder().encode(parcel))
        #expect(sent.isOutgoing)
        #expect(sent.recipient == nil)
        // Bez odbiorcy nie podstawiamy nadawcy — to byłby sam użytkownik.
        #expect(sent.counterparty == nil)

        parcel.direction = .incoming
        #expect(parcel.outgoing == nil)
        #expect(parcel.counterparty == "Sklep")
    }

    @Test func directionsHaveTitles() {
        #expect(ParcelDirection.allCases.map(\.title) == ["Odbierane", "Wysłane"])
        #expect(ParcelDirection.allCases.map(\.symbol) == ["arrow.down.left", "arrow.up.right"])
    }
}
