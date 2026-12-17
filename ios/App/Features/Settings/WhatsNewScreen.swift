import SwiftUI
import ParcelKit
import ParcelAppCore

private extension ReleaseIcon {
    var releaseSymbol: String {
        switch self {
        case .parcel: "shippingbox"
        case .scan: "barcode.viewfinder"
        case .recipient: "person.text.rectangle"
        case .courier: "phone.arrow.up.right"
        case .pickup: "checkmark.circle"
        case .reminder: "bell"
        case .sync: "arrow.triangle.2.circlepath"
        case .account: "person.crop.circle"
        case .map: "map"
        case .idea: "lightbulb"
        case .improvement: "slider.horizontal.3"
        }
    }
}

/// W ustawieniach widać wszystkie wydania, po aktualizacji tylko pominięte.
struct WhatsNewScreen: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let releases: [AppRelease]
    private static let iconSize: CGFloat = 32
    private static let columnSpacing: CGFloat = 12

    var body: some View {
        Form {
            ForEach(releases) { release in
                Section {
                    ForEach(release.items.indices, id: \.self) { index in
                        releaseRow(release, at: index)
                    }
                } header: {
                    HStack(spacing: Self.columnSpacing) {
                        Image(systemName: release.id == releases.first?.id ? "sparkles" : "clock")
                            .foregroundStyle(DS.accent)
                            .frame(minWidth: Self.iconSize)
                            .accessibilityHidden(true)
                        Text(L("Wersja") + " " + release.version)
                            .foregroundStyle(DS.text)
                    }
                    .textCase(nil)
                    .font(DSFont.heading)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                }
                .dsFormRow()
            }
        }
        .dsForm()
        .navigationTitle(L("Co nowego"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("whatsNew")
    }

    private func releaseRow(_ release: AppRelease, at index: Int) -> some View {
        let icon = release.icons.indices.contains(index) ? release.icons[index] : .improvement
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Self.columnSpacing))
        return layout {
            Image(systemName: icon.releaseSymbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(DS.accent)
                .frame(width: Self.iconSize, height: Self.iconSize)
                .background {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(DS.accent.opacity(0.11))
                }
                .accessibilityHidden(true)
            Text(verbatim: release.items[index])
                .font(.body)
                .foregroundStyle(DS.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }
}

/// Tylko nad listą. Otwarcie paczki lub udostępnienia ma pierwszeństwo także w trakcie prezentacji.
struct WhatsNewAfterUpdate: ViewModifier {
    @Environment(AppRouter.self) private var router
    @Environment(AppSession.self) private var session
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var scene = UUID()
    @State private var releases: [AppRelease] = []
    @State private var showing = false
    let isBusy: Bool

    private var interrupted: Bool {
        isBusy || router.tab != .parcels || !router.parcelPath.isEmpty || router.showsAddParcel ||
            session.showsOnboarding || session.incomingShare != nil || session.notice != nil
    }

    private var ready: Bool {
        session.updates.canPresent && phase == .active && !session.lock.isCovered &&
            !session.isAuthenticating && !interrupted
    }

    private var compact: Bool {
        typeSize < .xxLarge && releases.count == 1 && (releases.first?.items.count ?? 0) <= 3
    }

    func body(content: Content) -> some View {
        content
            .task(id: ready) {
                guard ready else { return }
                // Pozwól systemowi najpierw przekazać adres lub odpowiedź na powiadomienie.
                try? await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled, ready, let pending = session.updates.reserve(for: scene) else { return }
                releases = pending
                showing = true
            }
            .onChange(of: interrupted) { _, interrupted in
                if interrupted { showing = false }
            }
            .onChange(of: phase) { _, phase in
                // Zamknięcie okna iPada nie może zablokować udostępnień w pozostałych oknach.
                if phase == .background, showing {
                    showing = false
                    session.updates.finish(in: scene)
                }
            }
            .sheet(isPresented: $showing, onDismiss: { session.updates.finish(in: scene) }) {
                NavigationStack {
                    WhatsNewScreen(releases: releases)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button(L("Gotowe")) { showing = false }
                            }
                        }
                }
                .presentationDetents(compact ? [.medium, .large] : [.large])
                .presentationDragIndicator(.visible)
                .onAppear {
                    guard !interrupted, phase == .active, !session.lock.isCovered else {
                        showing = false
                        return
                    }
                    session.updates.markRead()
                }
            }
    }
}
