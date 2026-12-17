import ParcelKit

public enum ReleasePlatform: String, Sendable {
    case ios, android
}

/// Wspólny temat punktu. Każda platforma wyświetla własny symbol systemowy.
public enum ReleaseIcon: String, Sendable, Hashable {
    case parcel, scan, recipient, courier, pickup, reminder, sync, account, map, idea, improvement
}

public struct AppRelease: Identifiable, Hashable, Sendable {
    public var id: String { version }
    public let version: String
    public let items: [String]
    public let icons: [ReleaseIcon]
}

public struct ReleasePlan: Equatable, Sendable {
    /// Pełna historia tej platformy do wersji zainstalowanej włącznie.
    public let all: [AppRelease]
    /// Tylko nowości od ostatniej wersji używanej na tym urządzeniu.
    public let updates: [AppRelease]
    /// Zapisz po pokazaniu nowości lub od razu, jeśli nie ma czego pokazać.
    public let versionToRemember: String?
}

struct CatalogRelease: Sendable {
    let version: String
    let platforms: [ReleasePlatform]
    let icons: [ReleaseIcon]
    let notes: [String: [String]]
}

/// Porównujemy wersje sklepowe, nigdy CFBundleVersion ani versionCode.
private struct MarketingVersion: Comparable {
    let parts: [Int]

    init?(_ value: String) {
        let fields = value.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(fields.count) else { return nil }
        var numbers = [Int]()
        for field in fields {
            guard !field.isEmpty, field.utf8.allSatisfy({ (48...57).contains($0) }),
                  let number = Int(field) else { return nil }
            numbers.append(number)
        }
        if numbers.count == 2 { numbers.append(0) }
        parts = numbers
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.parts.lexicographicallyPrecedes(rhs.parts)
    }
}

public enum ReleaseHistory {
    public static func plan(currentVersion: String, lastSeenVersion: String?, wasOnboarded: Bool,
                            platform: ReleasePlatform) -> ReleasePlan {
        plan(currentVersion: currentVersion, lastSeenVersion: lastSeenVersion, wasOnboarded: wasOnboarded,
             platform: platform, language: L10n.language, catalog: releases)
    }

    static func plan(currentVersion: String, lastSeenVersion: String?, wasOnboarded: Bool,
                     platform: ReleasePlatform, language: AppLanguage, catalog: [CatalogRelease]) -> ReleasePlan {
        guard let current = MarketingVersion(currentVersion) else {
            return ReleasePlan(all: [], updates: [], versionToRemember: nil)
        }
        let history = catalog.compactMap { entry -> (MarketingVersion, AppRelease)? in
            guard entry.platforms.contains(platform), let number = MarketingVersion(entry.version),
                  number <= current, let notes = entry.notes[language.rawValue] ?? entry.notes["en"],
                  !notes.isEmpty else { return nil }
            return (number, AppRelease(version: entry.version, items: notes, icons: entry.icons))
        }.sorted { $0.0 > $1.0 }
        let all = history.map { $0.1 }
        // Przed 1.0.1 nie zapisywaliśmy wersji. Samo przywrócenie paczek z chmury
        // na nowym telefonie nie oznacza, że użytkownik przeszedł tu samouczek.
        let previous = MarketingVersion(lastSeenVersion ?? "1.0")
        if let previous, previous >= current, lastSeenVersion != nil {
            return ReleasePlan(all: all, updates: [], versionToRemember: nil)
        }
        var updates: [AppRelease] = []
        if wasOnboarded, let previous {
            updates = history.prefix(while: { $0.0 > previous }).map { $0.1 }
        }
        return ReleasePlan(all: all, updates: updates, versionToRemember: currentVersion)
    }
}
