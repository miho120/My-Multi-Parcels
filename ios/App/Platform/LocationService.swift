import CoreLocation
import Foundation
import Observation
import ParcelKit

/// Odbiorca zdarzeń `CLLocationManager`. Osobny, zwykły obiekt: zamienia dane systemu na wartości,
/// które można bezpiecznie przekazać do `LocationService` na głównym aktorze.
private final class LocationDelegate: NSObject, CLLocationManagerDelegate {
    var onAuthorization: ((CLAuthorizationStatus, Bool) -> Void)?
    var onFix: ((DeviceFix) -> Void)?
    var onUnavailable: (() -> Void)?

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status: CLAuthorizationStatus = manager.authorizationStatus
        let precise: Bool = manager.accuracyAuthorization == .fullAccuracy
        onAuthorization?(status, precise)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last, let reading = Self.reading(last) else { return }
        onFix?(reading)
    }

    static func reading(_ last: CLLocation) -> DeviceFix? {
        guard last.horizontalAccuracy >= 0, CLLocationCoordinate2DIsValid(last.coordinate) else { return nil }
        return DeviceFix(
            location: GeoPoint(latitude: last.coordinate.latitude, longitude: last.coordinate.longitude),
            accuracy: last.horizontalAccuracy,
            date: last.timestamp
        )
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Brak sygnału bywa chwilowy. Przy odmowie dostępu nie będzie kolejnego odczytu.
        if (error as? CLError)?.code != .locationUnknown { onUnavailable?() }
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
    @ObservationIgnored private var failures = 0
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
        delegate.onUnavailable = { [weak self] in
            Task { @MainActor in
                self?.failures += 1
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
    func currentFix(accuracy wanted: Double = 100, timeout: TimeInterval = 12,
                    forCarPlay: Bool = false) async -> DeviceFix? {
        // Ekran CarPlay nie obsłuży pytania o zgodę na telefonie. Nie wywołuj go nawet po raz pierwszy.
        guard !Task.isCancelled, !forCarPlay || (access == .allowed && isPrecise) else { return nil }
        let initialFailures = failures
        start()
        defer { stop() }
        let clock = ContinuousClock()
        if !forCarPlay {
            let consentDeadline = clock.now + .seconds(90)
            while access == .undetermined && clock.now < consentDeadline {
                try? await Task.sleep(for: .milliseconds(300))
                if Task.isCancelled { return nil }
            }
        }
        let deadline = clock.now + .seconds(timeout)
        let earliest = Date().addingTimeInterval(-5)
        // Po zatrzymaniu odczytów nasz bufor jest pusty. Core Location może mieć świeży
        // pomiar, np. z trwającej nawigacji. Sprawdzamy go tak samo jak pomiary z delegata.
        var cached = forCarPlay ? manager.location.flatMap(LocationDelegate.reading) : nil
        var best: DeviceFix?
        while clock.now < deadline {
            guard !Task.isCancelled, access == .allowed else { return nil }
            if forCarPlay && (!isPrecise || failures != initialFailures) { return nil }
            if let reading = fix ?? cached, reading.date >= earliest, reading.date <= Date() {
                if reading.accuracy <= wanted { return reading }
                if reading.accuracy < (best?.accuracy ?? .infinity) { best = reading }
            }
            cached = nil
            try? await clock.sleep(until: min(deadline, clock.now + .milliseconds(250)))
        }
        return Task.isCancelled ? nil : best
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
