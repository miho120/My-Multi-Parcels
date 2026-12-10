import Foundation
import ParcelKit

/// Reguły wyboru miejsca „dom” na mapie: skoki promienia, kadr mapy i warunki zapisu.
/// Celowo bez MapKit — ekran tylko rysuje, a to, co da się policzyć, jest tu i ma testy.
public enum HomePlacePicker {
    /// Najszerszy kadr (wysokość widocznej mapy w metrach), przy którym pinezkę da się jeszcze ustawić dokładnie.
    /// Przy szerszym jeden punkt ekranu to kilkadziesiąt metrów i więcej — za dużo dla okolicy o promieniu 100 m.
    public static let maxPlacementSpan: Double = 20_000
    /// Kadr po dotknięciu mapy oddalonej tak, że pinezki nie da się jeszcze ustawić.
    public static let approachSpan: Double = 4_000
    /// Przesunięcie pinezki o mniej niż tyle metrów nie jest zmianą miejsca (drgnięcie mapy przy puszczeniu palca).
    public static let moveTolerance: Double = 3
    /// Opis adresu zostaje przy pinezce, dopóki nie odjedzie ona dalej niż tyle metrów.
    public static let labelTolerance: Double = 25
    /// Kadr wyjściowy, gdy nie ma ani zapisanego domu, ani pozycji telefonu: cała Polska.
    public static let fallbackCenter = GeoPoint(latitude: 52.07, longitude: 19.48)
    public static let fallbackSpan: Double = 900_000

    /// Pozycja suwaka dla promienia w metrach — najbliższy z dostępnych skoków.
    public static func radiusIndex(for meters: Int) -> Int {
        let options = AppSettings.homeRadiusOptions
        var best = 0
        for (index, option) in options.enumerated() where abs(option - meters) < abs(options[best] - meters) {
            best = index
        }
        return best
    }

    /// Promień w metrach dla pozycji suwaka (pozycje spoza zakresu trafiają na skrajne skoki).
    public static func radius(at index: Int) -> Int {
        let options = AppSettings.homeRadiusOptions
        return options[min(max(index, 0), options.count - 1)]
    }

    /// Wysokość kadru w metrach, w której okrąg o danym promieniu mieści się z zapasem także na niskiej mapie.
    public static func span(forRadius meters: Int) -> Double {
        max(Double(meters) * 5, 700)
    }

    /// Czy po zmianie promienia trzeba dobrać kadr od nowa: okrąg nie mieści się na mapie albo jest ledwo widoczny.
    public static func shouldReframe(visibleSpan: Double, radius meters: Int) -> Bool {
        let diameter = Double(meters) * 2
        return visibleSpan < diameter * 1.25 || visibleSpan > diameter * 8
    }

    /// Czy przy takim kadrze wolno zapisać miejsce spod pinezki.
    public static func canPlace(visibleSpan: Double) -> Bool {
        visibleSpan > 0 && visibleSpan <= maxPlacementSpan
    }

    /// Czy pinezka albo promień różnią się od tego, co jest zapisane.
    public static func hasChanges(saved: SavedPlace?, savedRadius: Int, center: GeoPoint, radius: Int) -> Bool {
        guard let saved else { return true }
        return radius != savedRadius || saved.location.distance(to: center) > moveTolerance
    }

    /// Czy opis adresu ustalony dla `anchor` nadal pasuje do pinezki w `center`.
    public static func labelStillFits(anchor: GeoPoint?, center: GeoPoint) -> Bool {
        guard let anchor else { return false }
        return anchor.distance(to: center) <= labelTolerance
    }
}
