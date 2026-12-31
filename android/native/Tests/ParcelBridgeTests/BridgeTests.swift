import Foundation
import ParcelAppCore
import ParcelKit
import Testing
@testable import ParcelBridge

/// Test through the same JSON boundary used by Android, including number conversions.
/// No device credentials, live carrier accounts or network access are required.
@ParcelStoreActor
private final class Client {
    let fixture: CarrierFixture
    let session: AndroidSession
    init(pointReadyAt: Int? = nil) {
        let progress = AndroidRefreshProgress()
        fixture = CarrierFixture(progress: progress, pointReadyAt: pointReadyAt)
        session = AndroidSession(transport: fixture, progress: progress)
    }
    var pro = false
    var language = "pl"

    @discardableResult
    func send(_ op: String, _ args: Object = [:], expectsError: Bool = false) async throws -> Object {
        var request = args
        request["op"] = op
        request["pro"] = pro
        request["lang"] = language
        let payload = try JSONSerialization.data(withJSONObject: request)
        let raw = await session.request(String(decoding: payload, as: UTF8.self))
        let result = try #require(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? Object)
        #expect((result["error"] != nil) == expectsError, "Unexpected result for \(op)")
        return result
    }
}

private extension Dictionary where Key == String, Value == Any {
    func rows(_ key: String) -> [Object] { self[key] as? [Object] ?? [] }
    func object(_ key: String) -> Object { self[key] as? Object ?? [:] }
}

@Suite(.serialized)
@ParcelStoreActor
struct BridgeTests {
    @Test func releaseNotesAreLocalToTheInstallationAndMarketingVersion() async throws {
        let client = Client()
        try await client.send("init")
        let current: Object = ["currentVersion": "1.0.1", "wasOnboarded": true]
        let first = try await client.send("releaseNotes", ["currentVersion": "1.0.1", "wasOnboarded": false])
        #expect(first.string("versionToRemember") == "1.0.1")
        #expect(first.rows("releaseUpdates").isEmpty)
        #expect(first.rows("allReleases").map { $0.string("version") } == ["1.0.1", "1.0"])
        let migrated = try await client.send("releaseNotes", current)
        #expect(migrated.rows("releaseUpdates").map { $0.string("version") } == ["1.0.1"])
        var repeated = current
        repeated["lastSeenVersion"] = "1.0.1"
        client.language = "en"
        let again = try await client.send("releaseNotes", repeated)
        #expect(again["versionToRemember"] == nil)
        #expect(again.rows("releaseUpdates").isEmpty)
        let notes = try #require(again.rows("allReleases").first?["items"] as? [String])
        let icons = try #require(again.rows("allReleases").first?["icons"] as? [String])
        #expect(icons.count == notes.count)
        let history = L10n.$override.withValue(.en) {
            ReleaseHistory.plan(currentVersion: "1.0.1", lastSeenVersion: "1.0.1",
                                wasOnboarded: true, platform: .android)
        }
        let release = try #require(history.all.first)
        #expect(icons == release.icons.map(\.rawValue))
        #expect(migrated.rows("releaseUpdates").first?["icons"] as? [String] == icons)
        #expect(notes == release.items)
        #expect(notes != first.rows("allReleases").first?["items"] as? [String])
    }

    @Test func profilesPersistWhileAccessComesFromBilling() async throws {
        let client = Client()
        let empty = try await client.send("init")
        #expect(empty.bool("canAddProfile") && empty.rows("profiles").isEmpty)
        let first = try await client.send("addProfile", ["phone": "+48 600 100 200", "alias": "Dom 📦"])
        #expect(first.rows("profiles").first?.string("phone") == "600100200")
        let blocked = try await client.send("addProfile", ["phone": "500300700"], expectsError: true)
        #expect(blocked.bool("paywall") && blocked.rows("profiles").count == 1)
        client.pro = true
        let second = try await client.send("addProfile", ["phone": "500300700", "alias": "Firma"])
        #expect(second.rows("profiles").count == 2)
        let edited = try await client.send("editProfile", ["id": second.string("resultID"), "notifications": "off"])
        let restored = try await Client().send("init", ["state": edited.string("state")])
        #expect(restored.rows("profiles").first?.string("alias") == "Dom 📦")
        let last = try #require(restored.rows("profiles").last)
        #expect(!restored.bool("pro") && !last.bool("canUse") && last.string("notifications") == "off")
    }

    @Test func demoDataHasDetailsAndNeverOverwritesRealData() async throws {
        let client = Client()
        try await client.send("init")
        try await client.send("addProfile", ["phone": "500555777"])
        let demo = try await client.send("demo")
        #expect(demo.bool("demo"))
        #expect(demo.rows("profiles").count == 2)
        let parcels = demo.rows("parcels")
        #expect(parcels.allSatisfy { $0["courierDialNumber"] == nil })
        let pickup = try #require(parcels.first { $0.string("qr").hasPrefix("P|") })
        #expect(!pickup.rows("timeline").isEmpty && !pickup.rows("facts").isEmpty)
        #expect(!pickup.string("code").isEmpty && !pickup.string("point").isEmpty)
        #expect(!pickup.bool("canOpen"))
        let changed = try await client.send("rename", ["id": pickup.string("id"), "name": "Demo"])
        #expect(changed["state"] == nil)
        let back = try await client.send("exitDemo")
        #expect(back.rows("profiles").first?.string("phone") == "500555777")
        #expect(!back.bool("demo") && !back.bool("pro") && back.rows("parcels").isEmpty)
    }

    @Test func sharedCompartmentLabelAndEdgesFollowTheVisibleRows() throws {
        let store = AppStore.demo(multiCompartment: true)
        let bridge = Snapshot(store: store)
        let snapshot = bridge.make(boostBrightness: false)
        let ids = snapshot.rows("sections").flatMap { $0["rows"] as? [String] ?? [] }
        try #require(ids.count == 2)
        let first = try #require(snapshot.rows("parcels").first { $0.string("id") == ids[0] })
        let last = try #require(snapshot.rows("parcels").first { $0.string("id") == ids[1] })
        let label = Phrases.multiCompartment(2)
        #expect(first.string("compartmentLabel") == label)
        #expect(last.string("compartmentLabel") == label)
        #expect(first.bool("startsCompartment") && !first.bool("endsCompartment"))
        #expect(!last.bool("startsCompartment") && last.bool("endsCompartment"))

        // Filtering to the second parcel moves the heading without changing the physical count.
        store.setSearchText(last.string("number"))
        let filtered = bridge.make(boostBrightness: false)
        #expect(filtered.rows("sections").flatMap { $0["rows"] as? [String] ?? [] } == [ids[1]])
        let only = try #require(filtered.rows("parcels").first { $0.string("id") == ids[1] })
        #expect(only.string("compartmentLabel") == label)
        #expect(only.bool("startsCompartment") && only.bool("endsCompartment"))
    }

    @Test func incomingRecipientsStayOutOfRowsAndFactsUntilEnabled() async throws {
        let client = Client()
        try await client.send("init")
        let initial = try await client.send("demo")
        func inPost(_ snapshot: Object) throws -> Object {
            try #require(snapshot.rows("parcels").first { $0.string("number") == "620012345678901234567890" })
        }
        let hidden = try inPost(initial)
        #expect(hidden["recipient"] == nil)
        #expect(!hidden.rows("facts").contains { $0.string("value") == "Anna Nowak" })
        let visible = try inPost(await client.send("settings", ["showRecipient": true]))
        #expect(visible.string("recipient") == "Anna Nowak")
        #expect(visible.rows("facts").contains { $0.string("value") == "Anna Nowak" })
        let off = try inPost(await client.send("settings", ["showRecipient": false]))
        #expect(off["recipient"] == nil)
        #expect(!off.rows("facts").contains { $0.string("value") == "Anna Nowak" })
    }

    @Test func manualParcelsAndListOrganization() async throws {
        let client = Client()
        try await client.send("init")
        let number = "1Z999AA10123456784"
        let detected = try await client.send("detect", ["number": number])
        #expect(detected["candidates"] as? [String] == ["ups"])
        let added = try await client.send("addParcel", ["number": number, "name": "Zwrot", "direction": "outgoing"])
        let id = added.string("resultID")
        #expect(added.object("prefs").string("direction") == "outgoing")
        #expect(added.rows("parcels").first?.string("title") == "Zwrot")
        try await client.send("addParcel", ["number": number], expectsError: true)
        let grouped = try await client.send("prefs", ["sort": "name", "grouping": "carrier", "carriers": ["ups"]])
        #expect(grouped.rows("sections").first?["rows"] as? [String] == [id])
        let hidden = try await client.send("hide", ["id": id, "hidden": true])
        #expect(hidden.rows("sections").isEmpty)
        let visible = try await client.send("prefs", ["showHidden": true])
        #expect(visible.rows("sections").count == 1)
        let filtered = try await client.send("search", ["text": "XXXXXXXX"])
        #expect(filtered.rows("sections").isEmpty)
        let removed = try await client.send("removeParcel", ["id": id])
        #expect(removed.rows("parcels").isEmpty)
    }

    @Test func sharePreviewAndPrivacy() async throws {
        let client = Client()
        try await client.send("init")
        let demo = try await client.send("demo")
        let pickup = try #require(demo.rows("parcels").first { $0.string("qr").hasPrefix("P|") })
        let onlyTracking = try await client.send("share", ["id": pickup.string("id")])
        #expect(onlyTracking.bool("hasCode") && onlyTracking.bool("hasPhone"))
        for key in ["file", "text"] {
            #expect(!onlyTracking.string(key).contains(pickup.string("code")))
            #expect(!onlyTracking.string(key).contains("600100200"))
        }
        let codeOnly = try await client.send("share", ["id": pickup.string("id"), "includesPickupCode": true])
        #expect(codeOnly.string("file").contains(pickup.string("code")))
        #expect(!codeOnly.string("file").contains("600100200"))
        let shared = try await client.send("share", ["id": pickup.string("id"), "includesPickupCode": true,
                                                      "includesPhone": true])
        try await client.send("exitDemo")
        for key in ["link", "text", "file"] {
            let preview = try await client.send("previewParcel", ["text": shared.string(key)])
            #expect(preview.rows("parcels").isEmpty)
            #expect(preview.object("preview").string("phone") == "600100200")
            #expect(preview.object("preview").string("number") == pickup.string("number"))
        }
        let imported = try await client.send("importParcel", ["text": shared.string("text")])
        #expect(imported.rows("profiles").isEmpty)
        #expect(imported.string("resultID") == pickup.string("id"))
        #expect(imported.rows("parcels").first?.string("code") == pickup.string("code"))
        #expect(imported.rows("parcels").first?.bool("canOpen") == false)
        try await client.send("openLocker", ["id": pickup.string("id")], expectsError: true)
        try await client.send("importParcel", ["text": "not a parcel"], expectsError: true)
    }

    @Test func orlenPhotoQRIsNeverIncludedInShares() async throws {
        let client = Client()
        try await client.send("init")
        let demo = try await client.send("demo")
        let id = try #require(demo.rows("parcels").first { $0.bool("orlenLocker") }).string("id")
        let other = try #require(demo.rows("parcels").first { $0.string("carrier") == "inpost" })
        let qr = "  QR-from-photo  "
        try await client.send("orlenPickupQR", ["id": other.string("id"), "payload": qr], expectsError: true)
        let imported = try await client.send("orlenPickupQR", ["id": id, "payload": qr])
        #expect(imported.string("resultID") == id)
        let row = try #require(imported.rows("parcels").first { $0.string("id") == id })
        #expect(row.bool("hasImportedPickupQR") && row.string("qr") == qr)
        for includePhone in [false, true] {
            let response = try await client.send("share", ["id": id, "includesPickupCode": true, "includesPhone": includePhone])
            #expect(!response.bool("hasQR"))
            #expect(!response.string("file").contains("QR-from-photo"))
            #expect(!response.string("text").contains("QR-from-photo"))
        }
        let removed = try await client.send("orlenPickupQR", ["id": id])
        let result = try #require(removed.rows("parcels").first { $0.string("id") == id })
        #expect(!result.bool("hasImportedPickupQR") && result["qr"] == nil)
        #expect(result.string("code") == row.string("code"))
    }

    @Test func pocztexBarcodeIsDistinctFromPINAndQRInTheAndroidSnapshot() throws {
        let store = AppStore.demo(pocztexPickup: true)
        let snapshot = Snapshot(store: store)
        let item = try #require(snapshot.make(boostBrightness: false).rows("parcels").first)
        #expect(item.string("code") == "001234")
        #expect(item.string("barcode") == "PP001234" && item["qr"] == nil)
        #expect(!item.bool("canImportPocztexSMS"))
        #expect(!item.string("deadlineText").isEmpty && !item.string("deadlineText").contains("00:00"))
        store.setPickedUp(item.string("id"), pickedUp: true)
        let pending = try #require(snapshot.make(boostBrightness: false).rows("parcels").first)
        #expect(pending["code"] == nil && pending["barcode"] == nil)
    }

    @Test func pocztexSMSRequiresTheRightParcelAndExplicitRemoval() async throws {
        let client = Client()
        try await client.send("init")
        let parcel = SharedParcel(carrier: .pocztex, number: "PX0000000001", status: .readyForPickup,
                                  pickupPoint: PickupPoint(name: "123456"), sharedAt: Date())
        let file = String(decoding: try ParcelShareCodec.encode(parcel), as: UTF8.self)
        let added = try await client.send("importParcel", ["text": file])
        let initial = try #require(added.rows("parcels").first)
        #expect(initial.bool("canImportPocztexSMS") && !initial.bool("hasImportedPocztexSMS"))
        #expect(initial["code"] == nil && initial["point"] == nil)

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        let date = formatter.string(from: Date().addingTimeInterval(3 * 86400))
        let sms = "Przesylka \(parcel.number) czeka w Sklep Test ul. Przykładowa 1 Miasto do \(date) Kod Odbioru: 001234"
        let wrong = sms.replacingOccurrences(of: parcel.number, with: "PX0000000002")
        let rejected = try await client.send("pocztexPickupSMS", ["id": parcel.id, "message": wrong], expectsError: true)
        #expect(rejected.rows("parcels").first?["code"] == nil)
        let imported = try await client.send("pocztexPickupSMS", ["id": parcel.id, "message": sms])
        #expect(imported.string("resultID") == parcel.id)
        let row = try #require(imported.rows("parcels").first)
        #expect(!row.bool("canImportPocztexSMS") && row.bool("hasImportedPocztexSMS"))
        #expect(row.string("code") == "001234" && row.string("point") == "Sklep Test")
        #expect(row["barcode"] == nil)
        #expect(row.string("address") == "ul. Przykładowa 1 Miasto")

        let restored = Client()
        try await restored.send("init", ["state": imported.string("state")])
        try await restored.send("pocztexPickupSMS", ["id": parcel.id, "remove": true, "message": sms], expectsError: true)
        let missing = try await restored.send("pocztexPickupSMS", ["id": parcel.id], expectsError: true)
        #expect(missing.rows("parcels").first?.string("code") == "001234")
        let removed = try await restored.send("pocztexPickupSMS", ["id": parcel.id, "remove": true])
        let result = try #require(removed.rows("parcels").first)
        #expect(result.bool("canImportPocztexSMS") && !result.bool("hasImportedPocztexSMS"))
        #expect(result["code"] == nil && result["point"] == nil && result["address"] == nil)
    }

    @Test func pickupPointBarStaysSeparateFromCarrierDeadline() async throws {
        let scan = Int(Date().timeIntervalSince1970) - 3600
        let client = Client(pointReadyAt: scan)
        try await client.send("init")
        let profile = try await client.send("addProfile", ["phone": "500500500"])
        let begin = try await client.send("loginBegin", ["profileID": profile.string("resultID"), "carrier": "dpd",
            "confirmedNoticeVersion": CarrierConnectionNotice.version])
        let attempt = begin.object("login").string("id")
        try await client.send("loginSMS", ["id": attempt])
        let login = try await client.send("loginConfirm", ["id": attempt, "code": "123456"])
        let snapshot = try await client.send("refreshAccount", ["id": login.string("accountID")])
        let pickup = try #require(snapshot.rows("parcels").first)
        #expect(pickup.string("point") == "Punkt DPD")
        #expect(pickup.string("estimatedPickupLabel") == "Szacowany termin odbioru")
        #expect(!pickup.string("estimatedPickupText").isEmpty)
        #expect(pickup.string("timeText").contains("szac."))
        #expect(pickup["countdownStart"] as? Int == scan * 1000)
        let end = try #require(pickup["estimatedCountdownEnd"] as? Int)
        #expect(end > scan * 1000)
        let fraction = try #require(pickup["fraction"] as? Double)
        #expect(fraction > 0 && fraction < 1)
        #expect(pickup["heat"] != nil)
        #expect(pickup["deadline"] == nil && pickup["deadlineText"] == nil)
        #expect(!pickup.bool("urgent") && snapshot.rows("reminders").isEmpty)
        let shared = try await client.send("share", ["id": pickup.string("id")])
        let decoded = try ParcelShareCodec.decode(Data(shared.string("file").utf8), now: Date())
        #expect(decoded.pickupDeadline == nil)

        let hidden = try await client.send("settings", ["showEstimates": false])
        let row = try #require(hidden.rows("parcels").first)
        for field in ["estimatedCountdownEnd", "countdownStart", "estimatedPickupLabel", "estimatedPickupText", "fraction", "heat"] {
            #expect(row[field] == nil)
        }
    }

    @Test func manualPickupKeepsTheCarrierStatusAndDisablesCollectionUntilUndo() async throws {
        let client = Client()
        try await client.send("init")
        let demo = try await client.send("demo")
        let pickup = try #require(demo.rows("parcels").first { $0.string("qr").hasPrefix("P|") })
        let id = pickup.string("id")
        #expect(pickup["deadline"] != nil && pickup["fraction"] != nil)
        #expect(pickup["estimatedCountdownEnd"] == nil && pickup["estimatedPickupLabel"] == nil)
        #expect(pickup.bool("canMarkPickedUp") && !pickup.bool("isPickupPending"))
        let marked = try await client.send("pickedUp", ["id": id, "pickedUp": true])
        let row = try #require(marked.rows("parcels").first { $0.string("id") == id })
        #expect(row.bool("isPickupPending") && !row.bool("canMarkPickedUp"))
        #expect(row.string("status") == pickup.string("status"))
        #expect(row.string("statusText") == "Odebrano · czeka na potwierdzenie")
        #expect(!row.bool("canOpen") && !row.bool("orlenLocker") && !row.bool("urgent"))
        #expect(row.rows("route").isEmpty && !row.rows("timeline").isEmpty)
        for field in ["qr", "code", "point", "lat", "deadline", "deadlineText", "timeText", "summary", "fraction"] {
            #expect(row[field] == nil)
        }
        let blocked = try await client.send("share", ["id": id, "includesPickupCode": true], expectsError: true)
        #expect(blocked["file"] == nil && blocked["link"] == nil && blocked["text"] == nil)
        let restored = try await client.send("pickedUp", ["id": id, "pickedUp": false])
        let original = try #require(restored.rows("parcels").first { $0.string("id") == id })
        #expect(!original.bool("isPickupPending") && original.bool("canMarkPickedUp"))
        #expect(original.string("code") == pickup.string("code") && original.string("qr") == pickup.string("qr"))
    }

    @Test func resolveDeliveryProblemDoesNotReplaceTheCarrierStatusOrTrackingHistory() async throws {
        let client = Client()
        try await client.send("init")
        let demo = try await client.send("demo")
        let original = try #require(demo.rows("parcels").first { $0.string("status") == "exception" })
        let id = original.string("id")
        #expect(original.bool("canResolveProblem") && !original.bool("isProblemResolved"))
        try await client.send("problemResolved", ["id": id], expectsError: true)
        let marked = try await client.send("problemResolved", ["id": id, "resolved": true])
        let row = try #require(marked.rows("parcels").first { $0.string("id") == id })
        #expect(row.bool("isProblemResolved") && !row.bool("canResolveProblem"))
        #expect(row.string("status") == "outForDelivery" && row.string("statusText") == "W doręczeniu")
        #expect(!row.bool("urgent") && !row.bool("unread") && !row.bool("isPickupPending"))
        #expect(!row.rows("timeline").isEmpty)
        #expect(row.rows("timeline").map { $0.string("title") } == original.rows("timeline").map { $0.string("title") })
        let undone = try await client.send("problemResolved", ["id": id, "resolved": false])
        let parcel = try #require(undone.rows("parcels").first { $0.string("id") == id })
        #expect(!parcel.bool("isProblemResolved") && parcel.bool("canResolveProblem"))
        #expect(parcel.string("statusText") == original.string("statusText"))
    }

    @Test func placesAndDeadlinePlansTrackProAndNotificationChanges() async throws {
        let client = Client()
        try await client.send("init")
        let first: Object = ["name": "Dom", "lat": 52.22, "lon": 21.01, "radius": 300]
        let second: Object = ["name": "Firma", "lat": 52.21, "lon": 21.01, "radius": 100]
        let saved = try await client.send("savePlace", first)
        #expect(saved.rows("places").count == 1)
        let denied = try await client.send("savePlace", second, expectsError: true)
        #expect(denied.bool("paywall"))
        client.pro = true
        try await client.send("savePlace", second)
        try await client.send("settings", ["homeReminderEnabled": true, "nearPickupReminderEnabled": true])
        let delivery = SharedParcel(carrier: .inpost, number: "620012345678901234567890", status: .readyForPickup,
                                    pickupDeadline: Date().addingTimeInterval(86_400),
                                    pickupPoint: PickupPoint(name: "Test", location: GeoPoint(latitude: 52.20, longitude: 21.01)),
                                    sharedAt: Date())
        let file = String(decoding: try ParcelShareCodec.encode(delivery), as: UTF8.self)
        let plans = try await client.send("importParcel", ["text": file])
        #expect(plans.rows("regions").count == 3 && plans.rows("reminders").count == 1)
        let collected = try await client.send("pickedUp", ["id": delivery.id, "pickedUp": true])
        #expect(collected.rows("regions").isEmpty && collected.rows("reminders").isEmpty)
        let reloaded = try await client.send("init", ["state": collected.string("state")])
        #expect(reloaded.rows("parcels").first?.bool("isPickupPending") == true)
        #expect(reloaded.rows("regions").isEmpty && reloaded.rows("reminders").isEmpty)
        let undone = try await client.send("pickedUp", ["id": delivery.id, "pickedUp": false])
        #expect(undone.rows("regions").count == 3 && undone.rows("reminders").count == 1)
        client.pro = false
        let limited = try await client.send("snapshot")
        #expect(limited.rows("regions").count == 2 && limited.rows("places").count == 2)
        let muted = try await client.send("parcelNotifications", ["id": delivery.id, "notifications": "off"])
        #expect(muted.rows("regions").isEmpty && muted.rows("reminders").isEmpty)
    }

    @Test func webHandoffMatchesRequestAndDoesNotBlockIO() async throws {
        let client = Client()
        try await client.send("init")
        let item = try await client.send("addParcel", ["carrier": "ups", "number": "1Z999AA10123456784"])
        let pending = try await client.send("refreshParcel", ["id": item.string("resultID")])
        let progress = client.session.progress
        let running = try #require(JSONSerialization.jsonObject(with: Data(progress.read().utf8)) as? Object)
        #expect(running["total"] as? Int == 1)
        #expect(running["completed"] as? Int == 0)
        #expect(running["accounts"] as? [String] == [])
        #expect(!progress.read().contains("1Z999AA10123456784"))
        let capture = pending.object("webCapture")
        let id = try #require(capture["id"] as? String)
        #expect(capture.string("pageURL").hasPrefix("https://www.ups.com/"))
        let stale = try await client.send("webResult", ["id": "stale", "unavailable": true])
        #expect(stale.object("webCapture").string("id") == id)
        #expect(progress.read() != "{}")
        let response = #"{"trackDetails":[{"packageStatus":"Delivered","packageStatusType":"D"}]}"#
        let done = try await client.send("webResult", ["id": id, "status": 200, "body": response])
        #expect(done["webCapture"] == nil)
        #expect(progress.read() == "{}")
        #expect(done.rows("parcels").first?.string("status") == "delivered")
    }

    @Test func routeLookupOnlyCachesPendingCitiesFromAnEnabledParcel() async throws {
        let client = Client()
        try await client.send("init")
        let added = try await client.send("addParcel", ["carrier": "ups", "number": "1Z999AA10123456784"])
        let id = added.string("resultID")
        let pending = try await client.send("refreshParcel", ["id": id])
        let response = """
        {"trackDetails":[{"packageStatusType":"I","shipToAddress":{"city":"Krakow"},
          "shipmentProgressActivities":[
            {"location":"Koeln, Germany","activityScan":"Export scan","actCode":"EP"},
            {"location":"Koeln, Germany","activityScan":"Arrival scan","actCode":"AR"},
            {"location":"Street 123, Germany","activityScan":"Departure scan","actCode":"DP"}
          ]}]}
        """
        let tracked = try await client.send("webResult", ["id": pending.object("webCapture").string("id"),
                                                           "status": 200, "body": response])
        let parcel = try #require(tracked.rows("parcels").first)
        #expect(parcel["routeQueries"] as? [String] == ["Koeln, Germany"])
        #expect(parcel.rows("route").map { $0.string("name") } == ["Kraków"])
        #expect(parcel.rows("timeline").first?.string("status") == "inTransit")

        let result: Object = ["query": "Koeln, Germany", "name": "Köln", "lat": 50.94, "lon": 6.96]
        let hidden = try await client.send("settings", ["showMap": false])
        #expect(hidden.rows("parcels").first?["routeQueries"] == nil)
        _ = try await client.send("routePlaces", ["id": id, "results": [result]])
        let restored = try await client.send("settings", ["showMap": true])
        #expect(restored.rows("parcels").first?["routeQueries"] as? [String] == ["Koeln, Germany"])

        let unrelated: Object = ["query": "Berlin, Germany", "lat": 52.52, "lon": 13.41]
        let invalid: Object = ["query": "Koeln, Germany", "lat": 0.0, "lon": 0.0]
        let ignored = try await client.send("routePlaces", ["id": id, "results": [unrelated, invalid]])
        #expect(ignored.rows("parcels").first?["routeQueries"] as? [String] == ["Koeln, Germany"])

        let updated = try await client.send("routePlaces", ["id": id, "results": [result]])
        let reopened = try await Client().send("init", ["state": updated.string("state")])
        let saved = try #require(reopened.rows("parcels").first)
        #expect(saved["routeQueries"] == nil)
        #expect(saved.rows("route").map { $0.string("name") } == ["Köln", "Kraków"])
        #expect(saved.rows("route").map { $0.string("role") } == ["current", "destination"])
        let demo = try await client.send("demo")
        #expect(demo.rows("parcels").allSatisfy { $0["routeQueries"] == nil })
    }

    @Test func backgroundTrackingNeverAsksForWebView() async throws {
        let client = Client()
        try await client.send("init")
        try await client.send("addParcel", ["carrier": "ups", "number": "1Z999AA10123456784"])
        let result = try await client.send("refresh", ["reason": "background"])
        #expect(result["webCapture"] == nil)
        let active = try await client.send("refresh", ["reason": "appOpened"])
        let id = try #require(active.object("webCapture")["id"] as? String)
        let deferred = try await client.send("webResult", ["id": id, "unavailable": true])
        #expect(deferred["webCapture"] == nil)
    }

    @Test func loginSessionRenewalAndRemoval() async throws {
        let client = Client()
        try await client.send("init")
        let profile = try await client.send("addProfile", ["phone": "500500500"])
        let profileID = profile.string("resultID")
        #expect(profile["connectionNoticeVersion"] as? Int == CarrierConnectionNotice.version)
        #expect(profile.object("carrierTerms").count == Carrier.accountCarriers.count)
        for carrier in Carrier.accountCarriers {
            let denied = try await client.send("loginBegin", ["profileID": profileID, "carrier": carrier.rawValue], expectsError: true)
            #expect(denied["login"] == nil)
        }
        let begin = try await client.send("loginBegin", ["profileID": profileID, "carrier": "dpd",
            "confirmedNoticeVersion": CarrierConnectionNotice.version])
        let attempt = begin.object("login").string("id")
        try await client.send("loginSMS", ["id": attempt])
        let login = try await client.send("loginConfirm", ["id": attempt, "code": "123456"])
        let id = login.string("accountID")
        #expect(id != attempt && !id.isEmpty)
        let fetched = try await client.send("refreshAccount", ["id": id])
        let duringRequest = await client.fixture.progressOnRequest
        let running = try #require(JSONSerialization.jsonObject(with: Data(duringRequest.utf8)) as? Object)
        #expect(Set(running.keys) == ["accounts", "total", "completed"])
        #expect(running["accounts"] as? [String] == [id])
        #expect(running["total"] as? Int == 1)
        #expect(running["completed"] as? Int == 0)
        #expect(client.session.progress.read() == "{}")
        #expect(fetched.rows("parcels").first?.string("status") == "outForDelivery")
        #expect(fetched.rows("parcels").first?.string("courierDialNumber") == "+48600100200")
        #expect(fetched.rows("notifications").isEmpty)
        let attemptFailed = try await client.send("refreshAccount", ["id": id])
        let notice = try #require(attemptFailed.rows("notifications").first)
        #expect(notice.bool("offersCourierCall") && notice.bool("isMissedDeliveryAttempt"))
        #expect(notice["courierDialNumber"] == nil && !notice.string("body").contains("600100200"))
        #expect(attemptFailed.rows("parcels").first?.string("courierDialNumber") == "+48600100200")
        let change = try await client.send("refreshAccount", ["id": id])
        #expect(change.rows("parcels").first?.string("status") == "delivered")
        #expect(change.rows("parcels").first?["courierDialNumber"] == nil)
        #expect(change.rows("notifications").first?.bool("offersCourierCall") == false)
        #expect(change.rows("notifications").count == 1)
        let next = try await client.send("snapshot")
        #expect(next.rows("notifications").isEmpty)
        let export = try await client.send("export")
        #expect(!export.string("config").contains("FIXTURE_TOKEN"))
        let restored = try await Client().send("init", ["state": change.string("state")])
        #expect(restored.rows("accounts").first?.string("state") == "active")
        let logout = try await client.send("removeAccount", ["id": id])
        #expect(logout.rows("accounts").isEmpty && logout.rows("parcels").isEmpty)
    }

    @Test func webLoginRequestsAreEphemeral() async throws {
        let client = Client()
        try await client.send("init")
        let profile = try await client.send("addProfile", ["phone": "600700800"])
        let profileID = profile.string("resultID")
        for carrier in ["inpost", "pocztex", "gls", "allegro"] {
            let result = try await client.send("loginBegin", ["carrier": carrier, "profileID": profileID,
                "confirmedNoticeVersion": CarrierConnectionNotice.version])
            let request = result.object("login")
            #expect(request.string("startURL").hasPrefix("https://"))
            #expect(!request.string(carrier == "allegro" ? "cookieName" : "callbackPrefix").isEmpty)
            #expect(result["state"] == nil)
            try await client.send("loginCancel", ["id": request.string("id")])
            try await client.send("loginWeb", ["id": request.string("id"), "url": "https://example.org"], expectsError: true)
        }
    }

    @Test func partialKeysCanBeCompletedOrClearedWithoutExposingValues() async throws {
        let client = Client()
        try await client.send("init")
        let partial = try await client.send("apiKeys", ["upsClientSecret": "UPS_FIXTURE", "fedexClientID": "FEDEX_FIXTURE"])
        let flags = partial.object("savedKeyFields")
        #expect(flags.bool("upsClientSecret") && !flags.bool("upsClientID"))
        #expect(flags.bool("fedexClientID") && !flags.bool("fedexClientSecret"))
        #expect(!partial.object("configuredKeys").bool("ups"))
        let snapshot = try await client.send("snapshot")
        let text = String(decoding: try JSONSerialization.data(withJSONObject: snapshot), as: UTF8.self)
        #expect(!text.contains("UPS_FIXTURE") && !text.contains("FEDEX_FIXTURE"))
        let saved = try await client.send("apiKeys", ["upsClientID": "UPSID", "fedexClientID": "", "fedexClientSecret": ""])
        #expect(saved.object("configuredKeys").bool("ups"))
        #expect(!saved.object("savedKeyFields").bool("fedexClientID"))
    }

    @Test func configuredKeysStayOutOfPublicExportsAndDemo() async throws {
        let client = Client()
        try await client.send("init")
        try await client.send("addProfile", ["phone": "500700800"])
        let saved = try await client.send("apiKeys", ["dhlAPIKey": "LOCAL_SECRET"])
        #expect(saved.object("configuredKeys").bool("dhl"))
        let exported = try await client.send("export")
        #expect(!exported.string("config").contains("LOCAL_SECRET"))
        #expect(exported["state"] == nil)
        let demo = try await client.send("demo")
        #expect(!demo.object("configuredKeys").bool("dhl"))
        try await client.send("exitDemo")
        let cleared = try await client.send("erase")
        #expect(!cleared.object("configuredKeys").bool("dhl") && cleared.rows("profiles").isEmpty)
        let other = Client()
        try await other.send("init")
        let merged = try await other.send("import", ["config": exported.string("config")])
        #expect(merged.rows("profiles").count == 1 && !merged.object("configuredKeys").bool("dhl"))
    }

    @Test func encryptedExportHasADedicatedChannelAndRestoresWithoutEchoingKeys() async throws {
        let client = Client()
        try await client.send("init")
        try await client.send("addProfile", ["phone": "500700800"])
        try await client.send("apiKeys", ["dhlAPIKey": "BACKUP_FIXTURE"])
        let export = try await client.send("exportForEncryption")
        #expect(Set(export.keys) == ["config"])
        #expect(export.string("config").contains("BACKUP_FIXTURE"))
        try await client.send("demo")
        let blocked = try await client.send("exportForEncryption")
        #expect(blocked.isEmpty)
        try await client.send("restoreDecrypted", export, expectsError: true)
        let other = Client()
        try await other.send("init")
        try await other.send("import", export, expectsError: true)
        let restored = try await other.send("restoreDecrypted", export)
        #expect(restored.object("configuredKeys").bool("dhl"))
        #expect(restored.rows("profiles").count == 1)
        #expect(restored["config"] == nil)
        let snapshot = try await other.send("snapshot")
        let text = String(decoding: try JSONSerialization.data(withJSONObject: snapshot), as: UTF8.self)
        #expect(!text.contains("BACKUP_FIXTURE"))
        let plain = try await other.send("export")
        #expect(!plain.string("config").contains("BACKUP_FIXTURE"))
    }

    @Test func corruptVaultIsNotReplacedByEmptyData() async throws {
        let client = Client()
        let result = try await client.send("init", ["state": "not base64"], expectsError: true)
        #expect(result.bool("fatal") && result["state"] == nil)
        let next = try await client.send("snapshot", expectsError: true)
        #expect(next.bool("fatal") && next["state"] == nil)
    }
}

/// A fake transport exercises the normal DPD flow without sending an SMS.
private actor CarrierFixture: HTTPTransport {
    private var received = 0
    private let progress: AndroidRefreshProgress?
    private(set) var progressOnRequest = ""

    private let pointReadyAt: Int?

    init(progress: AndroidRefreshProgress? = nil, pointReadyAt: Int? = nil) {
        self.progress = progress
        self.pointReadyAt = pointReadyAt
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let path = request.url.path
        let text: String
        switch path {
        case "/api/phone-verifications/500500500": text = "{}"
        case "/api/users": text = #"{"code":"test"}"#
        case "/auth/realms/DPD/protocol/openid-connect/token":
            text = #"{"access_token":"FIXTURE_TOKEN","refresh_token":"FIXTURE_REFRESH","expires_in":3600}"#
        case "/mdupackageservices/api/v1/packages":
            guard request.url.query == "userContext=RECEIVER" else {
                return HTTPResponse(status: 200, url: request.url, body: Data("[]".utf8))
            }
            received += 1
            progressOnRequest = progress?.read() ?? ""
            if let pointReadyAt {
                text = #"""
                [{"waybill":"0123456789123D","status":"READY_TO_PICK_UP_PUDO",
                  "delivery":{"point":{"name":"Punkt DPD"}},
                  "statuses":[{"status":"READY_TO_PICK_UP_PUDO","date":\#(pointReadyAt)}]}]
                """#
                break
            }
            let status = received == 1 ? "HANDED_OVER_FOR_DELIVERY" : received == 2 ? "UNSUCCESSFUL_DELIVERY" : "DELIVERED"
            text = #"[{"waybill":"0123456789123D","status":"\#(status)","delivery":{"courier_phone":"600100200"}}]"#
        case "/mdupackageservices/api/v1/packages/0123456789123D": text = "{}"
        default:
            Issue.record("Unexpected request to fixture")
            throw HTTPError.transport("fixture")
        }
        return HTTPResponse(status: 200, url: request.url, body: Data(text.utf8))
    }
}

extension BridgeTests {
    @Test func delayedWorkerRechecksExpiryAndMute() async throws {
        let client = Client()
        try await client.send("init")
        let fireDate = Date().timeIntervalSince1970.rounded(.down) - 60
        let parcel = SharedParcel(carrier: .inpost, number: "620012345678901234567890", status: .readyForPickup,
                                  pickupDeadline: Date(timeIntervalSince1970: fireDate + 6 * 3600), sharedAt: Date())
        let file = String(decoding: try ParcelShareCodec.encode(parcel), as: UTF8.self)
        try await client.send("importParcel", ["text": file])
        let due = try await client.send("due", ["date": fireDate * 1000])
        let notification = try #require(due.rows("due").first)
        #expect(notification.string("parcelID") == parcel.id)
        let matching: Object = ["date": fireDate * 1000, "id": notification.string("id")]
        let wrong = try await client.send("due", ["date": fireDate * 1000, "id": "stale"])
        #expect(wrong.rows("due").isEmpty)
        let right = try await client.send("due", matching)
        #expect(right.rows("due").count == 1)
        try await client.send("pickedUp", ["id": parcel.id, "pickedUp": true])
        let collected = try await client.send("due", matching)
        #expect(collected.rows("due").isEmpty)
        try await client.send("pickedUp", ["id": parcel.id, "pickedUp": false])
        try await client.send("parcelNotifications", ["id": parcel.id, "notifications": "off"])
        let muted = try await client.send("due", matching)
        #expect(muted.rows("due").isEmpty)
        try await client.send("parcelNotifications", ["id": parcel.id, "notifications": "on"])
        let expired = SharedParcel(carrier: .dpd, number: "0000123456789U", status: .readyForPickup,
                                   pickupDeadline: Date(timeIntervalSince1970: fireDate), sharedAt: Date())
        let oldFile = String(decoding: try ParcelShareCodec.encode(expired), as: UTF8.self)
        try await client.send("importParcel", ["text": oldFile])
        let stale = try await client.send("due", ["date": (fireDate - 6 * 3600) * 1000])
        #expect(stale.rows("due").isEmpty)
    }

    @Test func pendingWebRequestsRunInOrder() async throws {
        let client = Client()
        try await client.send("init")
        let first = try await client.send("addParcel", ["carrier": "ups", "number": "1Z999AA10123456784"])
        let active = try await client.send("refreshParcel", ["id": first.string("resultID")])
        let firstID = try #require(active.object("webCapture")["id"] as? String)
        let second = try await client.send("addParcel", ["carrier": "ups", "number": "1Z999AA10123456785"])
        let waiting = try await client.send("refreshParcel", ["id": second.string("resultID")])
        #expect(waiting.object("webCapture").string("id") == firstID)
        let next = try await client.send("webResult", ["id": firstID, "unavailable": true])
        let secondID = try #require(next.object("webCapture")["id"] as? String)
        #expect(secondID != firstID)
        let complete = try await client.send("webResult", ["id": secondID, "unavailable": true])
        #expect(complete["webCapture"] == nil)
    }
}

extension BridgeTests {
    @Test func freeIntegrationLimitSurvivesConfigImport() async throws {
        let client = Client()
        try await client.send("init")
        // Import a valid version-1 backup with exactly three integrations.
        struct Backup: Encodable {
            let version = 1
            let exportedAt = Date()
            var config = SyncedConfig()
        }
        let profile = PhoneProfile(phone: "500500500", alias: "Dom", colorHex: "#2255AA", sortIndex: 0)
        var file = Backup()
        file.config.profiles.upsert(profile, at: Date())
        for carrier in [Carrier.inpost, .dpd, .dhl] {
            let account = CarrierAccount(carrier: carrier, profileID: profile.id, login: profile.phone, createdAt: Date())
            file.config.accounts.upsert(account, at: Date())
        }
        let json = String(decoding: try AppJSON.encode(file), as: UTF8.self)
        let imported = try await client.send("import", ["config": json])
        #expect(imported.rows("profiles").first?.bool("canAddIntegration") == false)
        #expect(imported.rows("accounts").allSatisfy { $0.string("state") == "needsLogin" })
        let request: Object = ["profileID": profile.id, "carrier": "gls",
                               "confirmedNoticeVersion": CarrierConnectionNotice.version]
        let denied = try await client.send("loginBegin", request, expectsError: true)
        #expect(denied.bool("paywall") && denied["login"] == nil)
        client.pro = true
        let permitted = try await client.send("loginBegin", request)
        #expect(!permitted.object("login").string("startURL").isEmpty)
        client.pro = false
        let renew: Object = ["profileID": profile.id, "carrier": "dpd"]
        let previous = try await client.send("loginBegin", renew)
        let current = try await client.send("loginBegin", renew)
        let oldID = previous.object("login").string("id")
        let currentID = current.object("login").string("id")
        #expect(oldID != currentID)
        try await client.send("loginCancel", ["id": oldID])
        try await client.send("loginSMS", ["id": currentID])
        file.config.profiles.items.append(profile)
        let duplicate = String(decoding: try AppJSON.encode(file), as: UTF8.self)
        let rejected = try await client.send("import", ["config": duplicate], expectsError: true)
        #expect(rejected.rows("profiles").count == 1 && rejected["state"] == nil)
    }

    @Test func allLocalesKeepStableParcelIDsAndLocalizedText() async throws {
        let client = Client()
        try await client.send("init")
        let added = try await client.send("addParcel", ["carrier": "other", "number": "ABC123456"])
        let id = added.string("resultID")
        for language in AppLanguage.allCases {
            client.language = language.rawValue
            let localized = try await client.send("snapshot")
            let item = try #require(localized.rows("parcels").first)
            #expect(item.string("id") == id)
            #expect(item.string("carrierName") == (L10n.translation(of: "Inny", in: language) ?? "Inny"))
            #expect(!item.string("codeLabel").isEmpty && !item.string("statusText").isEmpty)
        }
    }
}

private struct LockerFixture: RemoteOpenProvider {
    let carrier = Carrier.inpost
    let closed: Bool
    func fetchParcels(_ context: ProviderContext) async throws -> [Parcel] { [] }
    func openCompartment(number: String, fix: DeviceFix, _ context: ProviderContext) async throws -> RemoteOpening {
        RemoteOpening(carrier: carrier, shipmentNumber: number, door: .open, canReopen: true)
    }
    func doorState(of opening: RemoteOpening, awaiting wanted: DoorState, _ context: ProviderContext) async throws -> DoorReading {
        DoorReading(state: .open)
    }
    func confirmClosed(_ opening: RemoteOpening, _ context: ProviderContext) async throws -> Bool { closed }
    func reopenCompartment(_ opening: RemoteOpening, fix: DeviceFix, _ context: ProviderContext) async throws -> RemoteOpening {
        Issue.record("Unexpected reopen without an eligible carrier account")
        return opening
    }
    func abandon(_ opening: RemoteOpening, _ context: ProviderContext) async {}
}

extension BridgeTests {
    @Test func lockerStatusAndExplicitLeaveNeverAbandonAnOpenDoor() async throws {
        let client = Client()
        try await client.send("init")
        let id = "inpost:TEST"
        let args: Object = ["id": id]
        let target = GeoPoint(latitude: 52.22, longitude: 21.01)
        let context = ProviderContext(http: HTTPSession(transport: CarrierFixture()), secrets: SecretsBox(), login: "600100200")
        for closed in [false, true] {
            let endpoint = RemoteOpenEndpoint(accountID: "test", provider: LockerFixture(closed: closed), context: context)
            let flow = RemoteOpenFlow(parcelID: id, carrier: .inpost, shipmentNumber: "TEST", target: target,
                                      pointName: nil, endpoints: [endpoint])
            client.session.locker = flow
            await flow.open(fix: DeviceFix(location: target, accuracy: 3, date: Date()))
            let opened = try await client.send("lockerStatus", args)
            #expect(opened.object("locker").string("phase") == "open" && opened.object("locker").bool("canReopen"))
            #expect(opened.object("locker")["claimFormURL"] == nil)
            try await client.send("leaveLocker", args, expectsError: true)
            try await client.send("reopenLocker", args, expectsError: true)
            try await client.send("reopenLocker", ["id": id, "confirmed": true, "lat": 52.22, "lon": 21.01,
                                                   "accuracy": 3, "date": Date().timeIntervalSince1970 * 1000], expectsError: true)
            let checked = try await client.send("closeLocker", args)
            #expect(checked.object("locker").string("phase") == (closed ? "finished" : "notClosed"))
            #expect(checked.object("locker").bool("canReopen") == !closed)
            #expect(checked.object("locker").string("claimFormURL") == (closed ? "https://inpost.pl/reklamacje/przesylka-nadana-do-paczkomatu" : ""))
            try await client.send("leaveLocker", ["id": "wrong"], expectsError: true)
            let status = try await client.send("lockerStatus", args)
            #expect(status.string("activeLockerID") == (closed ? "" : id))
            let left = try await client.send("leaveLocker", args)
            #expect(left["activeLockerID"] == nil && left["locker"] == nil)
            try await client.send("lockerStatus", args, expectsError: true)
        }
        try await client.send("demo")
        for op in ["openLocker", "reopenLocker", "leaveLocker", "closeLocker", "lockerStatus"] {
            try await client.send(op, args, expectsError: true)
        }
    }
}
