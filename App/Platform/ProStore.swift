import Foundation
import Observation
import ParcelAppCore
import StoreKit
import SwiftUI

/// Obie subskrypcje są na tym samym poziomie w jednej grupie w App Store Connect.
/// Zmiana okresu rozliczeniowego nie daje drugiej próby.
enum ProPlan: String, CaseIterable, Identifiable {
    case monthly
    case yearly

    var launchPrice: ProPricing.LaunchPrice {
        self == .yearly ? .yearly : .monthly
    }

    var id: String { "com.miho120.MyMultiParcels.pro.\(rawValue)" }

    /// Pod ceną pokazujemy konkretny okres, więc nie sprzedajemy błędnie skonfigurowanego planu.
    func matches(_ product: Product) -> Bool {
        guard product.id == id, product.type == .autoRenewable,
              let period = product.subscription?.subscriptionPeriod, period.value == 1 else { return false }
        return period.unit == (self == .monthly ? .month : .year)
    }
}

enum ProResult {
    case success, cancelled, pending, unavailable, changed, failed, nothingToRestore
}

@MainActor
@Observable
final class ProStore {
    private(set) var activePlan: ProPlan?
    private(set) var isBusy = false
    var hasPro: Bool { activePlan != nil }

    private(set) var storefront: String?
    private var products: [ProPlan: Product] = [:]
    private var trials: Set<ProPlan> = []
    @ObservationIgnored var onAccessChange: ((Bool) -> Void)?
    @ObservationIgnored private var lastAccess: Bool?
    @ObservationIgnored private var updates: Task<Void, Never>?
    @ObservationIgnored private var statuses: Task<Void, Never>?
    @ObservationIgnored private var accessRead: Task<Void, Never>?

    deinit {
        updates?.cancel()
        statuses?.cancel()
    }

    /// Start przy uruchomieniu procesu, także w tle. Katalog i ceny pobieramy dopiero na ekranie Pro.
    func start() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await result in StoreKit.Transaction.updates {
                guard let self else { return }
                _ = await self.process(result)
            }
        }
        // Zmiana stanu bez nowej transakcji, np. koniec okresu prolongaty.
        statuses = Task { [weak self] in
            for await _ in Product.SubscriptionInfo.Status.updates {
                guard let self else { return }
                await self.refreshAccess()
            }
        }
        Task { await refreshAccess() }
    }

    /// StoreKit uwzględnia tu również okres prolongaty i działa offline. Nie ma osobnej flagi
    /// Pro w ustawieniach ani w kopii iCloud. Każdy odczyt czeka na poprzedni, by starszy wynik
    /// z chwili otwarcia aplikacji nie nadpisał nowszego, np. po zaakceptowaniu zakupu.
    func refreshAccess() async {
        let previous = accessRead
        let read = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            var plan: ProPlan?
            for await case .verified(let transaction) in StoreKit.Transaction.currentEntitlements {
                guard let match = ProPlan.allCases.first(where: { $0.id == transaction.productID }),
                      transaction.productType == .autoRenewable, transaction.revocationDate == nil,
                      !transaction.isUpgraded else { continue }
                plan = match
                break
            }
            activePlan = plan
            if hasPro { trials.removeAll() }
            if lastAccess != hasPro {
                lastAccess = hasPro
                onAccessChange?(hasPro)
            }
        }
        accessRead = read
        await read.value
    }

    func product(for plan: ProPlan) -> Product? { products[plan] }

    func hasTrial(for plan: ProPlan) -> Bool { !hasPro && trials.contains(plan) }

    func loadProducts() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        await refreshAccess()
        let catalog = (try? await Product.products(for: ProPlan.allCases.map(\.id))) ?? []
        var available: [ProPlan: Product] = [:]
        var eligible: Set<ProPlan> = []
        for plan in ProPlan.allCases {
            guard let product = catalog.first(where: plan.matches) else { continue }
            available[plan] = product
            if await offersTrial(product) { eligible.insert(plan) }
        }
        storefront = await Storefront.current?.countryCode
        products = available
        trials = eligible
    }

    private func offersTrial(_ product: Product) async -> Bool {
        guard !hasPro, let subscription = product.subscription,
              let offer = subscription.introductoryOffer, offer.paymentMode == .freeTrial else { return false }
        let length = offer.period.value * offer.periodCount
        guard (offer.period.unit == .week && length == 2) ||
              (offer.period.unit == .day && length == 14) else { return false }
        return await subscription.isEligibleForIntroOffer
    }

    func purchase(_ plan: ProPlan, displayedPrice: Decimal, currency: String,
                  trial: Bool, promotion: Bool, using purchase: PurchaseAction) async -> ProResult {
        guard !isBusy, !hasPro else { return .unavailable }
        isBusy = true
        defer { isBusy = false }
        // Stary ekran nie może rozpocząć zakupu po innej cenie, np. po północy lub zmianie konta Apple.
        guard let fresh = try? await Product.products(for: [plan.id]),
              let product = fresh.first(where: plan.matches) else { return .unavailable }
        guard product.price == displayedPrice, product.priceFormatStyle.currencyCode == currency,
              await Storefront.current?.countryCode == storefront else { return .changed }
        if trial, !(await offersTrial(product)) { return .changed }
        if promotion, !plan.launchPrice.applies(price: product.price, currency: currency,
                                                storefront: storefront, at: Date()) { return .changed }
        guard !hasPro else { return .success }
        do {
            switch try await purchase(product) {
            case .success(let verification):
                return await process(verification)
            case .pending:
                return .pending
            case .userCancelled:
                return .cancelled
            @unknown default:
                return .failed
            }
        } catch StoreKitError.userCancelled {
            return .cancelled
        } catch {
            return .failed
        }
    }

    /// Tylko na wyraźne żądanie użytkownika, bo synchronizacja może poprosić o logowanie do Apple.
    func restore() async -> ProResult {
        guard !isBusy else { return .unavailable }
        isBusy = true
        defer { isBusy = false }
        do {
            try await StoreKit.AppStore.sync()
            await refreshAccess()
            return hasPro ? .success : .nothingToRestore
        } catch StoreKitError.userCancelled {
            return .cancelled
        } catch {
            return .failed
        }
    }

    private func process(_ result: VerificationResult<StoreKit.Transaction>) async -> ProResult {
        guard case .verified(let transaction) = result,
              ProPlan.allCases.contains(where: { $0.id == transaction.productID }) else { return .failed }
        await refreshAccess()
        await transaction.finish()
        return hasPro ? .success : .failed
    }
}
