import SwiftUI
import ParcelKit
import ParcelAppCore

/// Główny widok: trzy zakładki i wspólne zachowania (motyw, język, blokada, odświeżanie, tryb demo).
struct RootView: View {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(AppSession.self) private var session
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var typeSize

    private var reduceMotion: Bool { systemReduceMotion || store.settings.reduceMotion }

    private var colorScheme: ColorScheme? {
        switch store.settings.theme {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var body: some View {
        @Bindable var session = session
        ZStack {
            tabs
                // Zmiana języka przebudowuje wszystkie ekrany — teksty powstają przy rysowaniu widoku.
                .id(session.language)
                .accessibilityHidden(session.lock.isCovered)
            if session.lock.isCovered {
                // Zasłona w samym widoku działa od pierwszej klatki; osobne okno (LockWindow) przykrywa też arkusze.
                LockScreen()
                    .zIndex(1)
            }
        }
        // Chrom jest neutralny: zakładki i przyciski pasków mają kolor tekstu. Akcent niesie znaczenie
        // (status „w drodze”, nieprzeczytana zmiana, włączony przełącznik), więc nie rozdajemy go ikonom.
        .tint(DS.text)
        .preferredColorScheme(colorScheme)
        .environment(\.locale, Locale(identifier: session.language.localeIdentifier))
        .task {
            AppEnvironment.shared.demoDirector?.start(initialScreen: AppEnvironment.shared.launch.screen,
                                                      orientation: AppEnvironment.shared.launch.orientation)
        }
        .task(id: scenePhase) {
            await runForegroundLoop()
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            sceneChanged(phase)
        }
        .onOpenURL { url in
            open(url)
        }
        .background {
            #if DEBUG && targetEnvironment(simulator)
            if store.isDemo { BackupSheetSample() }
            #endif
            BackupRestoreOffer(ready: !session.showsOnboarding && session.incomingShare == nil &&
                               session.updates.presentingScene == nil && session.notice == nil)
        }
        .fullScreenCover(isPresented: $session.showsOnboarding) {
            OnboardingScreen()
                .environment(store)
                .environment(router)
                .environment(session)
                .environment(AppEnvironment.shared.location)
                .preferredColorScheme(colorScheme)
                .tint(DS.text)
        }
        .sheet(item: incomingShareBinding) { share in
            IncomingShareSheet(share: share)
                .environment(store)
                .environment(session)
                .preferredColorScheme(colorScheme)
                .tint(DS.text)
        }
        .alert("Multi Parcels", isPresented: noticeBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(session.notice ?? "")
        }
        // Ustawienia obejmują też samouczek i otwierane nad zakładkami arkusze.
        .environment(\.motionEnabled, !reduceMotion)
        .environment(\.hapticsEnabled, store.settings.hapticsEnabled)
        .transaction { transaction in
            if reduceMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }

    private var tabs: some View {
        @Bindable var router = router
        return TabView(selection: $router.tab) {
            Tab(L("Paczki"), systemImage: "shippingbox", value: AppTab.parcels) {
                ParcelListScreen()
            }
            .badge(store.toPickupCount)
            Tab(L("Konta"), systemImage: "person.crop.circle", value: AppTab.numbers) {
                NumbersScreen()
            }
            .badge(store.numbersBadgeCount)
            Tab(L("Ustawienia"), systemImage: "gearshape", value: AppTab.settings) {
                SettingsScreen()
            }
        }
        .tabBarMinimizeBehavior(reduceMotion || voiceOver || typeSize.isAccessibilitySize ? .never : .onScrollDown)
    }

    /// Nowy link zamyka arkusz nowości. Z następnym arkuszem czekamy na koniec animacji.
    private var incomingShareBinding: Binding<IncomingShare?> {
        Binding(
            get: { session.updates.presentingScene == nil ? session.incomingShare : nil },
            set: { session.incomingShare = $0 }
        )
    }

    private var noticeBinding: Binding<Bool> {
        Binding(
            get: { session.updates.presentingScene == nil && session.notice != nil },
            set: { shown in
                if !shown {
                    session.notice = nil
                }
            }
        )
    }

    /// Odnośniki: udostępniona paczka (plik albo `mymultiparcels://share`) oraz widżet (lista albo szczegóły paczki).
    private func open(_ url: URL) {
        if session.open(url) { return }
        guard let target = WidgetLink.target(of: url) else { return }
        if case .parcel(let id) = target, store.tracked(id) != nil {
            router.open(parcelID: id)
        } else {
            router.tab = .parcels
            router.parcelPath = []
        }
    }

    private func sceneChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            session.sceneBecameActive()
        case .inactive:
            session.sceneBecameInactive()
        case .background:
            session.sceneEnteredBackground()
            leaveForeground()
        @unknown default:
            break
        }
    }

    /// Odświeża przy wejściu na ekran, a potem co ustawiony odstęp, dopóki aplikacja jest aktywna.
    private func runForegroundLoop() async {
        guard scenePhase == .active, !store.isDemo else { return }
        // W samouczku o zgodę na powiadomienia pyta jego własny ekran.
        if !session.showsOnboarding {
            AppEnvironment.shared.askForNotificationsIfNeeded()
        }
        await AppEnvironment.shared.pro.refreshAccess()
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
