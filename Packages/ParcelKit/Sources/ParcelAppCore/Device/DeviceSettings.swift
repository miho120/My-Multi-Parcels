import Foundation
import ParcelKit

/// Obsługiwane kraje, niezależne od języka interfejsu. W pliku zapisujemy kod ISO 3166-1.
public enum AppCountry: String, Codable, CaseIterable, Sendable {
    case poland = "PL"

    public var name: String {
        switch self {
        case .poland: return L("Polska")
        }
    }

    public var label: String {
        switch self {
        case .poland: return "🇵🇱 " + name
        }
    }
}

/// Ustawienia tego urządzenia. Nie trafiają do iCloud: blokada, język, kraj i samouczek dotyczą jednego telefonu.
public struct DeviceSettings: Codable, Equatable, Sendable {
    /// Kod wybranego języka (`"en"`, `"uk"`…); `nil` oznacza język systemu.
    public var languageCode: String?
    public var country: AppCountry = .poland
    // Do trzech różnych dni z prawdziwymi paczkami, bez danych przesyłek i bez synchronizacji.
    private var parcelDays: [Int] = []

    public mutating func recordParcelDay(_ date: Date, calendar: Calendar = .current) {
        guard parcelDays.count < 3, let day = calendar.ordinality(of: .day, in: .era, for: date),
              !parcelDays.contains(day) else { return }
        parcelDays.append(day)
    }

    public func canAskForReview(delivered: Bool, alreadyRequested: Bool) -> Bool {
        delivered && !alreadyRequested && parcelDays.count >= 3
    }

    /// Aplikację otwiera dopiero Face ID, Touch ID albo kod urządzenia.
    public var appLockEnabled: Bool = false
    /// Po ilu sekundach poza aplikacją blokada wraca (0 = od razu).
    public var appLockDelay: Int = 0
    public var onboardingCompleted: Bool = false
    /// Kody odbioru na ekranie samochodu (CarPlay). Domyślnie ukryte — ekran auta widzą pasażerowie.
    public var carPlayShowsCodes: Bool = false

    /// Plik w katalogu danych aplikacji.
    public static let fileName = "device.json"

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = DeviceSettings()
        languageCode = (try? c.decodeIfPresent(String.self, forKey: .languageCode)) ?? nil
        country = c.value(.country, default: d.country)
        parcelDays = c.value(.parcelDays, default: d.parcelDays)
        appLockEnabled = c.value(.appLockEnabled, default: d.appLockEnabled)
        appLockDelay = c.value(.appLockDelay, default: d.appLockDelay)
        onboardingCompleted = c.value(.onboardingCompleted, default: d.onboardingCompleted)
        carPlayShowsCodes = c.value(.carPlayShowsCodes, default: d.carPlayShowsCodes)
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
