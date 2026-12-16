import Foundation
import ParcelKit

/// Wskazówka do wyświetlenia, gdy przewoźnik nie podał daty odbioru.
/// Nie wpisujemy jej do paczki ani nie planujemy na jej podstawie powiadomień.
/// Zasady dla przesyłek krajowych i źródła opisuje docs/PICKUP.md.
struct PickupEstimate {
    let date: Date
    let hasTime: Bool
    let countdown: PickupCountdown?

    init?(parcel: Parcel, now: Date) {
        guard parcel.status == .readyForPickup, parcel.pickupDeadline == nil,
              !parcel.isOutgoing, !parcel.archivedByCarrier, parcel.isInternational != true,
              let rule = Rule.forParcel(parcel), let start = Self.start(parcel, now: now) else { return nil }

        let calendar = TolerantDate.warsawCalendar
        switch rule {
        case .hours(let count):
            date = start.addingTimeInterval(TimeInterval(count * 3600))
            hasTime = true
        case .days(let count):
            guard let day = calendar.date(byAdding: .day, value: count, to: calendar.startOfDay(for: start)) else { return nil }
            date = day
            hasTime = false
        case .working(let count, let saturday):
            date = BusinessCalendar(calendar: calendar, deliversOnSaturday: saturday).adding(businessDays: count, to: start)
            hasTime = false
        }
        // Dzień odbioru wliczamy w całości. W Polsce dzień zmiany czasu trwa 23 lub 25 godzin.
        let end = hasTime ? date : calendar.dateInterval(of: .day, for: date)?.end
        if let end, end > now {
            countdown = PickupCountdown(start: start, deadline: end, isEstimated: true)
        } else {
            countdown = nil
        }
    }

    /// Data dzienna obowiązuje przez cały wskazany dzień. Godzina zamknięcia zależy od punktu.
    func display(now: Date) -> (detail: String, row: String, short: String?) {
        let calendar = TolerantDate.warsawCalendar
        guard let countdown, now < countdown.deadline else {
            let check = L("Sprawdź termin u przewoźnika")
            return (check, check, nil)
        }
        let formatter = DayFormatter(calendar: calendar)
        let text = hasTime ? formatter.relativeDayAndTime(date, now: now) : formatter.relativeDay(date, now: now)
        let estimate = L("szac. \(text)")
        return (text, L("Termin odbioru mija \(estimate)"), estimate)
    }

    /// Zdarzenia są od najnowszego. Przypomnienia nie zaczynają nowego okresu odbioru.
    private static func start(_ parcel: Parcel, now: Date) -> Date? {
        var firstReady: Date?
        var previousStage: Date?
        for event in parcel.events {
            guard let date = event.date, date <= now, let status = event.status, status != .unknown else { continue }
            if status != .readyForPickup {
                previousStage = date
                break
            }
            firstReady = date
        }
        return [parcel.storedAt, firstReady, parcel.statusChangedAt].compactMap { $0 }
            .first { $0 <= now && $0 > (previousStage ?? .distantPast) }
    }

    private enum Rule {
        case hours(Int)
        case days(Int)
        case working(Int, saturday: Bool = false)

        static func forParcel(_ parcel: Parcel) -> Rule? {
            guard parcel.deliveryMethod == .pickupPoint || parcel.deliveryMethod == .locker else { return nil }
            let locker = parcel.deliveryMethod == .locker
            switch parcel.carrier {
            case .gls: return locker ? .hours(72) : .days(7)
            case .dpd: return .working(2)
            case .dhl: return .working(2, saturday: true)
            case .orlen: return locker ? .hours(72) : .working(3)
            case .inpost: return .hours(locker ? 48 : 72)
            case .pocztex:
                if locker { return .hours(72) }
                let name = StatusNormalizer.fold(parcel.pickupPoint?.name ?? "")
                let office = ["up ", "fup ", "ap ", "urzad pocztowy", "filia urzedu pocztowego", "agencja pocztowa"]
                return .days(office.contains(where: name.hasPrefix) ? 7 : 3)
            case .allegro:
                let name = StatusNormalizer.fold(parcel.pickupPoint?.name ?? "")
                if locker && name.contains("one box") { return .days(2) }
                if !locker && name.contains("one punkt") { return .working(2) }
                return nil
            case .ups, .fedex, .other: return nil
            }
        }
    }
}
