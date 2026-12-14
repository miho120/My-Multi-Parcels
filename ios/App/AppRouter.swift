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
    var tab: AppTab = .parcels {
        didSet { if tab != .parcels { courierRequest = nil } }
    }
    var parcelPath: [ParcelLink] = [] {
        didSet { if parcelPath.last?.id != courierRequest { courierRequest = nil } }
    }
    var showsAddParcel = false
    /// Powiadomienie przekazuje intencję. Numer odczytujemy ze szczegółów dopiero po odblokowaniu.
    var courierRequest: String?

    /// Tryb demo: sekcja, do której bieżący ekran ma się przewinąć (zrzuty ekranu w CI).
    var demoAnchor: String?
    /// Tryb demo: arkusz albo podekran do otwarcia, np. `code`, `number-edit`, `diagnostics`.
    var demoPresentation: String?

    func open(parcelID: String, askToCall: Bool = false) {
        tab = .parcels
        parcelPath = [ParcelLink(id: parcelID)]
        courierRequest = askToCall ? parcelID : nil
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
