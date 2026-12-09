import Foundation

/// Czy pokazywać logo przewoźników. Wyłączone — w ich miejscu stoją kafelki z literami.
///
/// Znaki towarowe należą do przewoźników; przełącznik pozwala zbudować zrzuty ekranu i materiały bez cudzych logo.
/// Wartość leży we wspólnych ustawieniach aplikacji i widżetu.
enum BrandMarks {
    private static let key: String = "brandLogosEnabled"

    private static var defaults: UserDefaults {
        if let group = WidgetStorage.groupIdentifier, let shared = UserDefaults(suiteName: group) {
            return shared
        }
        return UserDefaults.standard
    }

    static var isEnabled: Bool {
        get {
            // Argument uruchomienia `-brandLogos 0` (zrzuty ekranu) ma pierwszeństwo.
            if UserDefaults.standard.object(forKey: "brandLogos") != nil {
                return UserDefaults.standard.bool(forKey: "brandLogos")
            }
            if defaults.object(forKey: key) == nil { return true }
            return defaults.bool(forKey: key)
        }
        set {
            defaults.set(newValue, forKey: key)
        }
    }
}
