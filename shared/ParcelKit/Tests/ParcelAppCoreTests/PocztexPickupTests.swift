import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

@MainActor
@Suite struct PocztexPickupTests {
    let number = "PX0000000001"
    let message = "Przesylka PX0000000001 czeka w Sklep Test ul. Zielona 1 Miasto do 2026-12-10 Kod Odbioru: 001234"

    @Test func screenshotSelectsOneMatchingSMSAndDoesNotRetainOtherTexts() throws {
        let screen = """
        18:58
        Dziś 12:01
        Przesylka PX0000000002 czeka
        w Sklep Test ul. Zielona 1
        Miasto do 2026-12-10 Kod
        Odbioru: 111222
        Przesyłka PX0000000001 czeka
        w Sklep Test ul. Zielona 1
        Miasto do 2026-12-10 Kod
        Odbioru:001234
        Report Spam
        """
        let preview = try #require(PocztexSMSPreview(recognizedText: screen, for: number, now: testNow))
        #expect(preview.code == "001234")
        #expect(preview.address == "Sklep Test, ul. Zielona 1 Miasto")
        #expect(preview.message == message.replacingOccurrences(of: "Przesylka", with: "Przesyłka"))
        #expect(PocztexSMSPreview(recognizedText: screen, for: "PX0000000002", now: testNow)?.code == "111222")
        #expect(PocztexSMSPreview(recognizedText: screen, for: "PX0000000003", now: testNow) == nil)
        #expect(PocztexSMSPreview(recognizedText: screen, for: number, now: warsaw(2026, 12, 11)) == nil)
    }

    @Test func screenshotRejectsAmbiguousPartialOrMismatchedCodes() {
        let other = message.replacingOccurrences(of: number, with: "PX0000000002")
        let partial = "Przesylka \(number) czeka w Sklep Test "
        for invalid in [message + "\n" + message, message + " Kod Odbioru: 202020", partial + other,
                        partial + other.replacingOccurrences(of: "Przesylka", with: "Przesytka"),
                        message.replacingOccurrences(of: "001234", with: "O01234"), "Kod odbioru 123456",
                        String(repeating: " ", count: 8192) + message] {
            #expect(PocztexSMSPreview(recognizedText: invalid, for: number, now: testNow) == nil)
        }
    }

    @Test func matchesOneUnexpiredMessageAndPreservesZeros() throws {
        let accented = message.replacingOccurrences(of: "Przesylka", with: "Przesyłka\n")
        let result = try #require(PocztexPickupMessage.parse(accented, for: number, now: testNow))
        #expect(result.expiresAt == warsaw(2026, 12, 11))
        #expect(result.code == "001234")
        #expect(result.point.name == "Sklep Test")
        #expect(result.point.addressLine == "ul. Zielona 1 Miasto")
        let other = message.replacingOccurrences(of: number, with: "PX0000000002")
        for invalid in [other, message + "\n" + other, "001234", message + "5", message + " i drugi kod",
                        message.replacingOccurrences(of: "2026-12-10", with: "2026-02-31"),
                        message.replacingOccurrences(of: "001234", with: "00A234")] {
            #expect(PocztexPickupMessage.parse(invalid, for: number, now: testNow) == nil)
        }
        #expect(PocztexPickupMessage.parse(message, for: number, now: result.expiresAt) == nil)
    }

    @Test func accountBarcodeSurvivesReloadAndDisappearsWithThePIN() async throws {
        var parcel = makeParcel(.pocztex, number, .readyForPickup)
        parcel.pickupCode = "001234"
        parcel.pickupBarcode = "PP001234"
        parcel.pickupPoint = PickupPoint(name: "Sklep Test", street: "Zielona 1")
        parcel.pickupDeadline = warsaw(2026, 12, 11)
        parcel.pickupDeadlineIsDay = true
        let provider = FakeProvider(.pocztex, parcels: [parcel])
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .pocztex)
        await store.refreshAccount(account.id)
        let reopened = harness.makeStore()
        let detail = try #require(reopened.detail(for: parcel.id))
        #expect(detail.barcodePayload == "PP001234" && detail.pickupCode == "001234")
        #expect(detail.qrPayload == nil && !detail.canImportPocztexSMS)
        #expect(detail.deadlineText == DayFormatter(calendar: TolerantDate.warsawCalendar).fullDate(warsaw(2026, 12, 10)))
        let shared = try #require(reopened.sharedParcel(parcel.id, options: ParcelShareOptions(includesPickupCode: false)))
        let data = try ParcelShareCodec.encode(shared)
        let received = try ParcelShareCodec.decode(data, now: testNow).makeParcel()
        #expect(received.pickupDay == warsaw(2026, 12, 10))
        #expect(!String(decoding: data, as: UTF8.self).contains("001234"))
        #expect(!ParcelShareCodec.text(for: shared, now: testNow).contains("00:00"))
        var record = try #require(reopened.parcels.first)
        #expect(WidgetData.stripped(record).parcel.pickupBarcode == nil)
        record.detachAccount(account.id)
        #expect(record.parcel.pickupBarcode == nil && record.parcel.pickupCode == nil)
        reopened.setPickedUp(parcel.id, pickedUp: true)
        #expect(reopened.detail(for: parcel.id)?.barcodePayload == nil)
        reopened.setPickedUp(parcel.id, pickedUp: false)
        #expect(reopened.detail(for: parcel.id)?.barcodePayload == "PP001234")
        parcel.pickupCode = "333333"
        provider.set([parcel])
        await reopened.refreshAccount(account.id)
        #expect(reopened.detail(for: parcel.id)?.barcodePayload == nil)
        parcel.status = .delivered
        provider.set([parcel])
        await reopened.refreshAccount(account.id)
        #expect(reopened.detail(for: parcel.id)?.pickupCode == nil)
        #expect(reopened.detail(for: parcel.id)?.barcodePayload == nil)
    }

    @Test func localFallbackSurvivesRefreshButNeverEntersWidgetOrRawCarrierData() async throws {
        var parcel = makeParcel(.pocztex, number, .readyForPickup)
        parcel.pickupPoint = PickupPoint(name: "123456")
        let provider = FakeProvider(.pocztex, parcels: [parcel])
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .pocztex)
        await store.refreshAccount(account.id)
        let id = parcel.id
        let initial = try #require(store.detail(for: id))
        #expect(initial.pickupPoint == nil && initial.pickupCode == nil && initial.canImportPocztexSMS)
        #expect(store.setPocztexPickupSMS(id, message: message))
        let reopened = harness.makeStore()
        await reopened.refreshAccount(account.id)
        let detail = try #require(reopened.detail(for: id))
        #expect(detail.barcodePayload == nil && detail.qrPayload == nil)
        #expect(detail.hasImportedPocztexSMS && !detail.canImportPocztexSMS)
        #expect(detail.pickupCode == "001234" && detail.pickupPoint?.name == "Sklep Test")
        let record = try #require(reopened.parcels.first)
        #expect(record.parcel.pickupCode == nil && record.parcel.pickupPoint == parcel.pickupPoint)
        #expect(WidgetData.stripped(record).importedPocztexPickup == nil)
        reopened.setPickedUp(id, pickedUp: true)
        #expect(reopened.detail(for: id)?.pickupCode == nil)
        reopened.setPickedUp(id, pickedUp: false)
        #expect(reopened.detail(for: id)?.pickupCode == "001234")
        #expect(reopened.setPocztexPickupSMS(id, message: nil))
        #expect(reopened.detail(for: id)?.pickupCode == nil)
        #expect(reopened.setPocztexPickupSMS(id, message: message))
        parcel.status = .delivered
        provider.set([parcel])
        await reopened.refreshAccount(account.id)
        #expect(reopened.parcels.first?.importedPocztexPickup == nil)
        #expect(!reopened.setPocztexPickupSMS(id, message: message))
        #expect(reopened.detail(for: id)?.pickupCode == nil)
    }

    @Test func respectsCarrierCodeDirectionAndExpiryEvenOffline() async throws {
        var parcel = makeParcel(.pocztex, number, .readyForPickup)
        parcel.pickupCode = "333333"
        let provider = FakeProvider(.pocztex, parcels: [parcel, makeSent(.pocztex, "PX0000000002", .readyForPickup)])
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .pocztex)
        await store.refreshAccount(account.id)
        #expect(!store.setPocztexPickupSMS(parcel.id, message: message))
        #expect(store.setPocztexPickupSMS(parcel.id, message: message.replacingOccurrences(of: "001234", with: "333333")))
        let sent = TrackedParcel(parcel: makeSent(.pocztex, number, .readyForPickup), firstSeenAt: testNow)
        #expect(!sent.canImportPocztexSMS)
        harness.clock.advance(3 * 86400)
        store.rebuild()
        let detail = try #require(store.detail(for: parcel.id))
        #expect(!detail.hasImportedPocztexSMS && detail.pickupPoint == nil)
        #expect(detail.pickupCode == "333333")
    }
}
