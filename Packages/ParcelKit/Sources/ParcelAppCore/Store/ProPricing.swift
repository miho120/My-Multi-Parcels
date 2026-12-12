import Foundation

public enum ProPricing {
    /// Porównujemy pełny rok w obu planach. Zaokrąglenie w dół zapobiega zawyżeniu korzyści.
    public static func savingsPercent(yearly: Decimal, monthly: Decimal) -> Int? {
        let baseline = monthly * 12
        guard yearly > 0, yearly < baseline else { return nil }
        var fraction = (baseline - yearly) * 100 / baseline
        var rounded = Decimal()
        NSDecimalRound(&rounded, &fraction, 0, .down)
        let percent = NSDecimalNumber(decimal: rounded).intValue
        return percent > 0 ? percent : nil
    }
}
