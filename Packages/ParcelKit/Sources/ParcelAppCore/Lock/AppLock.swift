import Foundation
import ParcelKit

/// Po jakim czasie poza aplikacją blokada wraca.
public enum AppLockDelay: Int, CaseIterable, Sendable, Identifiable {
    case immediately = 0
    case oneMinute = 60
    case fiveMinutes = 300
    case fifteenMinutes = 900

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .immediately: return L("Od razu")
        case .oneMinute: return L("Po minucie")
        case .fiveMinutes: return L("Po 5 minutach")
        case .fifteenMinutes: return L("Po 15 minutach")
        }
    }
}

/// Czym urządzenie potwierdza tożsamość.
public enum BiometryKind: String, Sendable, Equatable {
    /// Sam kod urządzenia (brak biometrii albo jest wyłączona).
    case passcode
    case touchID
    case faceID
    case opticID
    /// Urządzenie nie ma nawet kodu — blokady nie da się włączyć.
    case unavailable

    /// Nazwa do zdań „Odblokuj przez …”. Nazwy Apple zostają nieprzetłumaczone.
    public var name: String {
        switch self {
        case .passcode, .unavailable: return L("kod urządzenia")
        case .touchID: return "Touch ID"
        case .faceID: return "Face ID"
        case .opticID: return "Optic ID"
        }
    }

    public var symbol: String {
        switch self {
        case .passcode, .unavailable: return "lock.fill"
        case .touchID: return "touchid"
        case .faceID: return "faceid"
        case .opticID: return "opticid"
        }
    }

    public var isAvailable: Bool { self != .unavailable }

    /// Tytuł przełącznika w ustawieniach.
    public var toggleTitle: String {
        switch self {
        case .passcode, .unavailable: return L("Blokada kodem urządzenia")
        case .touchID, .faceID, .opticID: return L("Blokada \(name)")
        }
    }

    /// Napis na przycisku ekranu blokady.
    public var unlockTitle: String {
        switch self {
        case .passcode, .unavailable: return L("Odblokuj")
        case .touchID, .faceID, .opticID: return L("Odblokuj przez \(name)")
        }
    }
}

/// Wynik próby potwierdzenia tożsamości.
public enum AppLockOutcome: Sendable, Equatable {
    case success
    /// Użytkownik zamknął okno systemowe — nic się nie zmienia.
    case cancelled
    /// Urządzenie nie ma kodu ani biometrii.
    case unavailable
    case failed(String)
}

/// Stan blokady aplikacji. Czysta logika: ekran dostarcza zdarzenia sceny i zegar.
///
/// Zasady: po uruchomieniu aplikacja jest zablokowana; po powrocie z tła blokuje się, gdy minął ustawiony czas.
/// Zasłona prywatności (pusty ekran w przełączniku aplikacji) jest osobno — pojawia się, gdy tylko aplikacja
/// przestaje być aktywna.
public struct AppLockState: Equatable, Sendable {
    public private(set) var isLocked: Bool
    /// Treść trzeba zasłonić (przełącznik aplikacji, powrót z tła przed odblokowaniem).
    public private(set) var isCovered: Bool
    private var backgroundedAt: Date?

    public init(enabled: Bool) {
        isLocked = enabled
        isCovered = enabled
    }

    /// Aplikacja przestała być aktywna (przełącznik aplikacji, okno systemowe, połączenie).
    public mutating func becameInactive(enabled: Bool) {
        guard enabled else { return }
        isCovered = true
    }

    public mutating func enteredBackground(enabled: Bool, now: Date) {
        guard enabled else {
            backgroundedAt = nil
            return
        }
        isCovered = true
        // Kolejne zdarzenia tła nie przesuwają chwili wyjścia.
        if backgroundedAt == nil {
            backgroundedAt = now
        }
    }

    public mutating func becameActive(enabled: Bool, delay: Int, now: Date) {
        guard enabled else {
            self = AppLockState(enabled: false)
            return
        }
        if let left = backgroundedAt {
            let away = now.timeIntervalSince(left)
            // Cofnięty zegar traktujemy jak upływ czasu — nie da się nim ominąć blokady.
            if away < 0 || away >= Double(max(0, delay)) {
                isLocked = true
            }
        }
        backgroundedAt = nil
        isCovered = isLocked
    }

    /// Tożsamość potwierdzona.
    public mutating func unlock() {
        isLocked = false
        isCovered = false
        backgroundedAt = nil
    }

    /// Blokada na żądanie.
    public mutating func lock(enabled: Bool) {
        guard enabled else { return }
        isLocked = true
        isCovered = true
    }

    /// Zmiana ustawienia w aplikacji (użytkownik jest wtedy odblokowany, więc włączenie nie blokuje od razu).
    public mutating func settingChanged(enabled: Bool) {
        if !enabled {
            self = AppLockState(enabled: false)
        }
    }

    /// Reakcja na wynik potwierdzenia. Urządzenie bez kodu nie może zamknąć użytkownika na zewnątrz:
    /// blokada wtedy puszcza (i tak każdy, kto ma telefon, ma dostęp do wszystkiego).
    public mutating func apply(_ outcome: AppLockOutcome) {
        switch outcome {
        case .success, .unavailable:
            unlock()
        case .cancelled, .failed:
            break
        }
    }
}
