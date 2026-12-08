import Foundation
import ParcelAppCore

/// Konfiguracja w iCloud (key-value store). Bez danych wrażliwych — tokeny zostają w Keychain.
final class UbiquitousKVS: KeyValueSync, @unchecked Sendable {
    private let store = NSUbiquitousKeyValueStore.default

    func data(forKey key: String) -> Data? {
        store.data(forKey: key)
    }

    func set(_ data: Data?, forKey key: String) {
        if let data {
            store.set(data, forKey: key)
        } else {
            store.removeObject(forKey: key)
        }
    }

    func synchronize() {
        _ = store.synchronize()
    }
}
