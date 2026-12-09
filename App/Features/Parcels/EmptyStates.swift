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
            .buttonStyle(DSButtonStyle(kind: .primary, expands: false))
            Button("Dodaj paczkę po numerze") {
                router.showsAddParcel = true
            }
            .buttonStyle(DSButtonStyle(kind: .secondary, expands: false))
        }
    }

    private var filtered: some View {
        ContentUnavailableView {
            Label(store.listPrefs.direction == .outgoing ? "Brak wysłanych" : "Brak paczek", systemImage: "tray")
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
                .buttonStyle(DSButtonStyle(kind: .secondary, expands: false))
            }
        }
    }

    private var filteredHint: String {
        let outgoing: Bool = store.listPrefs.direction == .outgoing
        switch store.listPrefs.scope {
        case .active:
            return outgoing ? "Nie masz teraz żadnej wysłanej paczki. Paczki nadane z Twoich kont pojawią się tu same."
                : "Nie masz teraz żadnej paczki w drodze."
        case .toPickup: return outgoing ? "Nic nie czeka na nadanie." : "Nic nie czeka na odbiór."
        case .onTheWay: return outgoing ? "Żadna wysłana paczka nie jest teraz w drodze." : "Żadna paczka nie jest teraz w drodze."
        case .finished: return "Historia jest pusta."
        case .all: return "Żadna paczka nie pasuje do wybranych filtrów."
        }
    }
}
