import Foundation
import Testing
import ParcelKit
@testable import ParcelAppCore

@MainActor
struct DPDSessionTests {
    /// Pierwszy numer dostaje pojedynczą odmowę, drugi działa bez przerwy.
    private actor Server: HTTPTransport {
        var blocked = true
        func send(_ request: HTTPRequest) async throws -> HTTPResponse {
            if request.url.path.hasSuffix("/token") {
                let body = String(decoding: request.body ?? Data(), as: UTF8.self)
                let first = body.contains("refresh_token=alpha")
                if first && blocked {
                    blocked = false
                    return HTTPResponse(status: 403, url: request.url, body: Data("Temporary block".utf8))
                }
                let key = first ? "alpha" : "beta"
                let response = #"{"access_token":"access-\#(key)","refresh_token":"\#(key)-new","expires_in":300}"#
                return HTTPResponse(status: 200, url: request.url, body: Data(response.utf8))
            }
            guard request.url.path.hasSuffix("/packages") else { throw HTTPError.invalidResponse }
            return HTTPResponse(status: 200, url: request.url, body: Data("[]".utf8))
        }
    }

    @Test func temporaryBlockOfOneNumberIsNotALogout() async throws {
        let harness = Harness()
        var deps = harness.deps
        deps.engine.transport = Server()
        deps.engine.providerFor = { _ in DPDProvider() }
        let store = AppStore(deps: deps, hasPro: true)
        let a = try harness.addAccount(store, carrier: .dpd)
        let b = try harness.addAccount(store, carrier: .dpd, phone: "600100201", alias: "Firma")
        for (account, key) in [(a, "alpha"), (b, "beta")] {
            harness.secrets.save(AccountSecrets(accessToken: "old", refreshToken: key,
                expiresAt: testNow.addingTimeInterval(300)), for: account.id)
        }
        harness.clock.advance(3 * 86400)
        let first = await store.refresh(reason: .background)
        #expect(first.failures == 1)
        #expect(store.account(a.id)?.state == .active)
        #expect(store.account(b.id)?.state == .active)
        #expect(harness.secrets.secrets(for: b.id)?.refreshToken == "beta-new")
        #expect(harness.secrets.secrets(for: a.id)?.refreshToken == "alpha")
        #expect(harness.poster.delivered.isEmpty)
        harness.clock.advance(180)
        // 403 uruchamia istniejące ograniczenie częstotliwości. Nie ponawiaj od razu.
        #expect(await store.refresh(reason: .background).accountsChecked == 1)
        harness.clock.advance(3600)
        let next = await store.refresh(reason: .foreground)
        #expect(next.accountsChecked == 2)
        #expect(next.failures == 0)
        #expect(harness.secrets.secrets(for: a.id)?.refreshToken == "alpha-new")
    }

    @Test func successfulExplicitCheckReenablesDPD() async throws {
        let provider = FakeProvider(.dpd)
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .dpd)
        provider.fail(CarrierError.needsLogin("DPD"))
        await store.refresh(reason: .manual)
        #expect(store.account(account.id)?.state == .needsLogin)
        #expect(await store.refreshAccount(account.id).failures == 1)
        #expect(store.account(account.id)?.state == .needsLogin)
        provider.set([])
        let check = await store.refreshAccount(account.id)
        #expect(check.failures == 0)
        #expect(check.accountsChecked == 1)
        #expect(store.account(account.id)?.state == .active)
        let restarted = harness.makeStore()
        harness.clock.advance(3600)
        #expect(await restarted.refresh(reason: .background).accountsChecked == 1)
    }

    private final class PausedProvider: FakeProvider, @unchecked Sendable {
        let entered = Gate()
        let resume = Gate()
        override func fetchParcels(_ context: ProviderContext) async throws -> [Parcel] {
            let parcels = try await super.fetchParcels(context)
            if calls == 1 {
                await entered.open()
                await resume.wait()
            }
            return parcels
        }
    }

    @Test func manualCheckDoesNotBlockAnotherDPDNumber() async throws {
        let provider = PausedProvider(.dpd)
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        let a = try harness.addAccount(store, carrier: .dpd)
        let b = try harness.addAccount(store, carrier: .dpd, phone: "600100201")
        let manual = Task { await store.refreshAccount(a.id) }
        await provider.entered.wait()
        harness.clock.advance(600)
        #expect(!store.isDue(a, reason: .background, now: harness.clock.now))
        #expect(store.isDue(b, reason: .background, now: harness.clock.now))
        #expect(await store.refreshAccount(b.id).accountsChecked == 1)
        await provider.resume.open()
        #expect(await manual.value.accountsChecked == 1)
        #expect(store.isDue(a, reason: .background, now: harness.clock.now))
        #expect(provider.calls == 2)
    }

    @Test func scheduledCheckPreventsAnOverlappingManualCheck() async throws {
        let provider = PausedProvider(.dpd)
        let harness = Harness(providers: [provider])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .dpd)
        let scheduled = Task { await store.refresh(reason: .background) }
        await provider.entered.wait()
        let duplicate = await store.refreshAccount(account.id)
        await provider.resume.open()
        #expect(duplicate.skipped)
        #expect(await scheduled.value.accountsChecked == 1)
        #expect(provider.calls == 1)
    }
}
