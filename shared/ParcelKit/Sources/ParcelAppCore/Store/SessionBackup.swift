import Foundation
import ParcelKit

// The typed payload is only passed to the OS crypto adapter in memory.
// It is deliberately incompatible with the v1 configuration importer.
struct SessionBackup: Codable {
    let version: Int
    let exportedAt: Date
    let config: SyncedConfig
    let sessions: [String: AccountSecrets]
    let apiKeys: APIKeys
}

extension SyncedConfig {
    // A public sync document must never redirect a local login to another provider.
    func validateImport(into local: SyncedConfig) throws {
        func unique<T: Identifiable>(_ items: [T]) -> Bool where T.ID == String {
            Set(items.map(\.id)).count == items.count && items.allSatisfy { !$0.id.isEmpty }
        }
        let prefs = settings.value
        guard unique(profiles.items), unique(accounts.items), unique(manual.items), unique(overrides.items),
              profiles.items.allSatisfy({ (0...Int.max / 2).contains($0.sortIndex) }),
              manual.items.allSatisfy({ $0.id == Parcel.makeID(carrier: $0.carrier, number: $0.number) }),
              (1...1440).contains(prefs.foregroundRefreshMinutes),
              (0...1440).contains(prefs.backgroundRefreshMinutes),
              (1...24).contains(prefs.pickupReminderHours),
              (100...2000).contains(prefs.nearPickupRadius) else { throw StoreError.importFailed }
        let existing = Dictionary(local.accounts.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for item in accounts.items {
            if let here = existing[item.id],
               here.carrier != item.carrier || here.profileID != item.profileID || here.login != item.login {
                throw StoreError.importFailed
            }
        }
    }
}

extension AppStore {
    /// Never send these bytes to a file, sync store, UI snapshot or log.
    public func backupForEncryption() throws -> Data {
        guard !isDemo else { throw StoreError.importFailed }
        var sessions: [String: AccountSecrets] = [:]
        for account in accounts where account.state == .active {
            // Do not silently overwrite a good backup when the vault is locked.
            guard let secrets = deps.secrets.secrets(for: account.id), !secrets.isEmpty else {
                throw StoreError.importFailed
            }
            sessions[account.id] = secrets
        }
        return try AppJSON.encode(SessionBackup(version: 2, exportedAt: deps.now(), config: config,
                                                sessions: sessions, apiKeys: apiKeys))
    }
}
