import Foundation
import Testing
@testable import ParcelKit

@Suite struct CarrierDetailReuseTests {
    private func context(_ transport: FakeTransport, previous: [Parcel] = []) -> ProviderContext {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let secrets = AccountSecrets(accessToken: "test", refreshToken: "test", expiresAt: now.addingTimeInterval(3600),
                                     deviceID: "device", sessionID: "session",
                                     extra: ["sessionRegistered": "session", "appToken": "test", "activated": "1"])
        return ProviderContext(http: HTTPSession(transport: transport, usesCookies: true), secrets: SecretsBox(secrets),
                               login: "600100200", previousParcels: Dictionary(uniqueKeysWithValues: previous.map { ($0.id, $0) }),
                               now: { now })
    }

    @Test func identicalFinishedRowsSkipDetailsUntilTheListChangesOrAFullSyncRuns() async throws {
        typealias Sample = (provider: any CarrierProvider, method: String, list: String, row: JSONValue,
                            detailMethod: String, detailURL: String, detail: JSONValue)
        let samples: [Sample] = [
            (DPDProvider(), "POST", "/packages?", ["waybill": "123", "status": "DELIVERED"],
             "GET", "/packages/123", ["waybill": "123", "sender": ["name": "Shop"]]),
            (DHLProvider(), "POST", "/list/incoming/", ["shipmentNumber": "123", "status": "TT_DOR"],
             "POST", "/details/123", ["shipmentNumber": "123", "sender": "Shop"]),
            (GLSProvider(pause: { _ in }), "GET", "/paged?", ["trackingUid": "a", "shipmentNo": "123", "progressBarIdent": "DELIVERED"],
             "GET", "/details/a?", ["senderName": "Shop"]),
            (OrlenProvider(), "GET", "/shipments", ["id": 7, "barcode": "123", "statusid": "COLLECTED"],
             "GET", "/shipments/7", ["barcode": "123", "sendercompany": "Shop"]),
            (PocztexProvider(), "GET", "/api/customer/tracking", ["trackingId": "123", "stateCode": "P_D"],
             "GET", "/tracking/123/details", ["senderName": "Shop"]),
        ]
        for sample in samples {
            let transport = FakeTransport()
            func setList(_ row: JSONValue) {
                transport.on(sample.method, sample.list, body: JSONValue.array([row]).serializedString)
                transport.on(sample.detailMethod, sample.detailURL, body: sample.detail.serializedString)
            }
            setList(sample.row)
            let first = try await sample.provider.fetchParcels(context(transport))
            let parcel = try #require(first.first, "\(sample.provider.carrier)")
            #expect(parcel.terminalListDigest?.count == 64)
            #expect(parcel.sender == "Shop")
            #expect(transport.requests.count == 2)

            let saved = try JSONDecoder().decode([Parcel].self, from: JSONEncoder().encode(first))
            let second = try await sample.provider.fetchParcels(context(transport, previous: saved))
            #expect(second == first)
            #expect(transport.requests.count == 3)
            #expect(transport.requests(containing: sample.detailURL).count == 1)

            // A field outside the mapped model can signal a correction or a carrier ID change.
            setList(sample.row.merging(["revision": 2]))
            let updated = try await sample.provider.fetchParcels(context(transport, previous: second))
            #expect(transport.requests(containing: sample.detailURL).count == 2)
            #expect(updated.first?.terminalListDigest != parcel.terminalListDigest)
            _ = try await sample.provider.fetchParcels(context(transport))
            #expect(transport.requests(containing: sample.detailURL).count == 3)
        }
    }

    @Test func currentDeliveriesAndNewStatusesAlwaysRequestFreshDetails() async throws {
        let transport = FakeTransport()
        let provider = DPDProvider()
        transport.on("POST", "/packages?", body: #"[{"waybill":"123","status":"DELIVERED"}]"#)
        transport.on("GET", "/packages/123", body: #"{"waybill":"123"}"#)
        let delivered = try await provider.fetchParcels(context(transport))
        transport.on("POST", "/packages?", body: #"[{"waybill":"123","status":"HANDED_OVER_FOR_DELIVERY"}]"#)
        transport.on("GET", "/packages/123", body: #"{"delivery":{"courier_phone":"512000001"}}"#)
        let current = try await provider.fetchParcels(context(transport, previous: delivered))
        #expect(current.first?.courierPhone == "512000001")
        #expect(current.first?.terminalListDigest == nil)
        transport.on("GET", "/packages/123", body: #"{"delivery":{"courier_phone":"512000002"}}"#)
        let changed = try await provider.fetchParcels(context(transport, previous: current))
        #expect(changed.first?.courierPhone == "512000002")
        #expect(transport.requests(containing: "/packages/123").count == 3)
    }

    @Test func pocztexRefreshReplacesThenRemovesCodesEvenWhenTheListIsUnchanged() async throws {
        let transport = FakeTransport()
        let provider = PocztexProvider()
        transport.on("GET", "/api/customer/tracking", body: """
        [{"id":42,"consignmentNumber":"PX0000000001","stateCode":"P_PWP","direction":"RECIPIENT"}]
        """)
        var saved: [Parcel] = []
        for pin: String? in ["001234", "005678", nil] {
            var detail: JSONValue = ["id": 42, "codeType": 1]
            if let pin {
                detail = detail.merging(["code": .string(pin), "barcode": .string("PP" + pin)])
            }
            transport.on("GET", "/tracking/42/details", body: detail.serializedString)
            saved = try await provider.fetchParcels(context(transport, previous: saved))
            let parcel = try #require(saved.first)
            #expect(parcel.pickupCode == pin)
            #expect(parcel.pickupBarcode == pin.map { "PP" + $0 })
        }
        #expect(transport.requests(containing: "/tracking/42/details").count == 3)
    }

    @Test func directionChangesAndFailedDetailsCannotHitTheCache() async throws {
        let transport = FakeTransport()
        let provider = DPDProvider()
        transport.on("POST", "/packages?", body: #"[{"waybill":"123","status":"DELIVERED"}]"#)
        transport.on("GET", "/packages/123", status: 500)
        let failed = try await provider.fetchParcels(context(transport))
        #expect(failed.first?.status == .delivered)
        #expect(failed.first?.terminalListDigest == nil)
        transport.on("GET", "/packages/123", body: #"{"waybill":"123","receiver":{"name":"Recipient"}}"#)
        let received = try await provider.fetchParcels(context(transport, previous: failed))
        #expect(received.first?.terminalListDigest != nil)
        let sent = try await provider.fetchSentParcels(context(transport, previous: received))
        #expect(sent.first?.direction == .outgoing)
        #expect(transport.requests(containing: "/packages/123").count == 3)
        _ = try await provider.fetchSentParcels(context(transport, previous: sent))
        #expect(transport.requests(containing: "/packages/123").count == 3)
    }
}
