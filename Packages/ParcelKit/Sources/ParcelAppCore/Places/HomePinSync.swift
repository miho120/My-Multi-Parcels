import Foundation
import ParcelKit

/// Pilnuje, żeby pod pinezką na mapie domu było naprawdę wybrane miejsce.
///
/// Pinezka stoi na środku ekranu mapy, a okrąg rysuje się w wybranym miejscu (`center`). Te dwa punkty
/// rozjeżdżają się, gdy kadr mapy przesunie się bez udziału użytkownika — tak było po wybraniu adresu
/// z podpowiedzi: mapa ustawiała adres w części niezasłoniętej przez klawiaturę, a kiedy klawiatura się
/// schowała, nic nie dosuwało go pod pinezkę (ekran ustawia teraz kadr dopiero po schowaniu klawiatury;
/// tutaj jest zabezpieczenie na każdy inny taki przypadek). Dlatego miejsce, które ustawiła sama aplikacja (adres
/// z podpowiedzi, dotknięcie mapy, pozycja telefonu, zapisany dom), jest „trzymane”: ruch kamery go nie zmienia,
/// a ekran po każdym uspokojeniu mapy mierzy, co faktycznie jest pod pinezką, i w razie potrzeby dosuwa mapę.
/// Trzymanie kończy się, gdy mapę przesunie użytkownik — wtedy wybranym miejscem jest to spod pinezki.
///
/// Celowo bez MapKit: ekran podaje tylko zmierzone miejsce pod pinezką.
public struct HomePinSync: Equatable, Sendable {
    /// Ile razy z rzędu wolno dosuwać mapę do jednego miejsca, zanim uznamy, że się nie da.
    public static let maxCorrections = 3
    /// Tyle sekund po zmianie otoczenia mapy (rozmiar, klawiatura) jej kadr może się jeszcze sam przesuwać —
    /// to nie jest ruch użytkownika.
    public static let layoutQuietTime: TimeInterval = 1

    /// Wybrane miejsce: tu rysuje się okrąg i to trafia do zapisu.
    public private(set) var center: GeoPoint
    /// Miejsce ustawione przez aplikację, do którego mapa ma dojechać i przy którym ma zostać.
    public private(set) var held: GeoPoint?
    /// Mapa stanęła już z trzymanym miejscem pod pinezką.
    public private(set) var arrived: Bool = false
    public private(set) var corrections: Int = 0
    private var layoutChangedAt: Date?

    public init(center: GeoPoint) {
        self.center = center
    }

    /// Aplikacja ustawia miejsce (adres, dotknięcie, pozycja telefonu, zapisany dom). Obowiązuje od razu —
    /// mapa dopiero do niego jedzie.
    public mutating func place(at target: GeoPoint) {
        center = target
        held = target
        arrived = false
        corrections = 0
    }

    /// Kamera mapy się poruszyła; `underPin` to miejsce zmierzone pod pinezką. `byUser` — mapa mówi, że kadr
    /// ustawił użytkownik. `tolerance` to odległość w metrach, której na ekranie jeszcze nie widać.
    public mutating func cameraMoved(underPin: GeoPoint, byUser: Bool, tolerance: Double, now: Date) {
        guard let target = held else {
            center = underPin
            return
        }
        // Tuż po zmianie otoczenia mapy kadr przesuwa się sam; wybór zostaje, a mapa zostanie dosunięta.
        if isLayoutSettling(now) { return }
        if byUser {
            release(to: underPin)
            return
        }
        // Mapa już stała na miejscu, a mimo to odjechała — przesunął ją palec, nawet jeśli mapa tego nie zgłosiła.
        if arrived, underPin.distance(to: target) > tolerance * 2 {
            release(to: underPin)
        }
    }

    /// Mapa się uspokoiła. Zwraca miejsce, które trzeba dosunąć pod pinezkę, albo `nil`, gdy nic nie trzeba robić.
    public mutating func cameraSettled(underPin: GeoPoint, tolerance: Double) -> GeoPoint? {
        guard let target = held else {
            center = underPin
            return nil
        }
        if underPin.distance(to: target) <= tolerance {
            arrived = true
            return nil
        }
        guard corrections < Self.maxCorrections else {
            // Mapy nie da się dosunąć — lepiej, żeby okrąg stał pod pinezką, niż żeby pokazywały dwa różne miejsca.
            release(to: underPin)
            return nil
        }
        corrections += 1
        arrived = false
        return target
    }

    /// Zmieniło się otoczenie mapy (obrót, podział ekranu, wysunięcie albo schowanie klawiatury): wybrane
    /// miejsce ma zostać pod pinezką, cokolwiek mapa zrobi z kadrem.
    public mutating func layoutChanged(now: Date) {
        layoutChangedAt = now
        if held == nil {
            held = center
        }
        arrived = false
        corrections = 0
    }

    /// Przesunięcie kamery, po którym `target` znajdzie się pod pinezką: kamera przesuwa się o tyle, o ile
    /// miejsce pod pinezką odbiega od celu. Uwzględnia to, że środek kamery nie musi być środkiem ekranu mapy.
    public static func correctedCameraCenter(camera: GeoPoint, underPin: GeoPoint, target: GeoPoint) -> GeoPoint {
        GeoPoint(latitude: camera.latitude + (target.latitude - underPin.latitude),
                 longitude: camera.longitude + (target.longitude - underPin.longitude))
    }

    /// Odległość w metrach, której przy danym kadrze (wysokość widocznej mapy w metrach) nie widać na ekranie:
    /// około dwóch punktów, ale nie mniej niż 1,5 m.
    public static func tolerance(visibleSpan: Double) -> Double {
        max(1.5, visibleSpan * 0.004)
    }

    private func isLayoutSettling(_ now: Date) -> Bool {
        guard let changed = layoutChangedAt else { return false }
        let elapsed = now.timeIntervalSince(changed)
        return elapsed >= 0 && elapsed < Self.layoutQuietTime
    }

    private mutating func release(to underPin: GeoPoint) {
        held = nil
        arrived = false
        corrections = 0
        center = underPin
    }
}
