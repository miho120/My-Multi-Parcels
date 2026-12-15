import Foundation

/// Oczekiwany termin doręczenia paczki.
public struct ETAEstimate: Sendable, Equatable, Hashable, Codable {
    public enum Source: String, Sendable, Codable {
        /// Termin podany przez przewoźnika.
        case carrier
        /// Termin wyliczony przez aplikację (pokazywany z dopiskiem „szac.”).
        case estimated
    }

    /// Początek okna doręczenia. Gdy `hasTime == false`, liczy się tylko dzień.
    public var from: Date
    public var to: Date?
    public var source: Source
    /// Czy przewoźnik podał także godzinę (okno czasowe).
    public var hasTime: Bool

    public init(from: Date, to: Date? = nil, source: Source, hasTime: Bool = false) {
        self.from = from
        self.to = to
        self.source = source
        self.hasTime = hasTime
    }

    public var isEstimated: Bool { source == .estimated }
}

/// Wylicza oczekiwaną datę doręczenia: najpierw termin od przewoźnika, a gdy go nie ma —
/// heurystyka na podstawie statusu, daty nadania i typowego czasu przewoźnika w dniach roboczych.
public enum ETAEstimator {
    /// Typowy czas doręczenia w kraju, w dniach roboczych od nadania.
    public static func typicalBusinessDays(for carrier: Carrier) -> Int {
        switch carrier {
        case .inpost, .dpd, .dhl, .gls, .allegro: return 1
        case .orlen, .pocztex, .ups, .fedex, .other: return 2
        }
    }

    /// Przewoźnicy doręczający także w soboty (automaty paczkowe).
    static func deliversOnSaturday(_ parcel: Parcel) -> Bool {
        switch parcel.carrier {
        case .inpost: return parcel.deliveryMethod != .door
        case .orlen, .allegro: return true
        default: return parcel.deliveryMethod == .locker
        }
    }

    public static func estimate(for parcel: Parcel, now: Date, calendar: Calendar = TolerantDate.warsawCalendar) -> ETAEstimate? {
        // Dla paczek doręczonych, czekających na odbiór i anulowanych termin nie ma sensu.
        switch parcel.status {
        case .delivered, .returned, .cancelled, .readyForPickup, .unknown:
            return nil
        case .created, .inTransit, .outForDelivery, .exception:
            break
        }
        let business = BusinessCalendar(calendar: calendar, deliversOnSaturday: deliversOnSaturday(parcel))
        let today = business.startOfDay(now)

        if let carrierDate = parcel.etaFrom {
            let day = business.startOfDay(carrierDate)
            if day >= today {
                let hasTime = hasTimeComponent(carrierDate, calendar: calendar) || parcel.etaTo.map { $0 > carrierDate } == true
                return ETAEstimate(from: carrierDate, to: parcel.etaTo, source: .carrier, hasTime: hasTime)
            }
            // Termin przewoźnika minął, a paczka nadal jest w drodze — szacujemy od dziś.
        }

        // Dwa dni robocze od nadania mają sens dla krajowej usługi UPS. Zagraniczny
        // skan w sortowni nie jest podstawą do obietnicy dostawy dziś lub jutro.
        if parcel.carrier == .ups, parcel.isInternational != false, parcel.status != .outForDelivery {
            return nil
        }

        switch parcel.status {
        case .outForDelivery:
            return ETAEstimate(from: nextDeliveryDay(from: now, business: business, cutoffHour: 21), source: .estimated)
        case .inTransit:
            guard let start = parcel.shippedAt ?? parcel.events.compactMap(\.date).min() ?? parcel.statusChangedAt else {
                return ETAEstimate(from: business.adding(businessDays: 1, to: now), source: .estimated)
            }
            let planned = business.adding(businessDays: typicalBusinessDays(for: parcel.carrier), to: start)
            if planned >= today {
                return ETAEstimate(from: planned == today ? nextDeliveryDay(from: now, business: business, cutoffHour: 18) : planned,
                                   source: .estimated)
            }
            // Spóźniona względem typowego czasu: najbliższy możliwy dzień doręczenia.
            return ETAEstimate(from: nextDeliveryDay(from: now, business: business, cutoffHour: 12), source: .estimated)
        case .exception:
            // Po nieudanej próbie przewoźnicy zwykle ponawiają doręczenie następnego dnia roboczego.
            return ETAEstimate(from: business.adding(businessDays: 1, to: now), source: .estimated)
        case .created:
            // Etykieta bez nadania: brak podstaw do szacowania.
            return nil
        default:
            return nil
        }
    }

    /// Dziś, jeśli to dzień doręczeń i nie minęła jeszcze godzina graniczna; inaczej następny dzień doręczeń.
    static func nextDeliveryDay(from now: Date, business: BusinessCalendar, cutoffHour: Int) -> Date {
        let today = business.startOfDay(now)
        let hour = business.calendar.component(.hour, from: now)
        if business.isBusinessDay(today), hour < cutoffHour {
            return today
        }
        return business.adding(businessDays: 1, to: today)
    }

    static func hasTimeComponent(_ date: Date, calendar: Calendar) -> Bool {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) != 0 || (parts.minute ?? 0) != 0
    }

    /// „Martwa etykieta”: paczka utworzona, bez ruchu od ponad `days` dni — nadawca wygenerował etykietę i nie nadał.
    public static func isDeadLabel(_ parcel: Parcel, now: Date, days: Int = 7) -> Bool {
        guard parcel.status == .created else { return false }
        guard let last = parcel.lastEventDate ?? parcel.shippedAt else { return false }
        return now.timeIntervalSince(last) > Double(days) * 86_400
    }
}
