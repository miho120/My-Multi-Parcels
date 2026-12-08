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

    func open(parcelID: String) {
        tab = .parcels
        parcelPath = [ParcelLink(id: parcelID)]
    }
}
