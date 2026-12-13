import CoreLocation
import Foundation
import Observation
import ParcelKit

/// Odbiorca zdarzeń `CLLocationManager`. Osobny, zwykły obiekt: zamienia dane systemu na wartości,
/// które można bezpiecznie przekazać do `LocationService` na głównym aktorze.
private final class LocationDelegate: NSObject, CLLocationManagerDelegate {
    var onAuthorization: ((CLAuthorizationStatus, Bool) -> Void)?
    var onFix: ((DeviceFix) -> Void)?

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status: CLAuthorizationStatus = manager.authorizationStatus
        let precise: Bool = manager.accuracyAuthorization == .fullAccuracy
        onAuthorization?(status, precise)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last, last.horizontalAccuracy >= 0 else { return }
        let reading = DeviceFix(
            location: GeoPoint(latitude: last.coordinate.latitude, longitude: last.coordinate.longitude),
            accuracy: last.horizontalAccuracy,
            date: last.timestamp
        )
        onFix?(reading)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Chwilowy brak odczytu: system próbuje dalej, a ekran pokazuje „ustalam pozycję”.
    }
}

/// Pozycja telefonu — tylko na żądanie i tylko wtedy, gdy aplikacja jest na ekranie: przy zdalnym otwieraniu
/// skrytki i przy zapisywaniu miejsca. Przypomnień o miejscu pilnuje system, nie ta klasa.
@MainActor
@Observable
final class LocationService {
    enum Access: Equatable {
        case undetermined
        case allowed
        case denied
        /// Zablokowane przez ograniczenia urządzenia (np. kontrolę rodzicielską) — użytkownik nie może tego zmienić.
        case restricted
    }

    private(set) var access: Access = .undetermined
    /// `false`, gdy użytkownik zezwolił tylko na przybliżoną lokalizację (odczyty z dokładnością do kilku km).
    private(set) var isPrecise: Bool = true
    /// Zgoda „Zawsze” (a nie tylko „Podczas używania aplikacji”).
    private(set) var isAlways: Bool = false
    private(set) var fix: DeviceFix?

    /// UNLocationNotificationTrigger działa ze zgodą „Podczas używania”, bo okolic pilnuje iOS.
    /// Przy lokalizacji przybliżonej system nie obserwuje okolic.
    var canMonitorPlaces: Bool {
        access == .allowed && isPrecise
    }

    private(set) var askedAlways = UserDefaults.standard.bool(forKey: LocationService.askedAlwaysKey)
    var canRequestAlways: Bool {
        access == .allowed && !isAlways && !askedAlways
    }

    /// Wywoływane po każdej zmianie zgody albo dokładności — przypomnienia o miejscu trzeba wtedy zaplanować od nowa.
    @ObservationIgnored var onAccessChange: (() -> Void)?
    @ObservationIgnored private let manager: CLLocationManager = CLLocationManager()
    @ObservationIgnored private let delegate: LocationDelegate = LocationDelegate()
    @ObservationIgnored private var clients: Int = 0
    private static let askedAlwaysKey = "location.askedAlways"

    init() {
        access = Self.access(for: manager.authorizationStatus)
        isPrecise = manager.accuracyAuthorization == .fullAccuracy
        isAlways = manager.authorizationStatus == .authorizedAlways
        resetTemporaryRequestIfNeeded()
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
        // Menedżer powstaje na głównym wątku, więc tam też system woła odbiorcę zdarzeń.
        delegate.onAuthorization = { [weak self] status, precise in
            guard let service = self else { return }
            Task { @MainActor in
                service.apply(status: status, precise: precise)
            }
        }
        delegate.onFix = { [weak self] reading in
            guard let service = self else { return }
            Task { @MainActor in
                service.accept(reading)
            }
        }
        manager.delegate = delegate
    }

    /// Zaczyna odczyty pozycji (przy pierwszym użyciu system pyta o zgodę). Każde `start()` wymaga swojego `stop()`.
    func start() {
        clients += 1
        guard clients == 1 else { return }
        switch access {
        case .undetermined:
            manager.requestWhenInUseAuthorization()
        case .allowed:
            manager.startUpdatingLocation()
        case .denied, .restricted:
            break
        }
    }

    func stop() {
        guard clients > 0 else { return }
        clients -= 1
        guard clients == 0 else { return }
        manager.stopUpdatingLocation()
        fix = nil
    }

    /// Prosi o zgodę na lokalizację, jeśli użytkownik jeszcze nie decydował.
    func requestAccessIfNeeded() {
        if access == .undetermined {
            manager.requestWhenInUseAuthorization()
        }
    }

    /// Drugi, opcjonalny krok po uzyskaniu dostępu „Podczas używania”.
    /// Na „Pozostaw tylko podczas używania” iOS nie odpowiada delegatowi.
    /// Wynik oznacza wysłanie prośby, a nie przyznanie zgody.
    func requestAlwaysAccess() -> Bool {
        guard canRequestAlways, manager.authorizationStatus == .authorizedWhenInUse else { return false }
        askedAlways = true
        UserDefaults.standard.set(true, forKey: Self.askedAlwaysKey)
        manager.requestAlwaysAuthorization()
        return true
    }

    /// Po „Pozwól raz” iOS ignoruje rozszerzenie i później wraca do .notDetermined.
    /// Kolejna jawna prośba ma sens dopiero po nowej zgodzie „Podczas używania”.
    private func resetTemporaryRequestIfNeeded() {
        if access == .undetermined && askedAlways {
            askedAlways = false
            UserDefaults.standard.removeObject(forKey: Self.askedAlwaysKey)
        }
    }

    /// Jednorazowy odczyt pozycji: czeka najwyżej `timeout` sekund na odczyt nie gorszy niż `accuracy` metrów.
    /// Zwraca najlepszy odczyt, jaki zdążył przyjść, albo `nil`.
    func currentFix(accuracy wanted: Double = 100, timeout: TimeInterval = 12) async -> DeviceFix? {
        start()
        defer { stop() }
        // Czas na odpowiedź w systemowym pytaniu o zgodę nie wlicza się do czekania na odczyt.
        let asked = Date()
        while access == .undetermined, Date().timeIntervalSince(asked) < 90 {
            try? await Task.sleep(for: .milliseconds(300))
            if Task.isCancelled {
                return nil
            }
        }
        let started = Date()
        var best: DeviceFix?
        while Date().timeIntervalSince(started) < timeout {
            if access == .denied || access == .restricted {
                return nil
            }
            if let reading = fix, reading.date >= started.addingTimeInterval(-5) {
                if let known = best {
                    if reading.accuracy < known.accuracy {
                        best = reading
                    }
                } else {
                    best = reading
                }
                if reading.accuracy <= wanted {
                    return reading
                }
            }
            try? await Task.sleep(for: .milliseconds(300))
            if Task.isCancelled {
                return best
            }
        }
        return best
    }

    private static func access(for status: CLAuthorizationStatus) -> Access {
        switch status {
        case .notDetermined: return .undetermined
        case .authorizedWhenInUse, .authorizedAlways: return .allowed
        case .restricted: return .restricted
        case .denied: return .denied
        @unknown default: return .denied
        }
    }

    private func apply(status: CLAuthorizationStatus, precise: Bool) {
        let updated: Access = Self.access(for: status)
        let changed: Bool = updated != access || precise != isPrecise || isAlways != (status == .authorizedAlways)
        access = updated
        isPrecise = precise
        isAlways = status == .authorizedAlways
        resetTemporaryRequestIfNeeded()
        if updated == .allowed {
            if clients > 0 {
                manager.startUpdatingLocation()
            }
        } else {
            fix = nil
        }
        if changed {
            onAccessChange?()
        }
    }

    private func accept(_ reading: DeviceFix) {
        // Odczyt, który dotarł już po `stop()`, nie może zostać uznany za bieżący.
        guard clients > 0 else { return }
        fix = reading
    }
}
