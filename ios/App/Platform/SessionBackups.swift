import Foundation
import Observation
import ParcelAppCore

/// iCloud transports ciphertext only. The existing public configuration keys
/// are independent. A second device must explicitly take over as writer.
@MainActor @Observable
final class SessionBackups {
    static let shared = SessionBackups()
    private static let cloudKey = "encrypted-sessions-v1"
    private static let localKey = "backup-key-v1"
    private static let enabledKey = "backup-writer-v1"
    private static let offeredKey = "backup-recovery-offered-v1"
    private let cloud = NSUbiquitousKeyValueStore.default
    private let vault = KeychainSecretStore(service: (Bundle.main.bundleIdentifier ?? "MyMultiParcels") + ".backup")
    private(set) var available: Data?
    private(set) var mode: BackupCipher.Mode?
    private(set) var unavailable = false
    private(set) var enabled = false
    private(set) var pendingInitialRestore = false

    func bind(_ store: AppStore) {
        guard !store.isDemo else { return }
        enabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        if enabled {
            mode = (try? cipher())?.mode
            unavailable = mode == nil
        }
        // A system transfer can bring back onboarding preferences, but never
        // the ThisDeviceOnly writer key. Keep exports fail-closed in that case.
        pendingInitialRestore = !store.device.onboardingCompleted ||
            (enabled && mode == nil && !UserDefaults.standard.bool(forKey: Self.offeredKey))
        observe()
        store.onBackupChange = { [weak self, weak store] in
            guard let self, self.enabled, let store else { return }
            self.update(store)
        }
        store.onBackupErase = { [weak self] in self?.disable() }
    }

    func didOfferRestore() {
        pendingInitialRestore = false
        if enabled && mode == nil { UserDefaults.standard.set(true, forKey: Self.offeredKey) }
    }

    private func cipher() throws -> BackupCipher {
        guard enabled, let key = vault.secretData(for: Self.localKey) else { throw StoreError.importFailed }
        return try BackupCipher(localKey: key)
    }

    func observe(reason: Int? = nil) {
        available = cloud.data(forKey: Self.cloudKey)
        if reason == NSUbiquitousKeyValueStoreQuotaViolationChange ||
            reason == NSUbiquitousKeyValueStoreAccountChange { unavailable = enabled }
        if enabled, let file = available, (try? cipher().owns(file)) != true { unavailable = true }
    }

    func enable(_ cipher: BackupCipher, store: AppStore) throws {
        let file = try cipher.seal(store.backupForEncryption())
        let old = vault.secretData(for: Self.localKey)
        vault.setSecretData(cipher.localKey, for: Self.localKey)
        guard vault.secretData(for: Self.localKey) == cipher.localKey else {
            vault.setSecretData(old, for: Self.localKey)
            throw StoreError.importFailed
        }
        UserDefaults.standard.set(true, forKey: Self.enabledKey)
        UserDefaults.standard.removeObject(forKey: Self.offeredKey)
        pendingInitialRestore = false
        enabled = true
        mode = cipher.mode
        unavailable = !write(file)
    }

    func disable() {
        let current = cloud.data(forKey: Self.cloudKey)
        if let current, (try? cipher().owns(current)) == true {
            cloud.removeObject(forKey: Self.cloudKey)
        }
        enabled = false
        UserDefaults.standard.removeObject(forKey: Self.enabledKey)
        UserDefaults.standard.removeObject(forKey: Self.offeredKey)
        pendingInitialRestore = false
        vault.setSecretData(nil, for: Self.localKey)
        mode = nil
        unavailable = false
        observe()
    }

    func export(_ store: AppStore) throws -> Data {
        if enabled { return try cipher().seal(store.backupForEncryption()) }
        guard let data = store.exportConfig(), data.count <= 4_000_000 else { throw StoreError.importFailed }
        return data
    }

    private func update(_ store: AppStore) {
        // Never recreate a remote backup deleted by another writer or write to
        // a different iCloud account after an account switch.
        do {
            let key = try cipher()
            guard let current = cloud.data(forKey: Self.cloudKey), key.owns(current) else {
                unavailable = true
                return
            }
            mode = key.mode
            unavailable = !write(try key.seal(store.backupForEncryption()))
        } catch { unavailable = true }
    }

    private func write(_ file: Data) -> Bool {
        // KVS is independent of iCloud Drive. Always stage the encrypted
        // value locally, even when the Documents identity is unavailable.
        let used = cloud.dictionaryRepresentation.reduce(0) { total, pair in
            total + (pair.key == Self.cloudKey ? 0 : (pair.value as? Data)?.count ?? 0)
        }
        guard used + file.count <= 950_000 else { return false }
        cloud.set(file, forKey: Self.cloudKey)
        available = file
        return cloud.data(forKey: Self.cloudKey) == file && FileManager.default.ubiquityIdentityToken != nil
    }
}
