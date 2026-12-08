import SwiftUI
import ParcelKit
import ParcelAppCore

/// Szczegóły paczki: nagłówek w barwach przewoźnika, odbiór, mapa, historia, dane i akcje.
struct ParcelDetailScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.motionEnabled) private var motionEnabled

    let parcelID: String

    @State private var showsRename: Bool = false
    @State private var showsRemoveConfirmation: Bool = false
    @State private var celebration: Int = 0
    @State private var isRefreshing: Bool = false

    var body: some View {
        content
            .navigationBarTitleDisplayMode(.inline)
            .background {
                Theme.screenBackground.ignoresSafeArea()
            }
            .onAppear {
                handleAppear()
            }
    }

    @ViewBuilder
    private var content: some View {
        if let detail = store.detail(for: parcelID) {
            loaded(detail)
        } else {
            ContentUnavailableView("Paczka niedostępna", systemImage: "shippingbox",
                                   description: Text("Ta paczka została usunięta z listy."))
        }
    }

    private func loaded(_ detail: ParcelDetailModel) -> some View {
        let skin: CarrierSkin = detail.carrier.skin
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    DetailHeader(detail: detail)
                        .overlay {
                            ConfettiBurst(trigger: celebration)
                        }
                    if detail.needsCarrierSite {
                        carrierSiteNote(detail)
                    }
                    if detail.pickupCode != nil || detail.pickupPoint != nil {
                        PickupCard(detail: detail)
                            .id("pickup")
                    }
                    if let route = detail.route, store.settings.showMap {
                        ParcelMapCard(route: route, tint: skin.accent)
                            .id("map")
                    }
                    if !detail.timeline.isEmpty {
                        EventTimelineCard(entries: detail.timeline, tint: skin.accent)
                            .id("timeline")
                    }
                    if !detail.facts.isEmpty {
                        FactsCard(facts: detail.facts)
                            .id("facts")
                    }
                    actionsCard(detail)
                        .id("actions")
                }
                .padding(.horizontal, Theme.screenPadding)
                .padding(.bottom, 24)
            }
            .task(id: router.demoAnchor) {
                await scrollToDemoAnchor(proxy)
            }
        }
        .refreshable {
            await refresh(detail)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                detailMenu(detail)
            }
        }
        .sheet(isPresented: $showsRename) {
            RenameSheet(parcelID: detail.id, currentName: detail.hasCustomName ? detail.title : "", suggestion: detail.title)
        }
        .confirmationDialog("Usunąć paczkę z listy?", isPresented: $showsRemoveConfirmation, titleVisibility: .visible) {
            Button("Usuń paczkę", role: .destructive) {
                store.removeManualParcel(detail.id)
                dismiss()
            }
            Button("Anuluj", role: .cancel) {}
        }
        .successHaptics(trigger: celebration)
    }

    /// Tryb demo: przewija do wskazanej sekcji, żeby zrzut ekranu pokazał także dolną część ekranu.
    private func scrollToDemoAnchor(_ proxy: ScrollViewProxy) async {
        guard store.isDemo, let anchor = router.demoAnchor else { return }
        try? await Task.sleep(for: .milliseconds(600))
        if Task.isCancelled { return }
        proxy.scrollTo(anchor, anchor: .top)
    }

    private func handleAppear() {
        let tracked: TrackedParcel? = store.tracked(parcelID)
        let wasUnread: Bool = tracked?.isUnread ?? false
        let delivered: Bool = tracked?.parcel.status == .delivered
        store.markSeen(parcelID)
        if delivered && wasUnread && motionEnabled {
            celebration += 1
        }
    }

    private func refresh(_ detail: ParcelDetailModel) async {
        if detail.isManual {
            _ = await store.refreshManualParcel(detail.id)
        } else {
            _ = await store.refresh(reason: .manual)
        }
    }

    // MARK: Fragmenty

    private func carrierSiteNote(_ detail: ParcelDetailModel) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "safari")
                .font(.title3)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                Text("Bez automatycznego śledzenia")
                    .font(.subheadline.weight(.semibold))
                Text("Dla tej paczki nie ma dostępnego źródła statusu. Sprawdzisz ją na stronie przewoźnika.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let url = detail.trackingURL {
                    Link(destination: url) {
                        Label("Otwórz stronę przewoźnika", systemImage: "arrow.up.right.square")
                            .font(.subheadline.weight(.semibold))
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.cardPadding)
        .cardBackground()
    }

    private func actionsCard(_ detail: ParcelDetailModel) -> some View {
        VStack(spacing: 0) {
            ActionRow(title: "Zmień nazwę", symbol: "pencil") {
                showsRename = true
            }
            Divider().padding(.leading, 48)
            notificationRow(detail)
            Divider().padding(.leading, 48)
            ActionRow(title: detail.isHidden ? "Pokaż na liście" : "Ukryj paczkę", symbol: detail.isHidden ? "eye" : "eye.slash") {
                withMotion(motionEnabled) {
                    store.setHidden(detail.id, !detail.isHidden)
                }
            }
            if let url = detail.trackingURL {
                Divider().padding(.leading, 48)
                Link(destination: url) {
                    ActionRowLabel(title: "Śledzenie na stronie przewoźnika", symbol: "safari")
                }
            }
            if detail.isManual && !store.profiles.isEmpty {
                Divider().padding(.leading, 48)
                profileRow(detail)
            }
            if detail.isManual {
                Divider().padding(.leading, 48)
                ActionRow(title: "Usuń paczkę", symbol: "trash", isDestructive: true) {
                    showsRemoveConfirmation = true
                }
            }
        }
        .cardBackground()
    }

    private func notificationRow(_ detail: ParcelDetailModel) -> some View {
        HStack(spacing: 12) {
            Image(systemName: detail.notificationsEffective ? "bell.badge" : "bell.slash")
                .font(.body.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 24)
                .contentTransition(.symbolEffect(.replace))
            Text("Powiadomienia")
            Spacer()
            Picker("Powiadomienia", selection: notificationBinding(detail)) {
                Text("Jak dla numeru").tag(NotificationMode.inherit)
                Text("Włączone").tag(NotificationMode.on)
                Text("Wyłączone").tag(NotificationMode.off)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
        }
        .padding(.horizontal, Theme.cardPadding)
        .padding(.vertical, 6)
    }

    /// Paczkę dodaną ręcznie można przypisać do jednego z numerów (etykieta i powiadomienia tego numeru).
    private func profileRow(_ detail: ParcelDetailModel) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "phone")
                .font(.body.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 24)
            Text("Numer telefonu")
            Spacer()
            Picker("Numer telefonu", selection: profileBinding(detail)) {
                Text("Bez przypisania").tag("")
                ForEach(store.profiles) { profile in
                    Text(profile.displayName).tag(profile.id)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
        }
        .padding(.horizontal, Theme.cardPadding)
        .padding(.vertical, 6)
    }

    private func profileBinding(_ detail: ParcelDetailModel) -> Binding<String> {
        Binding(
            get: { store.manualParcel(detail.id)?.profileID ?? "" },
            set: { value in
                store.assignManualParcel(detail.id, toProfile: value.isEmpty ? nil : value)
            }
        )
    }

    private func notificationBinding(_ detail: ParcelDetailModel) -> Binding<NotificationMode> {
        Binding(
            get: { detail.notifications },
            set: { value in
                store.setParcelNotifications(detail.id, value)
            }
        )
    }

    private func detailMenu(_ detail: ParcelDetailModel) -> some View {
        Menu {
            Button {
                showsRename = true
            } label: {
                Label("Zmień nazwę", systemImage: "pencil")
            }
            Button {
                withMotion(motionEnabled) {
                    store.setHidden(detail.id, !detail.isHidden)
                }
            } label: {
                Label(detail.isHidden ? "Pokaż na liście" : "Ukryj paczkę", systemImage: detail.isHidden ? "eye" : "eye.slash")
            }
            if let number = store.tracked(detail.id)?.parcel.trackingNumber {
                ShareLink(item: number) {
                    Label("Udostępnij numer", systemImage: "square.and.arrow.up")
                }
            }
            if let url = detail.trackingURL {
                Link(destination: url) {
                    Label("Strona przewoźnika", systemImage: "safari")
                }
            }
        } label: {
            Label("Więcej", systemImage: "ellipsis")
        }
    }
}

/// Wiersz akcji w karcie.
struct ActionRow: View {
    let title: String
    let symbol: String
    var isDestructive: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ActionRowLabel(title: title, symbol: symbol, isDestructive: isDestructive)
        }
        .buttonStyle(.plain)
    }
}

struct ActionRowLabel: View {
    let title: String
    let symbol: String
    var isDestructive: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(isDestructive ? Color.red : Color.accentColor)
                .frame(width: 24)
            Text(title)
                .foregroundStyle(isDestructive ? Color.red : Color.primary)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.bold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, Theme.cardPadding)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }
}

/// Dane przesyłki: numer, nadawca, rozmiar… Dotknięcie kopiuje wartość.
struct FactsCard: View {
    let facts: [DetailFact]
    @State private var copiedID: String?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(facts.enumerated()), id: \.element.id) { index, fact in
                if index > 0 {
                    Divider().padding(.leading, 48)
                }
                factRow(fact)
            }
        }
        .cardBackground()
        .selectionHaptics(trigger: copiedID)
    }

    private func factRow(_ fact: DetailFact) -> some View {
        Button {
            guard fact.isCopyable else { return }
            UIPasteboard.general.string = fact.value
            copiedID = fact.id
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                if copiedID == fact.id {
                    copiedID = nil
                }
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: fact.symbol)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(fact.label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(fact.value)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                if fact.isCopyable {
                    Image(systemName: copiedID == fact.id ? "checkmark" : "doc.on.doc")
                        .font(.footnote)
                        .foregroundStyle(copiedID == fact.id ? Color.green : Color.secondary)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .padding(.horizontal, Theme.cardPadding)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Krótka animacja „konfetti” po doręczeniu paczki.
struct ConfettiBurst: View {
    let trigger: Int
    @State private var progress: CGFloat = 0
    @State private var isVisible: Bool = false

    private static let colors: [Color] = [.green, .yellow, .orange, .pink, .blue, .purple]

    var body: some View {
        ZStack {
            if isVisible {
                ForEach(0..<22, id: \.self) { index in
                    piece(index)
                }
            }
        }
        .allowsHitTesting(false)
        .onChange(of: trigger) { _, _ in
            fire()
        }
    }

    private func piece(_ index: Int) -> some View {
        let angle: Double = Double(index) / 22.0 * 2.0 * Double.pi
        let distance: CGFloat = CGFloat(70 + (index * 37) % 90)
        let color: Color = Self.colors[index % Self.colors.count]
        return RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(color)
            .frame(width: 7, height: 12)
            .rotationEffect(.degrees(Double(index * 47) + Double(progress) * 260))
            .offset(x: CGFloat(cos(angle)) * distance * progress,
                    y: CGFloat(sin(angle)) * distance * progress + 60 * progress * progress)
            .opacity(Double(1 - progress))
    }

    private func fire() {
        progress = 0
        isVisible = true
        withAnimation(.easeOut(duration: 1.4)) {
            progress = 1
        }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            isVisible = false
        }
    }
}
