import Foundation
import ParcelKit

/// Pamięć miejsc rozpoznanych przez geokoder: „Koeln, Germany” → Kolonia i jej współrzędne.
///
/// Wbudowana tabela zna tylko polskie miejscowości, więc miejsca z zagranicznej części trasy aplikacja sprawdza
/// w Mapach Apple i zapamiętuje wynik — także ten, że miejsca nie ma. Zapisywana wyłącznie na urządzeniu.
public struct PlaceBook: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        /// Nazwa miejscowości na mapie; razem z położeniem `nil`, gdy geokoder niczego nie znalazł.
        public var name: String?
        public var location: GeoPoint?
        public var checkedAt: Date
    }

    public private(set) var entries: [String: Entry] = [:]

    /// Nieznalezione miejsce sprawdzamy ponownie dopiero po tygodniu.
    static let retryAfter: TimeInterval = 7 * 86_400
    static let limit = 400

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }

    public func match(_ place: PlaceResolver.QualifiedPlace) -> PlaceResolver.Match? {
        guard let entry = entries[place.key], let location = entry.location, location.isValid else { return nil }
        return PlaceResolver.Match(name: entry.name?.nilIfBlank ?? place.city, location: location)
    }

    public func needsLookup(_ place: PlaceResolver.QualifiedPlace, now: Date) -> Bool {
        guard let entry = entries[place.key] else { return true }
        if entry.location != nil { return false }
        return now.timeIntervalSince(entry.checkedAt) >= Self.retryAfter
    }

    /// Zapisuje wynik sprawdzenia; `location == nil` oznacza „nie znaleziono”.
    public mutating func record(_ place: PlaceResolver.QualifiedPlace, name: String?, location: GeoPoint?, at now: Date) {
        let found: GeoPoint? = location.flatMap { $0.isValid ? $0 : nil }
        entries[place.key] = Entry(name: found == nil ? nil : name?.nilIfBlank, location: found, checkedAt: now)
        guard entries.count > Self.limit else { return }
        // Najdawniej sprawdzone ustępują miejsca nowym.
        let oldest = entries.sorted { $0.value.checkedAt < $1.value.checkedAt }.prefix(entries.count - Self.limit)
        for (key, _) in oldest {
            entries[key] = nil
        }
    }
}
