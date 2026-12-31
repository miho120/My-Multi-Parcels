import Foundation
import ParcelKit

/// Okolica, po wejściu w którą system pokazuje powiadomienie.
public struct NotificationRegion: Sendable, Equatable {
    public var center: GeoPoint
    /// Promień w metrach.
    public var radius: Double

    public init(center: GeoPoint, radius: Double) {
        self.center = center
        self.radius = radius
    }
}

/// Lokalne powiadomienie do pokazania lub zaplanowania.
public struct LocalNotification: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable {
        case statusChange
        case pickupReminder
        /// Przypomnienie o czekających paczkach po wejściu w okolicę punktu odbioru albo zapisanego miejsca.
        case placeReminder
        case info
    }

    /// Stały identyfikator: to samo zdarzenie nigdy nie da dwóch powiadomień.
    public var id: String
    public var kind: Kind
    public var title: String
    public var subtitle: String?
    public var body: String
    public var parcelID: String?
    /// `nil` = pokaż od razu.
    public var fireDate: Date?
    /// Powiadomienie czeka na wejście telefonu w tę okolicę (zamiast na godzinę). Pilnuje jej system:
    /// aplikacja nie dostaje pozycji i nie musi działać.
    public var region: NotificationRegion?
    /// Ważne dla użytkownika teraz (do odbioru, w doręczeniu, problem).
    public var isTimeSensitive: Bool
    /// Dotyczy odbioru paczki, więc ma sens także na ekranie samochodu (CarPlay). Pozostałe powiadomienia
    /// zostają w telefonie: Apple pozwala pokazywać w aucie tylko to, co przydaje się w czasie jazdy.
    public var showsInCar: Bool
    /// The notification only carries the parcel identifier. Resolve the current number after unlocking.
    public var offersCourierCall: Bool = false
    public var isMissedDeliveryAttempt: Bool = false

    public init(id: String, kind: Kind, title: String, subtitle: String? = nil, body: String, parcelID: String? = nil,
                fireDate: Date? = nil, region: NotificationRegion? = nil, isTimeSensitive: Bool = false,
                showsInCar: Bool = false) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.parcelID = parcelID
        self.fireDate = fireDate
        self.region = region
        self.isTimeSensitive = isTimeSensitive
        self.showsInCar = showsInCar
    }
}

/// Rozstrzyga, czy dla paczki wolno wysłać powiadomienie: paczka → numer → ustawienie globalne.
public enum NotificationPolicy {
    public static func isEnabled(override: ParcelOverride?, profiles: [PhoneProfile], settings: AppSettings) -> Bool {
        if let mode = override?.notifications, mode != .inherit {
            return mode == .on
        }
        // Ukryta paczka milczy, chyba że użytkownik wprost włączył dla niej powiadomienia.
        if override?.isHidden == true {
            return false
        }
        let modes = profiles.map(\.notifications).filter { $0 != .inherit }
        if !modes.isEmpty {
            return modes.contains(.on)
        }
        return settings.notificationsEnabled
    }

    /// Czy dana zmiana mieści się w wybranym poziomie szczegółowości.
    public static func passesLevel(_ change: ParcelChange, level: NotificationLevel, notifyNew: Bool) -> Bool {
        switch change.kind {
        case .added:
            guard notifyNew else { return false }
            // Paczka dodana już jako doręczona (np. stare konto) nie jest nowością.
            return !change.parcel.status.isTerminal
        case .statusChanged(let from, let rawFrom):
            switch level {
            case .all:
                return true
            case .important:
                if change.isNewProblemAfterResolution { return true }
                if from == .exception, change.parcel.isMissedDeliveryAttempt {
                    var previous = change.parcel
                    previous.rawStatus = rawFrom
                    previous.statusText = nil
                    return !previous.isMissedDeliveryAttempt
                }
                guard from != change.parcel.status else { return false }
                switch change.parcel.status {
                case .outForDelivery, .readyForPickup, .delivered, .exception, .returned: return true
                default: return false
                }
            }
        }
    }
}

/// Buduje treść powiadomień ze zmian wykrytych podczas synchronizacji.
public enum NotificationPlanner {
    /// - Parameter carShowsCodes: czy użytkownik pozwolił pokazywać kody odbioru na ekranie samochodu. Bez tej zgody
    ///   powiadomienie z kodem w treści zostaje w telefonie.
    public static func notifications(for changes: [ParcelChange], overrides: [String: ParcelOverride],
                                     resolver: ProfileResolver, tracked: [String: TrackedParcel], settings: AppSettings,
                                     carShowsCodes: Bool = false, now: Date,
                                     calendar: Calendar = .current) -> [LocalNotification] {
        let formatter = DayFormatter(calendar: calendar)
        var result: [LocalNotification] = []
        let peers = CompartmentScope.confirmedPeers(in: tracked.values)
        for var change in changes {
            guard NotificationPolicy.passesLevel(change, level: settings.notificationLevel, notifyNew: settings.notifyNewParcel) else {
                continue
            }
            if change.parcel.isOutgoing, !settings.notifySentParcels { continue }
            let override = overrides[change.parcelID]
            let record = tracked[change.parcelID] ?? TrackedParcel(parcel: change.parcel, accountIDs: change.accountIDs, firstSeenAt: now)
            if record.isPickupPending || record.isProblemResolved { continue }
            let profiles = resolver.profiles(for: record)
            if !profiles.isEmpty, !profiles.contains(where: \.isEnabled) { continue }
            guard NotificationPolicy.isEnabled(override: override, profiles: profiles, settings: settings) else { continue }
            let call = record.courierDialNumber(at: now) != nil && record.parcel.status == change.parcel.status
            if let group = peers[change.parcelID] { change.parcel.multiCompartment = group }
            var notice = statusNotification(change, override: override, profiles: profiles, settings: settings,
                                            carShowsCodes: carShowsCodes, now: now, formatter: formatter)
            notice.isMissedDeliveryAttempt = change.parcel.isMissedDeliveryAttempt
            notice.offersCourierCall = call && (change.parcel.status == .outForDelivery || notice.isMissedDeliveryAttempt)
            if notice.offersCourierCall && notice.isMissedDeliveryAttempt {
                notice.body += "\n" + L("Zadzwonić do kuriera?")
            }
            // Repeated attempts on separate days can have the very same carrier status code.
            if notice.isMissedDeliveryAttempt || notice.offersCourierCall {
                let day = calendar.startOfDay(for: change.parcel.statusChangedAt ?? now)
                notice.id += "." + String(Int(day.timeIntervalSince1970))
            }
            result.append(notice)
        }
        return result
    }

    static func statusNotification(_ change: ParcelChange, override: ParcelOverride?, profiles: [PhoneProfile],
                                   settings: AppSettings, carShowsCodes: Bool = false, now: Date,
                                   formatter: DayFormatter) -> LocalNotification {
        let parcel = change.parcel
        let name = displayName(parcel, override: override)
        let statusText = LT(parcel.statusText?.nilIfBlank
            ?? StatusNormalizer.displayText(raw: parcel.rawStatus, carrier: parcel.carrier, status: parcel.status))
        let outgoing = parcel.isOutgoing
        let title: String
        switch change.kind {
        case .added: title = "\(parcel.carrier.displayName) · \(outgoing ? L("Nowa przesyłka wysłana") : L("Nowa paczka"))"
        case .statusChanged: title = "\(parcel.carrier.displayName) · \(statusLabel(parcel))"
        }
        var lines: [String] = []
        var showsCode = false
        switch parcel.status {
        case .readyForPickup where outgoing:
            if let point = parcel.pickupPoint?.name?.nilIfBlank {
                lines.append(L("Czeka na odbiorcę w: \(point)"))
            }
        case .outForDelivery where outgoing:
            lines.append(L("Kurier jest w drodze do odbiorcy"))
        case .readyForPickup:
            if let group = parcel.multiCompartment, parcel.carrier == .inpost, parcel.deliveryMethod == .locker {
                lines.append(Phrases.multiCompartment(group.count))
            }
            if let point = parcel.pickupPoint?.name?.nilIfBlank {
                lines.append(L("Czeka w: \(point)"))
            }
            if settings.showPickupCodeInNotification, let code = parcel.pickupCode?.nilIfBlank {
                lines.append(L("Kod odbioru: \(code)"))
                showsCode = true
            }
            if let deadline = parcel.pickupDeadline {
                lines.append(parcel.pickupDayLabel(now: now) ?? formatter.pickupDeadline(deadline, now: now))
            }
        case .outForDelivery:
            if let from = parcel.etaFrom, let to = parcel.etaTo, to > from {
                lines.append(L("Doręczenie \(formatter.relativeDay(from, now: now)) \(formatter.timeWindow(from: from, to: to))"))
            } else {
                lines.append(L("Kurier jest w drodze do Ciebie"))
            }
        default:
            if parcel.isMissedDeliveryAttempt {
                if case .added = change.kind { lines.append(L("Nieudana próba doręczenia")) }
            } else if statusText != parcel.status.label {
                lines.append(statusText)
            } else if case .added = change.kind {
                lines.append(statusText)
            }
        }
        let body = ([name] + lines).joined(separator: "\n")
        let urgent: Bool
        switch parcel.status {
        // Paczka nadana: pilny jest tylko problem — odbiór i doręczenie dotyczą odbiorcy.
        case .readyForPickup, .outForDelivery: urgent = !outgoing
        case .exception: urgent = true
        default: urgent = false
        }
        let eventKey = "\(parcel.status.rawValue)|\(parcel.rawStatus?.uppercased() ?? "")"
        return LocalNotification(
            id: stableID(prefix: "status", parcel.id, eventKey),
            kind: .statusChange,
            title: title,
            subtitle: profiles.isEmpty ? nil : profiles.map(\.displayName).joined(separator: ", "),
            body: body,
            parcelID: parcel.id,
            isTimeSensitive: urgent,
            // W samochodzie liczy się tylko to, po co można pojechać: własna paczka czekająca w punkcie.
            showsInCar: !outgoing && parcel.status == .readyForPickup && (!showsCode || carShowsCodes)
        )
    }

    /// Przypomnienia o kończącym się terminie odbioru — planowane z góry, działają bez sieci.
    public static func pickupReminders(parcels: [TrackedParcel], overrides: [String: ParcelOverride], resolver: ProfileResolver,
                                       settings: AppSettings, now: Date, calendar: Calendar = .current) -> [LocalNotification] {
        guard settings.pickupReminderEnabled else { return [] }
        let formatter = DayFormatter(calendar: calendar)
        var result: [LocalNotification] = []
        let peers = CompartmentScope.confirmedPeers(in: parcels)
        for tracked in parcels {
            let parcel = tracked.parcel
            guard tracked.isWaitingForPickup, let deadline = parcel.pickupDeadline else { continue }
            let fireDate = deadline.addingTimeInterval(-Double(settings.pickupReminderHours) * 3600)
            guard fireDate > now else { continue }
            let override = overrides[tracked.id]
            let profiles = resolver.profiles(for: tracked)
            if !profiles.isEmpty, !profiles.contains(where: \.isEnabled) { continue }
            guard NotificationPolicy.isEnabled(override: override, profiles: profiles, settings: settings) else { continue }
            let reminder = parcel.pickupDayLabel(now: fireDate)
                ?? L("Termin odbioru mija \(formatter.relativeDayAndTime(deadline, now: fireDate))")
            var body = displayName(parcel, override: override) + "\n" + reminder
            if let point = parcel.pickupPoint?.name?.nilIfBlank {
                body += " · \(point)"
            }
            if let group = tracked.activeMultiCompartment ?? peers[tracked.id] {
                body += "\n" + Phrases.multiCompartment(group.count)
            }
            result.append(LocalNotification(
                id: reminderPrefix + stableID(prefix: "r", tracked.id, String(Int(deadline.timeIntervalSince1970))),
                kind: .pickupReminder,
                title: "\(parcel.carrier.displayName) · \(L("Odbierz paczkę"))",
                subtitle: profiles.isEmpty ? nil : profiles.map(\.displayName).joined(separator: ", "),
                body: body,
                parcelID: tracked.id,
                fireDate: fireDate,
                isTimeSensitive: true,
                showsInCar: true
            ))
        }
        return result
    }

    /// Prefiks identyfikatorów przypomnień — po nim aplikacja rozpoznaje i wymienia zaplanowane przypomnienia.
    public static let reminderPrefix = "pickup-reminder."

    // MARK: Przypomnienia o miejscu

    /// Prefiks identyfikatorów przypomnień o miejscu (punkt odbioru w pobliżu, wejście w zapisany obszar).
    public static let placePrefix = "place-reminder."
    /// iOS monitoruje maksymalnie 20 regionów aplikacji. Rezerwujemy dotychczasowe 12 dla punktów odbioru.
    public static let maxPickupPlaces = 12
    public static let maxSavedPlaces = 20 - maxPickupPlaces

    public static func placeReminders(parcels: [TrackedParcel], overrides: [String: ParcelOverride], resolver: ProfileResolver,
                                      settings: AppSettings, home: GeoPoint?, now: Date,
                                      calendar: Calendar = .current) -> [LocalNotification] {
        let saved = home.map { SavedPlace(location: $0, savedAt: now, id: "home", radius: settings.homeRadius) }
        return placeReminders(parcels: parcels, overrides: overrides, resolver: resolver, settings: settings,
                              savedPlaces: saved.map { [$0] } ?? [], now: now, calendar: calendar)
    }

    /// Jeden alert dla każdego punktu odbioru i zbiorcze przypomnienie w każdym aktywnym miejscu.
    /// Nazwy i adresy prywatnych miejsc nie trafiają do treści powiadomienia, także w CarPlay.
    public static func placeReminders(parcels: [TrackedParcel], overrides: [String: ParcelOverride], resolver: ProfileResolver,
                                      settings: AppSettings, savedPlaces: [SavedPlace], now: Date,
                                      calendar: Calendar = .current) -> [LocalNotification] {
        guard settings.nearPickupReminderEnabled || settings.homeReminderEnabled else { return [] }
        let waiting = parcels.filter { tracked in
            guard tracked.isWaitingForPickup else { return false }
            let profiles = resolver.profiles(for: tracked)
            if !profiles.isEmpty, !profiles.contains(where: \.isEnabled) { return false }
            return NotificationPolicy.isEnabled(override: overrides[tracked.id], profiles: profiles, settings: settings)
        }.sorted { lhs, rhs in
            let left = lhs.parcel.pickupDeadline ?? .distantFuture
            let right = rhs.parcel.pickupDeadline ?? .distantFuture
            return left != right ? left < right : lhs.id < rhs.id
        }
        guard !waiting.isEmpty else { return [] }
        let formatter = DayFormatter(calendar: calendar)
        var result: [LocalNotification] = []

        if settings.nearPickupReminderEnabled {
            // Paczki są już ułożone od najbliższego terminu, więc pierwsze grupy to te najpilniejsze.
            var order: [String] = []
            var groups: [String: [TrackedParcel]] = [:]
            for tracked in waiting {
                guard let location = tracked.parcel.pickupPoint?.location, location.isValid else { continue }
                let key = placeKey(location)
                if groups[key] == nil {
                    order.append(key)
                }
                groups[key, default: []].append(tracked)
            }
            for key in order.prefix(maxPickupPlaces) {
                guard let group = groups[key], let first = group.first, let point = first.parcel.pickupPoint,
                      let location = point.location else { continue }
                var lines = [pointLabel(first.parcel)]
                lines.append(contentsOf: parcelLines(group, overrides: overrides))
                if let deadline = group.compactMap(\.parcel.pickupDeadline).min() {
                    lines.append(L("Odbierz do: \(Lf("date.day.time", formatter.shortDate(deadline, now: now), formatter.time(deadline)))"))
                }
                let title = LN("parcels.waiting.nearby", group.count)
                let body = lines.joined(separator: "\n")
                let radius = Double(settings.nearPickupRadius)
                result.append(LocalNotification(
                    id: placePrefix + stableID(prefix: "near", key, String(settings.nearPickupRadius), title, body),
                    kind: .placeReminder,
                    title: title,
                    body: body,
                    parcelID: group.count == 1 ? first.id : nil,
                    region: NotificationRegion(center: location, radius: radius),
                    isTimeSensitive: true,
                    showsInCar: true
                ))
            }
        }

        if settings.homeReminderEnabled, !savedPlaces.isEmpty {
            var order: [String] = []
            var counts: [String: Int] = [:]
            for tracked in waiting {
                let label = pointLabel(tracked.parcel)
                if counts[label] == nil {
                    order.append(label)
                }
                counts[label, default: 0] += 1
            }
            var lines = order.prefix(4).map { label in
                let count = counts[label] ?? 0
                return count > 1 ? "\(label) · \(Phrases.parcels(count))" : label
            }
            if order.count > 4 {
                lines.append(LN("more.points", order.count - 4))
            }
            let title = LN("parcels.to.collect", waiting.count)
            let body = lines.joined(separator: "\n")
            let parcelID = waiting.count == 1 ? waiting[0].id : nil
            // Miejsce pokrywające się z punktem odbioru nie powoduje dwóch powiadomień.
            var occupied = Set(result.compactMap(\.region).map { placeKey($0.center) })
            var available = maxSavedPlaces
            for place in savedPlaces {
                guard available > 0 else { break }
                guard place.isValid else { continue }
                let key = placeKey(place.location)
                guard occupied.insert(key).inserted else { continue }
                available -= 1
                result.append(LocalNotification(
                    id: placePrefix + stableID(prefix: "home", key, String(place.radius), title, body, parcelID ?? ""),
                    kind: .placeReminder,
                    title: title,
                    body: body,
                    parcelID: parcelID,
                    region: NotificationRegion(center: place.location, radius: Double(place.radius)),
                    isTimeSensitive: false,
                    showsInCar: true
                ))
            }
        }
        return result
    }

    /// Klucz miejsca: współrzędne z dokładnością do ok. 10 m — paczki w tym samym automacie trafiają do jednej grupy.
    static func placeKey(_ location: GeoPoint) -> String {
        String(format: "%.4f,%.4f", location.latitude, location.longitude)
    }

    /// „InPost · WAW123M” albo — bez nazwy punktu — adres; w ostateczności sam przewoźnik.
    static func pointLabel(_ parcel: Parcel) -> String {
        let carrier = parcel.carrier.displayName
        if let name = parcel.pickupPoint?.name?.nilIfBlank {
            return "\(carrier) · \(name)"
        }
        if let address = parcel.pickupPoint?.addressLine {
            return "\(carrier) · \(address)"
        }
        return carrier
    }

    /// Nazwy paczek z jednego punktu: najwyżej trzy, reszta jako liczba.
    static func parcelLines(_ group: [TrackedParcel], overrides: [String: ParcelOverride]) -> [String] {
        var lines = group.prefix(3).map { displayName($0.parcel, override: overrides[$0.id]) }
        if group.count > 3 {
            lines.append(LN("more.parcels", group.count - 3))
        }
        return lines
    }

    static func displayName(_ parcel: Parcel, override: ParcelOverride?) -> String {
        if let name = override?.customName?.nilIfBlank { return name }
        if let title = parcel.carrierTitle?.nilIfBlank { return title }
        if let other = parcel.counterparty {
            return parcel.isOutgoing ? L("Paczka do \(other)") : L("Paczka od \(other)")
        }
        return L("Paczka \(ListOrganizer.shortNumber(parcel.trackingNumber))")
    }

    /// Nazwa statusu w tytule powiadomienia; dla paczki nadanej z punktu widzenia nadawcy.
    static func statusLabel(_ parcel: Parcel) -> String {
        if parcel.isMissedDeliveryAttempt { return L("Nieudana próba doręczenia") }
        guard parcel.isOutgoing else { return parcel.status.label }
        switch parcel.status {
        case .readyForPickup: return L("Czeka na odbiorcę")
        case .delivered: return L("Doręczona odbiorcy")
        case .returned: return L("Wraca do Ciebie")
        default: return parcel.status.label
        }
    }

    /// Krótki, stały identyfikator z dowolnych składników (SHA-256, pierwsze 16 znaków hex).
    public static func stableID(prefix: String, _ parts: String...) -> String {
        let digest = SHA256.hexDigest(parts.joined(separator: "\u{1F}"))
        return "\(prefix).\(digest.prefix(16))"
    }
}
