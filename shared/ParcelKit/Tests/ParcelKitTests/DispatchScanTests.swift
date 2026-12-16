import Testing
@testable import ParcelKit

@Suite struct DispatchScanTests {
    @Test func scansInCarrierHistory() throws {
        func scans(_ parcel: Parcel) -> [DispatchScan] {
            parcel.events.compactMap { DispatchScan.classify($0, carrier: parcel.carrier) }
        }
        let dpd = try #require(DPDNumberTracker.parcel(fromHTML: TrackerFixtures.dpdHistory, number: "1"))
        let pocztex = try #require(try PocztaPolskaNumberTracker.parcel(fromXML: TrackerFixtures.pocztaHistory, number: "2"))
        let orlen = try #require(try OrlenNumberTracker.parcel(fromJSONP: TrackerFixtures.orlenHistory, number: "3"))
        let dhl = try #require(DHLUnifiedNumberTracker.parcel(from: try JSONValue.parse(TrackerFixtures.dhlShipment), number: "4"))
        let ups = try #require(UPSNumberTracker.parcel(from: try JSONValue.parse(TrackerFixtures.upsOutForDelivery), number: "5"))
        let fedex = try #require(FedExNumberTracker.parcel(from: try JSONValue.parse(TrackerFixtures.fedexInTransit), number: "6"))

        // Historie od najnowszego skanu. Przekazanie do doręczenia i odbiór przez adresata
        // nie są ponownym nadaniem, także w opisach bez kodów w historii DPD.
        #expect(scans(dpd) == [.moving, .collected])
        #expect(scans(pocztex) == [.moving, .deposited])
        #expect(scans(orlen) == [.moving, .deposited])
        #expect(scans(dhl) == [.moving])
        #expect(scans(ups) == [.moving, .moving, .collected])
        #expect(scans(fedex) == [.moving, .moving, .collected])
    }

    @Test func carrierCodesHaveDifferentMeanings() {
        func scan(_ carrier: Carrier, _ code: String) -> DispatchScan? {
            DispatchScan.classify(TrackingEvent(code: code, title: code), carrier: carrier)
        }
        #expect(scan(.inpost, "dispatched_by_sender") == .deposited)
        #expect(scan(.inpost, "TAKEN_BY_COURIER_FROM_POK") == .collected)
        #expect(scan(.inpost, "ADOPTED_AT_SORTING_CENTER") == .moving)
        #expect(scan(.inpost, "READY_TO_PICKUP_FROM_POK") == nil)
        #expect(scan(.orlen, "InBox") == .deposited)
        #expect(scan(.orlen, "CourierCollected") == .collected)
        #expect(scan(.orlen, "Deposited") == nil)
        #expect(scan(.dhl, "PostedAtPoint") == .deposited)
        #expect(scan(.dhl, "PickedUpByCourier") == .collected)
        #expect(scan(.dpd, "PICKED_UP") == nil)
        #expect(scan(.dpd, "RECEIVED_FROM_SENDER") == .collected)
        #expect(scan(.gls, "INWAREHOUSE") == .moving)
        #expect(scan(.allegro, "IN_TRANSIT") == nil)
        #expect(scan(.other, "PU") == nil)
    }

    @Test func onlySpecificDescriptionsConfirmMovement() {
        let depot = TrackingEvent(title: "Paczka w drodze", detail: "Paczka opuściła sortownię")
        #expect(DispatchScan.classify(depot, carrier: .gls) == .moving)
        let drop = TrackingEvent(title: "Przesyłka nadana w punkcie")
        #expect(DispatchScan.classify(drop, carrier: .allegro) == .deposited)
        let negated = TrackingEvent(title: "Przesyłka jeszcze nie nadana w punkcie")
        #expect(DispatchScan.classify(negated, carrier: .other) == nil)
        let generic = TrackingEvent(title: "W drodze", status: .inTransit)
        #expect(DispatchScan.classify(generic, carrier: .other) == nil)
        let returned = TrackingEvent(title: "Odebrana przez kuriera", status: .returned)
        #expect(DispatchScan.classify(returned, carrier: .inpost) == nil)
    }
}
