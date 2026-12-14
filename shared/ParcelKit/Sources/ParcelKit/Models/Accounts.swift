import Foundation

/// Ustawienie powiadomień na danym poziomie (numer albo paczka).
public enum NotificationMode: String, Codable, Sendable, CaseIterable, Hashable {
    /// Dziedzicz z poziomu wyżej.
    case inherit
    case on
    case off
}

/// Numer telefonu użytkownika z aliasem i kolorem etykiety.
public struct PhoneProfile: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    /// 9 cyfr, bez prefiksu kraju.
    public var phone: String
    public var alias: String
    /// Kolor etykiety w postaci `#RRGGBB`.
    public var colorHex: String
    /// Czy paczki tego numeru są pokazywane na liście.
    public var isEnabled: Bool
    public var notifications: NotificationMode
    public var sortIndex: Int

    public init(id: String = UUID().uuidString, phone: String, alias: String, colorHex: String,
                isEnabled: Bool = true, notifications: NotificationMode = .inherit, sortIndex: Int = 0) {
        self.id = id
        self.phone = phone
        self.alias = alias
        self.colorHex = colorHex
        self.isEnabled = isEnabled
        self.notifications = notifications
        self.sortIndex = sortIndex
    }

    /// Alias albo — gdy pusty — sformatowany numer.
    public var displayName: String {
        alias.nilIfBlank ?? PhoneNumber.formatted(phone)
    }

    /// Paleta kolorów do wyboru dla etykiet numerów.
    public static let palette: [String] = [
        "#0A84FF", "#FF9F0A", "#30D158", "#BF5AF2", "#FF375F", "#64D2FF", "#FFD60A", "#AC8E68",
    ]
}

public enum AccountState: String, Codable, Sendable, Hashable {
    case active
    /// Sesja wygasła albo konto przywrócone z iCloud bez tokenów.
    case needsLogin
}

/// Logowanie do jednego przewoźnika w ramach numeru telefonu.
public struct CarrierAccount: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var carrier: Carrier
    public var profileID: String
    /// Identyfikator logowania pokazywany użytkownikowi (numer albo e-mail).
    public var login: String
    public var isEnabled: Bool
    public var state: AccountState
    public var createdAt: Date

    public init(id: String = UUID().uuidString, carrier: Carrier, profileID: String, login: String,
                isEnabled: Bool = true, state: AccountState = .active, createdAt: Date = Date()) {
        self.id = id
        self.carrier = carrier
        self.profileID = profileID
        self.login = login
        self.isEnabled = isEnabled
        self.state = state
        self.createdAt = createdAt
    }
}

/// Dane uwierzytelniające konta — trzymane wyłącznie w Keychain.
public struct AccountSecrets: Codable, Equatable, Sendable {
    /// Potwierdzenie użytkownika Multi Parcels. Nie oznacza zgody udzielonej przez dostawcę.
    public struct ConnectionConfirmation: Codable, Equatable, Sendable {
        public let noticeVersion: Int
        public let confirmedAt: Date
        public let carrier: Carrier
        public let termsURL: URL

        public init(noticeVersion: Int, confirmedAt: Date, carrier: Carrier, termsURL: URL) {
            self.noticeVersion = noticeVersion
            self.confirmedAt = confirmedAt
            self.carrier = carrier
            self.termsURL = termsURL
        }
    }

    public var connectionConfirmation: ConnectionConfirmation?
    public var accessToken: String?
    public var refreshToken: String?
    public var expiresAt: Date?
    public var refreshExpiresAt: Date?
    public var deviceID: String?
    public var sessionID: String?
    public var cookies: [String: String]
    public var extra: [String: String]

    public init(accessToken: String? = nil, refreshToken: String? = nil, expiresAt: Date? = nil,
                refreshExpiresAt: Date? = nil, deviceID: String? = nil, sessionID: String? = nil,
                cookies: [String: String] = [:], extra: [String: String] = [:]) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.refreshExpiresAt = refreshExpiresAt
        self.deviceID = deviceID
        self.sessionID = sessionID
        self.cookies = cookies
        self.extra = extra
    }

    public var isEmpty: Bool {
        accessToken == nil && refreshToken == nil && deviceID == nil && cookies.isEmpty
    }
}

/// Własne klucze API użytkownika do śledzenia po numerze (opcjonalne).
public struct APIKeys: Codable, Equatable, Sendable {
    public var dhlAPIKey: String
    public var upsClientID: String
    public var upsClientSecret: String
    public var fedexClientID: String
    public var fedexClientSecret: String

    public init(dhlAPIKey: String = "", upsClientID: String = "", upsClientSecret: String = "",
                fedexClientID: String = "", fedexClientSecret: String = "") {
        self.dhlAPIKey = dhlAPIKey
        self.upsClientID = upsClientID
        self.upsClientSecret = upsClientSecret
        self.fedexClientID = fedexClientID
        self.fedexClientSecret = fedexClientSecret
    }

    public var hasDHL: Bool { dhlAPIKey.nilIfBlank != nil }
    public var hasUPS: Bool { upsClientID.nilIfBlank != nil && upsClientSecret.nilIfBlank != nil }
    public var hasFedEx: Bool { fedexClientID.nilIfBlank != nil && fedexClientSecret.nilIfBlank != nil }
}

public enum PhoneNumber {
    /// 9-cyfrowy numer krajowy: usuwa wszystko poza cyframi oraz prefiks 48 / 0048.
    public static func normalize(_ input: String) -> String {
        var digits = String(input.unicodeScalars.filter { $0.value >= 48 && $0.value <= 57 }.map(Character.init))
        if digits.count > 9, digits.hasPrefix("0048") {
            digits = String(digits.dropFirst(4))
        } else if digits.count > 9, digits.hasPrefix("48") {
            digits = String(digits.dropFirst(2))
        }
        return digits
    }

    public static func isValid(_ input: String) -> Bool {
        normalize(input).count == 9
    }

    /// „600 123 456”.
    public static func formatted(_ input: String) -> String {
        let digits = normalize(input)
        guard digits.count == 9 else { return input }
        let chars = Array(digits)
        return "\(String(chars[0..<3])) \(String(chars[3..<6])) \(String(chars[6..<9]))"
    }

    /// „••• ••• 456” — do logów i diagnostyki.
    public static func masked(_ input: String) -> String {
        let digits = normalize(input)
        guard digits.count >= 3 else { return "•••" }
        return "••• ••• \(digits.suffix(3))"
    }
}
