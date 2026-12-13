import Foundation
import MapKit
import ParcelKit
import ParcelAppCore

/// Wyszukuje w Mapach Apple miejscowości z historii przesyłki, których nie zna wbudowana tabela
/// (miejsca spoza Polski, zapisane jako „miasto, kraj”). Do Map trafia tylko ta nazwa.
@MainActor
enum PlaceLocator {
    /// Wynik dla każdego sprawdzonego miejsca — także „nie znaleziono”, żeby nie pytać o nie przy każdym otwarciu.
    /// Błąd sieci albo limit zapytań przerywa pracę bez zapisu; reszta zostaje na następny raz.
    static func locate(_ places: [PlaceResolver.QualifiedPlace]) async -> [AppStore.LocatedPlace] {
        var results: [AppStore.LocatedPlace] = []
        for place in places {
            if Task.isCancelled { break }
            guard let request = MKGeocodingRequest(addressString: place.query) else {
                results.append(AppStore.LocatedPlace(place: place, name: nil, location: nil))
                continue
            }
            // Nazwa miejscowości w języku aplikacji („Kolonia”, nie „Köln”).
            request.preferredLocale = Locale(identifier: L10n.language.localeIdentifier)
            do {
                let items: [MKMapItem] = try await request.mapItems
                guard let item = items.first else {
                    results.append(AppStore.LocatedPlace(place: place, name: nil, location: nil))
                    continue
                }
                let coordinate: CLLocationCoordinate2D = item.location.coordinate
                let point = GeoPoint(latitude: coordinate.latitude, longitude: coordinate.longitude)
                let name: String? = item.addressRepresentations?.cityName
                results.append(AppStore.LocatedPlace(place: place, name: name, location: point.isValid ? point : nil))
            } catch let error as MKError where error.code == .placemarkNotFound {
                results.append(AppStore.LocatedPlace(place: place, name: nil, location: nil))
            } catch {
                break
            }
        }
        return results
    }
}
