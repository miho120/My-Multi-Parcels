import SwiftUI
import Observation

enum AppTab: Hashable {
    case parcels
    case numbers
    case settings
}

/// Cel nawigacji w zakładce „Paczki”.
struct ParcelLink: Hashable {
    let id: String
}

/// Stan nawigacji współdzielony przez widoki, powiadomienia i tryb demo.
@MainActor
@Observable
final class AppRouter {
    var tab: AppTab = .parcels
    var parcelPath: [ParcelLink] = []
    var showsAddParcel = false

    /// Tryb demo: sekcja, do której bieżący ekran ma się przewinąć (zrzuty ekranu w CI).
    var demoAnchor: String?
    /// Tryb demo: arkusz albo podekran do otwarcia, np. `code`, `number-edit`, `diagnostics`.
    var demoPresentation: String?

    func open(parcelID: String) {
        tab = .parcels
        parcelPath = [ParcelLink(id: parcelID)]
    }

    /// Wiązanie „czy pokazać podekran demo o tej nazwie”.
    func demoBinding(_ name: String) -> Binding<Bool> {
        Binding(
            get: { self.demoPresentation == name },
            set: { shown in
                if !shown, self.demoPresentation == name {
                    self.demoPresentation = nil
                }
            }
        )
    }
}
