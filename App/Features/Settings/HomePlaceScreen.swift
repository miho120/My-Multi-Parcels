import SwiftUI
import MapKit
import CoreLocation
import UIKit
import ParcelKit
import ParcelAppCore

/// Miejsce „dom” dla przypomnienia po powrocie: bieżąca pozycja albo wpisany adres.
/// Zapisywane tylko na tym urządzeniu — nie trafia do iCloud ani do eksportu konfiguracji.
struct HomePlaceScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(LocationService.self) private var location
    @Environment(\.openURL) private var openURL

    @State private var address: String = ""
    @State private var isLocating: Bool = false
    @State private var isSearching: Bool = false
    @State private var message: String?
    @State private var savedCount: Int = 0

    private var trimmedAddress: String {
        address.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        Form {
            currentSection
                .dsFormRow()
            locationSection
                .dsFormRow()
            addressSection
                .dsFormRow()
            if store.homePlace != nil {
                Section {
                    Button(role: .destructive) {
                        store.setHomePlace(nil)
                    } label: {
                        Label(L("Usuń zapisane miejsce"), systemImage: "trash")
                            .labelStyle(DSRowLabelStyle(tone: .destructive))
                    }
                }
                .dsFormRow()
            }
        }
        .dsForm()
        .navigationTitle(L("Dom"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(L("Dom"), isPresented: messageBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
        .successHaptics(trigger: savedCount)
    }

    // MARK: Sekcje

    private var currentSection: some View {
        Section {
            if let home = store.homePlace {
                VStack(alignment: .leading, spacing: 10) {
                    Text(home.label ?? L("Zapisana pozycja"))
                        .font(DSFont.bodyStrong)
                        .foregroundStyle(DS.text)
                    HomeMapPreview(center: home.location, radius: Double(store.settings.homeRadius))
                        .frame(height: 180)
                        .clipShape(RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous))
                        .id("\(home.location.latitude),\(home.location.longitude),\(store.settings.homeRadius)")
                }
            } else {
                Label(L("Nie ustawiono"), systemImage: "house")
            }
        } header: {
            DSSectionLabel(title: L("Zapisane miejsce"))
        } footer: {
            Text(L("Okrąg na mapie to okolica, po wejściu w którą dostaniesz przypomnienie. Jej wielkość zmienisz w ustawieniach („Odległość od domu”)."))
        }
    }

    private var locationSection: some View {
        Section {
            Button {
                Task {
                    await useCurrentLocation()
                }
            } label: {
                HStack {
                    Label(L("Użyj bieżącej lokalizacji"), systemImage: "location")
                    Spacer()
                    if isLocating {
                        ProgressView()
                    }
                }
            }
            .disabled(isLocating || isSearching)
            if location.access == .denied {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                } label: {
                    Label(L("Lokalizacja jest wyłączona dla aplikacji — otwórz Ustawienia"), systemImage: "location.slash")
                        .labelStyle(DSRowLabelStyle(tone: .warning))
                }
            }
        } footer: {
            Text(L("Stań w domu albo tuż przed nim i zapisz pozycję telefonu."))
        }
    }

    private var addressSection: some View {
        Section {
            TextField(L("Ulica i numer, miasto"), text: $address)
                .textContentType(.fullStreetAddress)
                .submitLabel(.search)
                .onSubmit {
                    Task {
                        await searchAddress()
                    }
                }
            Button {
                Task {
                    await searchAddress()
                }
            } label: {
                HStack {
                    Label(L("Znajdź adres"), systemImage: "magnifyingglass")
                    Spacer()
                    if isSearching {
                        ProgressView()
                    }
                }
            }
            .disabled(trimmedAddress.count < 3 || isSearching || isLocating)
        } header: {
            DSSectionLabel(title: L("Albo wpisz adres"))
        } footer: {
            Text(L("Adres zamieniają na współrzędne Mapy Apple. Sprawdź na mapie powyżej, czy znaleziony punkt to Twój dom."))
        }
    }

    private var messageBinding: Binding<Bool> {
        Binding(
            get: { message != nil },
            set: { shown in
                if !shown {
                    message = nil
                }
            }
        )
    }

    // MARK: Akcje

    private func useCurrentLocation() async {
        if location.access == .denied || location.access == .restricted {
            message = L("Aplikacja nie ma dostępu do lokalizacji. Włącz go w ustawieniach systemu albo wpisz adres.")
            return
        }
        isLocating = true
        defer { isLocating = false }
        guard let fix = await location.currentFix(accuracy: 65, timeout: 15) else {
            message = location.access == .allowed
                ? L("Nie udało się ustalić pozycji. Spróbuj ponownie bliżej okna albo wpisz adres.")
                : L("Bez zgody na lokalizację wpisz adres ręcznie.")
            return
        }
        guard fix.accuracy <= 200 else {
            let hint: String = location.isPrecise
                ? L("Spróbuj ponownie bliżej okna albo wpisz adres.")
                : L("Aplikacja ma dostęp tylko do przybliżonej lokalizacji — włącz „Dokładna lokalizacja” w ustawieniach systemu albo wpisz adres.")
            message = L("Odczyt pozycji jest zbyt niedokładny (±\(Phrases.distance(fix.accuracy))). \(hint)")
            return
        }
        let label: String? = await Self.addressLabel(for: fix.location)
        store.setHomePlace(SavedPlace(location: fix.location, label: label ?? L("Zapisana pozycja"), savedAt: Date()))
        savedCount += 1
    }

    private func searchAddress() async {
        let query: String = trimmedAddress
        guard query.count >= 3, !isSearching else { return }
        isSearching = true
        defer { isSearching = false }
        guard let request = MKGeocodingRequest(addressString: query) else {
            message = L("Nie udało się odczytać tego adresu.")
            return
        }
        do {
            let items: [MKMapItem] = try await request.mapItems
            guard let item = items.first else {
                message = L("Nie znaleziono takiego adresu. Dopisz miasto albo kod pocztowy.")
                return
            }
            let coordinate: CLLocationCoordinate2D = item.location.coordinate
            let point = GeoPoint(latitude: coordinate.latitude, longitude: coordinate.longitude)
            guard point.isValid else {
                message = L("Nie znaleziono takiego adresu. Dopisz miasto albo kod pocztowy.")
                return
            }
            store.setHomePlace(SavedPlace(location: point, label: Self.label(for: item) ?? query, savedAt: Date()))
            address = ""
            savedCount += 1
        } catch {
            message = L("Nie udało się znaleźć adresu. Sprawdź połączenie z internetem i spróbuj ponownie.")
        }
    }

    /// Adres dla współrzędnych — tylko do opisu w ustawieniach; bez niego zostaje „Zapisana pozycja”.
    private static func addressLabel(for point: GeoPoint) async -> String? {
        let place = CLLocation(latitude: point.latitude, longitude: point.longitude)
        guard let request = MKReverseGeocodingRequest(location: place) else { return nil }
        guard let items = try? await request.mapItems, let item = items.first else { return nil }
        return label(for: item)
    }

    private static func label(for item: MKMapItem) -> String? {
        let text: String? = item.address?.shortAddress ?? item.address?.fullAddress
        guard let text else { return nil }
        let oneLine: String = text.split(whereSeparator: \.isNewline).joined(separator: ", ")
        return oneLine.isEmpty ? nil : oneLine
    }
}

/// Podgląd miejsca z okręgiem przypomnienia. Nieruchomy: służy tylko do sprawdzenia, czy punkt jest właściwy.
private struct HomeMapPreview: View {
    let center: GeoPoint
    let radius: Double

    var body: some View {
        let coordinate = CLLocationCoordinate2D(latitude: center.latitude, longitude: center.longitude)
        let span: Double = max(radius * 4, 500)
        let region = MKCoordinateRegion(center: coordinate, latitudinalMeters: span, longitudinalMeters: span)
        let start: MapCameraPosition = MapCameraPosition.region(region)
        let title: String = L("Dom")
        return Map(initialPosition: start) {
            MapCircle(center: coordinate, radius: radius)
                .foregroundStyle(DS.accentFill.opacity(0.18))
                .stroke(DS.accentFill, lineWidth: 1.5)
            Marker(title, systemImage: "house.fill", coordinate: coordinate)
                .tint(DS.accentFill)
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .allowsHitTesting(false)
        .accessibilityLabel(Text(L("Mapa zapisanego miejsca")))
    }
}
