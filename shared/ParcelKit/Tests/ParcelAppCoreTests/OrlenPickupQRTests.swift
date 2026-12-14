import Foundation
import ParcelKit
import Testing
@testable import ParcelAppCore

@MainActor
@Suite struct OrlenPickupQRTests {
    private func locker(_ number: String = "10101") -> Parcel {
        var parcel = makeParcel(.orlen, number, .readyForPickup)
        parcel.deliveryMethod = .locker
        parcel.pickupPoint = PickupPoint(name: "Test APM")
        parcel.pickupCode = "112233"
        return parcel
    }

    @Test func importedQRIsPrivateAndCanBeRemovedWithoutLosingTheCarrierPIN() async throws {
        let parcel = locker()
        let provider = FakeProvider(.orlen, parcels: [parcel, locker("20202")])
        let harness = Harness(providers: [provider])
        var store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .orlen)
        await store.refreshAccount(account.id)
        let payload = "  original-QR-000123✓  "
        #expect(store.detail(for: parcel.id)?.qrPayload == nil)
        #expect(store.setOrlenPickupQR(parcel.id, payload: payload))
        #expect(!store.setOrlenPickupQR(locker("20202").id, payload: payload))
        #expect(!store.setOrlenPickupQR(parcel.id, payload: "replacement"))
        #expect(provider.calls == 1)
        #expect(store.tracked(parcel.id)?.parcel.qrCode == nil)
        #expect(store.sharedParcel(parcel.id)?.qrCode == nil)
        let widget = WidgetData.make(from: store.listInput())
        #expect(!widget.parcels.isEmpty && widget.parcels.allSatisfy { $0.importedPickupQR == nil })
        let config = try #require(store.exportConfig())
        #expect(!String(decoding: config, as: UTF8.self).contains("original-QR"))
        store = harness.makeStore()
        await store.refreshAccount(account.id)
        #expect(store.detail(for: parcel.id)?.qrPayload == payload)
        #expect(store.detail(for: parcel.id)?.hasImportedPickupQR == true)
        store.setPickedUp(parcel.id, pickedUp: true)
        #expect(store.detail(for: parcel.id)?.qrPayload == nil)
        #expect(!store.setOrlenPickupQR(parcel.id, payload: "late"))
        await store.refreshAccount(account.id)
        store.setPickedUp(parcel.id, pickedUp: false)
        #expect(store.detail(for: parcel.id)?.qrPayload == payload)
        #expect(store.setOrlenPickupQR(parcel.id, payload: nil))
        #expect(store.detail(for: parcel.id)?.qrPayload == nil)
        #expect(store.detail(for: parcel.id)?.pickupCode == parcel.pickupCode)
        #expect(harness.makeStore().tracked(parcel.id)?.importedPickupQR == nil)
    }

    @Test func rejectInvalidScansAndRemoveStaleCodesOnRefresh() async throws {
        let parcel = locker()
        for reason in ["pin", "point", "delivery", "carrierQR", "archive"] {
            let provider = FakeProvider(.orlen, parcels: [parcel])
            let harness = Harness(providers: [provider])
            let store = harness.makeStore()
            let account = try harness.addAccount(store, carrier: .orlen)
            await store.refreshAccount(account.id)
            for invalid in ["", "   ", "a\0b", String(repeating: "ó", count: 513)] {
                #expect(!store.setOrlenPickupQR(parcel.id, payload: invalid))
            }
            #expect(store.setOrlenPickupQR(parcel.id, payload: "from-screenshot"))
            var updated = parcel
            switch reason {
            case "pin": updated.pickupCode = "777888"
            case "point": updated.pickupPoint = PickupPoint(name: "Different APM")
            case "delivery": updated.status = .delivered
            case "carrierQR": updated.qrCode = "official"
            default: updated.archivedByCarrier = true
            }
            provider.set([updated])
            harness.clock.advance(60)
            await store.refreshAccount(account.id)
            #expect(store.tracked(parcel.id)?.importedPickupQR == nil)
            #expect(store.detail(for: parcel.id)?.qrPayload == updated.qrCode)
            if reason != "pin" && reason != "point" {
                #expect(!store.setOrlenPickupQR(parcel.id, payload: "late"))
            }
        }
    }
}
