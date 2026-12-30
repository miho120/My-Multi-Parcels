import Dispatch
import Foundation
import ParcelAppCore
import ParcelKit

/// JNI passes standard UTF-8 bytes (including four-byte Unicode) on a serial IO worker.
/// Only this worker waits. Swift's executor and the Android UI thread remain available.
@_cdecl("parcel_request")
public func parcelRequest(_ input: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>? {
    guard let request = String(validatingCString: input) else { return nil }
    let reply = Reply()
    Task { @ParcelStoreActor in
        let result = await AndroidSession.shared.request(request)
        reply.resolve(result)
    }
    return strdup(reply.wait())
}

/// This read bypasses both the request gate and the Swift actor. It never starts
/// a sync, rebuilds a snapshot, drains notifications or reads the encrypted vault.
@_cdecl("parcel_refresh_progress")
public func parcelRefreshProgress() -> UnsafeMutablePointer<CChar>? {
    strdup(AndroidRefreshProgress.shared.read())
}

/// Serialize only when the engine reports a change. A reader gets just counts
/// and opaque account IDs, never phone numbers, parcel contents or credentials.
final class AndroidRefreshProgress: @unchecked Sendable {
    static let shared = AndroidRefreshProgress()
    private let lock = NSLock()
    private var value = "{}"

    func update(_ progress: RefreshProgress?) {
        var json = "{}"
        if let progress, progress.totalCount > 0 {
            let fields: Object = ["total": progress.totalCount, "completed": progress.completedCount,
                                  "accounts": progress.activeAccountIDs.sorted()]
            if let bytes = try? JSONSerialization.data(withJSONObject: fields) {
                json = String(decoding: bytes, as: UTF8.self)
            }
        }
        lock.withLock { value = json }
    }

    func read() -> String { lock.withLock { value } }
}

private final class Reply: @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)
    private var value = ""
    func resolve(_ data: String) {
        value = data
        semaphore.signal()
    }
    func wait() -> String {
        semaphore.wait()
        return value
    }
}

typealias Object = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func string(_ key: String) -> String { self[key] as? String ?? "" }
    func bool(_ key: String) -> Bool { self[key] as? Bool ?? false }
    func required(_ key: String) throws -> String {
        guard let value = string(key).nilIfBlank else { throw BridgeError.invalid }
        return value
    }
    func coordinates() throws -> GeoPoint {
        guard let lat = self["lat"] as? Double, let lon = self["lon"] as? Double else { throw BridgeError.invalid }
        let point = GeoPoint(latitude: lat, longitude: lon)
        guard point.isValid else { throw BridgeError.invalid }
        return point
    }
}

enum BridgeError: Error {
    case invalid
}

/// One set of these services per Android process. Switching to demo keeps real data
/// separate. AppStore.demo() uses its own in-memory stores and offline transport.
@ParcelStoreActor
final class AndroidSession {
    static let shared = AndroidSession(progress: .shared)

    private let transport: HTTPTransport
    let progress: AndroidRefreshProgress
    private var live: AndroidStore? {
        didSet {
            oldValue?.store.onRefreshProgress = nil
            bindProgress()
        }
    }

    init(transport: HTTPTransport = AndroidHTTPS(), progress: AndroidRefreshProgress = AndroidRefreshProgress()) {
        self.transport = transport
        self.progress = progress
    }

    private var demo: AppStore? {
        didSet {
            oldValue?.onRefreshProgress = nil
            bindProgress()
        }
    }

    // A WebView handoff can span several requests. Keep the observer for the
    // session, detaching it on erase, replacement or transition to demo.
    private func bindProgress() {
        live?.store.onRefreshProgress = nil
        let store = demo ?? live?.store
        progress.update(store?.refreshProgress)
        store?.onRefreshProgress = { [progress] in progress.update($0) }
    }

    var pending: (id: String, login: PendingLogin)?
    var locker: RemoteOpenFlow?
    var demoBrightness = false

    func request(_ data: String) async -> String {
        do {
            guard let input = try JSONSerialization.jsonObject(with: Data(data.utf8)) as? Object else {
                throw BridgeError.invalid
            }
            let result = await process(input)
            let json = try JSONSerialization.data(withJSONObject: result, options: [.withoutEscapingSlashes])
            return String(decoding: json, as: UTF8.self)
        } catch {
            return #"{"error":"Invalid request","fatal":true}"#
        }
    }

    func process(_ args: Object) async -> Object {
        let op = args.string("op")
        // This read-only operation must not touch Pro, locale, notifications,
        // pending jobs, vault snapshots, or the observable UI response.
        if op == "exportForEncryption" {
            guard demo == nil, let live, let bytes = try? live.store.backupForEncryption() else { return [:] }
            return ["config": String(decoding: bytes, as: UTF8.self)]
        }
        let lang = AppLanguage.best(for: [args.string("lang")])
        L10n.use(lang)
        if op == "init" {
            do {
                let vault = try Vault(from: args.string("state"))
                live = AndroidStore(vault: vault, transport: transport)
            } catch {
                // Refuse to overwrite a file that cannot be read.
                live = nil
                return ["fatal": true, "error": StoreError.importFailed.description]
            }
            demo = nil
            clearTransient()
        }
        if op == "erase" {
            clearTransient()
            if let demo {
                demo.eraseAll()
                demo.setSearchText("")
                demoBrightness = false
            } else if live != nil {
                // Starting with a fresh vault also removes tombstones, abandoned
                // credentials and pending work retained by the previous session.
                live = AndroidStore(vault: Vault(), transport: transport)
            }
        }
        guard let live else { return ["fatal": true, "error": StoreError.importFailed.description] }
        if op == "demo" {
            clearTransient()
            demoBrightness = false
            demo = AppStore.demo(calendar: live.store.deps.calendar)
        } else if op == "exitDemo" {
            clearTransient()
            demo = nil
        }
        let store = demo ?? live.store
        store.setProAccess(args.bool("pro"))
        var output: Object = [:]
        do {
            output = try await perform(op, args: args, store: store, live: live)
        } catch let error as StoreError {
            if error == .proRequired { output["paywall"] = true }
            output["error"] = error.description
        } catch let error as ParcelShareError {
            output["error"] = error.message
        } catch is BridgeError {
            output["error"] = L("Nie udało się odczytać pliku konfiguracji")
        } catch {
            output["error"] = error.userMessage
        }

        // Re-evaluate time windows, labels and alerts even on "snapshot" (e.g. midnight).
        store.rebuild()
        if !store.isDemo {
            await store.updateRemindersAndBadge()
            output["webCapture"] = live.browser.next
            if let locker, locker.blocksDismissal || locker.phase == .notClosed {
                output["activeLockerID"] = locker.parcelID
            }
            output["state"] = try? live.vault.snapshotIfChanged()
        }
        let boost = store.isDemo ? demoBrightness : live.boostBrightness
        let snapshot = Snapshot(store: store).make(boostBrightness: boost)
        return output.merging(snapshot) { commandValue, _ in commandValue }
    }

    func clearTransient() {
        pending = nil
        locker?.leave()
        locker = nil
    }
}
