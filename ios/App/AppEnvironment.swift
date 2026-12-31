import Foundation
import ParcelKit
import ParcelAppCore

/// Parametry uruchomienia: `-demo 1 -screen detail` włącza dane demonstracyjne i otwiera wskazany ekran
/// (używane do zrzutów ekranu w CI). Tryb demonstracyjny można też włączyć w Ustawieniach („O aplikacji”) —
/// wtedy ten sam klucz jest zapisany na stałe i działa od następnego uruchomienia. Dzięki temu aplikację
/// da się obejrzeć bez konta u przewoźnika (np. podczas weryfikacji w App Store).
struct LaunchOptions {
    static let demoKey: String = "demo"
    var isDemo: Bool
    var screen: String?
    /// Język trybu demo (`-lang de`) — do zrzutów ekranu w każdym języku.
    var language: String?
    /// Orientacja trybu demo (`-orientation landscape`) — symulatora w CI nie da się obrócić z zewnątrz.
    var orientation: String?

    static var current: LaunchOptions {
        let defaults = UserDefaults.standard
        return LaunchOptions(isDemo: defaults.bool(forKey: demoKey), screen: defaults.string(forKey: "screen"),
                             language: defaults.string(forKey: "lang"), orientation: defaults.string(forKey: "orientation"))
    }
}

/// Korzeń kompozycji: jedna instancja na proces, dostępna także bez sceny (zadania w tle, akcja Skrótów).
@MainActor
final class AppEnvironment {
    static let shared = AppEnvironment()

    let pro = ProStore()
    let launch: LaunchOptions
    let store: AppStore
    let router: AppRouter
    /// Język, blokada, samouczek i paczki przychodzące z udostępnienia.
    let session: AppSession
    let poster: SystemNotificationPoster
    /// Pozycja telefonu na żądanie (zdalne otwieranie skrytki, miejsce „dom”) i stan zgody na lokalizację.
    let location: LocationService
    /// Tylko w trybie demo: przełączanie ekranów na żądanie skryptu robiącego zrzuty.
    let demoDirector: DemoDirector?
    private var cloudObserver: NSObjectProtocol?

    private init() {
        let launch = LaunchOptions.current
        let poster = SystemNotificationPoster()
        self.launch = launch
        self.poster = poster
        let location = LocationService()
        self.location = location
        // Zgoda jest znana od razu, więc pierwsze planowanie przypomnień o miejscu już ją uwzględnia.
        poster.regionsAllowed = location.canMonitorPlaces
        let router = AppRouter()
        self.router = router
        let language: AppLanguage
        if launch.isDemo {
            // Język trzeba ustawić, zanim powstaną dane demonstracyjne — ich teksty są tłumaczone przy tworzeniu.
            language = LanguageChoice.resolve(stored: launch.language, preferred: Locale.preferredLanguages)
            L10n.use(language)
            let store = AppStore.demo(failedGLS: launch.screen == "numbers-logout",
                                      multiCompartment: launch.screen == "list-multi",
                                      pocztexPickup: launch.screen == "detail-pocztex")
            self.store = store
            self.demoDirector = DemoDirector(store: store, router: router)
        } else {
            self.demoDirector = nil
            let files = JSONFileStore()
            language = LanguageChoice.resolve(stored: DeviceSettings.load(from: files).languageCode,
                                              preferred: Locale.preferredLanguages)
            L10n.use(language)
            let secrets = KeychainSecretStore(service: Bundle.main.bundleIdentifier ?? "MyMultiParcels")
            let httpLog = HTTPLogBuffer()
            // UPS, DHL i FedEx są śledzone przez strony przewoźników otwierane w przeglądarce aplikacji.
            let engine = RefreshEngine.live(transport: URLSessionTransport(), secretStore: secrets, recorder: httpLog,
                                            browser: CarrierPageBrowser(recorder: httpLog))
            let deps = AppDependencies(files: files, secrets: secrets, cloud: UbiquitousKVS(),
                                       notifications: poster, engine: engine, httpLog: httpLog,
                                       widget: AppGroupWidgetPublisher())
            self.store = AppStore(deps: deps)
        }
        let store = self.store
        SessionBackups.shared.bind(store)
        self.session = AppSession(store: store, router: router, language: language)
        demoDirector?.session = session
        pro.onAccessChange = { [weak store] active in
            guard let store else { return }
            store.setProAccess(active)
            Task { await store.updateRemindersAndBadge() }
        }
        pro.start()
        location.onAccessChange = {
            poster.regionsAllowed = location.canMonitorPlaces
            Task {
                await store.updateRemindersAndBadge()
            }
        }
    }

    /// Jednorazowy start usług zależnych od systemu: obserwacja iCloud i pierwsza synchronizacja ustawień.
    func start() {
        // Pliki przygotowane do udostępnienia zawierają kody odbioru — nie zostają po poprzednim uruchomieniu.
        ShareFiles.clean()
        guard !launch.isDemo, cloudObserver == nil else { return }
        DeviceMetrics.shared.start()
        let store = self.store
        cloudObserver = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: NSUbiquitousKeyValueStore.default,
            queue: .main
        ) { notification in
            let reason = notification.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
            Task { @MainActor in
                SessionBackups.shared.observe(reason: reason)
                store.cloudDidChange()
            }
        }
        if !store.settings.iCloudSyncEnabled {
            // Read the independent encrypted key even when configuration sync is off.
            _ = NSUbiquitousKeyValueStore.default.synchronize()
        }
        store.syncWithCloud()
        SessionBackups.shared.observe()
        BackgroundRefresh.schedule(minutes: store.settings.backgroundRefreshMinutes)
        scheduleTestFlightReminder()
        let poster = self.poster
        Task {
            // Zgoda na powiadomienia udzielona starszej wersji nie obejmowała ekranu samochodu.
            await poster.enableCarPlayIfAuthorized()
        }
    }

    /// Build z TestFlight działa 90 dni — tydzień przed końcem przypominamy o wgraniu nowego.
    private func scheduleTestFlightReminder() {
        let poster = self.poster
        let isEnabled: Bool = store.settings.testFlightReminder
        let expiry: Date? = BuildInfo.testFlightExpiry
        Task {
            var reminders: [LocalNotification] = []
            if isEnabled, let expiry {
                let reminder = LocalNotification(
                    id: "testflight.expiry",
                    kind: .info,
                    title: L("Build TestFlight wkrótce wygaśnie"),
                    body: L("Za tydzień ta wersja Multi Parcels przestanie się uruchamiać. Wgraj nowy build z Xcode."),
                    fireDate: expiry.addingTimeInterval(-7 * 24 * 3600)
                )
                reminders.append(reminder)
            }
            await poster.replacePending(withPrefix: "testflight.", by: reminders)
        }
    }

    /// Prośba o zgodę na powiadomienia — dopiero gdy jest co śledzić.
    func askForNotificationsIfNeeded() {
        guard !launch.isDemo else { return }
        guard !(store.accounts.isEmpty && store.manualParcels.isEmpty) else { return }
        let poster = self.poster
        Task {
            await poster.requestAuthorizationIfNeeded()
        }
    }
}
