import Foundation
import ParcelKit
import ParcelAppCore

/// Wspólny katalog aplikacji i widżetu (grupa aplikacji) z plikiem danych widżetu.
enum WidgetStorage {
    /// Identyfikator rodzaju widżetu w WidgetKit.
    static let kind: String = "ParcelsWidget"

    /// Grupa aplikacji z Info.plist; jej nazwę ustawia `APP_GROUP_IDENTIFIER` w Config/Signing.xcconfig.
    static var groupIdentifier: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String else { return nil }
        return value.isEmpty || value.contains("$(") ? nil : value
    }

    /// `nil`, gdy aplikacja nie ma uprawnienia do grupy (np. build bez podpisu) — widżet pokaże wtedy podpowiedź.
    static var fileURL: URL? {
        guard let group = groupIdentifier,
              let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            return nil
        }
        return directory.appendingPathComponent(WidgetData.fileName)
    }

    static func load() -> WidgetData? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? AppJSON.decode(WidgetData.self, from: data)
    }

    /// Wczytuje dane i ustawia język interfejsu wybrany w aplikacji (bez danych — najlepiej pasujący do systemu).
    /// Widżet działa w osobnym procesie, więc język musi ustawić sam, zanim ułoży jakikolwiek tekst.
    static func loadApplyingLanguage() -> WidgetData? {
        let data: WidgetData? = load()
        L10n.use(WidgetData.language(of: data, preferred: Locale.preferredLanguages))
        return data
    }

    /// Zapisuje dane widżetu. Zwraca `true` tylko wtedy, gdy zawartość pliku się zmieniła.
    @discardableResult
    static func save(_ data: WidgetData) -> Bool {
        guard let url = fileURL, let encoded = try? AppJSON.encode(data) else { return false }
        if let existing = try? Data(contentsOf: url), existing == encoded {
            return false
        }
        do {
            // Ochrona „do pierwszego odblokowania”: widżet na ekranie blokady czyta plik przy zablokowanym telefonie.
            try encoded.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            return false
        }
    }
}
