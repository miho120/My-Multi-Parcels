import Foundation
import ParcelKit

/// Krótkie zwroty z liczebnikami używane w całej aplikacji — w bieżącym języku interfejsu.
public enum Phrases {
    public static func parcels(_ count: Int) -> String {
        LN("parcels", count)
    }

    public static func multiCompartment(_ count: Int) -> String {
        L("Multiskrytka") + " · " + parcels(count)
    }

    public static func days(_ count: Int) -> String {
        LN("days", count)
    }

    public static func hours(_ count: Int) -> String {
        L("\(count) godz.")
    }

    public static func minutes(_ count: Int) -> String {
        L("\(count) min")
    }

    /// Czas podany w minutach w największej pasującej jednostce: „30 min”, „6 godz.”, „2 dni”.
    public static func duration(minutes: Int) -> String {
        if minutes >= 1440, minutes % 1440 == 0 { return days(minutes / 1440) }
        if minutes >= 60, minutes % 60 == 0 { return hours(minutes / 60) }
        return Phrases.minutes(minutes)
    }

    public static func accounts(_ count: Int) -> String {
        LN("accounts", count)
    }

    /// Numery telefonu: „1 numer”, „3 numery”.
    public static func numbers(_ count: Int) -> String {
        LN("numbers", count)
    }

    /// Opis odstępu odświeżania, np. „co 5 min”, „co 2 godz.”.
    public static func interval(minutes: Int) -> String {
        if minutes <= 0 { return L("Wyłączone") }
        if minutes < 60 { return L("co \(minutes) min") }
        let hours = minutes / 60
        return hours == 1 ? L("co godzinę") : L("co \(hours) godz.")
    }

    /// Pierwsza litera wielka (dla zwrotów zaczynających zdanie).
    public static func capitalized(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }
}

/// Formatowanie dat w języku interfejsu — bez `DateFormatter`, żeby wynik był taki sam w testach i na telefonie.
public struct DayFormatter: Sendable {
    public var calendar: Calendar

    public init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    static var weekdaysShort: [String] {
        [L("niedz."), L("pon."), L("wt."), L("śr."), L("czw."), L("pt."), L("sob.")]
    }

    static var weekdaysFull: [String] {
        [L("niedziela"), L("poniedziałek"), L("wtorek"), L("środa"), L("czwartek"), L("piątek"), L("sobota")]
    }

    static var monthsShort: [String] {
        [L("sty"), L("lut"), L("mar"), L("kwi"), L("maj"), L("cze"), L("lip"), L("sie"), L("wrz"), L("paź"), L("lis"),
         L("gru")]
    }

    /// Nazwa miesiąca w dacie („12 grudnia”); w językach bez odmiany to zwykła nazwa.
    static var monthsGenitive: [String] {
        [L("stycznia"), L("lutego"), L("marca"), L("kwietnia"), L("maja"), L("czerwca"), L("lipca"), L("sierpnia"),
         L("września"), L("października"), L("listopada"), L("grudnia")]
    }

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
        let day = String(parts.day ?? 0)
        if parts.year != calendar.component(.year, from: now), let year = parts.year {
            return Lf("date.short.year", weekday, day, month, String(year))
        }
        return Lf("date.short", weekday, day, month)
    }

    /// „piątek, 12 grudnia 2026”.
    public func fullDate(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        let weekday = DayFormatter.weekdaysFull[((parts.weekday ?? 1) - 1) % 7]
        let month = DayFormatter.monthsGenitive[((parts.month ?? 1) - 1) % 12]
        return Lf("date.full", weekday, String(parts.day ?? 0), month, String(parts.year ?? 0))
    }

    /// „dziś”, „jutro”, „pojutrze”, „wczoraj” albo krótka data.
    public func relativeDay(_ date: Date, now: Date) -> String {
        switch dayOffset(of: date, from: now) {
        case 0: return L("dziś")
        case 1: return L("jutro")
        case 2: return L("pojutrze")
        case -1: return L("wczoraj")
        default: return shortDate(date, now: now)
        }
    }

    /// „dziś, 14:05”.
    public func relativeDayAndTime(_ date: Date, now: Date) -> String {
        Lf("date.day.time", relativeDay(date, now: now), time(date))
    }

    /// Termin odbioru: „Odbierz dziś do 17:00”, „Odbierz do jutra, 17:00”, „Odbierz do pt., 12 gru”.
    public func pickupDeadline(_ date: Date, now: Date) -> String {
        switch dayOffset(of: date, from: now) {
        case 0: return L("Odbierz dziś do \(time(date))")
        case 1: return L("Odbierz do jutra, \(time(date))")
        case 2: return L("Odbierz do pojutrza, \(time(date))")
        default: return L("Odbierz do \(shortDate(date, now: now))")
        }
    }

    /// Termin odbioru w skrócie, na ekran samochodu, gdzie linia jest krótka i stoi pod nagłówkiem „Do odbioru”:
    /// „dziś do 17:00”, „do jutra, 17:00”, „do pt. 17:00”. Dalsze terminy zostają w pełnej formie z datą.
    public func pickupDeadlineShort(_ date: Date, now: Date) -> String {
        switch dayOffset(of: date, from: now) {
        case 0: return L("dziś do \(time(date))")
        case 1: return L("do jutra, \(time(date))")
        case 2...6:
            let weekday = DayFormatter.weekdaysShort[(calendar.component(.weekday, from: date) + 6) % 7]
            return L("do \(weekday) \(time(date))")
        default: return pickupDeadline(date, now: now)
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
        if seconds < 60 { return L("przed chwilą") }
        if seconds < 3600 { return L("\(Int(seconds / 60)) min temu") }
        let offset = dayOffset(of: date, from: now)
        if offset == 0 { return L("\(Int(seconds / 3600)) godz. temu") }
        if offset == -1 { return Lf("date.day.time", L("wczoraj"), time(date)) }
        if offset >= -6 { return LN("days.ago", -offset) }
        return shortDate(date, now: now)
    }

    /// Ile zostało do chwili `date`: „za 40 min”, „za 5 godz.”, „za 3 dni”; po terminie — „po terminie”.
    public func remaining(until date: Date, now: Date) -> String {
        let seconds = date.timeIntervalSince(now)
        if seconds <= 0 { return L("po terminie") }
        if seconds < 3600 { return L("za \(max(1, Int(seconds / 60))) min") }
        if seconds < 48 * 3600 { return L("za \(Int(seconds / 3600)) godz.") }
        return LN("in.days", Int(seconds / 86_400))
    }

    /// Opis terminu doręczenia: „dziś”, „dziś 12:00–15:00”, „szac. jutro”.
    public func etaText(_ eta: ETAEstimate, now: Date, fullDateWhenDistant: Bool = false) -> String {
        let isDistant = fullDateWhenDistant && !(-1...2).contains(dayOffset(of: eta.from, from: now))
        var text = isDistant ? fullDate(eta.from) : relativeDay(eta.from, now: now)
        if eta.hasTime {
            if let to = eta.to, to > eta.from, dayOffset(of: to, from: eta.from) == 0 {
                text += " \(timeWindow(from: eta.from, to: to))"
            } else {
                text += " \(time(eta.from))"
            }
        } else if let to = eta.to, dayOffset(of: to, from: eta.from) > 0 {
            text += " – \(relativeDay(to, now: now))"
        }
        return eta.isEstimated ? L("szac. \(text)") : text
    }
}
