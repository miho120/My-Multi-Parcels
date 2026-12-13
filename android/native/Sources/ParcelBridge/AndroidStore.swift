import Foundation
import ParcelAppCore
import ParcelKit

/// Kotlin persists the opaque bytes atomically under a hardware-backed Keystore key
/// when available. They are never part of exportConfig, demo data or public logs.
final class Vault: FileStore, SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data]
    private var changed = false

    /// An explicitly erased store must replace the previous encrypted snapshot.
    init() {
        values = [:]
        changed = true
    }

    init(from state: String) throws {
        if state.isEmpty {
            values = [:]
        } else {
            guard let data = Data(base64Encoded: state) else { throw StoreError.importFailed }
            values = try JSONDecoder().decode([String: Data].self, from: data)
        }
    }

    func read(_ name: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return values[name]
    }

    private func replace(_ key: String, _ data: Data?) {
        lock.lock()
        defer { lock.unlock() }
        guard values[key] != data else { return }
        values[key] = data
        changed = true
    }

    func write(_ name: String, _ data: Data) { replace(name, data) }
    func remove(_ name: String) { replace(name, nil) }
    func secretData(for key: String) -> Data? { read("secure." + key) }
    func setSecretData(_ data: Data?, for key: String) { replace("secure." + key, data) }

    func snapshotIfChanged() throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard changed else { return nil }
        let bytes = try JSONEncoder().encode(values)
        changed = false
        return bytes.base64EncodedString()
    }
}

/// The Java side registers deadline jobs and geofences, and posts new notifications once.
@ParcelStoreActor
final class AndroidNotifications: NotificationPoster {
    private var newItems: [LocalNotification] = []
    private(set) var pending: [LocalNotification] = []
    private(set) var badge = 0

    func deliver(_ notifications: [LocalNotification]) async { newItems += notifications }
    func replacePending(withPrefix prefix: String, by notifications: [LocalNotification]) async {
        pending.removeAll { $0.id.hasPrefix(prefix) }
        pending += notifications
    }
    func setBadge(_ count: Int) async { badge = count }
    func drain() -> [LocalNotification] {
        defer { newItems = [] }
        return newItems
    }
}

@ParcelStoreActor
final class AndroidStore {
    let store: AppStore
    let vault: Vault
    let browser = AndroidBrowser()

    var boostBrightness: Bool {
        get { vault.read("boostBrightness") != nil }
        set {
            if newValue { vault.write("boostBrightness", Data([1])) }
            else { vault.remove("boostBrightness") }
        }
    }

    init(vault: Vault, transport: HTTPTransport) {
        self.vault = vault
        let engine = RefreshEngine.live(transport: transport, secretStore: vault, browser: browser)
        let deps = AppDependencies(files: vault, secrets: vault, cloud: nil, notifications: AndroidNotifications(),
                                   engine: engine, calendar: TolerantDate.warsawCalendar)
        store = AppStore(deps: deps)
    }
}
