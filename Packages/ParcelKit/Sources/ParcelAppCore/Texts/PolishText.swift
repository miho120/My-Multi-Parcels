import Foundation
import ParcelKit

/// Polska odmiana liczebników i krótkie zwroty używane w całej aplikacji.
public enum PolishText {
    /// Wybiera formę rzeczownika: 1 paczka, 2 paczki, 5 paczek.
    public static func plural(_ count: Int, _ one: String, _ few: String, _ many: String) -> String {
        let n = abs(count)
        if n == 1 { return one }
        let mod10 = n % 10
        let mod100 = n % 100
        if (2...4).contains(mod10) && !(12...14).contains(mod100) { return few }
        return many
    }

    public static func parcels(_ count: Int) -> String {
        "\(count) \(plural(count, "paczka", "paczki", "paczek"))"
    }

    public static func days(_ count: Int) -> String {
        "\(count) \(plural(count, "dzień", "dni", "dni"))"
    }

    public static func hours(_ count: Int) -> String {
        "\(count) godz."
    }

    public static func minutes(_ count: Int) -> String {
        "\(count) min"
    }

    public static func accounts(_ count: Int) -> String {
        "\(count) \(plural(count, "konto", "konta", "kont"))"
    }

    /// Opis odstępu odświeżania, np. „co 5 min”, „co 2 godz.”.
    public static func interval(minutes: Int) -> String {
        if minutes <= 0 { return "Wyłączone" }
        if minutes < 60 { return "co \(minutes) min" }
        let hours = minutes / 60
        return hours == 1 ? "co godzinę" : "co \(hours) godz."
    }

    /// Pierwsza litera wielka (dla zwrotów zaczynających zdanie).
    public static func capitalized(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }
}

/// Formatowanie dat po polsku — bez `DateFormatter`, żeby wynik był taki sam w testach i na telefonie.
public struct DayFormatter: Sendable {
    public var calendar: Calendar

    public init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    static let weekdaysShort = ["niedz.", "pon.", "wt.", "śr.", "czw.", "pt.", "sob."]
    static let weekdaysFull = ["niedziela", "poniedziałek", "wtorek", "środa", "czwartek", "piątek", "sobota"]
    static let monthsShort = ["sty", "lut", "mar", "kwi", "maj", "cze", "lip", "sie", "wrz", "paź", "lis", "gru"]
    static let monthsGenitive = ["stycznia", "lutego", "marca", "kwietnia", "maja", "czerwca", "lipca", "sierpnia",
                                 "września", "października", "listopada", "grudnia"]

    /// O ile dni kalendarzowych `date` jest po `now` (ujemne = w przeszłości).
    public func dayOffset(of date: Date, from now: Date) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }

    /// „14:05”.
    public func time(_ date: Date) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// „pt., 12 gru” (z rokiem, gdy inny niż bieżący).
    public func shortDate(_ date: Date, now: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        let weekday = DayFormatter.weekdaysShort[((parts.weekday ?? 1) - 1) % 7]
        let month = DayFormatter.monthsShort[((parts.month ?? 1) - 1) % 12]
        var text = "\(weekday), \(parts.day ?? 0) \(month)"
        if parts.year != calendar.component(.year, from: now), let year = parts.year {
            text += " \(year)"
        }
        return text
    }

    /// „piątek, 12 grudnia 2026”.
    public func fullDate(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        let weekday = DayFormatter.weekdaysFull[((parts.weekday ?? 1) - 1) % 7]
        let month = DayFormatter.monthsGenitive[((parts.month ?? 1) - 1) % 12]
        return "\(weekday), \(parts.day ?? 0) \(month) \(parts.year ?? 0)"
    }

    /// „dziś”, „jutro”, „pojutrze”, „wczoraj” albo krótka data.
    public func relativeDay(_ date: Date, now: Date) -> String {
        switch dayOffset(of: date, from: now) {
        case 0: return "dziś"
        case 1: return "jutro"
        case 2: return "pojutrze"
        case -1: return "wczoraj"
        default: return shortDate(date, now: now)
        }
    }

    /// „dziś, 14:05”.
    public func relativeDayAndTime(_ date: Date, now: Date) -> String {
        "\(relativeDay(date, now: now)), \(time(date))"
    }

    /// Termin odbioru: „Odbierz dziś do 17:00”, „Odbierz do jutra, 17:00”, „Odbierz do pt., 12 gru”.
    public func pickupDeadline(_ date: Date, now: Date) -> String {
        switch dayOffset(of: date, from: now) {
        case 0: return "Odbierz dziś do \(time(date))"
        case 1: return "Odbierz do jutra, \(time(date))"
        case 2: return "Odbierz do pojutrza, \(time(date))"
        default: return "Odbierz do \(shortDate(date, now: now))"
        }
    }

    /// „12:00–15:00”.
    public func timeWindow(from: Date, to: Date) -> String {
        "\(time(from))–\(time(to))"
    }

    /// „przed chwilą”, „5 min temu”, „2 godz. temu”, „wczoraj”, „3 dni temu” albo data.
    public func ago(_ date: Date, now: Date) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 0 { return relativeDayAndTime(date, now: now) }
        if seconds < 60 { return "przed chwilą" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min temu" }
        let offset = dayOffset(of: date, from: now)
        if offset == 0 { return "\(Int(seconds / 3600)) godz. temu" }
        if offset == -1 { return "wczoraj, \(time(date))" }
        if offset >= -6 { return "\(-offset) dni temu" }
        return shortDate(date, now: now)
    }

    /// Ile zostało do chwili `date`: „za 40 min”, „za 5 godz.”, „za 3 dni”; po terminie — „po terminie”.
    public func remaining(until date: Date, now: Date) -> String {
        let seconds = date.timeIntervalSince(now)
        if seconds <= 0 { return "po terminie" }
        if seconds < 3600 { return "za \(max(1, Int(seconds / 60))) min" }
        if seconds < 48 * 3600 { return "za \(Int(seconds / 3600)) godz." }
        return "za \(Int(seconds / 86_400)) dni"
    }

    /// Opis terminu doręczenia: „dziś”, „dziś 12:00–15:00”, „szac. jutro”.
    public func etaText(_ eta: ETAEstimate, now: Date) -> String {
        var text = relativeDay(eta.from, now: now)
        if eta.hasTime {
            if let to = eta.to, to > eta.from, dayOffset(of: to, from: eta.from) == 0 {
                text += " \(timeWindow(from: eta.from, to: to))"
            } else {
                text += " \(time(eta.from))"
            }
        } else if let to = eta.to, dayOffset(of: to, from: eta.from) > 0 {
            text += " – \(relativeDay(to, now: now))"
        }
        return eta.isEstimated ? "szac. \(text)" : text
    }
}
