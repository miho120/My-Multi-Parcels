import Foundation

/// Tolerancyjne parsowanie dat z odpowiedzi przewoźników.
///
/// Celowo bez `DateFormatter`/`ISO8601DateFormatter`: ich zachowanie różni się między iOS a Linuksem,
/// a te same parsery muszą dawać identyczne wyniki w testach i na telefonie.
/// Daty bez strefy czasowej są traktowane jako czas polski (Europe/Warsaw).
public enum TolerantDate {
    public static let warsaw: TimeZone = TimeZone(identifier: "Europe/Warsaw") ?? TimeZone(secondsFromGMT: 3600)!

    public static var warsawCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = warsaw
        calendar.locale = Locale(identifier: "pl_PL")
        calendar.firstWeekday = 2
        return calendar
    }

    public static func fromEpoch(_ value: Double) -> Date? {
        guard value > 0 else { return nil }
        // Powyżej ~roku 2286 w sekundach — to milisekundy.
        let seconds = value > 9_999_999_999 ? value / 1000 : value
        return Date(timeIntervalSince1970: seconds)
    }

    public static func parse(_ raw: String) -> Date? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let number = Double(text), text.count >= 9, !text.contains("-") {
            return fromEpoch(number)
        }
        var scanner = Scanner(text)
        guard let first = scanner.number(maxDigits: 4) else { return nil }

        var year = 0, month = 0, day = 0
        if scanner.lastDigitCount == 4 {
            // yyyy-MM-dd, yyyy/MM/dd, yyyy.MM.dd albo zwarte yyyyMMdd (obsłużone niżej).
            year = first
            guard scanner.skip(anyOf: "-/.") else { return parseCompact(text) }
            guard let m = scanner.number(maxDigits: 2) else { return nil }
            guard scanner.skip(anyOf: "-/.") else { return nil }
            guard let d = scanner.number(maxDigits: 2) else { return nil }
            month = m
            day = d
        } else {
            // dd-MM-yyyy albo dd.MM.yyyy
            day = first
            guard scanner.skip(anyOf: "-/.") else { return nil }
            guard let m = scanner.number(maxDigits: 2) else { return nil }
            guard scanner.skip(anyOf: "-/.") else { return nil }
            guard let y = scanner.number(maxDigits: 4), scanner.lastDigitCount == 4 else { return nil }
            month = m
            year = y
        }
        guard (1...12).contains(month), (1...31).contains(day), year >= 1970 else { return nil }

        var hour = 0, minute = 0, second = 0
        var fraction = 0.0
        var offsetSeconds: Int?

        scanner.skipSeparatorsBeforeTime()
        if let h = scanner.number(maxDigits: 2) {
            hour = h
            if scanner.skip(anyOf: ":") {
                minute = scanner.number(maxDigits: 2) ?? 0
                if scanner.skip(anyOf: ":") {
                    second = scanner.number(maxDigits: 2) ?? 0
                    if scanner.skip(anyOf: ".,") {
                        fraction = scanner.fraction()
                    }
                }
            }
            offsetSeconds = scanner.zoneOffset()
        }
        guard (0...24).contains(hour), (0...59).contains(minute), (0...60).contains(second) else { return nil }

        if let offsetSeconds {
            let days = daysFromCivil(year: year, month: month, day: day)
            let seconds = Double(days) * 86_400 + Double(hour * 3600 + minute * 60 + second) + fraction
            return Date(timeIntervalSince1970: seconds - Double(offsetSeconds))
        }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        return warsawCalendar.date(from: components).map { $0.addingTimeInterval(fraction) }
    }

    /// Zwarte formaty UPS: `yyyyMMdd` oraz opcjonalnie `HHmmss`.
    public static func parseCompact(_ date: String, time: String? = nil) -> Date? {
        let digits = Array(date.filter(\.isNumber))
        guard digits.count >= 8,
              let year = Int(String(digits[0..<4])),
              let month = Int(String(digits[4..<6])),
              let day = Int(String(digits[6..<8])) else { return nil }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        let timeDigits = Array((time ?? String(digits.dropFirst(8))).filter(\.isNumber))
        if timeDigits.count >= 4 {
            components.hour = Int(String(timeDigits[0..<2]))
            components.minute = Int(String(timeDigits[2..<4]))
            if timeDigits.count >= 6 {
                components.second = Int(String(timeDigits[4..<6]))
            }
        }
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        return warsawCalendar.date(from: components)
    }

    /// Liczba dni od 1970-01-01 dla daty kalendarza gregoriańskiego (algorytm H. Hinnanta).
    static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (month + 9) % 12
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    private struct Scanner {
        private let chars: [Character]
        private var index = 0
        private(set) var lastDigitCount = 0

        init(_ text: String) {
            chars = Array(text)
        }

        mutating func number(maxDigits: Int) -> Int? {
            var value = 0
            var count = 0
            while index < chars.count, count < maxDigits, let digit = chars[index].wholeNumberValue, chars[index].isASCII {
                value = value * 10 + digit
                index += 1
                count += 1
            }
            lastDigitCount = count
            return count > 0 ? value : nil
        }

        mutating func skip(anyOf set: String) -> Bool {
            guard index < chars.count, set.contains(chars[index]) else { return false }
            index += 1
            return true
        }

        /// Pomija „T”, spacje i przecinek między datą a godziną.
        mutating func skipSeparatorsBeforeTime() {
            while index < chars.count, chars[index] == "T" || chars[index] == "t" || chars[index] == " " || chars[index] == "," {
                index += 1
            }
        }

        mutating func fraction() -> Double {
            var numerator = 0.0
            var denominator = 1.0
            while index < chars.count, let digit = chars[index].wholeNumberValue, chars[index].isASCII {
                if denominator < 1e9 {
                    numerator = numerator * 10 + Double(digit)
                    denominator *= 10
                }
                index += 1
            }
            return numerator / denominator
        }

        /// `Z`, `+01:00`, `+0100`, `+01` → przesunięcie w sekundach; brak strefy → `nil`.
        mutating func zoneOffset() -> Int? {
            while index < chars.count, chars[index] == " " { index += 1 }
            guard index < chars.count else { return nil }
            let marker = chars[index]
            if marker == "Z" || marker == "z" {
                index += 1
                return 0
            }
            guard marker == "+" || marker == "-" else { return nil }
            index += 1
            guard let hours = number(maxDigits: 2) else { return nil }
            _ = skip(anyOf: ":")
            let minutes = number(maxDigits: 2) ?? 0
            let total = hours * 3600 + minutes * 60
            return marker == "-" ? -total : total
        }
    }
}
