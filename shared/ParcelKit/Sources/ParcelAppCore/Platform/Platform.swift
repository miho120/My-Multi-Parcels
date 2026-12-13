import Foundation
import ParcelKit

/// Trwały magazyn plików aplikacji (na iOS: katalog Application Support).
public protocol FileStore: Sendable {
    func read(_ name: String) -> Data?
    func write(_ name: String, _ data: Data) throws
    func remove(_ name: String)
}

/// Magazyn danych wrażliwych (na iOS: Keychain, bez synchronizacji).
public protocol SecretStore: Sendable {
    func secretData(for key: String) -> Data?
    /// `nil` usuwa wpis.
    func setSecretData(_ data: Data?, for key: String)
}

extension SecretStore {
    static func accountKey(_ accountID: String) -> String { "account.\(accountID)" }
    static var apiKeysKey: String { "api-keys" }

    public func secrets(for accountID: String) -> AccountSecrets? {
        guard let data = secretData(for: Self.accountKey(accountID)) else { return nil }
        return try? AppJSON.decode(AccountSecrets.self, from: data)
    }

    public func save(_ secrets: AccountSecrets, for accountID: String) {
        setSecretData(try? AppJSON.encode(secrets), for: Self.accountKey(accountID))
    }

    public func removeSecrets(for accountID: String) {
        setSecretData(nil, for: Self.accountKey(accountID))
    }

    public func apiKeys() -> APIKeys {
        guard let data = secretData(for: Self.apiKeysKey), let keys = try? AppJSON.decode(APIKeys.self, from: data) else {
            return APIKeys()
        }
        return keys
    }

    public func save(_ keys: APIKeys) {
        setSecretData(keys == APIKeys() ? nil : try? AppJSON.encode(keys), for: Self.apiKeysKey)
    }
}

/// Synchronizowany magazyn klucz–wartość (na iOS: `NSUbiquitousKeyValueStore`).
public protocol KeyValueSync: Sendable {
    func data(forKey key: String) -> Data?
    func set(_ data: Data?, forKey key: String)
    func synchronize()
}

/// Lokalne powiadomienia i plakietka ikony.
public protocol NotificationPoster: Sendable {
    /// Pokazuje powiadomienia od razu (pomija te, których identyfikator był już użyty).
    func deliver(_ notifications: [LocalNotification]) async
    /// Zastępuje zaplanowane powiadomienia o identyfikatorach z danym prefiksem nową listą.
    func replacePending(withPrefix prefix: String, by notifications: [LocalNotification]) async
    func setBadge(_ count: Int) async
}

/// Przekazuje dane widżetowi ekranu początkowego (na iOS: plik we wspólnym katalogu grupy aplikacji).
public protocol WidgetPublisher: Sendable {
    func publish(_ data: WidgetData)
}

// MARK: - Atrapy w pamięci (testy, tryb demo)

public final class MemoryFileStore: FileStore, @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: Data] = [:]

    public init() {}

    public func read(_ name: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return files[name]
    }

    public func write(_ name: String, _ data: Data) throws {
        lock.lock()
        files[name] = data
        lock.unlock()
    }

    public func remove(_ name: String) {
        lock.lock()
        files[name] = nil
        lock.unlock()
    }
}

public final class MemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]

    public init() {}

    public func secretData(for key: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return values[key]
    }

    public func setSecretData(_ data: Data?, for key: String) {
        lock.lock()
        values[key] = data
        lock.unlock()
    }

    public var keys: [String] {
        lock.lock()
        defer { lock.unlock() }
        return values.keys.sorted()
    }
}

public final class MemoryKeyValueSync: KeyValueSync, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]

    public init() {}

    public func data(forKey key: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return values[key]
    }

    public func set(_ data: Data?, forKey key: String) {
        lock.lock()
        values[key] = data
        lock.unlock()
    }

    public func synchronize() {}

    /// Wszystko, co trafiło do „chmury” — testy sprawdzają, czego tam nie ma.
    public var allValues: [Data] {
        lock.lock()
        defer { lock.unlock() }
        return Array(values.values)
    }
}

public final class RecordingNotificationPoster: NotificationPoster, @unchecked Sendable {
    private let lock = NSLock()
    private var deliveredStorage: [LocalNotification] = []
    private var pendingStorage: [LocalNotification] = []
    private var badgeStorage = 0

    public init() {}

    public var delivered: [LocalNotification] {
        lock.lock()
        defer { lock.unlock() }
        return deliveredStorage
    }

    public var pending: [LocalNotification] {
        lock.lock()
        defer { lock.unlock() }
        return pendingStorage
    }

    public var badge: Int {
        lock.lock()
        defer { lock.unlock() }
        return badgeStorage
    }

    public func deliver(_ notifications: [LocalNotification]) async {
        store { state in
            for notification in notifications where !state.deliveredStorage.contains(where: { $0.id == notification.id }) {
                state.deliveredStorage.append(notification)
            }
        }
    }

    public func replacePending(withPrefix prefix: String, by notifications: [LocalNotification]) async {
        store { state in
            state.pendingStorage.removeAll { $0.id.hasPrefix(prefix) }
            state.pendingStorage.append(contentsOf: notifications)
        }
    }

    public func setBadge(_ count: Int) async {
        store { $0.badgeStorage = count }
    }

    private func store(_ mutate: (RecordingNotificationPoster) -> Void) {
        lock.lock()
        mutate(self)
        lock.unlock()
    }
}

/// Bufor ostatnich żądań HTTP (zredagowanych) — źródło ekranu diagnostyki.
public final class HTTPLogBuffer: HTTPRecorder, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [HTTPLogEntry] = []
    private let capacity: Int

    public init(capacity: Int = 200) {
        self.capacity = capacity
    }

    public func record(_ entry: HTTPLogEntry) {
        lock.lock()
        storage.append(entry)
        if storage.count > capacity {
            storage.removeFirst(storage.count - capacity)
        }
        lock.unlock()
    }

    /// Wpisy od najnowszego.
    public var entries: [HTTPLogEntry] {
        lock.lock()
        defer { lock.unlock() }
        return storage.reversed()
    }

    public func clear() {
        lock.lock()
        storage.removeAll()
        lock.unlock()
    }
}
