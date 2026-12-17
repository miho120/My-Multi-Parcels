import SafariServices
import SwiftUI
import ParcelKit
import ParcelAppCore

/// Strony ustawień. Zakładka „Ustawienia” jest spisem treści — każda strona zbiera jedną sprawę.
enum SettingsPage: String, Hashable, CaseIterable {
    case notifications
    case places
    case list
    case refresh
    case appearance
    case language
    case security
    case numbers
    case widgets
    case carPlay
    case data
    case apiKeys
    case diagnostics
    case whatsNew
    case about

    var title: String {
        switch self {
        case .notifications: return L("Powiadomienia")
        case .places: return L("Przypomnienia o miejscu")
        case .list: return L("Lista paczek")
        case .refresh: return L("Sprawdzanie paczek")
        case .appearance: return L("Wygląd")
        case .language: return L("Język i kraj")
        case .security: return L("Blokada aplikacji")
        case .numbers: return L("Zakładka Konta")
        case .widgets: return L("Widżety")
        case .carPlay: return "CarPlay"
        case .data: return L("Dane i iCloud")
        case .apiKeys: return L("Śledzenie po numerze")
        case .diagnostics: return L("Dziennik synchronizacji")
        case .whatsNew: return L("Co nowego")
        case .about: return L("O aplikacji")
        }
    }

    var symbol: String {
        switch self {
        case .notifications: return "bell"
        case .places: return "location"
        case .list: return "list.bullet"
        case .refresh: return "arrow.clockwise"
        case .appearance: return "circle.lefthalf.filled"
        case .language: return "globe"
        case .security: return "lock"
        case .numbers: return "person.crop.circle"
        case .widgets: return "square.grid.2x2"
        case .carPlay: return "car"
        case .data: return "icloud"
        case .apiKeys: return "key.horizontal"
        case .diagnostics: return "stethoscope"
        case .whatsNew: return "sparkles"
        case .about: return "info.circle"
        }
    }

    /// Nazwy ekranów trybu demo (zrzuty ekranu w CI) otwierające daną stronę.
    static func demo(_ name: String?) -> SettingsPage? {
        switch name {
        case "settings-notifications": return .notifications
        case "settings-places": return .places
        case let name? where name.hasPrefix("settings-home"): return .places
        case "settings-list": return .list
        case "settings-refresh": return .refresh
        case "settings-appearance": return .appearance
        case "settings-language": return .language
        case "settings-security": return .security
        case "settings-numbers": return .numbers
        case "settings-carplay": return .carPlay
        case "settings-data": return .data
        case "settings-whats-new": return .whatsNew
        case "settings-about": return .about
        case "api-keys": return .apiKeys
        case "diagnostics": return .diagnostics
        case "widgets": return .widgets
        default: return nil
        }
    }
}

/// Zakładka „Ustawienia”: spis stron pogrupowany tematami, z krótkim stanem każdej z nich.
struct SettingsScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(AppSession.self) private var session

    @State private var showsPro = false
    @State private var showsIdeas = false
    @State private var path: [SettingsPage] = []

    /// Strona pokazywana w prawej kolumnie układu szerokiego; bez wyboru — pierwsza ze spisu.
    private var selectedPage: SettingsPage {
        path.last ?? .notifications
    }

    var body: some View {
        AdaptiveColumns { isWide in
            if isWide {
                // Szeroko: spis stron z lewej, wybrana strona z prawej (jak w Ustawieniach systemu).
                NavigationSplitView {
                    menu(isWide: true)
                        .navigationSplitViewColumnWidth(min: 300, ideal: 360, max: 440)
                } detail: {
                    NavigationStack {
                        destination(selectedPage)
                            .dsReadableWidth()
                    }
                    // Zmiana strony zaczyna prawą kolumnę od nowa — także wtedy, gdy była w niej podstrona.
                    .id(selectedPage)
                }
                .navigationSplitViewStyle(.balanced)
            } else {
                NavigationStack(path: $path) {
                    menu(isWide: false)
                        .navigationDestination(for: SettingsPage.self) { page in
                            destination(page)
                        }
                }
            }
        }
        .sheet(isPresented: $showsPro) {
            ProPaywall()
        }
        .sheet(isPresented: $showsIdeas) {
            IdeasBoard().ignoresSafeArea()
        }
        .onChange(of: router.demoPresentation, initial: true) { _, name in
            applyDemo(name)
        }
    }

    private func menu(isWide: Bool) -> some View {
        Form {
            ProSettingsCard {
                showsPro = true
            }
            group(L("Paczki"), [.notifications, .places, .list, .refresh], isWide: isWide)
            group(L("Aplikacja"), [.appearance, .language, .security, .numbers], isWide: isWide)
            group(L("Poza aplikacją"), [.widgets, .carPlay], isWide: isWide)
            group(L("Dane"), [.data, .apiKeys, .diagnostics], isWide: isWide)
            Section {
                Button {
                    showsIdeas = true
                } label: {
                    SettingsMenuLabel(title: L("Pomysły i głosowanie"), symbol: "lightbulb",
                                      summary: L("Bez logowania i podawania e-maila"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ideas-board")
                .dsFormRow()
            } header: {
                DSSectionLabel(title: "UserJot")
            } footer: {
                Text(L("Wpisy są publiczne. Pomiń dane osobowe, numery przesyłek i kody odbioru."))
            }
            Section {
                ContactMenuRow()
                    .dsFormRow()
                ReviewMenuRow()
                    .dsFormRow()
                menuRow(.whatsNew, isWide: isWide)
                menuRow(.about, isWide: isWide)
            }
        }
        .dsForm()
        .navigationTitle(L("Ustawienia"))
        .toolbarTitleDisplayMode(.inlineLarge)
    }

    private func group(_ title: String, _ pages: [SettingsPage], isWide: Bool) -> some View {
        Section {
            ForEach(pages, id: \.self) { page in
                menuRow(page, isWide: isWide)
            }
        } header: {
            DSSectionLabel(title: title)
        }
    }

    /// Wiersz spisu: w wąskim układzie wsuwa stronę na stos, w szerokim wybiera ją do prawej kolumny.
    @ViewBuilder
    private func menuRow(_ page: SettingsPage, isWide: Bool) -> some View {
        if isWide {
            let isSelected: Bool = page == selectedPage
            Button {
                path = [page]
            } label: {
                SettingsMenuRow(page: page, summary: summary(page))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .dsFormRow(isSelected: isSelected)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        } else {
            NavigationLink(value: page) {
                SettingsMenuRow(page: page, summary: summary(page))
            }
            .dsFormRow()
        }
    }

    @ViewBuilder
    private func destination(_ page: SettingsPage) -> some View {
        switch page {
        case .notifications: NotificationSettingsPage()
        case .places: PlaceSettingsPage()
        case .list: ListSettingsPage()
        case .refresh: RefreshSettingsPage()
        case .appearance: AppearanceSettingsPage()
        case .language: LanguageSettingsPage()
        case .security: SecuritySettingsPage()
        case .numbers: NumbersSettingsPage()
        case .widgets: WidgetGalleryScreen()
        case .carPlay: CarPlaySettingsPage()
        case .data: DataSettingsPage()
        case .apiKeys: APIKeysScreen()
        case .diagnostics: DiagnosticsScreen()
        case .whatsNew:
            WhatsNewScreen(releases: session.updates.history.all)
                .onAppear { session.updates.markRead() }
        case .about: AboutSettingsPage()
        }
    }

    /// Stan strony w jednej linii — żeby nie trzeba było do niej wchodzić, by sprawdzić, co jest włączone.
    private func summary(_ page: SettingsPage) -> String {
        let settings: AppSettings = store.settings
        switch page {
        case .notifications:
            return settings.notificationsEnabled ? settings.notificationLevel.title : L("Wyłączone")
        case .places:
            var parts: [String] = []
            if settings.nearPickupReminderEnabled { parts.append(L("Punkt odbioru")) }
            if settings.homeReminderEnabled {
                let active = store.savedPlaces.filter { store.canUsePlace($0.id) }
                parts.append(contentsOf: active.map(\.displayName))
            }
            return parts.isEmpty ? L("Wyłączone") : parts.joined(separator: ", ")
        case .list:
            return L("Doręczone, terminy, historia")
        case .refresh:
            return Phrases.interval(minutes: settings.foregroundRefreshMinutes)
        case .appearance:
            return settings.theme.title
        case .language:
            let name: String = session.language.nativeName
            let language = session.languageChoice == nil ? L("Systemowy (\(name))") : name
            return "\(store.device.country.name) · \(language)"
        case .security:
            guard store.device.appLockEnabled else { return L("Wyłączona") }
            return "\(session.biometry.name.capitalizedFirst) · \(store.device.lockDelay.label)"
        case .numbers:
            return L("Plakietka i liczniki paczek")
        case .widgets:
            return L("Ekran początkowy i ekran blokady")
        case .carPlay:
            return L("Paczki na ekranie samochodu")
        case .data:
            return settings.iCloudSyncEnabled ? L("Synchronizacja włączona") : L("Synchronizacja wyłączona")
        case .apiKeys:
            return L("Klucze API — opcjonalnie")
        case .diagnostics:
            return L("Konta, połączenia, ostatnie żądania")
        case .whatsNew:
            return L("Wersja") + " " + BuildInfo.marketingVersion
        case .about:
            return BuildInfo.versionText
        }
    }

    /// Tryb demo: otwiera wskazaną stronę ustawień do zrzutu ekranu.
    private func applyDemo(_ name: String?) {
        guard store.isDemo else { return }
        showsPro = name == "paywall"
        if let page = SettingsPage.demo(name) {
            // Ta sama strona zostaje nietknięta — inaczej zniknęłaby podstrona, którą właśnie otwiera tryb demo.
            if path != [page] {
                path = [page]
            }
        } else {
            path = []
        }
    }
}

/// Zaczynamy od listy pomysłów. Formularz użytkownik otwiera już na tablicy.
private struct IdeasBoard: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let path = L10n.language == .pl ? "/pl/feedback" : "/feedback"
        return SFSafariViewController(url: URL(string: "https://homelabs.userjot.com" + path)!)
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

/// Kontakt nie jest podstroną. Gdy nie ma klienta poczty, można skopiować adres.
private struct ContactMenuRow: View {
    @Environment(\.openURL) private var openURL
    @State private var showsAddress = false
    private let address = "hello@home-labs.pl"

    var body: some View {
        Button {
            guard let url = URL(string: "mailto:\(address)") else { return }
            openURL(url) { opened in
                showsAddress = !opened
            }
        } label: {
            SettingsMenuLabel(title: L("Kontakt i opinie"), symbol: "envelope", summary: address)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .alert(L("Nie udało się otworzyć poczty"), isPresented: $showsAddress) {
            Button(L("Kopiuj adres e-mail")) {
                AppClipboard.copy(address)
            }
            Button(L("Zamknij"), role: .cancel) {}
        } message: {
            Text(verbatim: address)
        }
    }
}

/// Ręczny wybór zawsze prowadzi do formularza oceny, także po automatycznej prośbie.
private struct ReviewMenuRow: View {
    @Environment(\.openURL) private var openURL
    @AppStorage("appReviewRequested") private var reviewRequested = false

    var body: some View {
        Button {
            guard let url = URL(string: "https://apps.apple.com/app/id6844902234?action=write-review") else { return }
            openURL(url) { opened in
                if opened { reviewRequested = true }
            }
        } label: {
            SettingsMenuLabel(title: L("Oceń aplikację"), symbol: "star", summary: "App Store")
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SettingsMenuRow: View {
    let page: SettingsPage
    let summary: String

    var body: some View {
        SettingsMenuLabel(title: page.title, symbol: page.symbol, summary: summary)
    }
}

/// Wiersz spisu ustawień: ikona na kafelku, tytuł i stan strony.
private struct SettingsMenuLabel: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String
    let symbol: String
    let summary: String

    var body: some View {
        HStack(spacing: 12) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: symbol)
                    .font(DSFont.body)
                    .foregroundStyle(DS.text2)
                    .frame(width: 30, height: 30)
                    .background {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(DS.fill)
                    }
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(DSFont.rowTitle)
                    .foregroundStyle(DS.text)
                Text(summary)
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text3)
                    .lineLimit(typeSize >= .xxxLarge ? nil : 1)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(summary))
        .accessibilityInputLabels([Text(title)])
    }
}

extension String {
    /// Pierwsza litera wielka — do nazw wstawianych na początek wiersza („kod urządzenia” → „Kod urządzenia”).
    var capitalizedFirst: String {
        guard let first else { return self }
        return String(first).uppercased() + dropFirst()
    }
}

extension AppStore {
    /// Wiązanie pola ustawień aplikacji z kontrolką.
    func binding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { self.settings[keyPath: keyPath] },
            set: { value in
                self.updateSettings { settings in
                    settings[keyPath: keyPath] = value
                }
            }
        )
    }

    /// Wiązanie pola ustawień tego urządzenia z kontrolką.
    func deviceBinding<Value>(_ keyPath: WritableKeyPath<DeviceSettings, Value>) -> Binding<Value> {
        Binding(
            get: { self.device[keyPath: keyPath] },
            set: { value in
                self.updateDevice { device in
                    device[keyPath: keyPath] = value
                }
            }
        )
    }
}

/// Informacje o buildzie: wersja i przybliżona data wygaśnięcia buildu TestFlight (90 dni od zbudowania).
enum BuildInfo {
    static var marketingVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    static var versionText: String {
        let info: [String: Any] = Bundle.main.infoDictionary ?? [:]
        let build: String = info["CFBundleVersion"] as? String ?? "1"
        return "\(marketingVersion) (\(build))"
    }

    /// Buildy uruchamiane z Xcode mają wbudowany profil; build z TestFlight go nie ma, a jego paragon jest
    /// „piaskownicowy”. Wersja z App Store też nie ma profilu, ale ma zwykły paragon — i nie wygasa.
    static var isTestFlight: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        guard Bundle.main.path(forResource: "embedded", ofType: "mobileprovision") == nil else { return false }
        return Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
        #endif
    }

    static var buildDate: Date? {
        guard let path = Bundle.main.executablePath else { return nil }
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        return attributes?[FileAttributeKey.modificationDate] as? Date
    }

    static var testFlightExpiry: Date? {
        guard isTestFlight, let buildDate else { return nil }
        return buildDate.addingTimeInterval(90 * 24 * 3600)
    }
}
