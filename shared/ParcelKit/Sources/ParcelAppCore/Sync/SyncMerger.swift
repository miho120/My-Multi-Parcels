import Foundation
import ParcelKit

/// Znaczniki czasu rekordów kolekcji: kiedy zmieniono i kiedy usunięto (nagrobki).
public struct SyncStamps: Codable, Equatable, Sendable {
    public var modified: [String: Date] = [:]
    public var deleted: [String: Date] = [:]

    public init() {}
}

/// Kolekcja rekordów ze znacznikami — jednostka synchronizacji z iCloud.
public struct SyncedCollection<Element: Codable & Identifiable & Equatable & Sendable>: Codable, Equatable, Sendable
where Element.ID == String {
    public var items: [Element]
    public var stamps: SyncStamps

    public init(items: [Element] = [], stamps: SyncStamps = SyncStamps()) {
        self.items = items
        self.stamps = stamps
    }

    /// Zapisuje (dodaje lub podmienia) rekord ze świeżym znacznikiem.
    public mutating func upsert(_ element: Element, at date: Date) {
        if let index = items.firstIndex(where: { $0.id == element.id }) {
            guard items[index] != element else { return }
            items[index] = element
        } else {
            items.append(element)
        }
        stamps.modified[element.id] = date
        stamps.deleted[element.id] = nil
    }

    /// Usuwa rekord, zostawiając nagrobek.
    public mutating func remove(id: String, at date: Date) {
        guard items.contains(where: { $0.id == id }) else { return }
        items.removeAll { $0.id == id }
        stamps.modified[id] = nil
        stamps.deleted[id] = date
    }
}

/// Pojedyncza wartość ze znacznikiem czasu (ustawienia, stan listy): wygrywa nowszy zapis.
public struct Stamped<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    public var value: Value
    public var modifiedAt: Date

    public init(_ value: Value, modifiedAt: Date) {
        self.value = value
        self.modifiedAt = modifiedAt
    }
}

/// Scalanie stanu lokalnego z kopią w iCloud, rekord po rekordzie.
public enum SyncMerger {
    /// Jak długo pamiętamy o usunięciu rekordu (żeby nie „zmartwychwstał” z innego urządzenia).
    public static let tombstoneLifetime: TimeInterval = 90 * 86_400

    public static func merge<Element>(local: SyncedCollection<Element>, remote: SyncedCollection<Element>, now: Date)
        -> SyncedCollection<Element> {
        var localByID: [String: Element] = [:]
        for item in local.items { localByID[item.id] = item }
        var remoteByID: [String: Element] = [:]
        for item in remote.items { remoteByID[item.id] = item }

        var order: [String] = local.items.map(\.id)
        for item in remote.items where localByID[item.id] == nil {
            order.append(item.id)
        }

        var result = SyncedCollection<Element>()
        var tombstoneIDs = Set(local.stamps.deleted.keys)
        tombstoneIDs.formUnion(remote.stamps.deleted.keys)

        for id in order {
            let localStamp = localByID[id] != nil ? (local.stamps.modified[id] ?? .distantPast) : nil
            let remoteStamp = remoteByID[id] != nil ? (remote.stamps.modified[id] ?? .distantPast) : nil
            let deletedAt = newest(local.stamps.deleted[id], remote.stamps.deleted[id])

            let winner: (item: Element, stamp: Date)?
            switch (localStamp, remoteStamp) {
            case let (l?, r?):
                // Przy równych znacznikach zostaje wersja lokalna.
                winner = r > l ? remoteByID[id].map { ($0, r) } : localByID[id].map { ($0, l) }
            case let (l?, nil):
                winner = localByID[id].map { ($0, l) }
            case let (nil, r?):
                winner = remoteByID[id].map { ($0, r) }
            case (nil, nil):
                winner = nil
            }
            guard let kept = winner else { continue }
            if let deletedAt, deletedAt >= kept.stamp {
                continue
            }
            result.items.append(kept.item)
            if kept.stamp != .distantPast {
                result.stamps.modified[id] = kept.stamp
            }
            tombstoneIDs.remove(id)
        }

        for id in tombstoneIDs {
            guard let deletedAt = newest(local.stamps.deleted[id], remote.stamps.deleted[id]) else { continue }
            if now.timeIntervalSince(deletedAt) < tombstoneLifetime {
                result.stamps.deleted[id] = deletedAt
            }
        }
        return result
    }

    public static func merge<Value>(local: Stamped<Value>, remote: Stamped<Value>) -> Stamped<Value> {
        remote.modifiedAt > local.modifiedAt ? remote : local
    }

    static func newest(_ a: Date?, _ b: Date?) -> Date? {
        switch (a, b) {
        case let (x?, y?): return max(x, y)
        case let (x?, nil): return x
        case let (nil, y?): return y
        case (nil, nil): return nil
        }
    }
}

/// Wszystko, co aplikacja synchronizuje przez iCloud (bez tokenów — te zostają w Keychain).
public struct SyncedConfig: Codable, Equatable, Sendable {
    public var profiles = SyncedCollection<PhoneProfile>()
    public var accounts = SyncedCollection<CarrierAccount>()
    public var manual = SyncedCollection<ManualParcel>()
    public var overrides = SyncedCollection<ParcelOverride>()
    public var settings = Stamped(AppSettings(), modifiedAt: .distantPast)
    public var listPrefs = Stamped(ListPreferences(), modifiedAt: .distantPast)

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = SyncedConfig()
        profiles = c.value(.profiles, default: d.profiles)
        accounts = c.value(.accounts, default: d.accounts)
        manual = c.value(.manual, default: d.manual)
        overrides = c.value(.overrides, default: d.overrides)
        settings = c.value(.settings, default: d.settings)
        listPrefs = c.value(.listPrefs, default: d.listPrefs)
    }

    public static func merge(local: SyncedConfig, remote: SyncedConfig, now: Date) -> SyncedConfig {
        var result = SyncedConfig()
        result.profiles = SyncMerger.merge(local: local.profiles, remote: remote.profiles, now: now)
        result.accounts = SyncMerger.merge(local: local.accounts, remote: remote.accounts, now: now)
        result.manual = SyncMerger.merge(local: local.manual, remote: remote.manual, now: now)
        result.overrides = SyncMerger.merge(local: local.overrides, remote: remote.overrides, now: now)
        result.settings = SyncMerger.merge(local: local.settings, remote: remote.settings)
        result.listPrefs = SyncMerger.merge(local: local.listPrefs, remote: remote.listPrefs)
        return result
    }

    // MARK: Zapis do magazynu klucz–wartość

    enum CloudKey: String, CaseIterable {
        case profiles, accounts, manual, overrides, settings, listPrefs
    }

    /// Odczytuje konfigurację z magazynu; brakujące lub uszkodzone klucze dają wartości puste.
    public static func read(from store: KeyValueSync) -> SyncedConfig? {
        var config = SyncedConfig()
        var found = false
        func load<T: Decodable>(_ key: CloudKey, _ type: T.Type) -> T? {
            guard let data = store.data(forKey: key.rawValue), let value = try? AppJSON.decode(type, from: data) else { return nil }
            found = true
            return value
        }
        if let value = load(.profiles, SyncedCollection<PhoneProfile>.self) { config.profiles = value }
        if let value = load(.accounts, SyncedCollection<CarrierAccount>.self) { config.accounts = value }
        if let value = load(.manual, SyncedCollection<ManualParcel>.self) { config.manual = value }
        if let value = load(.overrides, SyncedCollection<ParcelOverride>.self) { config.overrides = value }
        if let value = load(.settings, Stamped<AppSettings>.self) { config.settings = value }
        if let value = load(.listPrefs, Stamped<ListPreferences>.self) { config.listPrefs = value }
        return found ? config : nil
    }

    /// Zapisuje tylko te klucze, których zawartość się zmieniła.
    public func write(to store: KeyValueSync) {
        func save<T: Encodable>(_ key: CloudKey, _ value: T) {
            guard let data = try? AppJSON.encode(value) else { return }
            if store.data(forKey: key.rawValue) != data {
                store.set(data, forKey: key.rawValue)
            }
        }
        save(.profiles, profiles)
        save(.accounts, accounts)
        save(.manual, manual)
        save(.overrides, overrides)
        save(.settings, settings)
        save(.listPrefs, listPrefs)
        store.synchronize()
    }
}
