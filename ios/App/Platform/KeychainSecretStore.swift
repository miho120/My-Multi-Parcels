import Foundation
import Security
import ParcelAppCore

/// Tokeny i ciasteczka kont w Keychain: dostępne po pierwszym odblokowaniu (zadania w tle), bez synchronizacji iCloud.
final class KeychainSecretStore: SecretStore, @unchecked Sendable {
    private let service: String

    init(service: String) {
        self.service = service
        // Upgrade existing items as well as future writes. They must not
        // migrate through an OS backup outside the encrypted opt-in path.
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrSynchronizable as String: false]
        let changes = [kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        _ = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
    }

    private func baseQuery(_ key: String) -> [String: Any] {
        var query: [String: Any] = [:]
        query[kSecClass as String] = kSecClassGenericPassword
        query[kSecAttrService as String] = service
        query[kSecAttrAccount as String] = key
        query[kSecAttrSynchronizable as String] = false
        return query
    }

    func secretData(for key: String) -> Data? {
        var query = baseQuery(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess else { return nil }
        return item as? Data
    }

    func setSecretData(_ data: Data?, for key: String) {
        let query = baseQuery(key)
        guard let data else {
            _ = SecItemDelete(query as CFDictionary)
            return
        }
        var attributes: [String: Any] = [:]
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            for (name, value) in attributes {
                item[name] = value
            }
            _ = SecItemAdd(item as CFDictionary, nil)
        }
    }
}
