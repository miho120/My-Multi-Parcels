import Foundation
import ParcelKit
import ParcelAppCore

/// Parametry uruchomienia: `-demo 1 -screen detail` włącza dane demonstracyjne i otwiera wskazany ekran
/// (używane do zrzutów ekranu w CI).
struct LaunchOptions {
    var isDemo: Bool
    var screen: String?

    static var current: LaunchOptions {
        let defaults = UserDefaults.standard
        return LaunchOptions(isDemo: defaults.bool(forKey: "demo"), screen: defaults.string(forKey: "screen"))
    }
}

/// Korzeń kompozycji: jedna instancja na proces, dostępna także bez sceny (zadania w tle, akcja Skrótów).
@MainActor
final class AppEnvironment {
    static let shared = AppEnvironment()

    let launch: LaunchOptions
    let store: AppStore
    let router: AppRouter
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
        if launch.isDemo {
            let store = AppStore.demo()
            self.store = store
            self.demoDirector = DemoDirector(store: store, router: router)
        } else {
            self.demoDirector = nil
            let secrets = KeychainSecretStore(service: Bundle.main.bundleIdentifier ?? "MyMultiParcels")
            let httpLog = HTTPLogBuffer()
            // UPS, DHL i FedEx są śledzone przez strony przewoźników otwierane w przeglądarce aplikacji.
            let engine = RefreshEngine.live(transport: URLSessionTransport(), secretStore: secrets, recorder: httpLog,
                                            browser: CarrierPageBrowser(recorder: httpLog))
            let deps = AppDependencies(files: JSONFileStore(), secrets: secrets, cloud: UbiquitousKVS(),
                                       notifications: poster, engine: engine, httpLog: httpLog,
                                       widget: AppGroupWidgetPublisher())
            self.store = AppStore(deps: deps)
        }
        let store = self.store
        location.onAccessChange = {
            poster.regionsAllowed = location.canMonitorPlaces
            Task {
                await store.updateRemindersAndBadge()
            }
        }
    }

    /// Jednorazowy start usług zależnych od systemu: obserwacja iCloud i pierwsza synchronizacja ustawień.
    func start() {
        guard !launch.isDemo, cloudObserver == nil else { return }
        let store = self.store
        cloudObserver = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: NSUbiquitousKeyValueStore.default,
            queue: .main
        ) { _ in
            Task { @MainActor in
                store.cloudDidChange()
            }
        }
        store.syncWithCloud()
        BackgroundRefresh.schedule(minutes: store.settings.backgroundRefreshMinutes)
        scheduleTestFlightReminder()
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
                    title: "Build TestFlight wkrótce wygaśnie",
                    body: "Za tydzień ta wersja Multi Parcels przestanie się uruchamiać. Wgraj nowy build z Xcode.",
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
