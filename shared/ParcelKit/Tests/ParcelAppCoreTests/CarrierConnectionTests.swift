import Foundation
import Testing
import ParcelKit
@testable import ParcelAppCore

@MainActor
@Suite struct CarrierConnectionTests {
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
