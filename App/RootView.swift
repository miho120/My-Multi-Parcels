import SwiftUI
import ParcelKit
import ParcelAppCore

/// Główny widok: trzy zakładki i wspólne zachowania (motyw, odświeżanie, tryb demo).
struct RootView: View {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    private var colorScheme: ColorScheme? {
        switch store.settings.theme {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var body: some View {
        @Bindable var router = router
        TabView(selection: $router.tab) {
            Tab("Paczki", systemImage: "shippingbox", value: AppTab.parcels) {
                ParcelListScreen()
                    .tint(DS.accent)
            }
            .badge(store.toPickupCount)
            Tab("Numery", systemImage: "person.2", value: AppTab.numbers) {
                NumbersScreen()
                    .tint(DS.accent)
            }
            .badge(store.accountsNeedingLogin.count)
            Tab("Ustawienia", systemImage: "gearshape", value: AppTab.settings) {
                SettingsScreen()
                    .tint(DS.accent)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        // Pasek zakładek jest neutralny: zaznaczona zakładka ma kolor tekstu, akcent zostaje dla treści ekranów.
        .tint(DS.text)
        .preferredColorScheme(colorScheme)
        .environment(\.motionEnabled, !(store.settings.reduceMotion || systemReduceMotion))
        .environment(\.hapticsEnabled, store.settings.hapticsEnabled)
        .task {
            AppEnvironment.shared.demoDirector?.start(initialScreen: AppEnvironment.shared.launch.screen)
        }
        .task(id: scenePhase) {
            await runForegroundLoop()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                leaveForeground()
            }
        }
        .onOpenURL { url in
            open(url)
        }
    }

    /// Odnośniki z widżetu: lista paczek albo szczegóły wskazanej paczki.
    private func open(_ url: URL) {
        guard let target = WidgetLink.target(of: url) else { return }
        if case .parcel(let id) = target, store.tracked(id) != nil {
            router.open(parcelID: id)
        } else {
            router.tab = .parcels
            router.parcelPath = []
        }
    }

    /// Odświeża przy wejściu na ekran, a potem co ustawiony odstęp, dopóki aplikacja jest aktywna.
    private func runForegroundLoop() async {
        guard scenePhase == .active, !store.isDemo else { return }
        AppEnvironment.shared.askForNotificationsIfNeeded()
        _ = await store.refresh(reason: .appOpened)
        while !Task.isCancelled {
            let minutes: Int = max(1, store.settings.foregroundRefreshMinutes)
            try? await Task.sleep(for: .seconds(minutes * 60))
            if Task.isCancelled { return }
            _ = await store.refresh(reason: .foreground)
        }
    }

    private func leaveForeground() {
        guard !store.isDemo else { return }
        BackgroundRefresh.schedule(minutes: store.settings.backgroundRefreshMinutes)
        Task {
            await store.updateRemindersAndBadge()
        }
    }
}
