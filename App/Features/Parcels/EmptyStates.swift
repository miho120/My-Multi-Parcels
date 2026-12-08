import SwiftUI
import ParcelKit
import ParcelAppCore

/// Pusta lista: pierwsze uruchomienie, brak wyników wyszukiwania albo zbyt wąskie filtry.
struct EmptyParcelsView: View {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.motionEnabled) private var motionEnabled

    var body: some View {
        content
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
    }

    @ViewBuilder
    private var content: some View {
        if store.accounts.isEmpty && store.manualParcels.isEmpty {
            firstRun
        } else if !store.searchText.isEmpty {
            ContentUnavailableView.search(text: store.searchText)
        } else {
            filtered
        }
    }

    private var firstRun: some View {
        ContentUnavailableView {
            Label("Zacznij od numeru telefonu", systemImage: "shippingbox")
        } description: {
            Text("Dodaj swoje numery i zaloguj się do przewoźników — paczki pojawią się tu same, bez wpisywania numerów przesyłek.")
        } actions: {
            Button("Dodaj numer telefonu") {
                router.tab = .numbers
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.brandFill)
            Button("Dodaj paczkę po numerze") {
                router.showsAddParcel = true
            }
            .buttonStyle(.glass)
        }
    }

    private var filtered: some View {
        ContentUnavailableView {
            Label("Brak paczek", systemImage: "tray")
        } description: {
            Text(filteredHint)
        } actions: {
            if store.listPrefs.hasActiveFilters || store.listPrefs.scope != .all {
                Button("Pokaż wszystkie") {
                    withMotion(motionEnabled) {
                        store.clearFilters()
                        store.updateListPrefs { $0.scope = .all }
                    }
                }
                .buttonStyle(.glass)
            }
        }
    }

    private var filteredHint: String {
        switch store.listPrefs.scope {
        case .active: return "Nie masz teraz żadnej paczki w drodze."
        case .toPickup: return "Nic nie czeka na odbiór."
        case .onTheWay: return "Żadna paczka nie jest teraz w drodze."
        case .finished: return "Historia jest pusta."
        case .all: return "Żadna paczka nie pasuje do wybranych filtrów."
        }
    }
}
