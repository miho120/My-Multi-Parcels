import Foundation
import Testing
import ParcelKit
@testable import ParcelAppCore

private actor InPostRefreshFixture: HTTPTransport {
    private(set) var queries: [String?] = []
    private var failSent = false
    private var delivered = false

    func update(failSent: Bool, delivered: Bool) {
        self.failSent = failSent
        self.delivered = delivered
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        queries.append(request.url.query)
        let sent = request.url.path.hasSuffix("/sent")
        if sent && failSent { return HTTPResponse(status: 500, url: request.url) }
        let cursor = (sent ? "sent" : "incoming") + String(queries.count)
        let parcels: String
        if sent {
            parcels = request.url.query == nil ? #"{"shipmentNumber":"202","status":"CONFIRMED"}"# : ""
        } else if delivered {
            parcels = #"{"shipmentNumber":"101","status":"DELIVERED"}"#
        } else {
            parcels = request.url.query == nil ? #"{"shipmentNumber":"101","status":"CONFIRMED"}"# : ""
        }
        let body = #"{"parcels":[\#(parcels)],"more":false,"updatedUntil":"\#(cursor)"}"#
        return HTTPResponse(status: 200, url: request.url, body: Data(body.utf8))
    }
}

private final class InterruptedSave: FileStore, @unchecked Sendable {
    let disk = MemoryFileStore()
    private let lock = NSLock()
    private var interrupted = false

    func read(_ name: String) -> Data? { disk.read(name) }
    func remove(_ name: String) { disk.remove(name) }
    func write(_ name: String, _ data: Data) throws {
        try lock.withLock {
            if name == "parcels.json" { interrupted = true }
            if interrupted { throw CocoaError(.fileWriteOutOfSpace) }
            try disk.write(name, data)
        }
    }
}

@Suite @MainActor struct IncrementalRefreshTests {
    private final class WaitingProvider: FakeProvider, SMSLoginProvider, @unchecked Sendable {
        let started = Gate()
        let finish = Gate()

        func requestCode(_ context: ProviderContext) async throws {}
        func confirmCode(_ code: String, _ context: ProviderContext) async throws {
            await context.secrets.update { $0.accessToken = "new" }
        }

        override func fetchParcels(_ context: ProviderContext) async throws -> [Parcel] {
            let parcels = try await super.fetchParcels(context)
            if calls == 1 {
                await started.open()
                await finish.wait()
                await context.secrets.update { $0.accessToken = "old" }
            }
            return parcels
        }
    }

    @Test func postLoginRefreshWaitsForOldRequestWithoutRestoringItsTokens() async throws {
        let provider = WaitingProvider(.dpd, parcels: [makeParcel(.dpd, "101", .inTransit)])
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .dpd)
        let old = Task { await store.refresh(reason: .background) }
        await provider.started.wait()
        let engine = store.deps.engine
        let login = try engine.beginLogin(carrier: .dpd, profileID: account.profileID, login: account.login,
                                          existingAccountID: account.id)
        try await engine.confirmCode("1234", login)
        try store.completeLogin(login)
        provider.set([makeParcel(.dpd, "202", .inTransit)])
        let fresh = Task { await store.refreshAccount(account.id) }
        await Task.yield()
        await provider.finish.open()
        #expect(await old.value.accountsChecked == 0)
        #expect(await fresh.value.accountsChecked == 1)
        #expect(store.parcels.map(\.id) == ["dpd:202"])
        #expect(harness.secrets.secrets(for: account.id)?.accessToken == "new")
        #expect(store.refreshProgress == nil)
    }

    @Test func historyExpansionStartsAtTheBeginningIncludingAfterRestart() async throws {
        let harness = Harness()
        var deps = harness.deps
        let http = InPostRefreshFixture()
        deps.engine.providerFor = { _ in InPostProvider() }
        deps.engine.transport = http
        var store = AppStore(deps: deps, hasPro: true)
        let account = try harness.addAccount(store, carrier: .inpost)
        harness.secrets.save(AccountSecrets(accessToken: "test", expiresAt: .distantFuture), for: account.id)
        store.updateSettings { $0.historyDays = 7 }
        await store.refresh(reason: .manual)
        store = AppStore(deps: deps, hasPro: true)
        for days in [7, 90, 90, 0] {
            store.updateSettings { $0.historyDays = days }
            harness.clock.advance(130)
            await store.refresh(reason: .background)
        }
        #expect(await http.queries == [nil, nil, "updatedAfter=incoming1", "updatedAfter=sent2", nil, nil,
                                       "updatedAfter=incoming5", "updatedAfter=sent6", nil, nil])
    }

    @Test func reloginOfAnotherAccountCannotCommitCursorsBeforeParcels() async throws {
        let failed = FakeProvider(.gls)
        failed.fail(CarrierError.needsLogin("GLS"))
        let harness = Harness(providers: [failed])
        var deps = harness.deps
        let http = InPostRefreshFixture()
        let files = InterruptedSave()
        deps.files = files
        deps.engine.providerFor = {
            if $0 == .gls { return failed }
            return InPostProvider()
        }
        deps.engine.transport = http
        let store = AppStore(deps: deps, hasPro: true)
        let account = try harness.addAccount(store, carrier: .inpost)
        try harness.addAccount(store, carrier: .gls)
        harness.secrets.save(AccountSecrets(accessToken: "test", expiresAt: .distantFuture), for: account.id)
        try files.disk.write("parcels.json", Data("[]".utf8))
        await store.refresh(reason: .manual)
        #expect(store.parcels.count == 2)
        let restored = AppStore(deps: deps, hasPro: true)
        #expect(restored.syncState(account.id).incomingCheckpoint == nil)
        #expect(restored.syncState(account.id).outgoingCheckpoint == nil)
    }

    @Test func oldLoginErrorIsIgnoredAfterSuccessfulReloginDuringRefresh() async throws {
        let provider = FakeProvider(.gls)
        provider.fail(CarrierError.needsLogin("GLS"))
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .gls)
        let login = try store.deps.engine.beginLogin(carrier: .gls, profileID: account.profileID,
                                                      login: account.login, existingAccountID: account.id)
        store.onRefreshProgress = { [weak store] progress in
            guard let store, progress?.completedCount == 1 else { return }
            #expect(progress?.reservedAccountIDs == [account.id])
            #expect((try? store.completeLogin(login)) != nil)
        }
        let result = await store.refresh(reason: .manual)
        store.onRefreshProgress = nil
        #expect(result.failures == 0)
        #expect(store.account(account.id)?.state == .active)
        #expect(store.syncState(account.id).lastError == nil)
        provider.set([makeParcel(.gls, "123", .inTransit)])
        await store.refreshAccount(account.id)
        #expect(store.parcels.count == 1)
    }

    @Test func resumeAfterRestartAndReconcileDaily() async throws {
        let harness = Harness()
        var deps = harness.deps
        let http = InPostRefreshFixture()
        deps.engine.providerFor = { _ in InPostProvider() }
        deps.engine.transport = http
        var store = AppStore(deps: deps, hasPro: true)
        let account = try harness.addAccount(store, carrier: .inpost)
        harness.secrets.save(AccountSecrets(accessToken: "test", expiresAt: .distantFuture), for: account.id)
        await store.refresh(reason: .manual)
        #expect(store.parcels.count == 2)
        #expect(await http.queries == [nil, nil])
        store = AppStore(deps: deps, hasPro: true)
        for _ in 0..<2 {
            harness.clock.advance(130)
            await store.refresh(reason: .background)
            #expect(store.syncState(account.id).parcelCount == 2)
            #expect(store.parcels.allSatisfy { $0.goneAt == nil && $0.misses.isEmpty })
        }
        #expect(await http.queries == [nil, nil, "updatedAfter=incoming1", "updatedAfter=sent2",
                                       "updatedAfter=incoming3", "updatedAfter=sent4"])
        await http.update(failSent: true, delivered: true)
        harness.clock.advance(130)
        await store.refresh(reason: .manual)
        #expect(store.tracked("inpost:101")?.parcel.status == .delivered)
        #expect(store.tracked("inpost:202")?.misses.isEmpty == true)
        await http.update(failSent: false, delivered: true)
        harness.clock.advance(130)
        await store.refresh(reason: .manual)
        let afterFailure = await http.queries
        #expect(Array(afterFailure.suffix(2)) == ["updatedAfter=incoming7", "updatedAfter=sent6"])
        harness.clock.advance(86_400)
        await store.refresh(reason: .background)
        let daily = await http.queries
        #expect(Array(daily.suffix(2)) == [nil, nil])
        await store.refreshAccount(account.id)
        let forced = await http.queries
        #expect(forced.count == 14)
        #expect(Array(forced.suffix(2)) == [nil, nil])
    }

    @Test func mixedFullAndDeltaDirectionsDoNotLoseUnchangedParcels() throws {
        let original = track(makeParcel(.inpost, "123", .inTransit), accounts: ["a"])
        var sent = track(makeParcel(.inpost, "321", .inTransit), accounts: ["a"])
        sent.parcel.direction = .outgoing
        var records = [original, sent]
        for _ in 0..<3 {
            let fetch = AccountFetch(accountID: "a", carrier: .inpost, parcels: [], incomingIsPartial: true)
            records = ParcelMerger.merge(existing: records, accounts: [fetch], now: testNow).parcels
        }
        #expect(records.first { $0.id == original.id }?.misses.isEmpty == true)
        #expect(records.first { $0.id == sent.id }?.goneAt != nil)
    }

    @Test func sentUpdateDoesNotReplaceUnchangedReceiverWithSender() throws {
        var input = makeParcel(.inpost, "123", .readyForPickup)
        input.pickupCode = "123456"
        let original = track(input, accounts: ["home", "office"])
        var sent = input
        sent.direction = .outgoing
        sent.pickupCode = "654321"
        sent.events = [TrackingEvent(title: "Update")]
        let result = ParcelMerger.merge(existing: [original], accounts: [
            AccountFetch(accountID: "home", carrier: .inpost, parcels: [], incomingIsPartial: true, sentIsPartial: true),
            AccountFetch(accountID: "office", carrier: .inpost, parcels: [sent], incomingIsPartial: true, sentIsPartial: true)
        ], now: testNow)
        let merged = try #require(result.parcels.first)
        #expect(merged.parcel.direction == .incoming)
        #expect(merged.parcel.pickupCode == "123456")
        #expect(merged.accountIDs == original.accountIDs)
    }

    @Test func observesEachAccountExactlyOnceEvenOnFailure() async throws {
        let working = FakeProvider(.dpd)
        let failed = FakeProvider(.gls)
        failed.fail(HTTPError.transport("offline"))
        let harness = Harness(providers: [working, failed])
        let store = harness.makeStore()
        let a = try harness.addAccount(store, carrier: .dpd)
        let b = try harness.addAccount(store, carrier: .gls)
        var events: [RefreshProgress] = []
        store.onRefreshProgress = { if let progress = $0 { events.append(progress) } }
        let result = await store.refresh(reason: .manual)
        #expect(result.failures == 1)
        #expect(events.first?.activeAccountIDs == Set([a.id, b.id]))
        #expect(events.map(\.completedCount) == [0, 1, 2])
        #expect(events.map(\.totalCount) == [2, 2, 2])
        #expect(events.map(\.activeAccountIDs.count) == [2, 1, 0])
        #expect(store.refreshProgress == nil)
        events.removeAll()
        await store.refresh(reason: .manual)
        #expect(events.isEmpty)
        await store.refreshAccount(a.id)
        #expect(events.first?.activeAccountIDs == [a.id])
        #expect(store.refreshProgress == nil)
    }

    @Test func concurrentWorkDoesNotHideAnOutstandingBrowserRequest() {
        var activity = RefreshActivity()
        activity.begin([.account("1"), .manual("a")])
        activity.begin([.manual("a"), .manual("web")])
        #expect(activity.progress?.totalCount == 3)
        activity.completed(.account("1"))
        #expect(activity.contains(.account("1")))
        activity.end([.manual("a"), .account("1")])
        #expect(activity.progress?.completedCount == 2)
        activity.end([.manual("web")])
        #expect(activity.progress == nil)
    }
}
