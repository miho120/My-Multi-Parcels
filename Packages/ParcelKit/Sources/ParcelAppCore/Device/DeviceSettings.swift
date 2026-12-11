import Foundation
import ParcelKit

/// Ustawienia tego urządzenia. Nie trafiają do iCloud: blokada, język i samouczek dotyczą jednego telefonu.
public struct DeviceSettings: Codable, Equatable, Sendable {
    /// Kod wybranego języka (`"en"`, `"uk"`…); `nil` oznacza język systemu.
    public var languageCode: String?
    /// Aplikację otwiera dopiero Face ID, Touch ID albo kod urządzenia.
    public var appLockEnabled: Bool = false
    /// Po ilu sekundach poza aplikacją blokada wraca (0 = od razu).
    public var appLockDelay: Int = 0
    public var onboardingCompleted: Bool = false
    /// Kody odbioru na ekranie samochodu (CarPlay). Domyślnie ukryte — ekran auta widzą pasażerowie.
    public var carPlayShowsCodes: Bool = false
    /// Ostatni znany stan subskrypcji Pro. Sklep jest pytany przy każdym uruchomieniu; zapis służy pracy w tle.
    public var pro: ProSnapshot = ProSnapshot()

    /// Plik w katalogu danych aplikacji.
    public static let fileName = "device.json"

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = DeviceSettings()
        languageCode = (try? c.decodeIfPresent(String.self, forKey: .languageCode)) ?? nil
        appLockEnabled = c.value(.appLockEnabled, default: d.appLockEnabled)
        appLockDelay = c.value(.appLockDelay, default: d.appLockDelay)
        onboardingCompleted = c.value(.onboardingCompleted, default: d.onboardingCompleted)
        carPlayShowsCodes = c.value(.carPlayShowsCodes, default: d.carPlayShowsCodes)
        pro = c.value(.pro, default: d.pro)
        if AppLockDelay(rawValue: appLockDelay) == nil {
            appLockDelay = d.appLockDelay
        }
        if let code = languageCode, AppLanguage(rawValue: code) == nil {
            languageCode = nil
        }
    }

    /// Wybrany język albo `nil` dla języka systemu.
    public var language: AppLanguage? {
        get { languageCode.flatMap(AppLanguage.init(rawValue:)) }
        set { languageCode = newValue?.rawValue }
    }

    public var lockDelay: AppLockDelay {
        get { AppLockDelay(rawValue: appLockDelay) ?? .immediately }
        set { appLockDelay = newValue.rawValue }
    }

    /// Odczyt przed utworzeniem `AppStore` — język trzeba znać, zanim powstanie pierwszy tekst.
    public static func load(from files: FileStore) -> DeviceSettings {
        guard let data = files.read(fileName), let decoded = try? AppJSON.decode(DeviceSettings.self, from: data) else {
            return DeviceSettings()
        }
        return decoded
    }
}

/// Wybór języka interfejsu.
public enum LanguageChoice {
    /// Język aplikacji: wybrany w ustawieniach albo najlepiej pasujący do języków systemu (z angielskim w zapasie).
    public static func resolve(stored: String?, preferred: [String]) -> AppLanguage {
        if let stored, let language = AppLanguage(rawValue: stored) {
            return language
        }
        return AppLanguage.best(for: preferred)
    }

    /// Języki do listy w ustawieniach: polski, angielski, a potem reszta alfabetycznie po własnej nazwie.
    public static var ordered: [AppLanguage] {
        let head: [AppLanguage] = [.pl, .en]
        let tail = AppLanguage.allCases.filter { !head.contains($0) }
            .sorted { $0.nativeName.localizedCaseInsensitiveCompare($1.nativeName) == .orderedAscending }
        return head + tail
    }
}
