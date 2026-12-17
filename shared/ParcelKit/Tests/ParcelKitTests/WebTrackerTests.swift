import Foundation
import Testing
@testable import ParcelKit

/// Chwila zapisana z jawną strefą.
private func instant(_ iso: String) -> Date? {
    TolerantDate.parse(iso)
}

private func json(_ text: String) throws -> JSONValue {
    try JSONValue.parse(text)
}

/// Przeglądarka-atrapa: oddaje przygotowaną odpowiedź albo błąd i zapisuje, o co ją poproszono.
private final class FakeBrowser: WebPageCapture, @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<WebCaptureResult, any Error>
    private var seen: [WebCaptureRequest] = []

    init(status: Int = 200, body: String) {
        result = .success(WebCaptureResult(status: status, body: Data(body.utf8)))
    }

    init(failing error: any Error) {
        result = .failure(error)
    }

    var requests: [WebCaptureRequest] {
        lock.lock()
        defer { lock.unlock() }
        return seen
    }

    func capture(_ request: WebCaptureRequest) async throws -> WebCaptureResult {
        try next(request).get()
    }

    private func next(_ request: WebCaptureRequest) -> Result<WebCaptureResult, any Error> {
        lock.lock()
        defer { lock.unlock() }
        seen.append(request)
        return result
    }
}

/// Klient-atrapa do testów łańcucha źródeł.
private final class StubTracker: NumberTracker, @unchecked Sendable {
    enum Answer {
        case parcel(ParcelStatus)
        case unknown
        case failure(any Error)
    }

    let carrier: Carrier = .ups
    let usesBrowser: Bool
    private let available: Bool
    private let answer: Answer
    private let lock = NSLock()
    private var count = 0

    init(_ answer: Answer, available: Bool = true, usesBrowser: Bool = false) {
        self.answer = answer
        self.available = available
        self.usesBrowser = usesBrowser
    }

    var calls: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func isAvailable(keys: APIKeys) -> Bool { available }

    func track(number: String, keys: APIKeys, http: HTTPSession) async throws -> Parcel? {
        bump()
        switch answer {
        case .parcel(let status): return Parcel(carrier: .ups, trackingNumber: number, status: status)
        case .unknown: return nil
        case .failure(let error): throw error
        }
    }

    private func bump() {
        lock.lock()
        count += 1
        lock.unlock()
    }
}

private let noKeys = APIKeys()
private let session = HTTPSession(transport: FakeTransport())

/// Odpowiedzi stron śledzenia. Kształty są odtworzone z publicznych opisów i obserwacji stron — to nie są
/// dosłowne zapisy prawdziwych odpowiedzi, a dane są zmyślone.
private enum WebFixtures {
    // MARK: UPS

    /// Strona po polsku: daty „dzień/miesiąc/rok”, zegar 24-godzinny, etapy jako klucze strony.
    static let upsInTransit = #"""
    {
      "statusCode": "200",
      "statusText": "Successful",
      "isLoggedInUser": false,
      "trackedDateTime": "09/12/2026 17:04",
      "trackDetails": [{
        "errorCode": null,
        "errorText": null,
        "requestedTrackingNumber": "1Z999AA10123456784",
        "trackingNumber": "1Z999AA10123456784",
        "packageStatus": "W drodze",
        "packageStatusType": "I",
        "packageStatusCode": "005",
        "progressBarPercentage": "60",
        "scheduledDeliveryDate": "11/12/2026",
        "scheduledDeliveryDateDetail": {"monthCMSKey": "cms.stapp.dec", "dayNum": "11"},
        "deliveredDate": "",
        "deliveredTime": "",
        "receivedBy": "",
        "shipToAddress": {"city": "KRAKOW", "state": "", "zipCode": "", "country": "PL"},
        "shipFromAddress": {"city": "KOELN", "country": "DE"},
        "shipmentProgressActivities": [
          {"date": "09/12/2026", "time": "06:12", "location": "Strykow, Poland", "activityScan": "Opuszczono placówkę",
           "milestone": null, "actCode": "DP", "gmtDate": "20261209", "gmtTime": "05:12:00", "gmtOffset": "+01:00"},
          {"date": "08/12/2026", "time": "23:40", "location": "Koeln, Germany", "activityScan": "Skan eksportowy",
           "milestone": {"name": "cms.stapp.shipped", "isCurrent": true, "isCompleted": true}, "actCode": "EP",
           "gmtDate": "20261208", "gmtTime": "22:40:00", "gmtOffset": "+01:00"},
          {"date": "08/12/2026", "time": "18:05", "location": "Koeln, Germany", "activityScan": "Skan przy odbiorze",
           "milestone": null, "actCode": "PU", "gmtDate": "20261208", "gmtTime": "17:05:00", "gmtOffset": "+01:00"},
          {"date": "07/12/2026", "time": "15:30", "location": "Germany",
           "activityScan": "Nadawca utworzył etykietę, firma UPS jeszcze nie otrzymała paczki.",
           "milestone": {"name": "cms.stapp.orderReceived", "isCurrent": false, "isCompleted": true}, "actCode": "MP",
           "gmtDate": "20261207", "gmtTime": "14:30:00", "gmtOffset": "+01:00"}
        ],
        "milestones": [
          {"name": "cms.stapp.orderReceived", "isCurrent": false, "isCompleted": true},
          {"name": "cms.stapp.shipped", "isCurrent": true, "isCompleted": true},
          {"name": "cms.stapp.outForDelivery", "isCurrent": false, "isCompleted": false},
          {"name": "cms.stapp.delivered", "isCurrent": false, "isCompleted": false}
        ]
      }]
    }
    """#

    /// Strona po angielsku (USA): daty „miesiąc/dzień/rok”, zegar 12-godzinny.
    static let upsDelivered = #"""
    {
      "statusCode": "200",
      "trackDetails": [{
        "trackingNumber": "1Z999AA10123456784",
        "packageStatus": "Delivered",
        "packageStatusType": "D",
        "packageStatusCode": "011",
        "progressBarPercentage": "100",
        "scheduledDeliveryDate": "",
        "deliveredDate": "04/14/2026",
        "deliveredTime": "10:25 A.M.",
        "receivedBy": "DRIVER RELEASE",
        "shipToAddress": {"city": "LOUISVILLE", "state": "KY", "country": "US", "zipCode": "40201"},
        "shipmentProgressActivities": [
          {"date": "04/14/2026", "time": "10:25 A.M.", "location": "LOUISVILLE, KY, US", "activityScan": "Delivered",
           "milestoneName": "cms.stapp.delivered", "actCode": "KB", "gmtDate": "20260414", "gmtTime": "14:25:00", "gmtOffset": "-04:00"},
          {"date": "04/14/2026", "time": "6:02 A.M.", "location": "Louisville, KY, United States", "activityScan": "Out For Delivery Today",
           "milestoneName": "cms.stapp.outForDelivery", "actCode": "OT", "gmtDate": "20260414", "gmtTime": "10:02:00", "gmtOffset": "-04:00"},
          {"date": "04/07/2026", "time": "11:53 A.M.", "location": "Shenzhen, China", "activityScan": "Pickup Scan",
           "milestoneName": "cms.stapp.shipped", "actCode": "OR", "gmtDate": "20260407", "gmtTime": "03:53:12", "gmtOffset": "+08:00"},
          {"date": "04/06/2026", "time": "9:15 P.M.", "location": "China", "activityScan": "Shipper created a label, UPS has not received the package yet.",
           "milestoneName": "cms.stapp.orderReceived", "actCode": "MP", "gmtDate": "20260406", "gmtTime": "13:15:00", "gmtOffset": "+08:00"}
        ]
      }]
    }
    """#

    /// Typ statusu mówi tylko „w drodze”; o wydaniu do doręczenia mówi opis i bieżący etap.
    static let upsOutForDelivery = #"""
    {
      "statusCode": "200",
      "trackDetails": [{
        "packageStatus": "Out for Delivery",
        "packageStatusType": "I",
        "scheduledDeliveryDate": "10/12/2026",
        "shipmentProgressActivities": [
          {"date": "10/12/2026", "time": "07:41", "location": "Krakow, Poland", "activityScan": "Out For Delivery Today", "actCode": "OT"},
          {"date": "09/12/2026", "time": "22:15", "location": "Strykow, Poland", "activityScan": "Departed from Facility", "actCode": "DP"}
        ],
        "milestones": [
          {"name": "Label Created", "isCurrent": false, "isCompleted": true},
          {"name": "Shipped", "isCurrent": false, "isCompleted": true},
          {"name": "Out for Delivery", "isCurrent": true, "isCompleted": true},
          {"name": "Delivered", "isCurrent": false, "isCompleted": false}
        ]
      }]
    }
    """#

    static let upsAccessPoint = #"""
    {
      "statusCode": "200",
      "trackDetails": [{
        "packageStatus": "Dostarczono do punktu UPS Access Point™",
        "packageStatusType": "D",
        "deliveredDate": "09/12/2026",
        "deliveredTime": "12:30",
        "shipmentProgressActivities": [
          {"date": "09/12/2026", "time": "12:30", "location": "Krakow, Poland",
           "activityScan": "Dostarczono do punktu UPS Access Point™ — oczekuje na odbiór przez klienta", "actCode": "ZP",
           "milestone": {"name": "cms.stapp.delivered"}},
          {"date": "09/12/2026", "time": "07:10", "location": "Krakow, Poland", "activityScan": "Wydano do doręczenia", "actCode": "OT",
           "milestone": {"name": "cms.stapp.outForDelivery"}}
        ]
      }]
    }
    """#

    static let upsNotFound = #"""
    {"statusCode": "200", "statusText": "Successful", "trackDetails": [{
      "errorCode": "504", "errorText": "Nie znaleziono numeru śledzenia", "requestedTrackingNumber": "1Z0000000000000000",
      "trackingNumber": "1Z0000000000000000", "packageStatus": null, "packageStatusType": null, "shipmentProgressActivities": null
    }]}
    """#

    static let upsRefused = #"{"statusCode": "403", "statusText": "Forbidden", "trackDetails": null}"#

    // MARK: FedEx

    static let fedexInTransit = #"""
    {
      "transactionId": "0c5c0f6e-0000-4000-8000-000000000000",
      "output": {
        "packages": [{
          "trackingNbr": "776543210987",
          "trackingQualifier": "12029~776543210987~FDEG",
          "trackingCarrierCd": "FDXE",
          "keyStatus": "In transit",
          "keyStatusCD": "IT",
          "mainStatus": "On the way",
          "statusWithDetails": "On the way; MEMPHIS, TN",
          "statusBarCD": "IT",
          "shipDt": "2026-12-07T00:00:00-06:00",
          "pickupDt": "2026-12-07T16:20:00-06:00",
          "estDeliveryDt": "2026-12-10T12:00:00+01:00",
          "actDeliveryDt": "",
          "estDelTimeWindow": {"estDelTmWindowStart": "2026-12-10T09:00:00+01:00", "estDelTmWindowEnd": "2026-12-10T12:00:00+01:00"},
          "shipperCity": "AUSTIN",
          "recipientCity": "KRAKOW",
          "isNotFound": false,
          "errorList": [{"code": "", "message": ""}],
          "scanEventList": [
            {"date": "2026-12-08", "time": "03:14:00", "gmtOffset": "-06:00", "status": "Departed FedEx hub", "statusCD": "DP",
             "scanLocation": "MEMPHIS, TN", "scanDetails": ""},
            {"date": "2026-12-07", "time": "22:40:00", "gmtOffset": "-06:00", "status": "Arrived at FedEx hub", "statusCD": "AR",
             "scanLocation": "MEMPHIS, TN", "scanDetails": ""},
            {"date": "2026-12-07", "time": "16:20:00", "gmtOffset": "-06:00", "status": "Picked up", "statusCD": "PU",
             "scanLocation": "AUSTIN, TX", "scanDetails": "Package received after FedEx cutoff"},
            {"date": "2026-12-07", "time": "09:02:00", "gmtOffset": "-06:00", "status": "Shipment information sent to FedEx", "statusCD": "OC",
             "scanLocation": "", "scanDetails": ""}
          ]
        }]
      }
    }
    """#

    static let fedexDelivered = #"""
    {"output": {"packages": [{
      "trackingNbr": "776543210987", "keyStatus": "Delivered", "keyStatusCD": "DL",
      "actDeliveryDt": "2026-12-09T11:32:00+01:00", "estDeliveryDt": "2026-12-09T18:00:00+01:00",
      "scanEventList": [
        {"date": "2026-12-09", "time": "11:32:00", "gmtOffset": "+01:00", "status": "Delivered", "statusCD": "DL", "scanLocation": "KRAKOW PL"},
        {"date": "2026-12-09", "time": "08:05:00", "gmtOffset": "+01:00", "status": "On FedEx vehicle for delivery", "statusCD": "OD", "scanLocation": "KRAKOW PL"}
      ]
    }]}}
    """#

    static let fedexNotFound = #"""
    {"output": {"packages": [{
      "trackingNbr": "000000000000", "keyStatus": "", "keyStatusCD": "", "isNotFound": true,
      "errorList": [{"code": "1041", "message": "This tracking number cannot be found. Please check the number or contact the sender."}],
      "scanEventList": []
    }]}}
    """#

    static let fedexBadNumber =
        #"{"transactionId":"x","errors":[{"code":"TRACKING.TRACKINGNUMBER.NOTFOUND","message":"Tracking number cannot be found."}]}"#
}

// MARK: - UPS

@Suite struct UPSWebTrackerTests {
    @Test func opensThePublicPageAndWaitsForItsStatusRequest() async throws {
        let browser = FakeBrowser(body: WebFixtures.upsInTransit)
        let parcel = try await UPSWebNumberTracker(browser: browser).track(number: "1z 999 aa1 01 2345 6784", keys: noKeys, http: session)

        let request = try #require(browser.requests.first)
        #expect(browser.requests.count == 1)
        #expect(request.pageURL == Carrier.ups.trackingPageURL(for: "1Z999AA10123456784"))
        #expect(request.responseMarker == "/track/api/Track/GetStatus")
        #expect(parcel?.trackingNumber == "1Z999AA10123456784")
        #expect(UPSWebNumberTracker(browser: browser).usesBrowser)
        // Strona nie potrzebuje kluczy.
        #expect(UPSWebNumberTracker(browser: browser).isAvailable(keys: noKeys))
    }

    @Test func readsAPolishPage() throws {
        let parcel = try #require(try UPSWebNumberTracker.parcel(from: json(WebFixtures.upsInTransit), number: "1Z999AA10123456784"))
        #expect(parcel.carrier == .ups)
        #expect(parcel.status == .inTransit)
        #expect(parcel.statusText == "W drodze")
        #expect(parcel.rawStatus == "I")
        #expect(parcel.originPlace == "KOELN")
        #expect(parcel.destinationPlace == "KRAKOW")
        #expect(parcel.isInternational == true)
        // Termin „11/12/2026” to 11 grudnia: kolejność dnia i miesiąca wynika z dat GMT zdarzeń.
        #expect(parcel.etaFrom == instant("2026-12-11T00:00:00+01:00"))
        #expect(parcel.deliveredAt == nil)

        #expect(parcel.events.map(\.title) == [
            "Opuszczono placówkę", "Skan eksportowy", "Skan przy odbiorze",
            "Nadawca utworzył etykietę, firma UPS jeszcze nie otrzymała paczki.",
        ])
        #expect(parcel.events.map(\.code) == ["DP", "EP", "PU", "MP"])
        // Etap strony przechodzi na kolejne zdarzenia, aż zacznie się następny; bez etapu decyduje kod zdarzenia.
        #expect(parcel.events.map(\.status) == [.inTransit, .inTransit, .created, .created])
        #expect(parcel.events.first?.date == instant("2026-12-09T05:12:00Z"))
        #expect(parcel.events.first?.place == "Strykow, Poland")
        #expect(parcel.shippedAt == instant("2026-12-08T22:40:00Z"))
    }

    @Test func readsInternationalScheduleWithoutFullDate() throws {
        let response = try json(#"""
        {"trackedDateTime":"15/12/2026 10:00","trackDetails":[{
          "packageStatusType":"I","scheduledDeliveryDate":"",
          "scheduledDeliveryDateDetail":{"monthCMSKey":"cms.stapp.dec","dayNum":"18"},
          "packageStatusTime":"08:30 - 12:30",
          "shipFromAddress":{"country":"IT"},"shipToAddress":{"country":"PL"}
        }]}
        """#)
        let parcel = try #require(try UPSWebNumberTracker.parcel(from: response, number: "DEMO"))
        #expect(parcel.isInternational == true)
        #expect(parcel.etaFrom == instant("2026-12-18T08:30:00+01:00"))
        #expect(parcel.etaTo == instant("2026-12-18T12:30:00+01:00"))
    }

    @Test func readsUSWindowInDestinationTimeAndRollsOverYear() throws {
        let response = try json(#"""
        {"trackDetails":[{
          "packageStatusType":"I",
          "shipmentProgressActivities":[{"gmtDate":"20261230","activityScan":"Departed"}],
          "scheduledDeliveryDateDetail":{"monthCMSKey":"cms.stapp.jan","dayNum":4},
          "scheduledDeliveryTime":"9:15 A.M. – 1:15 P.M.",
          "shipmentGMTInfo":{"shipFromGMTOffset":"+01:00","shipToGMTOffset":"-05:00"}
        }]}
        """#)
        let parcel = try #require(try UPSWebNumberTracker.parcel(from: response, number: "DEMO"))
        #expect(parcel.isInternational == nil)
        #expect(parcel.etaFrom == instant("2027-01-04T14:15:00Z"))
        #expect(parcel.etaTo == instant("2027-01-04T18:15:00Z"))
    }

    @Test func invalidWindowKeepsOnlyDateAndIgnoresInvalidCMSDate() throws {
        let response = try json(#"""
        {"trackDetails":[{
          "packageStatusType":"I","scheduledDeliveryDate":"2026-07-14","packageStatusTime":"15:00 - 10:00",
          "shipFromAddress":{"country":"PL"},"shipToAddress":{"country":"PL"}
        }]}
        """#)
        let parcel = try #require(try UPSWebNumberTracker.parcel(from: response, number: "DEMO"))
        #expect(parcel.isInternational == false)
        #expect(parcel.etaFrom == instant("2026-07-14T00:00:00+02:00"))
        #expect(parcel.etaTo == nil)
        let invalid = try json(#"""
        {"trackDetails":[{"packageStatusType":"I","scheduledDeliveryDateDetail":{"monthCMSKey":"cms.stapp.feb","dayNum":31}}]}
        """#)
        let undated = try #require(try UPSWebNumberTracker.parcel(from: invalid, number: "DEMO"))
        #expect(undated.etaFrom == nil)
    }

    @Test func upsDoubleEscapedSummaryAndPlacesArePlainText() throws {
        let response = try json(#"""
        {"trackDetails":[{"packageStatusType":"X","packageStatus":"W drodze: Op&amp;#243;źniona",
          "shipFromAddress":{"city":"&Lstrok;&oacute;d&zacute;"},"shipToAddress":{"city":"Gda&amp;nacute;sk"},
          "shipmentProgressActivities":[{"activityScan":"Op&amp;#xF3;źnienie","location":"Krak&#243;w, Poland"}]}]}
        """#)
        let parcel = try #require(try UPSWebNumberTracker.parcel(from: response, number: "DEMO"))
        #expect(parcel.statusText == "W drodze: Opóźniona")
        #expect(parcel.status == .exception)
        #expect(parcel.events.first?.title == "Opóźnienie")
        #expect(parcel.events.first?.status == .exception)
        #expect(parcel.events.first?.place == "Kraków, Poland")
        #expect(parcel.originPlace == "Łódź" && parcel.destinationPlace == "Gdańsk")
        #expect(UPSWebNumberTracker.milestoneStatus("W dor&amp;#281;czeniu") == .outForDelivery)
        #expect(MarkupEntities.decodeLabel("A & B &unknown; &#0; &amp;amp;#243;") == "A & B &unknown; &#0; &#243;")
    }

    @Test func newestTransitScanConfirmsCustomsClearanceDespiteExceptionType() throws {
        let response = try json(#"""
        {"trackDetails":[{"packageStatusType":"X","packageStatus":"Przesyłka przeszła odprawę celną",
          "shipmentProgressActivities":[
            {"gmtDate":"20260203","gmtTime":"10:10:00","activityScan":"Paczka jest op&#243;źniona w transporcie."},
            {"gmtDate":"20260203","gmtTime":"10:20:00","activityScan":"Twoja paczka jest w drodze."}
          ]}]}
        """#)
        let parcel = try #require(try UPSWebNumberTracker.parcel(from: response, number: "DEMO"))
        #expect(parcel.status == .inTransit)
        #expect(parcel.statusText == "Twoja paczka jest w drodze.")
        #expect(parcel.rawStatus == "X")
        #expect(parcel.events.map(\.status) == [.inTransit, .exception])
        #expect(parcel.events.last?.title == "Paczka jest opóźniona w transporcie.")
    }

    @Test func newDelayOrSpecificAlertTakesPrecedenceOverTransitScan() throws {
        let delayed = try json(#"""
        {"trackDetails":[{"packageStatusType":"X","packageStatus":"Przesyłka przeszła odprawę celną",
          "shipmentProgressActivities":[
            {"gmtDate":"20260204","activityScan":"Paczka jest w drodze, ale wystąpiło opóźnienie."},
            {"gmtDate":"20260203","activityScan":"Twoja paczka jest w drodze."}
          ]}]}
        """#)
        let parcel = try #require(try UPSWebNumberTracker.parcel(from: delayed, number: "DEMO"))
        #expect(parcel.status == .exception)
        #expect(parcel.statusText == "Paczka jest w drodze, ale wystąpiło opóźnienie.")

        let waiting = try json(#"""
        {"trackDetails":[{"packageStatusType":"X","packageStatus":"Wymagany kontakt z odbiorcą",
          "shipmentProgressActivities":[{"activityScan":"Twoja paczka jest w drodze."}]}]}
        """#)
        #expect(try UPSWebNumberTracker.parcel(from: waiting, number: "DEMO")?.status == .exception)
    }

    @Test func readsAnAmericanPage() throws {
        let parcel = try #require(try UPSWebNumberTracker.parcel(from: json(WebFixtures.upsDelivered), number: "1Z999AA10123456784"))
        #expect(parcel.status == .delivered)
        #expect(parcel.statusText == "Delivered")
        #expect(parcel.rawStatus == "D")
        #expect(parcel.destinationPlace == "LOUISVILLE")
        #expect(parcel.events.map(\.status) == [.delivered, .outForDelivery, .inTransit, .created])
        // „Pickup Scan” to odbiór od nadawcy, a nie paczka czekająca na odbiorcę.
        #expect(parcel.events[2].title == "Pickup Scan")
        #expect(parcel.deliveredAt == instant("2026-04-14T14:25:00Z"))
        #expect(parcel.etaFrom == nil)
    }

    @Test func refinesTheCoarseStatusType() throws {
        let parcel = try #require(try UPSWebNumberTracker.parcel(from: json(WebFixtures.upsOutForDelivery), number: "1Z1"))
        #expect(parcel.status == .outForDelivery)
        #expect(parcel.rawStatus == "I")
        #expect(parcel.events.map(\.status) == [.outForDelivery, .inTransit])
        // Bez dat GMT obie liczby mogłyby być miesiącem — obowiązuje kolejność strony otwieranej po polsku.
        #expect(parcel.events.map(\.date) == [instant("2026-12-10T07:41:00+01:00"), instant("2026-12-09T22:15:00+01:00")])
        #expect(parcel.etaFrom == instant("2026-12-10T00:00:00+01:00"))
    }

    @Test func accessPointDeliveryWaitsForTheRecipient() throws {
        let parcel = try #require(try UPSWebNumberTracker.parcel(from: json(WebFixtures.upsAccessPoint), number: "1Z1"))
        #expect(parcel.status == .readyForPickup)
        #expect(parcel.events.map(\.status) == [.readyForPickup, .outForDelivery])
        // Bez dat GMT czas zdarzenia jest polski.
        #expect(parcel.events.first?.date == instant("2026-12-09T12:30:00+01:00"))
        #expect(parcel.deliveredAt == nil)

        #expect(UPSWebNumberTracker.accessPointStatus("Picked up at UPS Access Point™") == .delivered)
        #expect(UPSWebNumberTracker.accessPointStatus("Delivered to UPS Access Point™") == .readyForPickup)
        #expect(UPSWebNumberTracker.accessPointStatus("Delivered") == nil)
        #expect(UPSWebNumberTracker.accessPointStatus(nil) == nil)
    }

    @Test func unknownNumberAndRefusals() async throws {
        #expect(try UPSWebNumberTracker.parcel(from: json(WebFixtures.upsNotFound), number: "1Z0") == nil)
        #expect(try UPSWebNumberTracker.parcel(from: json(#"{"statusCode":"200","trackDetails":[]}"#), number: "1Z0") == nil)

        // Odmowa w treści: nie „nie znaleziono”, tylko błąd z opisem tego, co przyszło.
        #expect(throws: CarrierError.unexpectedResponse("strona UPS nie zwróciła danych paczki (statusCode 403; pola: statusCode, statusText, trackDetails)")) {
            _ = try UPSWebNumberTracker.parcel(from: json(WebFixtures.upsRefused), number: "1Z0")
        }
        // Blokada strony: kod HTTP i początek treści trafiają do komunikatu.
        let blocked = FakeBrowser(status: 403, body: "<html><title>Access Denied</title></html>")
        await #expect(throws: HTTPError.self) {
            _ = try await UPSWebNumberTracker(browser: blocked).track(number: "1Z1", keys: noKeys, http: session)
        }
        let limited = FakeBrowser(status: 429, body: "")
        await #expect(throws: CarrierError.rateLimited) {
            _ = try await UPSWebNumberTracker(browser: limited).track(number: "1Z1", keys: noKeys, http: session)
        }
        // Treść, która nie jest danymi (strona z wyzwaniem zamiast JSON).
        let challenge = FakeBrowser(body: "<html>Please enable JavaScript</html>")
        await #expect(throws: CarrierError.self) {
            _ = try await UPSWebNumberTracker(browser: challenge).track(number: "1Z1", keys: noKeys, http: session)
        }
        // Pusty numer nie otwiera strony.
        let idle = FakeBrowser(body: "{}")
        #expect(try await UPSWebNumberTracker(browser: idle).track(number: " - ", keys: noKeys, http: session) == nil)
        #expect(idle.requests.isEmpty)
    }

    @Test func findsDetailsOutsideTheUsualPlace() throws {
        let moved = #"{"statusCode":"200","data":{"result":{"packageStatus":"Delivered","packageStatusType":"D","shipmentProgressActivities":[]}}}"#
        let parcel = try #require(try UPSWebNumberTracker.parcel(from: json(moved), number: "1Z1"))
        #expect(parcel.status == .delivered)

        // Wpis bez statusu, historii i kodu błędu: kształt się zmienił — komunikat pokazuje szkielet danych.
        let renamed = #"{"statusCode":"200","trackDetails":[{"trackingNumber":"1Z1","state":{"code":"I"},"scans":[{"when":"x"}]}]}"#
        #expect(throws: CarrierError.unexpectedResponse("strona UPS zwróciła dane w nieznanym kształcie: {scans:[{when}],state:{code},trackingNumber}")) {
            _ = try UPSWebNumberTracker.parcel(from: json(renamed), number: "1Z1")
        }
    }

    @Test func outlineShowsFieldNamesWithoutValues() throws {
        let result = WebCaptureResult(status: 200, body: Data(WebFixtures.upsDelivered.utf8))
        let outline = try #require(result.outline())
        #expect(outline.hasPrefix("{statusCode,trackDetails:[{deliveredDate,deliveredTime,packageStatus,"))
        #expect(outline.contains("shipToAddress:{city,country,state,zipCode}"))
        #expect(outline.contains("shipmentProgressActivities:[{actCode,activityScan,date,gmtDate,gmtOffset,gmtTime,location,milestoneName,time}]"))
        // Żadnych wartości: ani numeru, ani miejscowości, ani odbiorcy.
        for value in ["1Z999AA10123456784", "LOUISVILLE", "DRIVER RELEASE", "Delivered"] {
            #expect(!outline.contains(value))
        }
        #expect(result.outline(limit: 20) == "{statusCode,trackDet…")
        #expect(WebCaptureResult(status: 200, body: Data(#"{"a":null,"b":[],"c":[1,2],"d":[[{"e":1}]]}"#.utf8)).outline() == "{a?,b:[],c:[…],d:[[{e}]]}")
        #expect(WebCaptureResult(status: 200, body: Data("<html>".utf8)).outline() == nil)
        #expect(WebCaptureResult(status: 200, body: Data("12".utf8)).outline() == nil)
        // Głębokie zagnieżdżenie jest ucinane.
        #expect(WebTracking.outline(try json(#"{"a":{"b":{"c":{"d":1}}}}"#), depth: 2) == "{a:{b:{…}}}")
    }

    @Test func dateHelpers() {
        #expect(UPSWebNumberTracker.clock("10:25 A.M.") == 10 * 3600 + 25 * 60)
        #expect(UPSWebNumberTracker.clock("9:15 P.M.") == 21 * 3600 + 15 * 60)
        #expect(UPSWebNumberTracker.clock("12:05 AM") == 5 * 60)
        #expect(UPSWebNumberTracker.clock("12:05 PM") == 12 * 3600 + 5 * 60)
        #expect(UPSWebNumberTracker.clock("22:15") == 22 * 3600 + 15 * 60)
        #expect(UPSWebNumberTracker.clock("14:25:30") == 14 * 3600 + 25 * 60 + 30)
        #expect(UPSWebNumberTracker.clock("25:00") == nil)
        #expect(UPSWebNumberTracker.clock("") == nil)
        #expect(UPSWebNumberTracker.clock(nil) == nil)

        #expect(UPSWebNumberTracker.zoneOffset("+08:00") == 8 * 3600)
        #expect(UPSWebNumberTracker.zoneOffset("-04:30") == -(4 * 3600 + 30 * 60))
        #expect(UPSWebNumberTracker.zoneOffset("08:00") == nil)
        #expect(UPSWebNumberTracker.zoneOffset(nil) == nil)

        // Przesunięcie strefy przy zdarzeniu ma pierwszeństwo przed czasem polskim.
        #expect(UPSWebNumberTracker.localDate("04/07/2026", time: "11:53 A.M.", offset: "+08:00", dayFirst: false) == instant("2026-04-07T03:53:00Z"))
        #expect(UPSWebNumberTracker.localDate("07.04.2026", time: "11:53", offset: nil, dayFirst: true) == instant("2026-04-07T11:53:00+02:00"))
        #expect(UPSWebNumberTracker.localDate("2026-04-07", time: nil, offset: nil, dayFirst: true) == instant("2026-04-07T00:00:00+02:00"))
        // Zapis sprzeczny z przyjętą kolejnością jest czytany odwrotnie.
        #expect(UPSWebNumberTracker.localDate("04/14/2026", time: nil, offset: nil, dayFirst: true) == instant("2026-04-14T00:00:00+02:00"))
        #expect(UPSWebNumberTracker.localDate("14/14/2026", time: nil, offset: nil, dayFirst: true) == nil)
        #expect(UPSWebNumberTracker.localDate("", time: "10:00", offset: nil, dayFirst: true) == nil)
        #expect(UPSWebNumberTracker.localDate("jutro", time: nil, offset: nil, dayFirst: true) == nil)
    }

    @Test func dayAndMonthOrderComesFromTheData() throws {
        func order(_ activities: String, extra: String = "") throws -> Bool {
            UPSWebNumberTracker.isDayFirst(try json(#"{"shipmentProgressActivities":[\#(activities)]\#(extra)}"#))
        }
        // Data GMT rozstrzyga, także gdy obie liczby mogłyby być miesiącem.
        #expect(try order(#"{"date":"04/07/2026","gmtDate":"20260407"}"#) == false)
        #expect(try order(#"{"date":"07/04/2026","gmtDate":"20260407"}"#))
        // Zdarzenie tuż po północy czasu lokalnego ma datę GMT o dzień wcześniejszą.
        #expect(try order(#"{"date":"04/08/2026","gmtDate":"20260407"}"#) == false)
        // Taki sam dzień i miesiąc niczego nie rozstrzyga — decyduje następne zdarzenie.
        #expect(try order(#"{"date":"05/05/2026","gmtDate":"20260505"},{"date":"05/06/2026","gmtDate":"20260506"}"#) == false)
        // Bez dat GMT: liczba większa niż 12 nie jest miesiącem.
        #expect(try order(#"{"date":"04/14/2026"}"#) == false)
        #expect(try order(#"{"date":"14/04/2026"}"#))
        #expect(try order("", extra: #","deliveredDate":"04/14/2026""#) == false)
        // Nic nie rozstrzyga: strona jest otwierana po polsku.
        #expect(try order(#"{"date":"04/07/2026"}"#))
        #expect(try order(""))
    }

    @Test func statusFromMilestonesAndWording() {
        #expect(UPSWebNumberTracker.milestoneStatus("cms.stapp.outForDelivery") == .outForDelivery)
        #expect(UPSWebNumberTracker.milestoneStatus("Out for Delivery") == .outForDelivery)
        #expect(UPSWebNumberTracker.milestoneStatus("cms.stapp.delivered") == .delivered)
        #expect(UPSWebNumberTracker.milestoneStatus("Doręczono") == .delivered)
        #expect(UPSWebNumberTracker.milestoneStatus("cms.stapp.orderReceived") == .created)
        #expect(UPSWebNumberTracker.milestoneStatus("Label Created") == .created)
        #expect(UPSWebNumberTracker.milestoneStatus("We Have Your Package") == .inTransit)
        #expect(UPSWebNumberTracker.milestoneStatus("On the Way") == .inTransit)
        #expect(UPSWebNumberTracker.milestoneStatus("cms.stapp.shipped") == .inTransit)
        #expect(UPSWebNumberTracker.milestoneStatus("coś nowego") == nil)
        #expect(UPSWebNumberTracker.milestoneStatus(nil) == nil)

        #expect(UPSWebNumberTracker.textStatus("Pickup Scan") == .inTransit)
        #expect(UPSWebNumberTracker.textStatus("Shipment Ready for UPS") == .created)
        #expect(UPSWebNumberTracker.textStatus("Delivered") == .delivered)
        #expect(UPSWebNumberTracker.textStatus("A late flight has caused a delay.") == .exception)
        #expect(UPSWebNumberTracker.textStatus("") == nil)

        #expect(UPSWebNumberTracker.activityStatus("mp") == .created)
        #expect(UPSWebNumberTracker.activityStatus("AR") == .inTransit)
        #expect(UPSWebNumberTracker.activityStatus("KB") == nil)
        #expect(UPSWebNumberTracker.activityStatus(nil) == nil)
    }
}

// MARK: - DHL

@Suite struct DHLWebTrackerTests {
    @Test func opensThePageThatStartsTheSearch() async throws {
        let browser = FakeBrowser(body: TrackerFixtures.dhlShipment)
        let viaPage = try await DHLWebNumberTracker(browser: browser).track(number: "00340434292135100186", keys: noKeys, http: session)

        let request = try #require(browser.requests.first)
        #expect(request.pageURL.absoluteString == "https://www.dhl.com/pl-pl/home/tracking.html?tracking-id=00340434292135100186&submit=1")
        #expect(request.responseMarker == "/utapi")
        #expect(DHLWebNumberTracker(browser: browser).isAvailable(keys: noKeys))

        // Strona odpowiada w kształcie oficjalnego API, więc wynik jest taki sam jak z kluczem.
        let viaAPI = DHLUnifiedNumberTracker.parcel(from: try json(TrackerFixtures.dhlShipment), number: "00340434292135100186")
        #expect(viaPage != nil)
        #expect(viaPage == viaAPI)
    }

    @Test func unknownNumberAndUnexpectedAnswers() async throws {
        let missing = FakeBrowser(status: 404, body: TrackerFixtures.dhlNotFound)
        #expect(try await DHLWebNumberTracker(browser: missing).track(number: "123", keys: noKeys, http: session) == nil)
        // Ten sam opis z kodem 200 i pusta lista też znaczą „nie znaleziono”.
        #expect(try DHLWebNumberTracker.parcel(from: json(TrackerFixtures.dhlNotFound), number: "123") == nil)
        #expect(try DHLWebNumberTracker.parcel(from: json(#"{"shipments":[]}"#), number: "123") == nil)

        #expect(throws: CarrierError.unexpectedResponse("strona DHL nie zwróciła danych paczki (pola: message, ok)")) {
            _ = try DHLWebNumberTracker.parcel(from: json(#"{"ok":false,"message":"busy"}"#), number: "123")
        }
        #expect(throws: CarrierError.unexpectedResponse("strona DHL zwróciła dane w nieznanym kształcie: {id,state:{code},steps:[{a}]}")) {
            _ = try DHLWebNumberTracker.parcel(from: json(#"{"shipments":[{"id":"1","state":{"code":"transit"},"steps":[{"a":1}]}]}"#), number: "123")
        }
        let blocked = FakeBrowser(status: 403, body: "Forbidden")
        await #expect(throws: HTTPError.self) {
            _ = try await DHLWebNumberTracker(browser: blocked).track(number: "123", keys: noKeys, http: session)
        }
    }

    @Test func findsShipmentsInsideAWrapper() throws {
        let wrapped = try json(#"{"data":"# + TrackerFixtures.dhlShipment + "}")
        let parcel = try DHLWebNumberTracker.parcel(from: wrapped, number: "00340434292135100186")
        #expect(parcel == DHLUnifiedNumberTracker.parcel(from: try json(TrackerFixtures.dhlShipment), number: "00340434292135100186"))
        #expect(parcel != nil)
    }
}

// MARK: - FedEx

@Suite struct FedExWebTrackerTests {
    @Test func readsThePageAnswer() async throws {
        let browser = FakeBrowser(body: WebFixtures.fedexInTransit)
        let found = try await FedExWebNumberTracker(browser: browser).track(number: "7765 4321 0987", keys: noKeys, http: session)
        let parcel = try #require(found)

        let request = try #require(browser.requests.first)
        #expect(request.pageURL == Carrier.fedex.trackingPageURL(for: "776543210987"))
        #expect(request.responseMarker == "/track/v2/shipments")

        #expect(parcel.carrier == .fedex)
        #expect(parcel.trackingNumber == "776543210987")
        #expect(parcel.status == .inTransit)
        #expect(parcel.rawStatus == "IT")
        #expect(parcel.statusText == "In transit")
        #expect(parcel.originPlace == "AUSTIN")
        #expect(parcel.destinationPlace == "KRAKOW")
        #expect(parcel.etaFrom == instant("2026-12-10T09:00:00+01:00"))
        #expect(parcel.etaTo == instant("2026-12-10T12:00:00+01:00"))
        #expect(parcel.shippedAt == instant("2026-12-07T16:20:00-06:00"))
        #expect(parcel.deliveredAt == nil)

        #expect(parcel.events.map(\.code) == ["DP", "AR", "PU", "OC"])
        #expect(parcel.events.map(\.status) == [.inTransit, .inTransit, .inTransit, .created])
        #expect(parcel.events.first?.date == instant("2026-12-08T03:14:00-06:00"))
        #expect(parcel.events.first?.place == "MEMPHIS, TN")
        #expect(parcel.events[2].detail == "Package received after FedEx cutoff")
        #expect(parcel.events[3].place == nil)
    }

    @Test func deliveredParcel() throws {
        let parcel = try #require(try FedExWebNumberTracker.parcel(from: json(WebFixtures.fedexDelivered), number: "776543210987"))
        #expect(parcel.status == .delivered)
        #expect(parcel.deliveredAt == instant("2026-12-09T11:32:00+01:00"))
        // Po doręczeniu planowany termin nie ma już znaczenia.
        #expect(parcel.etaFrom == nil)
        #expect(parcel.events.map(\.status) == [.delivered, .outForDelivery])
    }

    @Test func unknownNumberAndRefusals() async throws {
        #expect(try FedExWebNumberTracker.parcel(from: json(WebFixtures.fedexNotFound), number: "0") == nil)
        #expect(try FedExWebNumberTracker.parcel(from: json(#"{"output":{"packages":[]}}"#), number: "0") == nil)

        let badNumber = FakeBrowser(status: 400, body: WebFixtures.fedexBadNumber)
        #expect(try await FedExWebNumberTracker(browser: badNumber).track(number: "0", keys: noKeys, http: session) == nil)
        let missing = FakeBrowser(status: 404, body: "")
        #expect(try await FedExWebNumberTracker(browser: missing).track(number: "0", keys: noKeys, http: session) == nil)

        // Inny błąd 400 i blokada to nie „nie znaleziono”.
        let invalid = FakeBrowser(status: 400, body: #"{"errors":[{"code":"INVALID.INPUT.EXCEPTION","message":"Invalid field value"}]}"#)
        await #expect(throws: HTTPError.self) {
            _ = try await FedExWebNumberTracker(browser: invalid).track(number: "0", keys: noKeys, http: session)
        }
        let blocked = FakeBrowser(status: 403, body: "Access Denied")
        await #expect(throws: HTTPError.self) {
            _ = try await FedExWebNumberTracker(browser: blocked).track(number: "0", keys: noKeys, http: session)
        }
        #expect(throws: CarrierError.unexpectedResponse("strona FedEx nie zwróciła danych paczki (pola: transactionId)")) {
            _ = try FedExWebNumberTracker.parcel(from: json(#"{"transactionId":"x"}"#), number: "0")
        }
        // Paczka bez statusu, historii i kodu błędu: kształt się zmienił — komunikat pokazuje szkielet danych.
        let renamed = #"{"output":{"packages":[{"trackingNbr":"1","state":{"code":"IT"},"scans":[{"when":"2026-12-08"}],"note":null}]}}"#
        #expect(throws: CarrierError.unexpectedResponse(
            "strona FedEx zwróciła dane w nieznanym kształcie: {note?,scans:[{when}],state:{code},trackingNbr}")) {
            _ = try FedExWebNumberTracker.parcel(from: json(renamed), number: "1")
        }
    }

    @Test func scanDates() throws {
        func date(_ fields: String) throws -> Date? {
            FedExWebNumberTracker.scanDate(try json("{\(fields)}"))
        }
        #expect(try date(#""date":"2026-12-08","time":"03:14:00","gmtOffset":"-06:00""#) == instant("2026-12-08T09:14:00Z"))
        // Bez przesunięcia strefy czas jest polski.
        #expect(try date(#""date":"2026-12-08","time":"03:14:00""#) == instant("2026-12-08T03:14:00+01:00"))
        #expect(try date(#""date":"2026-12-08T14:01:00-05:00","time":"zignorowane""#) == instant("2026-12-08T19:01:00Z"))
        #expect(try date(#""date":"2026-12-08""#) == instant("2026-12-08T00:00:00+01:00"))
        #expect(try date(#""time":"03:14:00""#) == nil)
    }
}

// MARK: - Przebieg pobrania

@Suite struct WebCaptureProgressTests {
    private func progress(timeout: TimeInterval = 20) -> WebCaptureProgress {
        let page = URL(string: "https://www.ups.com/track?loc=pl_PL&tracknum=1Z999AA10123456784")!
        return WebCaptureProgress(request: WebCaptureRequest(pageURL: page, responseMarker: "/track/api/Track/GetStatus", timeout: timeout))
    }

    @Test func dataAnswerEndsTheWait() {
        var state = progress()
        // Inne zapytania strony nie są wynikiem.
        #expect(state.sawResponse(url: "https://www.ups.com/track/api/WemsData/GetLookupData", status: 200, body: "{}") == nil)
        let result = state.sawResponse(url: "https://webapis.ups.com/track/api/Track/GetStatus?loc=pl_PL", status: 200, body: #"{"statusCode":"200"}"#)
        #expect(result == WebCaptureResult(status: 200, body: Data(#"{"statusCode":"200"}"#.utf8)))
        #expect(result?.text == #"{"statusCode":"200"}"#)
        #expect(state.refusal == nil)
    }

    @Test func rateLimitFromPageOrTrackingResponseIsPreserved() {
        var state = progress()
        let url = "https://webapis.ups.com/track/api/Track/GetStatus"
        #expect(state.sawResponse(url: url, status: 429, body: "")?.status == 429)
        var page = progress()
        page.pageAnswered(status: 429)
        #expect(page.resultAtDeadline() == .success(WebCaptureResult(status: 429, body: Data())))
    }

    @Test func refusalWaitsForARetry() {
        var state = progress()
        #expect(state.sawResponse(url: "https://webapis.ups.com/track/api/Track/GetStatus", status: 403, body: "Access Denied") == nil)
        #expect(state.refusal?.status == 403)
        // Ponowione zapytanie z danymi wygrywa.
        #expect(state.sawResponse(url: "https://webapis.ups.com/track/api/Track/GetStatus", status: 200, body: "{}")?.status == 200)

        // Bez ponowienia wynikiem jest odmowa: jej kod i treść trafiają do dziennika.
        var refused = progress()
        _ = refused.sawResponse(url: "https://webapis.ups.com/track/api/Track/GetStatus", status: 403, body: "Access Denied")
        #expect(refused.resultAtDeadline() == .success(WebCaptureResult(status: 403, body: Data("Access Denied".utf8))))
    }

    @Test func timeoutSaysWhatThePageDid() {
        var state = progress()
        #expect(state.resultAtDeadline() == .failure(.noData(
            "Strona www.ups.com nie pobrała danych śledzenia w 20 s (strona nie odpowiedziała; strona nie wysłała żadnych zapytań)")))

        state.pageAnswered(status: 200)
        state.sawRequest("https://www.ups.com/track/api/WemsData/GetLookupData?loc=pl_PL")
        state.sawRequest("https://www.ups.com/track/api/WemsData/GetLookupData?loc=en_US")
        state.sawRequest("https://webapis.ups.com/track/api/Track/Inna/1Z999AA10123456784")
        state.sawRequest("blob:https://www.ups.com/1234")
        state.sawRequest("nie adres")
        #expect(state.requests == ["www.ups.com/track/api/WemsData/GetLookupData", "webapis.ups.com/track/api/Track/Inna/1Z999AA•••784"])
        #expect(state.resultAtDeadline() == .failure(.noData(
            "Strona www.ups.com nie pobrała danych śledzenia w 20 s (odpowiedź strony: HTTP 200; zapytania strony: "
                + "www.ups.com/track/api/WemsData/GetLookupData, webapis.ups.com/track/api/Track/Inna/1Z999AA•••784)")))

        // Zapytanie o dane bez odpowiedzi (błąd sieci na stronie) to też brak danych, nie „HTTP 0”.
        _ = state.sawResponse(url: "https://webapis.ups.com/track/api/Track/GetStatus", status: 0, body: "")
        guard case .failure(.noData(let message)) = state.resultAtDeadline() else {
            Issue.record("oczekiwano braku danych")
            return
        }
        #expect(message.contains("zapytanie o dane nie dostało odpowiedzi"))
    }

    @Test func onlyFramesOfTheCarrierSiteAreTrusted() {
        let state = progress()
        #expect(state.isSameSite(frameHost: "www.ups.com"))
        #expect(state.isSameSite(frameHost: "WebAPIs.UPS.com"))
        #expect(state.isSameSite(frameHost: "ups.com"))
        #expect(!state.isSameSite(frameHost: "ads.example.com"))
        #expect(!state.isSameSite(frameHost: "ups.com.example.org"))
        #expect(!state.isSameSite(frameHost: "notups.com"))
        #expect(!state.isSameSite(frameHost: ""))
    }

    @Test func longRequestListsAreTrimmed() {
        var state = progress(timeout: 12.4)
        for index in 0..<60 {
            state.sawRequest("https://www.ups.com/api/\(index)")
        }
        state.sawRequest("https://webapis.ups.com/track/api/Track/GetStatusV2")
        #expect(state.requests.count == 40)
        #expect(state.requests.last == "www.ups.com/api/39")
        var busy = progress()
        for index in 0..<20 {
            busy.sawRequest("https://www.ups.com/api/\(index)")
        }
        busy.sawRequest("https://webapis.ups.com/track/api/Track/GetStatusV2")
        // Adres wyglądający na zapytanie o przesyłkę idzie na początek, reszta w kolejności aż do limitu.
        #expect(busy.failureMessage("nie dała się otworzyć")
            == "Strona www.ups.com nie dała się otworzyć (strona nie odpowiedziała; zapytania strony: "
            + "webapis.ups.com/track/api/Track/GetStatusV2, "
            + (0..<11).map { "www.ups.com/api/\($0)" }.joined(separator: ", ") + ", …)")
        guard case .failure(.noData(let message)) = state.resultAtDeadline() else {
            Issue.record("oczekiwano braku danych")
            return
        }
        #expect(message.contains("w 12 s"))
    }
}

// MARK: - Łańcuch źródeł

@Suite struct FallbackTrackerTests {
    private func chain(_ trackers: StubTracker...) -> FallbackNumberTracker {
        FallbackNumberTracker(carrier: .ups, trackers: trackers)
    }

    @Test func firstSourceWithAParcelWins() async throws {
        let page = StubTracker(.parcel(.inTransit), usesBrowser: true)
        let api = StubTracker(.parcel(.delivered))
        let tracker = chain(page, api)
        #expect(tracker.usesBrowser)
        #expect(tracker.carrier == .ups)
        #expect(try await tracker.track(number: "1Z1", keys: noKeys, http: session)?.status == .inTransit)
        // Zapas nie jest odpytywany, gdy strona odpowiedziała.
        #expect(api.calls == 0)
    }

    @Test func backupAnswersWhenThePageFails() async throws {
        let page = StubTracker(.failure(WebCaptureError.noData("strona nie pobrała danych")), usesBrowser: true)
        let api = StubTracker(.parcel(.delivered))
        #expect(try await chain(page, api).track(number: "1Z1", keys: noKeys, http: session)?.status == .delivered)
        #expect(page.calls == 1)

        // „Nie znam numeru” ze strony też przekazuje pytanie dalej.
        let unknown = StubTracker(.unknown, usesBrowser: true)
        #expect(try await chain(unknown, api).track(number: "1Z1", keys: noKeys, http: session)?.status == .delivered)
    }

    @Test func unavailableSourcesAreSkipped() async throws {
        let page = StubTracker(.unknown, usesBrowser: true)
        let api = StubTracker(.parcel(.delivered), available: false)
        let tracker = chain(page, api)
        #expect(tracker.isAvailable(keys: noKeys))
        #expect(try await tracker.track(number: "1Z1", keys: noKeys, http: session) == nil)
        #expect(api.calls == 0)

        let none = chain(StubTracker(.unknown, available: false))
        #expect(!none.isAvailable(keys: noKeys))
        #expect(!none.usesBrowser)
        await #expect(throws: CarrierError.self) {
            _ = try await none.track(number: "1Z1", keys: noKeys, http: session)
        }
    }

    @Test func aFailureIsNotMistakenForAnUnknownNumber() async throws {
        let page = StubTracker(.failure(WebCaptureError.noData("strona nie pobrała danych")), usesBrowser: true)
        await #expect(throws: WebCaptureError.noData("strona nie pobrała danych")) {
            _ = try await chain(page, StubTracker(.unknown)).track(number: "1Z1", keys: noKeys, http: session)
        }
        // Gdy zawiodły wszystkie drogi, komunikat wymienia każdą przyczynę.
        let failure = HTTPError.status(503, prefix: "Przerwa")
        let api = StubTracker(.failure(failure))
        do {
            _ = try await chain(page, api).track(number: "1Z1", keys: noKeys, http: session)
            Issue.record("oczekiwano błędu")
        } catch let error as TrackingSourcesFailed {
            #expect(error.messages == ["strona nie pobrała danych", failure.userMessage])
            #expect(error.userMessage == "strona nie pobrała danych · \(failure.userMessage)")
        }
    }

    @Test func browserInBackgroundDefersInsteadOfFailing() async throws {
        let page = StubTracker(.failure(WebCaptureError.unavailable), usesBrowser: true)
        // Sama strona: paczka jest odkładana.
        await #expect(throws: TrackingDeferred()) {
            _ = try await chain(page).track(number: "1Z1", keys: noKeys, http: session)
        }
        // Zapas z kluczem odpowiada także w tle.
        #expect(try await chain(page, StubTracker(.parcel(.delivered))).track(number: "1Z1", keys: noKeys, http: session)?.status == .delivered)
        // Zapas nie zna numeru albo zawiódł: strona może jeszcze odpowiedzieć, więc to wciąż odłożenie, nie błąd.
        await #expect(throws: TrackingDeferred()) {
            _ = try await chain(page, StubTracker(.unknown)).track(number: "1Z1", keys: noKeys, http: session)
        }
        await #expect(throws: TrackingDeferred()) {
            _ = try await chain(StubTracker(.failure(HTTPError.invalidResponse)), page).track(number: "1Z1", keys: noKeys, http: session)
        }
    }

    @Test func rateLimitStopsFallbackEvenWhenTheBrowserIsUnavailable() async {
        for error in [CarrierError.rateLimited, HTTPError.status(429, prefix: "")] as [any Error] {
            let blocked = StubTracker(.failure(error))
            let page = StubTracker(.failure(WebCaptureError.unavailable), usesBrowser: true)
            let backup = StubTracker(.parcel(.delivered))
            await #expect(throws: CarrierError.rateLimited) {
                _ = try await chain(blocked, page, backup).track(number: "1Z1", keys: noKeys, http: session)
            }
            #expect(page.calls == 0)
            #expect(backup.calls == 0)
            await #expect(throws: CarrierError.rateLimited) {
                _ = try await chain(page, blocked, backup).track(number: "1Z1", keys: noKeys, http: session)
            }
            #expect(page.calls == 1)
            #expect(backup.calls == 0)
        }
    }

    @Test func registryPutsThePageFirstAndKeysLast() async throws {
        let failing = FakeBrowser(failing: WebCaptureError.noData("strona nie pobrała danych"))
        func tracker(_ carrier: Carrier) -> (any NumberTracker)? {
            NumberTrackers.tracker(for: carrier, number: "123", keys: noKeys, browser: failing)
        }
        // Z przeglądarką UPS, DHL i FedEx nie wymagają kluczy.
        for carrier in [Carrier.ups, .dhl, .fedex] {
            let chained = try #require(tracker(carrier))
            #expect(chained is FallbackNumberTracker)
            #expect(chained.carrier == carrier)
            #expect(chained.usesBrowser)
            #expect(chained.isAvailable(keys: noKeys))
        }
        // Pozostali przewoźnicy zostają przy swoich drogach.
        #expect(tracker(.inpost) is InPostNumberTracker)
        #expect(tracker(.inpost)?.usesBrowser == false)
        #expect(tracker(.gls) == nil)

        // DHL: strona zawodzi, więc odpowiada oficjalne API z kluczem użytkownika.
        let transport = FakeTransport()
        transport.on("GET", "api-eu.dhl.com/track/shipments", body: TrackerFixtures.dhlShipment)
        let withKey = APIKeys(dhlAPIKey: "klucz")
        let chained = try #require(NumberTrackers.tracker(for: .dhl, number: "00340434292135100186", keys: withKey, browser: failing))
        let parcel = try await chained.track(number: "00340434292135100186", keys: withKey, http: HTTPSession(transport: transport))
        #expect(parcel?.carrier == .dhl)
        #expect(failing.requests.count == 1)
        #expect(transport.requests(containing: "api-eu.dhl.com").count == 1)

        // Bez klucza zostaje błąd strony.
        await #expect(throws: WebCaptureError.noData("strona nie pobrała danych")) {
            _ = try await chained.track(number: "00340434292135100186", keys: noKeys, http: HTTPSession(transport: transport))
        }
    }

    @Test func fedexAsksThePolishEndpointBeforeThePage() async throws {
        let browser = FakeBrowser(body: WebFixtures.fedexInTransit)
        let chained = try #require(NumberTrackers.tracker(for: .fedex, number: "776543210987", keys: noKeys, browser: browser))

        // Przesyłka krajowa: odpowiada zwykłe zapytanie HTTP i strona nie jest otwierana.
        let domestic = FakeTransport()
        domestic.on("GET", "fds2-tracking/trck-v1/info", body: TrackerFixtures.fedexPolandHistory)
        #expect(try await chained.track(number: "776543210987", keys: noKeys, http: HTTPSession(transport: domestic)) != nil)
        #expect(browser.requests.isEmpty)

        // Międzynarodowa: krajowy endpoint nie zna numeru, więc pytamy stronę.
        let abroad = FakeTransport()
        abroad.on("GET", "fds2-tracking/trck-v1/info", status: 204)
        let parcel = try await chained.track(number: "776543210987", keys: noKeys, http: HTTPSession(transport: abroad))
        #expect(parcel?.rawStatus == "IT")
        #expect(browser.requests.count == 1)
    }
}
