import SwiftUI
import StoreKit
import ParcelKit
import ParcelAppCore

enum ProLinks {
    static var privacy: URL {
        URL(string: "https://multiparcels.home-labs.pl/\(L10n.language.rawValue)/privacy.html")!
    }

    static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
}

enum ProFeature: String, CaseIterable, Identifiable {
    case numbers, integrations, places

    var id: String { rawValue }

    fileprivate var symbol: String {
        switch self {
        case .numbers: "phone.badge.plus"
        case .integrations: "shippingbox"
        case .places: "mappin.and.ellipse"
        }
    }

    fileprivate var title: String {
        switch self {
        case .numbers: L("Kilka numerów, jedna lista")
        case .integrations: L("Więcej niż 3 integracje")
        case .places: L("Do \(NotificationPlanner.maxSavedPlaces) zapisanych miejsc")
        }
    }

    fileprivate var detail: String {
        switch self {
        case .numbers: L("Śledź razem paczki prywatne i służbowe.")
        case .integrations: L("Połącz wszystkie swoje konta u przewoźników.")
        case .places: L("Ustaw przypomnienia w domu i w pracy.")
        }
    }
}

struct ProBadge: View {
    var body: some View {
        Text(verbatim: "PRO")
            .font(.caption2.weight(.heavy))
            .tracking(0.6)
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(DS.accentFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .fixedSize()
            .accessibilityLabel(Text(verbatim: "Pro"))
    }
}

/// Pierwsza sekcja ustawień. Cena i oferta próbna pojawiają się dopiero po otwarciu arkusza.
struct ProSettingsCard: View {
    @Environment(ProStore.self) private var pro
    @Environment(\.dynamicTypeSize) private var typeSize
    let action: () -> Void

    private var summary: String {
        pro.hasPro ? L("Zarządzaj subskrypcją") : L("Więcej numerów, integracji i zapisanych miejsc")
    }

    private var titleLayout: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 6))
    }

    var body: some View {
        Section {
            Button(action: action) {
                HStack(spacing: 12) {
                    if !typeSize.isAccessibilitySize {
                        AppMark(size: 44)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        titleLayout {
                            Text(verbatim: "Multi Parcels")
                                .font(DSFont.heading)
                            ProBadge()
                        }
                        Text(summary)
                            .font(DSFont.secondary)
                            .foregroundStyle(DS.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !typeSize.isAccessibilitySize {
                        Image(systemName: "chevron.right")
                            .font(DSFont.meta)
                            .foregroundStyle(DS.text2)
                            .accessibilityHidden(true)
                    }
                }
                .foregroundStyle(DS.text)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: "Multi Parcels Pro"))
            .accessibilityValue(Text(summary))
            .accessibilityInputLabels([Text(verbatim: "Multi Parcels Pro"), Text(verbatim: "Pro"), Text(summary)])
            .dsFormRow()
        }
    }
}

private extension ProPlan {
    func rate(_ amount: String) -> String {
        self == .yearly ? L("\(amount) rocznie") : L("\(amount) miesięcznie")
    }
}

/// Tylko dane potrzebne do wyświetlenia planu. Cena pobrana przez StoreKit obejmuje cały okres.
private struct PlanOffer: Identifiable {
    let id: ProPlan
    let price: Decimal
    let currency: String
    let displayPrice: String
    let hasTrial: Bool
    var promotion: Promotion?

    struct Promotion {
        let title: String
        let detail: String
        let percent: Int
    }

    var rate: String {
        id.rate(displayPrice)
    }

    var billing: String {
        hasTrial ? L("14 dni bezpłatnie, potem \(rate).") : rate
    }

    static func launch(plan: ProPlan, price: Decimal, currency: String,
                       displayPrice: String, hasTrial: Bool, storefront: String?,
                       style: Decimal.FormatStyle.Currency) -> PlanOffer {
        var row = PlanOffer(id: plan, price: price, currency: currency,
                            displayPrice: displayPrice, hasTrial: hasTrial)
        let terms = plan.launchPrice
        guard terms.applies(price: price, currency: currency, storefront: storefront, at: Date()),
              let percent = terms.percent else { return row }
        let regular = plan.rate(terms.regular.formatted(style))
        row.promotion = Promotion(title: row.rate, detail: L("Cena regularna: \(regular)"), percent: percent)
        return row
    }

    func saving(comparedTo monthly: PlanOffer?) -> String? {
        guard promotion == nil, id == .yearly, let monthly, monthly.promotion == nil, monthly.currency == currency,
              let percent = ProPricing.savingsPercent(yearly: price, monthly: monthly.price) else { return nil }
        return L("Oszczędzasz \(percent)% w porównaniu z planem miesięcznym")
    }
}

struct ProPaywall: View {
    @Environment(ProStore.self) private var pro
    @Environment(\.dismiss) private var dismiss
    @Environment(\.motionEnabled) private var motionEnabled
    @Environment(\.purchase) private var purchaseAction
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var selected: ProPlan = .yearly
    @State private var loading = true
    @State private var showsManagement = false
    @State private var status: String?
    @AccessibilityFocusState private var statusFocused: Bool
    @AccessibilityFocusState private var plansUnavailableFocused: Bool

    /// Funkcja, którą właśnie wybrano, pojawia się na początku listy korzyści.
    var feature: ProFeature? = nil

    private var benefits: [ProFeature] {
        guard let feature else { return ProFeature.allCases }
        return [feature] + ProFeature.allCases.filter { $0 != feature }
    }

    private var isScreenshot: Bool {
        #if DEBUG && targetEnvironment(simulator)
        let launch = LaunchOptions.current
        return launch.isDemo && launch.screen == "paywall"
        #else
        return false
        #endif
    }

    private var offers: [PlanOffer] {
        #if DEBUG && targetEnvironment(simulator)
        if isScreenshot {
            let style = Decimal.FormatStyle.Currency(code: "PLN", locale: Locale(identifier: "pl_PL"))
            return [ProPlan.yearly, .monthly].map { plan in
                let price = Date() < ProPricing.LaunchPrice.regularFrom
                    ? plan.launchPrice.promotional : plan.launchPrice.regular
                return PlanOffer.launch(plan: plan, price: price, currency: "PLN",
                                        displayPrice: price.formatted(style), hasTrial: true,
                                        storefront: "POL", style: style)
            }
        }
        #endif
        return [ProPlan.yearly, .monthly].compactMap { plan in
            guard let product = pro.product(for: plan) else { return nil }
            return PlanOffer.launch(plan: plan, price: product.price, currency: product.priceFormatStyle.currencyCode,
                                    displayPrice: product.displayPrice, hasTrial: pro.hasTrial(for: plan),
                                    storefront: pro.storefront, style: product.priceFormatStyle)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    heading
                    VStack(spacing: 14) {
                        ForEach(benefits) { item in
                            benefit(item)
                        }
                    }
                    if pro.hasPro && !isScreenshot {
                        management
                    } else {
                        purchaseOptions
                    }
                    policies
                }
                .frame(maxWidth: 480)
                .padding(.horizontal, typeSize.isAccessibilitySize ? 14 : 22)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .dsScreenBackground()
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Zamknij"), systemImage: "xmark") { dismiss() }
                }
            }
        }
        .foregroundStyle(DS.text)
        .tint(DS.text)
        .manageSubscriptionsSheet(isPresented: $showsManagement)
        .task {
            // Otwarte okno także musi przestać reklamować ofertę po jej zakończeniu.
            let delay = ProPricing.LaunchPrice.regularFrom.timeIntervalSinceNow
            guard delay > 0 else { return }
            do {
                try await Task.sleep(for: .seconds(delay))
                if !pro.hasPro { await load() }
            } catch {}
        }
        .task(id: pro.hasPro) {
            if !pro.hasPro || isScreenshot {
                await load()
            }
        }
    }

    private var heading: some View {
        VStack(spacing: 12) {
            HStack(spacing: 0) {
                endpoint("person.2.fill")
                route
                AppMark(size: 62)
                route
                endpoint("shippingbox.fill")
            }
            .accessibilityHidden(true)
            Text(verbatim: "Multi Parcels Pro")
                .font(.title.weight(.bold))
                .accessibilityAddTraits(.isHeader)
                .multilineTextAlignment(.center)
        }
    }

    private var route: some View {
        Path { path in
            path.move(to: CGPoint(x: 0, y: 12))
            path.addCurve(to: CGPoint(x: 68, y: 12),
                          control1: CGPoint(x: 32, y: -18), control2: CGPoint(x: 36, y: 42))
        }
        .stroke(DS.accent.opacity(0.65), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 5]))
        .frame(width: 68, height: 24)
    }

    private func endpoint(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(DS.text2)
            .frame(width: 32, height: 32)
    }

    private func benefit(_ item: ProFeature) -> some View {
        HStack(alignment: .top, spacing: 13) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: item.symbol)
                    .font(.title3)
                    .foregroundStyle(DS.accent)
                    .frame(width: 40, height: 40)
                    .background(DS.surface, in: RoundedRectangle(cornerRadius: DS.controlRadius))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(DSFont.rowTitleStrong)
                Text(item.detail).font(DSFont.secondary).foregroundStyle(DS.text2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var management: some View {
        VStack(spacing: 12) {
            Label(L("Subskrypcja jest aktywna"), systemImage: "checkmark.circle.fill")
                .font(DSFont.bodyStrong)
                .foregroundStyle(DS.text)
            Button(L("Zarządzaj subskrypcją")) { showsManagement = true }
                .buttonStyle(ProActionStyle())
        }
    }

    private var offerDeadline: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: L10n.language.localeIdentifier)
        formatter.timeZone = TimeZone(identifier: "Europe/Warsaw")
        formatter.dateStyle = .long
        return formatter.string(from: ProPricing.LaunchPrice.regularFrom.addingTimeInterval(-1))
    }

    private var purchaseOptions: some View {
        let plans = offers
        return VStack(spacing: 12) {
            if loading {
                ProgressView()
                    .accessibilityLabel(Text(verbatim: "Multi Parcels Pro"))
            } else if let choice = plans.first(where: { $0.id == selected }) ?? plans.first {
                let monthly = plans.first { $0.id == .monthly }
                if choice.promotion != nil {
                    VStack(spacing: 3) {
                        Label(L("Oferta na start"), systemImage: "tag.fill")
                            .font(DSFont.bodyStrong)
                            .foregroundStyle(DS.accent)
                            .accessibilityAddTraits(.isHeader)
                        Text(L("Do \(offerDeadline) dla nowych subskrybentów."))
                            .font(DSFont.secondary)
                            .foregroundStyle(DS.text2)
                    }
                }
                ForEach(plans) { plan in
                    planButton(plan, selected: plan.id == choice.id, saving: plan.saving(comparedTo: monthly))
                }
                VStack(spacing: 4) {
                    Text(choice.billing)
                        .font(DSFont.bodyStrong)
                    if choice.promotion != nil {
                        Text(L("Zachowasz tę cenę przy kolejnych odnowieniach."))
                            .font(DSFont.secondaryStrong)
                            .foregroundStyle(DS.accent)
                    }
                    Text(L("Subskrypcja odnawia się automatycznie. Możesz ją anulować w App Store co najmniej 24 godziny przed odnowieniem."))
                        .font(DSFont.secondary)
                        .foregroundStyle(DS.text2)
                }
                .padding(.top, 4)
                .accessibilityElement(children: .combine)
                Button(choice.hasTrial ? L("Wypróbuj za darmo przez 14 dni") : L("Subskrybuj Pro")) {
                    guard !isScreenshot else { return }
                    status = nil
                    Task {
                        let result = await pro.purchase(choice.id, displayedPrice: choice.price, currency: choice.currency,
                                                        trial: choice.hasTrial, promotion: choice.promotion != nil,
                                                        using: purchaseAction)
                        if case .changed = result { await load() }
                        handle(result)
                    }
                }
                .buttonStyle(ProActionStyle())
                .disabled(pro.isBusy)
                .opacity(pro.isBusy ? 0.55 : 1)
                // Koszt musi być dostępny również przy bezpośrednim przejściu do przycisku.
                .accessibilityValue(Text(choice.billing))
            } else {
                Text(L("Nie udało się pobrać planów z App Store."))
                    .font(DSFont.body)
                    .accessibilityFocused($plansUnavailableFocused)
                    .onAppear { plansUnavailableFocused = true }
                Button(L("Spróbuj ponownie")) { Task { await load() } }
                    .buttonStyle(ProActionStyle())
            }
            if pro.isBusy && !loading {
                ProgressView()
                    .accessibilityLabel(Text(verbatim: "App Store"))
            }
            if let status {
                Text(status)
                    .font(DSFont.bodyStrong)
                    .foregroundStyle(DS.text)
                    .accessibilityFocused($statusFocused)
                    .task(id: status) { statusFocused = true }
            }
            footerLayout {
                Button {
                    guard !isScreenshot else { return }
                    status = nil
                    Task {
                        let result = await pro.restore()
                        handle(result)
                    }
                } label: {
                    footerTitle(L("Przywróć zakupy"))
                }
                .disabled(pro.isBusy)
                Button { dismiss() } label: {
                    footerTitle(L("Zostań przy wersji bezpłatnej"))
                }
            }
            .font(DSFont.secondaryStrong)
            Text(L("Wersja bezpłatna obejmuje 1 numer telefonu, 3 integracje, 1 zapisane miejsce i przypomnienia przy punktach odbioru."))
                .font(DSFont.secondary)
                .foregroundStyle(DS.text2)
        }
        .multilineTextAlignment(.center)
        .selectionHaptics(trigger: selected)
    }

    // Podczas promocji pokazujemy tylko porównanie cen w obrębie tego samego planu.
    @ViewBuilder
    private func planPrice(_ plan: PlanOffer, saving: String?) -> some View {
        if let offer = plan.promotion {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    Text(offer.title)
                        .font(DSFont.heading)
                        .foregroundStyle(DS.text)
                    Text(offer.detail)
                        .font(DSFont.bodyStrong)
                        .foregroundStyle(DS.text2)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: "−\(offer.percent)%")
                    .font(DSFont.bodyStrong.monospacedDigit())
                    .fixedSize()
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .foregroundStyle(DS.accent)
                    .background(DS.accent.opacity(0.1), in: Capsule())
                    .accessibilityLabel(Text(L("\(offer.percent)% mniej")))
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(plan.rate).font(DSFont.heading)
                if let saving {
                    Text(saving)
                        .font(DSFont.secondaryStrong)
                        .foregroundStyle(DS.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func planButton(_ plan: PlanOffer, selected: Bool, saving: String?) -> some View {
        let shape = RoundedRectangle(cornerRadius: DS.radius, style: .continuous)
        return Button {
            withMotion(motionEnabled) {
                self.selected = plan.id
                status = nil
            }
        } label: {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? DS.accent : DS.text2)
                    .accessibilityHidden(true)
                planPrice(plan, saving: saving)
                    .multilineTextAlignment(.leading)
            }
            .padding(14)
            .background(selected ? DS.accent.opacity(0.08) : DS.surface, in: shape)
            .overlay {
                shape.strokeBorder(selected ? DS.accent : DS.lineStrong, lineWidth: selected ? 2 : 1)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(pro.isBusy)
        .accessibilityElement(children: .combine)
        .accessibilityInputLabels([Text(plan.rate), Text(plan.displayPrice)])
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var footerLayout: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 20))
    }

    private func footerTitle(_ title: String) -> some View {
        Text(title).frame(minHeight: 44).contentShape(Rectangle())
    }

    private var policies: some View {
        footerLayout {
            InAppBrowserLink(destination: ProLinks.privacy) { footerTitle(L("Polityka prywatności")) }
            InAppBrowserLink(destination: ProLinks.terms) { footerTitle(L("Warunki użytkowania")) }
        }
        .multilineTextAlignment(.center)
        .font(DSFont.secondary)
        .tint(DS.accent)
    }

    private func load() async {
        loading = true
        status = nil
        if !isScreenshot { await pro.loadProducts() }
        loading = false
    }

    private func handle(_ result: ProResult) {
        switch result {
        case .success: dismiss()
        case .cancelled: break
        case .pending: status = L("Zakup czeka na zatwierdzenie.")
        case .changed: status = L("Oferta się zmieniła. Sprawdź warunki i wybierz plan ponownie.")
        case .unavailable: status = L("Nie udało się pobrać planów z App Store.")
        case .failed: status = L("Nie udało się potwierdzić zakupu. Spróbuj ponownie.")
        case .nothingToRestore: status = L("Nie znaleziono aktywnej subskrypcji.")
        }
    }
}

/// Główny przycisk jak DSButtonStyle, ale bez obcinania dłuższych tłumaczeń i dużego tekstu.
private struct ProActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DSFont.heading)
            .foregroundStyle(DS.bg)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(DS.text, in: RoundedRectangle(cornerRadius: DS.controlRadius))
            .opacity(configuration.isPressed ? 0.72 : 1)
    }
}
