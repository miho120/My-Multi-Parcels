import Foundation
import ParcelAppCore
import ParcelKit

private extension Date {
    var millis: Double { (timeIntervalSince1970 * 1000).rounded() }
}

func fields<T: Encodable>(_ value: T) throws -> Object {
    let encoded = try JSONEncoder().encode(value)
    guard let object = try JSONSerialization.jsonObject(with: encoded) as? Object else { throw BridgeError.invalid }
    return object
}

/// Only the fields used for display leave this boundary. In particular, account
/// secrets, raw HTTP traffic and provider data never appear in Compose models.
@ParcelStoreActor
struct Snapshot {
    let store: AppStore

    func make(boostBrightness: Bool) -> Object {
        let list = store.snapshot
        var settings = (try? fields(store.settings)) ?? [:]
        settings["boostBrightness"] = boostBrightness
        settings.removeValue(forKey: "testFlightReminder")
        settings.removeValue(forKey: "iCloudSyncEnabled")

        var result: Object = [
            "demo": store.isDemo, "pro": store.hasPro, "paywall": false,
            "connectionNoticeVersion": CarrierConnectionNotice.version,
            "carrierTerms": Dictionary(uniqueKeysWithValues: Carrier.accountCarriers.compactMap { carrier in
                CarrierConnectionNotice.termsURL(for: carrier).map { (carrier.rawValue, $0.absoluteString) }
            }),
            "canAddPlace": store.canAddPlace, "canAddProfile": store.canAddProfile,
            "profiles": store.profiles.map(profile),
            "accounts": store.accounts.map(account),
            "places": store.savedPlaces.map(place),
            "log": store.log.map(log),
            "configuredKeys": ["dhl": store.apiKeys.hasDHL, "ups": store.apiKeys.hasUPS, "fedex": store.apiKeys.hasFedEx],
            // Older versions could save either half of a pair. The editor must be able to
            // complete or remove it without receiving the stored value.
            "savedKeyFields": [
                "dhlAPIKey": store.apiKeys.hasDHL,
                "upsClientID": store.apiKeys.upsClientID.nilIfBlank != nil,
                "upsClientSecret": store.apiKeys.upsClientSecret.nilIfBlank != nil,
                "fedexClientID": store.apiKeys.fedexClientID.nilIfBlank != nil,
                "fedexClientSecret": store.apiKeys.fedexClientSecret.nilIfBlank != nil,
            ],
            "search": store.searchText, "settings": settings, "prefs": (try? fields(store.listPrefs)) ?? [:],
            "sections": list.sections.map(section),
            "parcels": store.parcels.compactMap(parcel),
            "hiddenCount": list.hiddenCount, "badge": store.toPickupCount, "accountsBadge": store.numbersBadgeCount,
            "scopeCounts": Dictionary(uniqueKeysWithValues: list.scopeCounts.map { ($0.key.rawValue, $0.value) }),
            "directionCounts": Dictionary(uniqueKeysWithValues: list.directionCounts.map { ($0.key.rawValue, $0.value) }),
        ]
        let alerts = store.deps.notifications as? AndroidNotifications
        let upcoming = alerts?.pending ?? []
        result["notifications"] = (alerts?.drain() ?? []).map(alert)
        result["reminders"] = upcoming.filter { $0.fireDate != nil }.map(alert)
        result["regions"] = upcoming.filter { $0.region != nil }.map(alert)
        result["lastRefresh"] = store.lastRefreshAt?.millis
        return result
    }

    /// WorkManager stores an opaque identifier and timestamp. Rebuild the plan
    /// using the latest parcel and user preferences, not notification text saved
    /// when the job was scheduled. A late job cannot outlive the pickup window.
    func due(at timestamp: Double, id: String?) -> [Object] {
        let now = store.deps.now()
        let date = Date(timeIntervalSince1970: timestamp / 1000)
        let age = now.timeIntervalSince(date)
        guard !store.isDemo, age >= -1, age < 86_400 else { return [] }
        let plan = NotificationPlanner.pickupReminders(
            parcels: store.parcels, overrides: store.overrides, resolver: store.resolver,
            settings: store.settings, now: date.addingTimeInterval(-1), calendar: store.deps.calendar
        )
        return plan.filter { item in
            guard id == nil || id == item.id, item.fireDate?.millis == timestamp.rounded(),
                  let parcelID = item.parcelID, let deadline = store.tracked(parcelID)?.parcel.pickupDeadline
            else { return false }
            return deadline > now
        }.map(alert)
    }

    private func profile(_ p: PhoneProfile) -> Object {
        ["id": p.id, "phone": p.phone, "alias": p.alias, "displayName": p.displayName,
         "colorHex": p.colorHex, "isEnabled": p.isEnabled, "notifications": p.notifications.rawValue,
         "canUse": store.canUseProfile(p.id), "canAddIntegration": store.canAddIntegration(to: p.id)]
    }

    private func account(_ a: CarrierAccount) -> Object {
        let state = store.syncState(a.id)
        let count = store.activeParcelCount(forAccount: a.id)
        var object: Object = [
            "id": a.id, "carrier": a.carrier.rawValue, "profileID": a.profileID, "login": a.login,
            "isEnabled": a.isEnabled, "state": a.state.rawValue, "count": count, "canUse": store.canUseAccount(a),
        ]
        object["lastError"] = state.lastError
        object["lastSuccess"] = state.lastSuccessAt?.millis
        object["statusText"] = accountStatus(a, state, count)
        return object
    }

    private func accountStatus(_ account: CarrierAccount, _ state: AccountSyncState, _ count: Int) -> String {
        guard store.canUseAccount(account), account.isEnabled else { return L("Sprawdzanie wstrzymane") }
        guard account.state == .active else { return L("Sesja wygasła — zaloguj się ponownie") }
        if let message = state.lastError { return L("Błąd: \(message)") }
        guard let checked = state.lastSuccessAt else { return L("Czeka na pierwsze sprawdzenie") }
        var pieces = [count == 0 ? L("Brak paczek w drodze") : Phrases.parcels(count)]
        let sent = store.activeSentCount(forAccount: account.id)
        if sent > 0 { pieces.append(L("wysłane: \(sent)")) }
        pieces.append(DayFormatter(calendar: store.deps.calendar).ago(checked, now: store.deps.now()))
        return pieces.joined(separator: " · ")
    }

    private func place(_ p: SavedPlace) -> Object {
        var object: Object = ["id": p.id, "name": p.displayName, "lat": p.location.latitude,
                              "lon": p.location.longitude, "radius": p.radius, "canUse": store.canUsePlace(p.id)]
        object["label"] = p.label
        return object
    }

    private func log(_ item: SyncLogEntry) -> Object {
        var object: Object = ["id": item.id, "date": item.date.millis, "title": item.title, "message": item.message,
                              "isError": item.isError, "durationMs": item.durationMs]
        object["carrier"] = item.carrier?.rawValue
        return object
    }

    private func alert(_ item: LocalNotification) -> Object {
        var object: Object = ["id": item.id, "title": item.title, "body": item.body]
        object["subtitle"] = item.subtitle
        object["parcelID"] = item.parcelID
        object["offersCourierCall"] = item.offersCourierCall && !store.isDemo
        object["isMissedDeliveryAttempt"] = item.isMissedDeliveryAttempt
        object["fireDate"] = item.fireDate?.millis
        object["lat"] = item.region?.center.latitude
        object["lon"] = item.region?.center.longitude
        object["radius"] = item.region?.radius
        return object
    }

    private func section(_ section: ParcelSection) -> Object {
        ["id": section.id, "title": section.title, "collapsed": section.isCollapsed, "rows": section.rows.map(\.id)]
    }

    private func parcel(_ record: TrackedParcel) -> Object? {
        guard let row = store.row(for: record.id), let detail = store.detail(for: record.id) else { return nil }
        var object: Object = [
            "id": record.id, "carrier": row.carrier.rawValue, "carrierName": row.carrier.displayName,
            "title": row.title, "number": row.trackingNumber, "status": row.status.rawValue,
            "statusText": row.isPickupPending || row.isProblemResolved
                ? row.statusText : HistoryText.rowLabel(record.parcel, fallback: row.statusText),
            "isPickupPending": row.isPickupPending, "canMarkPickedUp": row.canMarkPickedUp,
            "isProblemResolved": row.isProblemResolved, "canResolveProblem": row.canResolveProblem,
            "direction": row.direction.rawValue, "stage": row.stage,
            "manual": detail.isManual, "hidden": detail.isHidden, "unread": row.isUnread,
            "urgent": row.isUrgent, "notifications": detail.notifications.rawValue,
            "tags": row.tags.map { ["id": $0.id, "name": $0.name, "colorHex": $0.colorHex] },
            "codeLabel": detail.codeLabel, "canOpen": detail.canOpenRemotely,
            "orlenLocker": detail.orlenLocker,
            "hasImportedPickupQR": detail.hasImportedPickupQR,
            "canImportPocztexSMS": detail.canImportPocztexSMS,
            "hasImportedPocztexSMS": detail.hasImportedPocztexSMS,
            "needsCarrierSite": detail.needsCarrierSite,
            "facts": detail.facts.map { ["label": $0.label, "value": $0.value] },
            "timeline": zip(detail.timeline, record.parcel.events).map { history($0, event: $1, carrier: row.carrier) },
            "route": row.isPickupPending ? [] : (detail.route?.stops ?? []).map(stop),
        ]
        object["profileID"] = store.manualParcel(record.id)?.profileID ?? row.tags.first?.id
        if !store.isDemo { object["courierDialNumber"] = record.courierDialNumber(at: store.deps.now()) }
        if row.direction == .incoming { object["recipient"] = row.recipient }
        // Shared list order and boundaries already account for filtering and grouping.
        // Transfer the localized count without exposing other shipment numbers.
        if let count = row.compartmentCount, count > 1 {
            object["compartmentLabel"] = Phrases.multiCompartment(count)
            object["startsCompartment"] = row.startsCompartment
            object["endsCompartment"] = row.endsCompartment
        }
        object["timeText"] = row.timeText
        object["etaLabel"] = row.etaLabel
        if let countdown = detail.countdown {
            // Android Auto uses "deadline" for eligibility. Estimates only drive the visual bar.
            let now = store.deps.now()
            object[countdown.isEstimated ? "estimatedCountdownEnd" : "deadline"] = countdown.deadline.millis
            object["countdownStart"] = countdown.start.millis
            object["fraction"] = countdown.fraction(at: now)
            object["heat"] = countdown.heat(at: now)
        }
        object["deadlineText"] = detail.deadlineText
        if let estimate = detail.estimatedPickupText {
            object["estimatedPickupLabel"] = L("Szacowany termin odbioru")
            object["estimatedPickupText"] = estimate
        }
        object["code"] = detail.pickupCode
        object["qr"] = detail.qrPayload
        object["barcode"] = detail.barcodePayload
        object["point"] = detail.pickupPoint?.name
        object["address"] = detail.pickupPoint?.addressLine
        object["lat"] = detail.pickupPoint?.location?.latitude
        object["lon"] = detail.pickupPoint?.location?.longitude
        object["hint"] = detail.pickupPoint?.hint
        if !row.isPickupPending, store.settings.showMap, !store.isDemo {
            let pending = RouteBuilder.placesToLocate(for: record.parcel, places: store.placeBook, now: store.deps.now())
            let queries = pending.filter(\.isCityQuery).map(\.query)
            if !queries.isEmpty { object["routeQueries"] = queries }
        }
        object["url"] = detail.trackingURL?.scheme == "https" ? detail.trackingURL?.absoluteString : nil
        object["summary"] = detail.summary
        return object
    }

    private func history(_ entry: HistoryEntry, event: TrackingEvent, carrier: Carrier) -> Object {
        let text = HistoryText(event, carrier: carrier)
        var item: Object = ["title": text.title]
        item["status"] = entry.status?.rawValue
        item["detail"] = text.detail
        item["summary"] = text.summary
        item["original"] = text.original
        item["place"] = entry.place
        item["day"] = entry.dayText
        item["time"] = entry.timeText
        return item
    }

    private func stop(_ stop: RouteStop) -> Object {
        ["name": stop.name, "lat": stop.location.latitude, "lon": stop.location.longitude, "role": stop.role.rawValue]
    }
}

extension PlaceResolver.QualifiedPlace {
    /// Only city, optional region code and country. Reject street numbers, codes,
    /// contact details and extra address lines before anything can reach Geocoder.
    var isCityQuery: Bool {
        let parts = query.components(separatedBy: ", ")
        guard parts.count == 2 || parts.count == 3 else { return false }
        if parts.count == 3 {
            let region = parts[1]
            guard (2...3).contains(region.count), region.allSatisfy({ $0.isASCII && $0.isUppercase }) else { return false }
        }
        return parts[0].contains(where: \.isLetter)
            && parts.allSatisfy { part in part.allSatisfy { $0.isLetter || " -.'’".contains($0) } }
    }
}
