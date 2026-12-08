import Foundation

/// Polski kalendarz dni roboczych: weekendy i święta ustawowo wolne od pracy.
public struct BusinessCalendar: Sendable {
    public var calendar: Calendar
    /// Czy sobota liczy się jako dzień doręczeń (paczkomaty są obsługiwane także w soboty).
    public var deliversOnSaturday: Bool

    public init(calendar: Calendar = TolerantDate.warsawCalendar, deliversOnSaturday: Bool = false) {
        self.calendar = calendar
        self.deliversOnSaturday = deliversOnSaturday
    }

    /// Święta w danym roku jako pary (miesiąc, dzień).
    public static func holidays(in year: Int) -> Set<MonthDay> {
        var days: Set<MonthDay> = [
            MonthDay(1, 1), MonthDay(1, 6), MonthDay(5, 1), MonthDay(5, 3), MonthDay(8, 15),
            MonthDay(11, 1), MonthDay(11, 11), MonthDay(12, 25), MonthDay(12, 26),
        ]
        // Wigilia jest dniem wolnym od 2025 r.
        if year >= 2025 {
            days.insert(MonthDay(12, 24))
        }
        let easter = easterSunday(year)
        days.insert(easter)
        days.insert(easter.adding(days: 1, year: year))   // Poniedziałek Wielkanocny
        days.insert(easter.adding(days: 49, year: year))  // Zielone Świątki
        days.insert(easter.adding(days: 60, year: year))  // Boże Ciało
        return days
    }

    /// Niedziela wielkanocna (algorytm Meeusa/Jonesa/Butchera, kalendarz gregoriański).
    public static func easterSunday(_ year: Int) -> MonthDay {
        let a = year % 19
        let b = year / 100
        let c = year % 100
        let d = b / 4
        let e = b % 4
        let f = (b + 8) / 25
        let g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4
        let k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * m + 114) / 31
        let day = (h + l - 7 * m + 114) % 31 + 1
        return MonthDay(month, day)
    }

    public func isHoliday(_ date: Date) -> Bool {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return false }
        return BusinessCalendar.holidays(in: year).contains(MonthDay(month, day))
    }

    public func isBusinessDay(_ date: Date) -> Bool {
        let weekday = calendar.component(.weekday, from: date)
        if weekday == 1 { return false }
        if weekday == 7 && !deliversOnSaturday { return false }
        return !isHoliday(date)
    }

    /// Początek dnia (w strefie kalendarza).
    public func startOfDay(_ date: Date) -> Date {
        calendar.startOfDay(for: date)
    }

    /// Najbliższy dzień roboczy nie wcześniejszy niż `date` (początek dnia).
    public func businessDay(onOrAfter date: Date) -> Date {
        var day = startOfDay(date)
        var guardCounter = 0
        while !isBusinessDay(day), guardCounter < 30 {
            day = nextDay(day)
            guardCounter += 1
        }
        return day
    }

    /// Dzień po dodaniu `count` dni roboczych (początek dnia). `count == 0` → najbliższy dzień roboczy.
    public func adding(businessDays count: Int, to date: Date) -> Date {
        var day = startOfDay(date)
        var remaining = max(0, count)
        if remaining == 0 {
            return businessDay(onOrAfter: day)
        }
        var guardCounter = 0
        while remaining > 0, guardCounter < 400 {
            day = nextDay(day)
            if isBusinessDay(day) {
                remaining -= 1
            }
            guardCounter += 1
        }
        return day
    }

    /// Liczba dni kalendarzowych między dwoma dniami (ujemna, gdy `to` jest wcześniej).
    public func calendarDays(from: Date, to: Date) -> Int {
        calendar.dateComponents([.day], from: startOfDay(from), to: startOfDay(to)).day ?? 0
    }

    private func nextDay(_ day: Date) -> Date {
        // Dodanie 26 h do północy i wyrównanie do początku dnia jest odporne na zmianę czasu.
        calendar.date(byAdding: .day, value: 1, to: day).map(startOfDay) ?? startOfDay(day.addingTimeInterval(26 * 3600))
    }
}

/// Dzień w roku bez roku — do tabeli świąt.
public struct MonthDay: Hashable, Sendable {
    public var month: Int
    public var day: Int

    public init(_ month: Int, _ day: Int) {
        self.month = month
        self.day = day
    }

    /// Przesunięcie o liczbę dni w obrębie podanego roku.
    func adding(days: Int, year: Int) -> MonthDay {
        let base = TolerantDate.daysFromCivil(year: year, month: month, day: day) + days
        return MonthDay.fromDays(base)
    }

    /// Odwrotność `TolerantDate.daysFromCivil` (algorytm H. Hinnanta).
    static func fromDays(_ days: Int) -> MonthDay {
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let day = doy - (153 * mp + 2) / 5 + 1
        let month = mp < 10 ? mp + 3 : mp - 9
        return MonthDay(month, day)
    }
}
