import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

@MainActor
@Suite struct ProAccessTests {
    @Test func annualSaving() {
        #expect(ProPricing.savingsPercent(yearly: 29.99, monthly: 5.99) == 58)
        #expect(ProPricing.savingsPercent(yearly: 59.99, monthly: 5) == nil)
        #expect(ProPricing.savingsPercent(yearly: 60, monthly: 5) == nil)
        #expect(ProPricing.savingsPercent(yearly: 60, monthly: 0) == nil)
    }

    @Test func promotionComparedWithRegularPriceForTheSamePeriod() {
        let year = ProPricing.LaunchPrice.yearly
        let month = ProPricing.LaunchPrice.monthly
        #expect(year.regular == 59.99 && year.promotional == 29.99)
        #expect(month.regular == 9.99 && month.promotional == 5.99)
        #expect(year.percent == 50)
        #expect(month.percent == 40)
        #expect(ProPricing.discountPercent(regular: 59.99, promotional: 30) == 49)
        #expect(ProPricing.discountPercent(regular: 59.99, promotional: 59.99) == nil)
        #expect(ProPricing.discountPercent(regular: 5.99, promotional: 9.99) == nil)
        #expect(ProPricing.discountPercent(regular: 9.99, promotional: 0) == nil)
        #expect(ProPricing.discountPercent(regular: .nan, promotional: 5.99) == nil)
    }

    @Test func launchOfferRequiresExactPolishStoreKitPriceBeforeMidnightInWarsaw() throws {
        let start = try #require(ISO8601DateFormatter().date(from: "2027-01-31T23:00:00Z"))
        #expect(ProPricing.LaunchPrice.regularFrom == start)
        let before = start.addingTimeInterval(-1)
        for plan in [ProPricing.LaunchPrice.monthly, .yearly] {
            #expect(plan.applies(price: plan.promotional, currency: "PLN", storefront: "POL", at: before))
            #expect(!plan.applies(price: plan.promotional, currency: "PLN", storefront: "POL", at: start))
            #expect(!plan.applies(price: plan.regular, currency: "PLN", storefront: "POL", at: before))
            #expect(!plan.applies(price: plan.promotional, currency: "EUR", storefront: "POL", at: before))
            #expect(!plan.applies(price: plan.promotional, currency: "PLN", storefront: "USA", at: before))
            #expect(!plan.applies(price: plan.promotional, currency: "PLN", storefront: nil, at: before))
        }
    }

    @Test func limitsAndDowngrade() async throws {
        let providers = [Carrier.inpost, .dpd, .dhl, .gls].map { FakeProvider($0) }
        let harness = Harness(providers: providers)
        let store = AppStore(deps: harness.deps)
        let first = try harness.addAccount(store, carrier: .inpost)
        #expect(!store.canAddProfile)
        #expect(throws: StoreError.proRequired) {
            try store.addProfile(phone: "512345678", alias: "B")
        }
        try harness.addAccount(store, carrier: .dpd)
        try harness.addAccount(store, carrier: .dhl)
        #expect(!store.canAddIntegration(to: first.profileID))
        #expect(throws: StoreError.proRequired) {
            try harness.addAccount(store, carrier: .gls)
        }
        let login = try store.deps.engine.beginLogin(carrier: .inpost, profileID: first.profileID,
                                                     login: first.login, existingAccountID: first.id)
        try store.completeLogin(login)
        #expect(store.accounts.count == 3)
        store.setProAccess(true)
        harness.clock.advance(60)
        let fourth = try harness.addAccount(store, carrier: .gls)
        let extra = try harness.addAccount(store, carrier: .inpost, phone: "512345678")
        store.setProAccess(false)
        #expect(store.accounts.count == 5)
        #expect(!store.canUseAccount(fourth))
        #expect(!store.canUseAccount(extra))
        await store.refresh(reason: .background)
        await store.refreshAccount(fourth.id)
        #expect(providers[0].calls == 1)
        #expect(providers[3].calls == 0)
        store.removeAccount(first.id)
        #expect(store.canUseAccount(fourth))
        store.setProAccess(true)
        #expect(store.canUseAccount(extra))
        #expect(store.canAddProfile)
    }
}
