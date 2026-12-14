import SwiftUI
import ParcelKit
import ParcelAppCore

/// W ustawieniach widać wszystkie wydania, po aktualizacji tylko pominięte.
struct WhatsNewScreen: View {
    let releases: [AppRelease]

    var body: some View {
        Form {
            ForEach(releases) { release in
                Section {
                    ForEach(release.items.indices, id: \.self) { index in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(verbatim: "•")
                                .font(.body.bold())
                                .foregroundStyle(DS.accent)
                                .accessibilityHidden(true)
                            Text(verbatim: release.items[index])
                                .font(.body)
                                .foregroundStyle(DS.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    HStack(spacing: 8) {
                        Image(systemName: release.id == releases.first?.id ? "sparkles" : "clock")
                            .foregroundStyle(DS.accent)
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
