import Foundation

public enum ProPricing {
    /// Polski cennik oferty na start. Kwoty w groszach nie zależą od ustawień języka urządzenia.
    public struct LaunchPrice: Sendable, Equatable {
        public let regular: Decimal
        public let promotional: Decimal

        private init(regular: Int, promotional: Int) {
            self.regular = Decimal(regular) / 100
            self.promotional = Decimal(promotional) / 100
        }

        public static let yearly = Self(regular: 5999, promotional: 2999)
        public static let monthly = Self(regular: 999, promotional: 599)

        /// Pierwszy dzień cen regularnych w polskim sklepie. Tak samo jak STANDARD_FROM w ci/ios/promotion.py.
        public static let regularFrom: Date = {
            var calendar = Calendar(identifier: .gregorian)
            guard let zone = TimeZone(identifier: "Europe/Warsaw") else { return .distantPast }
            calendar.timeZone = zone
            return calendar.date(from: DateComponents(year: 2027, month: 2, day: 1)) ?? .distantPast
        }()

        public func applies(price: Decimal, currency: String, storefront: String?, at date: Date) -> Bool {
            storefront == "POL" && currency == "PLN" && date < Self.regularFrom && price == promotional
        }

        public var percent: Int? {
            ProPricing.discountPercent(regular: regular, promotional: promotional)
        }
    }

    /// Porównujemy pełny rok w obu planach. Zaokrąglenie w dół zapobiega zawyżeniu korzyści.
    public static func savingsPercent(yearly: Decimal, monthly: Decimal) -> Int? {
        discountPercent(regular: monthly * 12, promotional: yearly)
    }

    /// Kwoty muszą obejmować ten sam okres i walutę. Wartość procentowa nigdy nie zawyża rabatu.
    public static func discountPercent(regular: Decimal, promotional: Decimal) -> Int? {
        guard regular.isFinite, promotional.isFinite, promotional > 0, promotional < regular else { return nil }
        var fraction = (regular - promotional) / regular * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &fraction, 0, .down)
        let percent = NSDecimalNumber(decimal: rounded).intValue
        return percent > 0 ? percent : nil
    }
}
