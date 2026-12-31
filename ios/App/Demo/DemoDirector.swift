import Foundation
import UIKit
import ParcelKit
import ParcelAppCore

/// Tryb demo (`-demo 1`): otwiera wskazany ekran na przykładowych danych.
///
/// Ekran wybiera argument `-screen <nazwa>` albo — bez ponownego uruchamiania aplikacji — powiadomienie Darwin
/// `<bundle id>.demo.<nazwa>` (w symulatorze: `xcrun simctl spawn <urządzenie> notifyutil -p <nazwa>`).
/// Po przełączeniu nazwa ekranu trafia do pliku `Library/Caches/demo-screen.txt`, dzięki czemu skrypt CI wie,
/// kiedy może zrobić zrzut. Poza trybem demo ten kod nie jest uruchamiany.
@MainActor
final class DemoDirector {
    static var current: DemoDirector?

    private let store: AppStore
    private let router: AppRouter
    /// Blokada, samouczek i paczki z udostępnienia; ustawiane tuż po utworzeniu sesji.
    var session: AppSession?
    private var generation: Int = 0
    private var isListening: Bool = false
    private var resolvedDemoID: String?

    init(store: AppStore, router: AppRouter) {
        self.store = store
        self.router = router
    }

    /// Wywoływane raz, gdy główny widok jest już na ekranie.
    func start(initialScreen: String?, orientation: String? = nil) {
        guard !isListening else { return }
        isListening = true
        DemoDirector.current = self
        DemoScreens.registerObservers()
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-demoReduceMotion") {
            store.updateSettings { $0.reduceMotion = true }
        }
        #endif
        rotate(to: orientation)
        if let initialScreen {
            show(initialScreen)
        }
    }

    /// Zrzuty w poziomie: aplikacja sama prosi system o orientację (`-orientation landscape`).
    private func rotate(to orientation: String?) {
        let mask: UIInterfaceOrientationMask
        switch orientation {
        case "landscape": mask = .landscapeRight
        case "portrait": mask = .portrait
        default: return
        }
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        }
    }

    func show(_ screen: String) {
        generation += 1
        let ticket: Int = generation
        reset()
        Task { @MainActor in
            // Chwila na zamknięcie arkuszy i powrót do listy, zanim otworzy się następny ekran.
            try? await Task.sleep(for: .milliseconds(700))
            guard ticket == self.generation else { return }
            await self.apply(screen)
            guard ticket == self.generation else { return }
            self.writeMarker(screen)
        }
    }

    fileprivate func handle(notification name: String) {
        let prefix: String = DemoScreens.notificationPrefix
        guard name.hasPrefix(prefix) else { return }
        show(String(name.dropFirst(prefix.count)))
    }

    // MARK: Ekrany

    private func reset() {
        if let resolvedDemoID {
            store.setProblemResolved(resolvedDemoID, resolved: false)
            self.resolvedDemoID = nil
        }
        router.demoPresentation = nil
        router.demoAnchor = nil
        router.showsAddParcel = false
        router.parcelPath = []
        router.tab = .parcels
        session?.showsOnboarding = false
        session?.incomingShare = nil
        session?.showDemoLock(false)
        if store.manualParcel(sharedSample.id) != nil {
            store.removeManualParcel(sharedSample.id)
        }
        store.setSearchText("")
        store.updateListPrefs { prefs in
            prefs = ListPreferences()
        }
    }

    private func apply(_ screen: String) async {
        switch screen {
        case "list-sync":
            router.demoPresentation = screen
        case "list-scrolled", "list-sync-scrolled":
            if screen == "list-sync-scrolled" { router.demoPresentation = "list-sync" }
            router.demoAnchor = "parcelFooter"
        case "list-grouped":
            store.updateListPrefs { prefs in
                prefs.grouping = .carrier
                prefs.scope = .all
            }
        case "list-numbers":
            store.updateListPrefs { prefs in
                prefs.grouping = .profile
            }
        case "list-finished":
            store.updateListPrefs { prefs in
                prefs.scope = .finished
            }
        case "list-sent":
            store.updateListPrefs { prefs in
                prefs.direction = .outgoing
            }
        case "list-hidden":
            // Krótka lista z pokazaną ukrytą paczką — stopka „Ukryte: N — schowaj” mieści się na zrzucie.
            let hiddenIDs: Set<String> = Set(store.overrides.values.filter { $0.isHidden }.map { $0.id })
            let carrier: Carrier? = store.parcels.first { hiddenIDs.contains($0.id) }?.parcel.carrier
            store.updateListPrefs { prefs in
                prefs.scope = .onTheWay
                prefs.showHidden = true
                if let carrier {
                    prefs.carriers = [carrier]
                }
            }
        case "list-allegro":
            store.updateListPrefs { prefs in
                prefs.scope = .all
                prefs.carriers = [.allegro]
            }
        case "detail-order":
            open(store.parcels.first { $0.parcel.isOrderPlaceholder } ?? readyParcel)
        case "detail":
            open(readyParcel)
        #if DEBUG && targetEnvironment(simulator)
        case "detail-long-profile":
            guard var profile = store.profile(DemoData.businessProfileID) else { return }
            profile.alias = "Biuro obsługi klienta i przyjmowania przesyłek dla całego zespołu w Warszawie"
            try? store.updateProfile(profile)
            open(incoming.first { $0.isManual && store.manualParcel($0.id)?.profileID == profile.id })
            router.demoPresentation = "detail-wide"
        #endif
        case "detail-pickup", "detail-pocztex":
            open(readyParcel)
            router.demoAnchor = "pickup"
        case "detail-problem":
            open(incoming.first { $0.canResolveProblem })
        case "detail-resolved", "share-resolved":
            guard store.isDemo, let item = incoming.first(where: { $0.canResolveProblem }) else { return }
            resolvedDemoID = item.id
            store.setProblemResolved(item.id, resolved: true)
            open(item)
            if screen == "share-resolved" { await present("share") }
        case "detail-timeline":
            open(readyParcel)
            router.demoAnchor = "timeline"
        case "detail-transit":
            open(incoming.first { $0.parcel.status == .inTransit && $0.parcel.etaFrom != nil }
                ?? incoming.first { $0.parcel.status == .outForDelivery } ?? incoming.first { $0.parcel.status == .inTransit })
        case "detail-sent":
            store.updateListPrefs { prefs in
                prefs.direction = .outgoing
            }
            open(store.parcels.first { $0.parcel.isOutgoing && $0.parcel.status == .created }
                ?? store.parcels.first { $0.parcel.isOutgoing })
        case "detail-map":
            open(routeParcel)
            router.demoAnchor = "map"
        case "detail-actions":
            open(store.parcels.first { $0.isManual && $0.accountIDs.isEmpty } ?? readyParcel)
            router.demoAnchor = "actions"
        case "detail-wide":
            // Szeroki ekran: szczegóły na całą szerokość (lista schowana), czyli układ w dwóch kolumnach.
            open(readyParcel)
            router.demoPresentation = screen
        case "code":
            open(readyParcel)
            await present("code")
        case "numbers", "numbers-logout":
            router.tab = .numbers
        case "number-edit", "login-sms":
            router.tab = .numbers
            await present(screen)
        case "settings":
            router.tab = .settings
        case "paywall", "api-keys", "diagnostics", "widgets", "backup-passkey", "backup-recovery", "backup-restore", "backup-no-prf":
            router.tab = .settings
            await present(screen)
        case _ where screen.hasPrefix("settings-home"):
            // Ekran wyboru domu z zapisanym miejscem: pinezka i okrąg na mapie; wariant „search” — z podpowiedziami,
            // „typing” — z klawiaturą, „picked” — po wybraniu adresu z listy (z klawiaturą albo bez: „quiet”),
            // „cancelled” — po rezygnacji z wyszukiwania.
            store.updateSettings { settings in
                settings.homeReminderEnabled = true
                settings.homeRadius = 300
            }
            store.setHomePlace(SavedPlace(location: GeoPoint(latitude: 52.2180, longitude: 21.0150),
                                          label: "Polna 5, Warszawa", savedAt: Date()))
            router.tab = .settings
            // Najpierw strona przypomnień, a ekran domu dopiero gdy ona już stoi — dwa wsunięcia naraz gubią stos.
            await present("settings-places")
            await present("settings-home")
            if screen != "settings-home" {
                await present(screen)
            }
            // Chwila na wczytanie kafelków mapy (albo podpowiedzi adresów) przed zrzutem; wybór adresu trwa dłużej:
            // podpowiedzi, zamiana adresu na współrzędne i przesunięcie mapy.
            let isLong: Bool = screen.hasPrefix("settings-home-picked") || screen == "settings-home-cancelled"
            let wait: Int = isLong ? 10_500 : (screen == "settings-home-typing" ? 3500 : 1500)
            try? await Task.sleep(for: .milliseconds(wait))
        case _ where SettingsPage.demo(screen) != nil:
            if screen == "settings-carplay" {
                // Przy okazji zrzutu ustawień CarPlay: próba ekranu samochodu na atrapie (wynik czyta skrypt CI).
                CarPlaySelfCheck.run(environment: AppEnvironment.shared)
            }
            router.tab = .settings
            await present(screen)
        case _ where screen.hasPrefix("onboarding"):
            if screen == "onboarding-places" || screen == "onboarding-done" {
                // Krok przypomnień o miejscu w stanie „włączone”: oba przełączniki i wskazany dom.
                store.updateSettings { settings in
                    settings.nearPickupReminderEnabled = true
                    settings.homeReminderEnabled = true
                    settings.homeRadius = 300
                }
                store.setHomePlace(SavedPlace(location: GeoPoint(latitude: 52.2180, longitude: 21.0150),
                                              label: "Polna 5, Warszawa", savedAt: Date()))
            } else if screen == "onboarding-places-off" {
                // Ten sam krok tak, jak widzi go nowy użytkownik: nic jeszcze nie jest włączone.
                store.updateSettings { settings in
                    settings.nearPickupReminderEnabled = false
                    settings.homeReminderEnabled = false
                }
            }
            router.demoPresentation = screen
            session?.replayOnboarding()
        case "lock":
            session?.showDemoLock(true)
        case "share", "share-qr":
            open(readyParcel)
            await present(screen)
        case "share-incoming":
            session?.incomingShare = IncomingShare(id: sharedSample.id, parcel: sharedSample)
        case "list-shared":
            // Paczka od innej osoby: na liście ma etykietę z numerem nadawcy, a w zakładce „Konta” jej nie ma.
            store.importShared(sharedSample)
            store.updateListPrefs { prefs in
                prefs.grouping = .profile
            }
        case "add":
            router.showsAddParcel = true
        case "add-filled", "add-sent":
            router.demoPresentation = screen
            router.showsAddParcel = true
        case "empty":
            store.eraseAll()
        case "empty-numbers":
            store.eraseAll()
            router.tab = .numbers
        default:
            break
        }
    }

    /// Arkusz otwierany dopiero po zakończeniu przejścia do ekranu, z którego wychodzi.
    private func present(_ name: String) async {
        try? await Task.sleep(for: .milliseconds(900))
        router.demoPresentation = name
    }

    /// Paczki, które użytkownik odbiera — ekrany demo „odbiorcy” nie powinny trafiać na paczki nadane.
    private var incoming: [TrackedParcel] {
        store.parcels.filter { !$0.parcel.isOutgoing }
    }

    private var readyParcel: TrackedParcel? {
        incoming.first { $0.parcel.status == .readyForPickup } ?? incoming.first ?? store.parcels.first
    }

    /// Przykładowa paczka przysłana przez inną osobę.
    private var sharedSample: SharedParcel {
        let now = Date()
        let deadline: Date? = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0,
                                                    of: now.addingTimeInterval(24 * 3600))
        return SharedParcel(
            carrier: .inpost, number: "620000000000000000482913", name: L("Prezent dla Oli"), status: .readyForPickup,
            statusText: LS("Gotowa do odbioru"), sender: nil, pickupCode: "482913", qrCode: nil, pickupDeadline: deadline,
            pickupPoint: PickupPoint(name: "WAW123M", street: "Polna 5", postalCode: "00-001", city: "Warszawa",
                                     hint: nil, location: GeoPoint(latitude: 52.2180, longitude: 21.0150)),
            phone: "500600700", sharedAt: now)
    }

    private var routeParcel: TrackedParcel? {
        let withRoute: TrackedParcel? = incoming.first { tracked in
            (RouteBuilder.route(for: tracked.parcel)?.stops.count ?? 0) >= 3
        }
        return withRoute ?? store.parcels.first
    }

    private func open(_ tracked: TrackedParcel?) {
        if let tracked {
            router.open(parcelID: tracked.id)
        }
    }

    private func writeMarker(_ screen: String) {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        try? Data(screen.utf8).write(to: caches.appendingPathComponent("demo-screen.txt"), options: [.atomic])
    }
}

/// Nazwy ekranów demo i nasłuch powiadomień Darwin, którymi skrypt CI przełącza ekrany.
enum DemoScreens {
    static let all: [String] = [
        "list", "list-sync", "list-scrolled", "list-sync-scrolled",
        "list-sent", "list-hidden", "list-grouped", "list-numbers", "list-finished", "list-allegro",
        "detail", "detail-sent", "detail-order", "detail-timeline", "detail-transit", "detail-map", "detail-actions", "code",
        "detail-pickup", "detail-problem", "detail-resolved", "share-resolved", "numbers", "number-edit", "login-sms",
        "paywall", "settings", "settings-notifications", "settings-places", "settings-home", "settings-home-search",
        "settings-home-typing", "settings-home-picked", "settings-home-picked-quiet", "settings-home-cancelled",
        "settings-list", "settings-navigation", "settings-refresh",
        "settings-appearance", "settings-language", "settings-security", "settings-numbers", "settings-carplay",
        "backup-passkey", "backup-recovery", "backup-restore", "backup-no-prf",
        "settings-data", "settings-whats-new", "settings-about", "widgets", "api-keys", "diagnostics",
        "add", "add-filled", "add-sent",
        "share", "share-qr", "share-incoming", "list-shared", "lock",
        "onboarding", "onboarding-try", "onboarding-number", "onboarding-carriers", "onboarding-notifications",
        "onboarding-places", "onboarding-places-off", "onboarding-done",
        "empty", "empty-numbers",
    ]

    static var notificationPrefix: String {
        (Bundle.main.bundleIdentifier ?? "MyMultiParcels") + ".demo."
    }

    static func registerObservers() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let prefix: String = notificationPrefix
        for screen in all {
            let observed = (prefix + screen) as CFString
            CFNotificationCenterAddObserver(center, nil, { _, _, posted, _, _ in
                guard let posted else { return }
                let raw: String = posted.rawValue as String
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        if let director = DemoDirector.current {
                            director.handle(notification: raw)
                        }
                    }
                }
            }, observed, nil, .deliverImmediately)
        }
    }
}
