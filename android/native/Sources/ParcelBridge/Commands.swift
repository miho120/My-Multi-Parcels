import Foundation
import ParcelAppCore
import ParcelKit

extension AndroidSession {
    func perform(_ op: String, args: Object, store: AppStore, live: AndroidStore) async throws -> Object {
        let id = args.string("id")
        let name = args.string("name")
        var output: Object = [:]
        switch op {
        case "init", "snapshot", "demo", "exitDemo", "erase": break
        case "releaseNotes":
            let plan = ReleaseHistory.plan(currentVersion: args.string("currentVersion"),
                                           lastSeenVersion: args["lastSeenVersion"] as? String,
                                           wasOnboarded: args.bool("wasOnboarded"), platform: .android)
            func entry(_ release: AppRelease) -> Object {
                ["version": release.version, "items": release.items, "icons": release.icons.map(\.rawValue)]
            }
            output["allReleases"] = plan.all.map(entry)
            output["releaseUpdates"] = plan.updates.map(entry)
            output["versionToRemember"] = plan.versionToRemember
        case "due":
            guard let date = args["date"] as? Double else { throw BridgeError.invalid }
            output["due"] = Snapshot(store: store).due(at: date, id: id.nilIfBlank)
        case "clearLog": store.clearLog()
        case "export":
            guard let file = store.exportConfig() else { throw StoreError.importFailed }
            output["config"] = String(decoding: file, as: UTF8.self)
        case "import":
            let data = Data(args.string("config").utf8)
            try validateConfig(data, store: store)
            try store.importConfig(data)
        case "settings":
            let settings = try updating(store.settings, with: args)
            store.updateSettings { $0 = settings }
            if let boost = args["boostBrightness"] as? Bool {
                if store.isDemo { demoBrightness = boost }
                else { live.boostBrightness = boost }
            }
        case "prefs":
            let prefs = try updating(store.listPrefs, with: args)
            store.updateListPrefs { $0 = prefs }
        case "apiKeys": store.setAPIKeys(try updating(store.apiKeys, with: args))
        case "search": store.setSearchText(args.string("text"))
        case "toggleSection": store.toggleSection(id)
        case "clearFilters": store.clearFilters()
        case "savePlace": output["resultID"] = try savePlace(args, store: store)
        case "removePlace": store.removePlace(id)
        case "routePlaces":
            guard let results = args["results"] as? [Object], results.count <= 12 else { throw BridgeError.invalid }
            // A refresh, removal or change of settings can race an outstanding lookup.
            // Revalidate against the current parcel and ignore stale or unrelated answers.
            let pending = store.placesToLocate(for: id).filter(\.isCityQuery)
            let located = pending.compactMap { place -> AppStore.LocatedPlace? in
                guard let result = results.first(where: { $0.string("query") == place.query }) else { return nil }
                if result.bool("missing") {
                    return AppStore.LocatedPlace(place: place, name: nil, location: nil)
                }
                guard let location = try? result.coordinates() else { return nil }
                return AppStore.LocatedPlace(place: place, name: result.string("name"), location: location)
            }
            store.recordLocatedPlaces(located)
        case "addProfile", "editProfile": output["resultID"] = try profile(args, store: store)
        case "enableProfile": store.setProfileEnabled(id, args.bool("enabled"))
        case "deleteProfile": store.deleteProfile(id)
        case "enableAccount": store.setAccountEnabled(id, args.bool("enabled"))
        case "removeAccount": store.removeAccount(id)
        case "refreshAccount": await store.refreshAccount(id)
        case "loginBegin", "loginSMS", "loginConfirm", "loginWeb", "loginCookie", "loginCancel":
            output = try await authenticate(args, store: store)
        case "detect":
            output["candidates"] = CarrierDetector.candidates(for: args.string("number")).map(\.rawValue)
        case "addParcel":
            let number = args.string("number")
            guard let carrier = Carrier(rawValue: args.string("carrier")) ?? CarrierDetector.candidates(for: number).first,
                  Carrier.manualCarriers.contains(carrier) else { throw StoreError.invalidNumber }
            let direction = ParcelDirection(rawValue: args.string("direction")) ?? store.listPrefs.direction
            let profile = store.profile(args.string("profileID"))
            output["resultID"] = try store.addManualParcel(carrier: carrier, number: number, profileID: profile?.id,
                                                          name: name, direction: direction)
            store.updateListPrefs { $0.direction = direction }
        case "removeParcel": store.removeManualParcel(id)
        case "assign": store.assignManualParcel(id, toProfile: store.profile(args.string("profileID"))?.id)
        case "rename": store.rename(id, to: name)
        case "hide": store.setHidden(id, args.bool("hidden"))
        case "pocztexPickupSMS":
            let remove = args.bool("remove")
            let message = args["message"] as? String
            guard remove ? args["message"] == nil : (message != nil && args["remove"] == nil),
                  store.setPocztexPickupSMS(id, message: message) else {
                output["error"] = L("Wklej cały SMS z kodem odbioru tej paczki.")
                break
            }
            output["resultID"] = id
        case "orlenPickupQR":
            guard args["payload"] == nil || args["payload"] is String,
                  store.setOrlenPickupQR(id, payload: args["payload"] as? String) else {
                throw BridgeError.invalid
            }
            output["resultID"] = id
        case "pickedUp":
            guard let pickedUp = args["pickedUp"] as? Bool else { throw BridgeError.invalid }
            // A stale sheet must never hide an active locker before the door is closed.
            if let locker, locker.parcelID == id, locker.blocksDismissal || locker.phase == .notClosed { break }
            store.setPickedUp(id, pickedUp: pickedUp)
        case "problemResolved":
            guard let resolved = args["resolved"] as? Bool else { throw BridgeError.invalid }
            store.setProblemResolved(id, resolved: resolved)
        case "parcelNotifications":
            guard let mode = NotificationMode(rawValue: args.string("notifications")) else { throw BridgeError.invalid }
            store.setParcelNotifications(id, mode)
        case "seen": store.markSeen(id)
        case "seenAll": store.markAllSeen()
        case "share":
            guard var shared = store.sharedParcel(id), let detail = store.detail(for: id) else {
                throw ParcelShareError.notAShare
            }
            // Never disclose expired codes, recipient credentials for a sent
            // parcel, or a phone embedded in a carrier QR (e.g. InPost).
            let incoming = detail.direction == .incoming
            let shareableQR = detail.hasImportedPickupQR ? nil : detail.qrPayload
            let canSendCode = incoming && (detail.pickupCode != nil || (shareableQR != nil && shared.phone != nil))
            output["hasCode"] = canSendCode
            output["hasQR"] = incoming && shareableQR != nil && shared.phone != nil
            output["hasPhone"] = shared.phone != nil
            if !args.bool("includesPhone") { shared.phone = nil }
            let sendCode = canSendCode && args.bool("includesPickupCode")
            shared.pickupCode = sendCode ? detail.pickupCode : nil
            shared.qrCode = sendCode && shared.phone != nil ? shareableQR : nil
            output["link"] = ParcelShareCodec.link(for: shared)?.absoluteString
            output["file"] = String(decoding: try ParcelShareCodec.encode(shared), as: UTF8.self)
            output["fileName"] = ParcelShareCodec.fileName(for: shared)
            output["text"] = ParcelShareCodec.text(for: shared, now: store.deps.now(), calendar: store.deps.calendar)
        case "importParcel", "previewParcel":
            let text = args.string("text")
            let now = store.deps.now()
            let parcel: SharedParcel
            if let link = ParcelShareCodec.link(in: text) {
                parcel = try ParcelShareCodec.decode(link: link, now: now)
            } else {
                parcel = try ParcelShareCodec.decode(Data(text.utf8), now: now)
            }
            if op == "previewParcel" {
                var preview: Object = ["carrier": parcel.carrier.rawValue, "number": parcel.number]
                preview["name"] = parcel.name
                preview["phone"] = parcel.phone
                output["preview"] = preview
            } else {
                output["resultID"] = store.importShared(parcel).parcelID
            }
        case "refresh":
            let reason = RefreshReason(rawValue: args.string("reason")) ?? .manual
            if reason == .background || reason == .shortcut || store.isDemo {
                await store.refresh(reason: reason)
            } else {
                await live.browser.run {
                    await store.refresh(reason: reason)
                    await store.waitForCarrierSites()
                }
            }
        case "refreshParcel":
            if !store.isDemo {
                await live.browser.run { await store.refreshManualParcel(id) }
            }
        case "webResult":
            if !store.isDemo { await live.browser.respond(args) }
        case "openLocker", "closeLocker", "reopenLocker", "lockerStatus", "leaveLocker":
            output["locker"] = try await lockerAction(args, store: store)
        default: throw BridgeError.invalid
        }
        return output
    }

    /// The Codable types used by the iOS app are also the source of truth for
    /// allowed fields. In particular a command cannot change its own entitlement.
    private func updating<T: Codable>(_ value: T, with args: Object) throws -> T {
        var object = try fields(value)
        for (key, item) in args where object[key] != nil { object[key] = item }
        let bytes = try JSONSerialization.data(withJSONObject: object)
        return try JSONDecoder().decode(T.self, from: bytes)
    }

    private func savePlace(_ args: Object, store: AppStore) throws -> String {
        let id = args.string("id").nilIfBlank ?? UUID().uuidString
        let existing = store.savedPlaces.contains { $0.id == id }
        if !(existing ? store.canUsePlace(id) : store.canAddPlace) {
            if !store.hasPro { throw StoreError.proRequired }
            throw BridgeError.invalid
        }
        let place = SavedPlace(location: try args.coordinates(), label: args.string("label"),
                               savedAt: store.deps.now(), id: id, name: try args.required("name"),
                               radius: args["radius"] as? Int ?? 200)
        guard store.savePlace(place) else { throw CarrierError.unsupported(L("To miejsce jest już na liście.")) }
        return id
    }

    private func profile(_ args: Object, store: AppStore) throws -> String {
        let alias = args["alias"] as? String
        let color = args.string("colorHex").nilIfBlank
        let mode = NotificationMode(rawValue: args.string("notifications"))
        if args.string("op") == "addProfile" {
            let item = try store.addProfile(phone: args.string("phone"), alias: alias ?? "", colorHex: color)
            if let mode { store.setProfileNotifications(item.id, mode) }
            return item.id
        }
        guard var item = store.profile(args.string("id")) else { throw StoreError.invalidPhone }
        if let phone = args["phone"] as? String { item.phone = phone }
        if let alias { item.alias = alias }
        if let color { item.colorHex = color }
        if let mode { item.notifications = mode }
        try store.updateProfile(item)
        return item.id
    }
}

/// Configuration import is distinct from restoring an authenticated vault.
/// Reject duplicate list identities and attempts to reuse a session with a
/// different carrier before passing the file to the shared merge algorithm.
@ParcelStoreActor
private func validateConfig(_ data: Data, store: AppStore) throws {
    struct Backup: Decodable {
        let version: Int
        let config: SyncedConfig
    }
    guard let backup = try? AppJSON.decode(Backup.self, from: data), backup.version == 1 else {
        throw StoreError.importFailed
    }
    let config = backup.config
    func unique<T: Identifiable>(_ items: [T]) -> Bool where T.ID == String {
        Set(items.map(\.id)).count == items.count && items.allSatisfy { !$0.id.isEmpty }
    }
    let settings = config.settings.value
    guard unique(config.profiles.items), unique(config.accounts.items), unique(config.manual.items),
          unique(config.overrides.items),
          config.profiles.items.allSatisfy({ (0...Int.max / 2).contains($0.sortIndex) }),
          config.manual.items.allSatisfy({ $0.id == Parcel.makeID(carrier: $0.carrier, number: $0.number) }),
          (1...1440).contains(settings.foregroundRefreshMinutes),
          (0...1440).contains(settings.backgroundRefreshMinutes),
          (1...24).contains(settings.pickupReminderHours),
          (100...2000).contains(settings.nearPickupRadius) else { throw StoreError.importFailed }
    for account in config.accounts.items {
        if let existing = store.account(account.id), existing.carrier != account.carrier {
            throw StoreError.importFailed
        }
    }
}
