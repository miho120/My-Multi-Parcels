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
            Tab("Paczki", systemImage: "shippingbox.fill", value: AppTab.parcels) {
                ParcelListScreen()
            }
            .badge(store.snapshot.toPickupCount)
            Tab("Numery", systemImage: "person.2.fill", value: AppTab.numbers) {
                NumbersScreen()
            }
            .badge(store.accountsNeedingLogin.count)
            Tab("Ustawienia", systemImage: "gearshape.fill", value: AppTab.settings) {
                SettingsScreen()
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .preferredColorScheme(colorScheme)
        .environment(\.motionEnabled, !(store.settings.reduceMotion || systemReduceMotion))
        .environment(\.hapticsEnabled, store.settings.hapticsEnabled)
        .task {
            applyLaunchScreen()
        }
        .task(id: scenePhase) {
            await runForegroundLoop()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                leaveForeground()
            }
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

    /// Tryb demo: `-screen <nazwa>` otwiera od razu wskazany ekran (zrzuty ekranu w CI).
    private func applyLaunchScreen() {
        guard let screen = AppEnvironment.shared.launch.screen else { return }
        switch screen {
        case "list-grouped":
            store.updateListPrefs { prefs in
                prefs.grouping = .carrier
                prefs.scope = .all
            }
        case "detail":
            let target = store.parcels.first { $0.parcel.status == .readyForPickup } ?? store.parcels.first
            if let target {
                router.open(parcelID: target.id)
            }
        case "detail-map":
            let target = store.parcels.first { tracked in
                (RouteBuilder.route(for: tracked.parcel)?.stops.count ?? 0) >= 3
            }
            if let target {
                router.open(parcelID: target.id)
            }
        case "numbers":
            router.tab = .numbers
        case "settings":
            router.tab = .settings
        case "add":
            router.showsAddParcel = true
        default:
            break
        }
    }
}
