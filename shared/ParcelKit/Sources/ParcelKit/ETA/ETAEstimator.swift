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
        case .inpost, .dpd, .dhl, .gls, .allegro, .pocztex: return 1
        case .orlen, .ups, .fedex, .other: return 2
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
        if let carrierDate = parcel.etaFrom {
            if carrierDate >= calendar.startOfDay(for: now) {
                let hasTime = hasTimeComponent(carrierDate, calendar: calendar) || parcel.etaTo.map { $0 > carrierDate } == true
                return ETAEstimate(from: carrierDate, to: parcel.etaTo, source: .carrier, hasTime: hasTime)
            }
            // Termin przewoźnika minął, a paczka nadal jest w drodze — szacujemy od dziś.
        }

        // Krajowe czasy przewozu nie opisują przesyłek zagranicznych.
        // Dla UPS wymagamy potwierdzenia, że przesyłka jest krajowa.
        if parcel.status != .outForDelivery,
           parcel.isInternational == true || (parcel.carrier == .ups && parcel.isInternational == nil) {
            return nil
        }

        // Dla przesyłek krajowych godziny podjazdów i święta dotyczą Polski, także
        // gdy właściciel telefonu jest za granicą. Prognozę wyświetlamy jako dzień, bez godziny.
        // Sobotnie doręczenie do punktu nie oznacza sobotniego odbioru od nadawcy.
        // W pozostałych usługach weekend wymaga potwierdzenia terminu lub wydania kurierowi.
        let saturday: Bool
        switch parcel.carrier {
        case .dpd, .orlen: saturday = parcel.deliveryMethod == .locker || parcel.deliveryMethod == .pickupPoint
        case .dhl: saturday = parcel.deliveryMethod == .locker
        default: saturday = false
        }
        let business = BusinessCalendar(calendar: parcel.isInternational == true ? calendar : TolerantDate.warsawCalendar,
                                        deliversOnSaturday: saturday)
        let today = business.startOfDay(now)
        func estimated(_ day: Date) -> ETAEstimate {
            var local = business.calendar
            local.timeZone = calendar.timeZone
            let components = business.calendar.dateComponents([.year, .month, .day], from: day)
            return ETAEstimate(from: local.date(from: components) ?? day, source: .estimated)
        }

        switch parcel.status {
        case .outForDelivery:
            // Skan wydania kurierowi może potwierdzić usługę weekendową.
            let issued = parcel.events.lazy.filter { $0.status == .outForDelivery }.compactMap(\.date).max()
            let scan = issued ?? (parcel.events.isEmpty ? parcel.statusChangedAt : nil)
            if let scan, scan >= today, scan <= now,
               business.calendar.component(.hour, from: now) < 21 {
                return estimated(today)
            }
            return estimated(nextDeliveryDay(from: now, business: business, cutoffHour: 21))
        case .inTransit:
            guard let start = dispatchDate(for: parcel, now: now, calendar: business.calendar) else {
                return estimated(business.adding(businessDays: 1, to: now))
            }
            let service = parcel.carrierTitle?.uppercased() ?? ""
            let twoDayService = parcel.carrier == .pocztex && (parcel.sizeLabel?.uppercased() == "2XL"
                || service.contains("2XL") || service.contains("KURIER 48"))
            let days = twoDayService ? 2 : typicalBusinessDays(for: parcel.carrier)
            let planned = business.adding(businessDays: days, to: start)
            if planned > today { return estimated(planned) }
            return estimated(nextDeliveryDay(from: now, business: business, cutoffHour: planned == today ? 18 : 12))
        case .exception:
            // Po nieudanej próbie przewoźnicy zwykle ponawiają doręczenie następnego dnia roboczego.
            return estimated(business.adding(businessDays: 1, to: now))
        case .created:
            // Etykieta bez nadania: brak podstaw do szacowania.
            return nil
        default:
            return nil
        }
    }

    /// Odbiór paczki od nadawcy i jej umieszczenie w automacie mogą przypadać w różne dni.
    private static func dispatchDate(for parcel: Parcel, now: Date, calendar: Calendar) -> Date? {
        if let pickup = parcel.collectedFromSenderAt, pickup <= now { return pickup }
        let start = parcel.shippedAt ?? parcel.events.lazy.filter { $0.status != .created }.compactMap(\.date).min()
            ?? (parcel.events.isEmpty ? parcel.statusChangedAt : nil)
        guard let start else { return nil }

        var deposit: Date?
        var collected: Date?
        var moving: Date?
        func record(_ event: TrackingEvent) {
            guard let date = event.date, date <= now else { return }
            switch DispatchScan.classify(event, carrier: parcel.carrier) {
            case .deposited: deposit = min(deposit ?? date, date)
            case .collected: collected = min(collected ?? date, date)
            case .moving: moving = min(moving ?? date, date)
            case nil: break
            }
        }
        for event in parcel.events { record(event) }
        if parcel.rawStatus != nil || parcel.statusText != nil {
            record(TrackingEvent(date: parcel.statusChangedAt ?? parcel.lastEventDate ?? start,
                                 code: parcel.rawStatus, title: parcel.statusText ?? "", status: parcel.status))
        }

        // Kurier faktycznie odebrał paczkę. Nie doliczamy kolejnego dnia po późnym skanie.
        if let collected { return min(collected, moving ?? collected) }
        // Skan w sortowni wyznacza najpóźniejszy możliwy odbiór. Kolejne oddziały
        // nie przesuwają terminu, nawet gdy pierwszy skan pochodzi już z następnego dnia.
        if deposit == nil, let moving { return min(start, moving) }
        guard let posted = deposit ?? parcel.shippedAt else { return start }
        let business = BusinessCalendar(calendar: calendar)
        let cutoff = calendar.date(bySettingHour: cutoffHour(for: parcel), minute: 0, second: 0, of: posted)
        let late = cutoff.map { posted > $0 } ?? false
        let pickup = late ? business.adding(businessDays: 1, to: posted) : business.businessDay(onOrAfter: posted)
        return min(pickup, moving ?? pickup)
    }

    /// Bez godziny odbioru dla danego punktu przyjmujemy orientacyjne 14:00.
    /// Dotyczy tylko szacowania, nigdy terminu przekazanego przez przewoźnika.
    private static func cutoffHour(for parcel: Parcel) -> Int {
        switch parcel.carrier {
        case .inpost: return InPostCutoff.hour(postalCode: parcel.originPostalCode) ?? 14
        case .pocztex: return 15 // Standardowe nadanie w placówce, https://www.pocztex.pl/faq/
        default: return 14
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
