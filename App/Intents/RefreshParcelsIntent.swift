import AppIntents
import ParcelAppCore

/// Akcja „Odśwież paczki” dla aplikacji Skróty — pozwala budować automatyzacje
/// (pora dnia, podłączenie ładowarki, SMS od przewoźnika), które sprawdzają paczki częściej niż sam system.
struct RefreshParcelsIntent: AppIntent {
    static let title: LocalizedStringResource = "Odśwież paczki"
    static let description = IntentDescription("Sprawdza statusy paczek u wszystkich przewoźników i wysyła powiadomienia o zmianach.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = AppEnvironment.shared.store
        let summary = await store.refresh(reason: .shortcut)
        let text: String
        if summary.skipped {
            text = "Paczki były sprawdzane przed chwilą."
        } else if summary.changes > 0 {
            text = "Zmiany: \(summary.changes). Do odbioru: \(store.snapshot.toPickupCount)."
        } else {
            text = "Bez zmian. Do odbioru: \(store.snapshot.toPickupCount)."
        }
        return .result(dialog: IntentDialog(stringLiteral: text))
    }
}

struct ParcelShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RefreshParcelsIntent(),
            phrases: ["Odśwież paczki w \(.applicationName)", "Sprawdź paczki w \(.applicationName)"],
            shortTitle: "Odśwież paczki",
            systemImageName: "arrow.clockwise"
        )
    }
}
