import Foundation
import ParcelKit

/// Lokalne powiadomienie do pokazania lub zaplanowania.
public struct LocalNotification: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable {
        case statusChange
        case pickupReminder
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
    /// Ważne dla użytkownika teraz (do odbioru, w doręczeniu, problem).
    public var isTimeSensitive: Bool

    public init(id: String, kind: Kind, title: String, subtitle: String? = nil, body: String, parcelID: String? = nil,
                fireDate: Date? = nil, isTimeSensitive: Bool = false) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.parcelID = parcelID
        self.fireDate = fireDate
        self.isTimeSensitive = isTimeSensitive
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
        case .statusChanged(let from, _):
            switch level {
            case .all:
                return true
            case .important:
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
    public static func notifications(for changes: [ParcelChange], overrides: [String: ParcelOverride],
                                     resolver: ProfileResolver, tracked: [String: TrackedParcel], settings: AppSettings,
                                     now: Date, calendar: Calendar = .current) -> [LocalNotification] {
        let formatter = DayFormatter(calendar: calendar)
        var result: [LocalNotification] = []
        for change in changes {
            guard NotificationPolicy.passesLevel(change, level: settings.notificationLevel, notifyNew: settings.notifyNewParcel) else {
                continue
            }
            if change.parcel.isOutgoing, !settings.notifySentParcels { continue }
            let override = overrides[change.parcelID]
            let record = tracked[change.parcelID] ?? TrackedParcel(parcel: change.parcel, accountIDs: change.accountIDs, firstSeenAt: now)
            let profiles = resolver.profiles(for: record)
            if !profiles.isEmpty, !profiles.contains(where: \.isEnabled) { continue }
            guard NotificationPolicy.isEnabled(override: override, profiles: profiles, settings: settings) else { continue }
            result.append(statusNotification(change, override: override, profiles: profiles, settings: settings, now: now,
                                             formatter: formatter))
        }
        return result
    }

    static func statusNotification(_ change: ParcelChange, override: ParcelOverride?, profiles: [PhoneProfile],
                                   settings: AppSettings, now: Date, formatter: DayFormatter) -> LocalNotification {
        let parcel = change.parcel
        let name = displayName(parcel, override: override)
        let statusText = parcel.statusText?.nilIfBlank
            ?? StatusNormalizer.displayText(raw: parcel.rawStatus, carrier: parcel.carrier, status: parcel.status)
        let outgoing = parcel.isOutgoing
        let title: String
        switch change.kind {
        case .added: title = "\(parcel.carrier.displayName) · \(outgoing ? "Nowa przesyłka wysłana" : "Nowa paczka")"
        case .statusChanged: title = "\(parcel.carrier.displayName) · \(statusLabel(parcel))"
        }
        var lines: [String] = []
        switch parcel.status {
        case .readyForPickup where outgoing:
            if let point = parcel.pickupPoint?.name?.nilIfBlank {
                lines.append("Czeka na odbiorcę w: \(point)")
            }
        case .outForDelivery where outgoing:
            lines.append("Kurier jest w drodze do odbiorcy")
        case .readyForPickup:
            if let point = parcel.pickupPoint?.name?.nilIfBlank {
                lines.append("Czeka w: \(point)")
            }
            if settings.showPickupCodeInNotification, let code = parcel.pickupCode?.nilIfBlank {
                lines.append("Kod odbioru: \(code)")
            }
            if let deadline = parcel.pickupDeadline {
                lines.append(formatter.pickupDeadline(deadline, now: now))
            }
        case .outForDelivery:
            if let from = parcel.etaFrom, let to = parcel.etaTo, to > from {
                lines.append("Doręczenie \(formatter.relativeDay(from, now: now)) \(formatter.timeWindow(from: from, to: to))")
            } else {
                lines.append("Kurier jest w drodze do Ciebie")
            }
            if let courier = parcel.courierPhone?.nilIfBlank {
                lines.append("Kurier: \(courier)")
            }
        default:
            if statusText != parcel.status.label {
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
            isTimeSensitive: urgent
        )
    }

    /// Przypomnienia o kończącym się terminie odbioru — planowane z góry, działają bez sieci.
    public static func pickupReminders(parcels: [TrackedParcel], overrides: [String: ParcelOverride], resolver: ProfileResolver,
                                       settings: AppSettings, now: Date, calendar: Calendar = .current) -> [LocalNotification] {
        guard settings.pickupReminderEnabled else { return [] }
        let formatter = DayFormatter(calendar: calendar)
        var result: [LocalNotification] = []
        for tracked in parcels {
            let parcel = tracked.parcel
            guard !tracked.isFinished, !parcel.isOutgoing, parcel.status == .readyForPickup,
                  let deadline = parcel.pickupDeadline else { continue }
            let fireDate = deadline.addingTimeInterval(-Double(settings.pickupReminderHours) * 3600)
            guard fireDate > now else { continue }
            let override = overrides[tracked.id]
            let profiles = resolver.profiles(for: tracked)
            if !profiles.isEmpty, !profiles.contains(where: \.isEnabled) { continue }
            guard NotificationPolicy.isEnabled(override: override, profiles: profiles, settings: settings) else { continue }
            var body = "\(displayName(parcel, override: override))\nTermin odbioru mija \(formatter.relativeDayAndTime(deadline, now: fireDate))"
            if let point = parcel.pickupPoint?.name?.nilIfBlank {
                body += " · \(point)"
            }
            result.append(LocalNotification(
                id: reminderPrefix + stableID(prefix: "r", tracked.id, String(Int(deadline.timeIntervalSince1970))),
                kind: .pickupReminder,
                title: "\(parcel.carrier.displayName) · Odbierz paczkę",
                subtitle: profiles.isEmpty ? nil : profiles.map(\.displayName).joined(separator: ", "),
                body: body,
                parcelID: tracked.id,
                fireDate: fireDate,
                isTimeSensitive: true
            ))
        }
        return result
    }

    /// Prefiks identyfikatorów przypomnień — po nim aplikacja rozpoznaje i wymienia zaplanowane przypomnienia.
    public static let reminderPrefix = "pickup-reminder."

    static func displayName(_ parcel: Parcel, override: ParcelOverride?) -> String {
        if let name = override?.customName?.nilIfBlank { return name }
        if let title = parcel.carrierTitle?.nilIfBlank { return title }
        if let other = parcel.counterparty { return "Paczka \(parcel.isOutgoing ? "do" : "od") \(other)" }
        return "Paczka \(ListOrganizer.shortNumber(parcel.trackingNumber))"
    }

    /// Nazwa statusu w tytule powiadomienia; dla paczki nadanej z punktu widzenia nadawcy.
    static func statusLabel(_ parcel: Parcel) -> String {
        guard parcel.isOutgoing else { return parcel.status.label }
        switch parcel.status {
        case .readyForPickup: return "Czeka na odbiorcę"
        case .delivered: return "Doręczona odbiorcy"
        case .returned: return "Wraca do Ciebie"
        default: return parcel.status.label
        }
    }

    /// Krótki, stały identyfikator z dowolnych składników (SHA-256, pierwsze 16 znaków hex).
    public static func stableID(prefix: String, _ parts: String...) -> String {
        let digest = SHA256.hexDigest(parts.joined(separator: "\u{1F}"))
        return "\(prefix).\(digest.prefix(16))"
    }
}
