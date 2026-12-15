import Foundation
import ParcelAppCore
import ParcelKit

extension AndroidSession {
    func authenticate(_ args: Object, store: AppStore) async throws -> Object {
        let op = args.string("op")
        let id = args.string("id")
        let engine = store.deps.engine
        if op == "loginCancel" {
            if pending?.id == id { pending = nil }
            return [:]
        }
        if op == "loginBegin" {
            guard let carrier = Carrier(rawValue: args.string("carrier")),
                  let profile = store.profile(args.string("profileID")) else { throw StoreError.invalidPhone }
            let existing = store.existingAccount(carrier: carrier, profileID: profile.id)
            if let requested = args.string("accountID").nilIfBlank, requested != existing?.id {
                throw BridgeError.invalid
            }
            guard existing.map(store.canUseAccount) ?? store.canAddIntegration(to: profile.id) else {
                throw StoreError.proRequired
            }
            let login = try engine.beginLogin(carrier: carrier, profileID: profile.id, login: profile.phone,
                                               existingAccountID: existing?.id,
                                               confirmedNoticeVersion: args["confirmedNoticeVersion"] as? Int)
            // Account IDs are reused for reauthentication. The old dialog must
            // never finish or cancel a newer attempt on the same account.
            let attempt = UUID().uuidString
            pending = (attempt, login)
            var request: Object = ["id": attempt]
            request["startURL"] = (login.webRequest?.startURL ?? login.cookieRequest?.startURL)?.absoluteString
            request["callbackPrefix"] = login.webRequest?.callbackPrefix
            request["cookieName"] = login.cookieRequest?.cookieName
            request["cookieDomain"] = login.cookieRequest?.cookieDomain
            if login.carrier == .allegro { request["businessURL"] = AllegroProvider.businessPage.absoluteString }
            return ["login": request]
        }

        guard pending?.id == id, let login = pending?.login, store.profile(login.profileID)?.phone == login.login else {
            throw CarrierError.needsLogin("")
        }
        var name: String?
        switch op {
        case "loginSMS":
            try await engine.requestCode(login)
            return [:]
        case "loginConfirm": try await engine.confirmCode(args.string("code"), login)
        case "loginWeb":
            guard let callback = URL(string: args.string("url")), login.webRequest?.matchesCallback(callback) == true else {
                throw CarrierError.loginRejected("")
            }
            _ = try await engine.completeWebLogin(login, callbackURL: callback)
        case "loginCookie":
            guard let identity = try await engine.completeCookieLogin(login, cookie: args.string("cookie"),
                                                                      allegroBusiness: args.bool("allegroBusiness")) else {
                return [:]
            }
            name = identity
        default: throw BridgeError.invalid
        }
        let account = try store.completeLogin(login, loginName: name)
        pending = nil
        return ["accountID": account.id]
    }

    func lockerAction(_ args: Object, store: AppStore) async throws -> Object? {
        let id = try args.required("id")
        let failure = CarrierError.unsupported(L("Nie udało się otworzyć skrytki."))
        guard !store.isDemo else { throw failure }
        let op = args.string("op")
        if op == "openLocker" || op == "reopenLocker" {
            guard args.bool("confirmed"),
                  let timestamp = args["date"] as? Double, let accuracy = args["accuracy"] as? Double,
                  let flow = store.makeRemoteOpenFlow(for: id) else { throw failure }
            let date = Date(timeIntervalSince1970: timestamp / 1000)
            guard date <= store.deps.now() else { throw failure }
            let fix = DeviceFix(location: try args.coordinates(), accuracy: accuracy, date: date)
            if op == "openLocker" {
                guard locker?.blocksDismissal != true, locker?.phase != .notClosed else { throw failure }
                locker = flow
                await flow.open(fix: fix)
            } else {
                guard let existing = locker, existing.parcelID == id, existing.canReopen,
                      existing.phase == .open || existing.phase == .notClosed,
                      existing.carrier == flow.carrier, existing.shipmentNumber == flow.shipmentNumber,
                      existing.target == flow.target else { throw failure }
                // The original flow owns the carrier session and rechecks proximity.
                await existing.reopen(fix: fix)
            }
        } else {
            guard let existing = locker, existing.parcelID == id else { throw failure }
            switch op {
            case "closeLocker": await existing.confirmClosed()
            case "lockerStatus": break
            case "leaveLocker":
                switch existing.phase {
                case .notClosed, .finished, .failed:
                    existing.leave()
                    locker = nil
                    return nil
                default: throw failure
                }
            default: throw failure
            }
        }
        guard let flow = locker else { throw failure }
        var result: Object = [:]
        result["claimFormURL"] = flow.claimFormURL?.absoluteString
        result["canReopen"] = flow.canReopen && (flow.phase == .open || flow.phase == .notClosed)
        result["position"] = flow.compartment?.positionText
        result["name"] = flow.compartment?.name
        result["message"] = flow.note
        switch flow.phase {
        case .finished: result["phase"] = "finished"
        case .open: result["phase"] = "open"
        case .checkingClosed: result["phase"] = "checkingClosed"
        case .notClosed: result["phase"] = "notClosed"
        case .failed(let reason):
            result["phase"] = "failed"
            result["message"] = reason
        default: throw failure
        }
        return result
    }
}
