import Foundation
import Testing
import ParcelKit
@testable import ParcelAppCore

@MainActor
@Suite struct CarrierConnectionTests {
    private final class RetryingGLS: FakeProvider, @unchecked Sendable {
        let retryStarted = Gate()
        let finishRetry = Gate()

        override func fetchParcels(_ context: ProviderContext) async throws -> [Parcel] {
            let result = try await super.fetchParcels(context)
            // Pierwsze pobranie się udało, drugie zwróciło 403. Trzecie kończy się już po wylogowaniu.
            if calls == 3 {
                await retryStarted.open()
                await finishRetry.wait()
                await context.secrets.update { $0.accessToken = "late" }
            }
            return result
        }
    }

    @Test func logoutOfFailingGLSWhileRetryIsInFlight() async throws {
        let parcel = makeParcel(.gls, "10000000001", .inTransit)
        let provider = RetryingGLS(.gls, parcels: [parcel])
        let harness = Harness(providers: [provider])
        let publisher = RecordingWidgetPublisher()
        var deps = harness.deps
        deps.widget = publisher
        let store = AppStore(deps: deps, hasPro: true)
        let account = try harness.addAccount(store, carrier: .gls)
        let other = try harness.addAccount(store, carrier: .gls, phone: "600100201", alias: "Firma")
        await store.refreshAccount(account.id)
        provider.fail(HTTPError.status(403, prefix: "Forbidden"))
        await store.refreshAccount(account.id)
        #expect(store.syncState(account.id).lastError?.contains("403") == true)
        #expect(store.carPlayDetail(for: parcel.id, isLocked: false) != nil)
        #expect(publisher.published.last?.parcels.count == 1)

        provider.set([parcel])
        let retry = Task { await store.refreshAccount(account.id) }
        await provider.retryStarted.wait()
        store.removeAccount(account.id)
        await provider.finishRetry.open()
        #expect(await retry.value.accountsChecked == 0)
        #expect(store.refreshProgress == nil)
        #expect(harness.secrets.secrets(for: account.id) == nil)
        #expect(harness.secrets.secrets(for: other.id)?.accessToken == "token")
        #expect(publisher.published.last?.parcels.isEmpty == true)
        #expect(publisher.published.last?.accounts.isEmpty == true)
        for current in [store, harness.makeStore()] {
            #expect(current.accounts.map(\.id) == [other.id])
            #expect(current.syncStates[account.id] == nil)
            #expect(current.parcels.isEmpty)
            #expect(current.carPlayContent().sections.isEmpty)
            #expect(current.carPlayDetail(for: parcel.id, isLocked: false) == nil)
        }
    }

    @Test func eachNewConnectionRequiresTheCurrentNoticeBeforeLogin() throws {
        for carrier in Carrier.accountCarriers {
            let terms = try #require(CarrierConnectionNotice.termsURL(for: carrier))
            #expect(terms.scheme == "https")
            #expect(terms.query == nil)
            let harness = Harness(providers: [FakeProvider(carrier)])
            let store = harness.makeStore()
            let profile = try store.addProfile(phone: "600100200", alias: "Dom")
            for version in [nil, 0, CarrierConnectionNotice.version + 1] {
                #expect(throws: CarrierError.self) {
                    try store.deps.engine.beginLogin(carrier: carrier, profileID: profile.id, login: profile.phone,
                                                     confirmedNoticeVersion: version)
                }
            }
            let pending = try store.deps.engine.beginLogin(carrier: carrier, profileID: profile.id, login: profile.phone,
                                                           confirmedNoticeVersion: CarrierConnectionNotice.version)
            #expect(throws: CarrierError.self) { try store.completeLogin(pending) }
            #expect(store.accounts.isEmpty)
            #expect(harness.secrets.keys.isEmpty)
        }
    }

    @Test func confirmationStaysWithTheLocalSessionAndIsRemovedOnDisconnect() throws {
        let harness = Harness(providers: [FakeProvider(.dpd)])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .dpd)
        let confirmation = try #require(harness.secrets.secrets(for: account.id)?.connectionConfirmation)
        #expect(confirmation.noticeVersion == CarrierConnectionNotice.version)
        #expect(confirmation.confirmedAt == testNow)
        #expect(confirmation.carrier == .dpd)
        #expect(confirmation.termsURL == CarrierConnectionNotice.termsURL(for: .dpd))
        let exported = try #require(store.exportConfig())
        #expect(!String(decoding: exported, as: UTF8.self).contains("connectionConfirmation"))
        harness.clock.advance(60)
        let login = try store.deps.engine.beginLogin(carrier: account.carrier, profileID: account.profileID,
                                                     login: account.login, existingAccountID: account.id)
        try store.completeLogin(login)
        #expect(harness.secrets.secrets(for: account.id)?.connectionConfirmation == confirmation)
        store.removeAccount(account.id)
        #expect(harness.secrets.secrets(for: account.id) == nil)
        #expect(throws: CarrierError.self) { try store.completeLogin(login) }
        #expect(store.accounts.isEmpty)
    }
}
