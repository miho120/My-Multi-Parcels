import SwiftUI
import UserNotifications
import UniformTypeIdentifiers
import ParcelKit
import ParcelAppCore

// Strony ustawień otwierane ze spisu w `SettingsScreen`. Każda to jeden formularz z krótkim objaśnieniem.

// MARK: - Powiadomienia

struct NotificationSettingsPage: View {
    @Environment(AppStore.self) private var store
    @Environment(\.openURL) private var openURL

    @State private var authorization: UNAuthorizationStatus = .notDetermined
    @State private var message: String?
    @State private var testSent: Bool = false

    var body: some View {
        Form {
            Section {
                if authorization == .denied {
                    Button {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                            openURL(url)
                        }
                    } label: {
                        Label(L("Powiadomienia są wyłączone w systemie — otwórz Ustawienia"), systemImage: "bell.slash")
                            .labelStyle(DSRowLabelStyle(tone: .warning))
                    }
                } else if authorization == .notDetermined {
                    Button {
                        Task {
                            await requestAuthorization()
                        }
                    } label: {
                        Label(L("Zezwól na powiadomienia"), systemImage: "bell.badge")
                    }
                }
                Toggle(L("Powiadomienia o paczkach"), isOn: store.binding(\.notificationsEnabled))
                if store.settings.notificationsEnabled {
                    Picker(L("Powiadamiaj o"), selection: store.binding(\.notificationLevel)) {
                        ForEach(NotificationLevel.allCases, id: \.self) { level in
                            Text(level.title).tag(level)
                        }
                    }
                    .tint(DS.text2)
                    Toggle(L("Nowa paczka na koncie"), isOn: store.binding(\.notifyNewParcel))
                    Toggle(L("Paczki wysłane"), isOn: store.binding(\.notifySentParcels))
                }
            } header: {
                DSSectionLabel(title: L("Zmiany statusu"))
            } footer: {
                Text(L("Ustawienia ogólne. Każdy numer (zakładka Konta) i każdą paczkę (szczegóły paczki) możesz ustawić osobno. „Paczki wysłane” to zmiany statusu przesyłek, które nadajesz Ty."))
            }
            .dsFormRow()

            if store.settings.notificationsEnabled {
                Section {
                    Toggle(L("Kod odbioru w treści powiadomienia"), isOn: store.binding(\.showPickupCodeInNotification))
                    Toggle(L("Przypomnienie o terminie odbioru"), isOn: store.binding(\.pickupReminderEnabled))
                    if store.settings.pickupReminderEnabled {
                        Picker(L("Przypomnij przed terminem"), selection: store.binding(\.pickupReminderHours)) {
                            ForEach(AppSettings.pickupReminderOptions, id: \.self) { hours in
                                Text(Phrases.hours(hours)).tag(hours)
                            }
                        }
                        .tint(DS.text2)
                    }
                } header: {
                    DSSectionLabel(title: L("Odbiór"))
                }
                .dsFormRow()
            }

            Section {
                Toggle(L("Plakietka z liczbą paczek do odbioru"), isOn: store.binding(\.badgeEnabled))
                Button {
                    Task {
                        await sendTest()
                    }
                } label: {
                    Label(L("Wyślij testowe powiadomienie"), systemImage: "paperplane")
                }
            } header: {
                DSSectionLabel(title: L("Ikona i test"))
            }
            .dsFormRow()
        }
        .dsForm()
        .navigationTitle(SettingsPage.notifications.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadAuthorization()
        }
        .settingsMessage($message)
        .successHaptics(trigger: testSent)
    }

    private func loadAuthorization() async {
        authorization = await AppEnvironment.shared.poster.authorizationStatus()
    }

    private func requestAuthorization() async {
        _ = await AppEnvironment.shared.poster.requestAuthorization()
        await loadAuthorization()
    }

    private func sendTest() async {
        if authorization == .notDetermined {
            await requestAuthorization()
        }
        guard authorization != .denied else {
            message = L("Powiadomienia są wyłączone w ustawieniach systemu.")
            return
        }
        await AppEnvironment.shared.poster.sendTest()
        testSent.toggle()
    }
}

// MARK: - Przypomnienia o miejscu

struct PlaceSettingsPage: View {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(LocationService.self) private var location
    @Environment(\.openURL) private var openURL

    /// Otwiera ekran domu bez dotykania wiersza (tryb demo — zrzuty ekranu w CI).
    @State private var showsHome: Bool = false

    private var remindersOn: Bool {
        store.settings.nearPickupReminderEnabled || store.settings.homeReminderEnabled
    }

    var body: some View {
        Form {
            if remindersOn {
                Section {
                    locationAccessRow
                    if !store.settings.notificationsEnabled {
                        Label(L("Powiadomienia o paczkach są wyłączone — przypomnienia dotyczą tylko numerów i paczek z włączonymi powiadomieniami"), systemImage: "bell.slash")
                            .labelStyle(DSRowLabelStyle(tone: .warning))
                    }
                    locationLevelRows
                } header: {
                    DSSectionLabel(title: L("Dostęp do lokalizacji"))
                }
                .dsFormRow()
            }

            Section {
                Toggle(L("W pobliżu punktu odbioru"), isOn: placeBinding(\.nearPickupReminderEnabled))
                if store.settings.nearPickupReminderEnabled {
                    Picker(L("Odległość od punktu"), selection: store.binding(\.nearPickupRadius)) {
                        ForEach(AppSettings.nearPickupRadiusOptions, id: \.self) { meters in
                            Text(Phrases.distance(Double(meters))).tag(meters)
                        }
                    }
                    .tint(DS.text2)
                }
            } header: {
                DSSectionLabel(title: L("Punkt odbioru"))
            } footer: {
                Text(L("Przypomnienie, gdy znajdziesz się w pobliżu punktu, w którym czeka paczka. Położenie punktu podają InPost, DHL, DPD i Allegro. Przy jeździe samochodem wybierz większą odległość, bo system zauważa wjazd w okolicę z opóźnieniem."))
            }
            .dsFormRow()

            Section {
                Toggle(L("Po powrocie do domu"), isOn: placeBinding(\.homeReminderEnabled))
                if store.settings.homeReminderEnabled {
                    NavigationLink {
                        HomePlaceScreen()
                    } label: {
                        LabeledContent(L("Dom")) {
                            HStack(spacing: 4) {
                                Text(homeText)
                                    .lineLimit(1)
                                if store.homePlace != nil {
                                    // Promień ustawia się na mapie razem z pinezką; tu widać tylko, jaki jest.
                                    Text("· " + Phrases.distance(Double(store.settings.homeRadius)))
                                        .fixedSize()
                                }
                            }
                            .foregroundStyle(store.homePlace == nil ? DS.amberText : DS.text2)
                        }
                    }
                }
            } header: {
                DSSectionLabel(title: L("Dom"))
            } footer: {
                Text(L("Przypomnienie o czekających paczkach, gdy wrócisz do domu. Okolic pilnuje system — aplikacja nie śledzi Twojej pozycji i nie musi być otwarta; wystarcza zgoda na dokładną lokalizację „Podczas używania aplikacji”, a „Zawsze” możesz nadać, jeśli wolisz. Po odbiorze paczki przypomnienie znika przy najbliższym sprawdzeniu paczek. Adres domu zostaje wyłącznie na tym urządzeniu."))
            }
            .dsFormRow()
        }
        .dsForm()
        .navigationTitle(SettingsPage.places.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showsHome) {
            HomePlaceScreen()
        }
        .onChange(of: router.demoPresentation, initial: true) { _, name in
            if store.isDemo, let name, name.hasPrefix("settings-home") {
                showsHome = true
            }
        }
    }

    @ViewBuilder
    private var locationAccessRow: some View {
        switch location.access {
        case .allowed:
            if !location.isPrecise {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                } label: {
                    Label(L("Włączona jest tylko przybliżona lokalizacja, a przypomnienia wymagają dokładnej — otwórz Ustawienia"), systemImage: "scope")
                        .labelStyle(DSRowLabelStyle(tone: .warning))
                }
            }
        case .undetermined:
            Button {
                location.requestAccessIfNeeded()
            } label: {
                Label(L("Zezwól na dostęp do lokalizacji"), systemImage: "location")
            }
        case .denied:
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            } label: {
                Label(L("Lokalizacja jest wyłączona dla aplikacji — otwórz Ustawienia"), systemImage: "location.slash")
                    .labelStyle(DSRowLabelStyle(tone: .warning))
            }
        case .restricted:
            Label(L("Lokalizacja jest zablokowana przez ograniczenia tego urządzenia"), systemImage: "location.slash")
                .labelStyle(DSRowLabelStyle(tone: .warning))
        }
    }

    /// Poziom zgody na lokalizację i przycisk rozszerzenia jej do „Zawsze”.
    @ViewBuilder
    private var locationLevelRows: some View {
        if location.access == .allowed {
            LabeledContent(L("Dostęp do lokalizacji")) {
                Text(location.isAlways ? L("Zawsze") : L("Podczas używania aplikacji"))
                    .foregroundStyle(DS.text2)
            }
            if !location.isAlways {
                Button {
                    // System pyta o „Zawsze” tylko raz — potem zostaje zmiana w Ustawieniach.
                    if !location.requestAlwaysAccess(), let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                } label: {
                    Label(L("Zezwalaj zawsze"), systemImage: "location.fill")
                }
            }
        }
    }

    private var homeText: String {
        guard let home = store.homePlace else { return L("Nie ustawiono") }
        return home.label ?? L("Zapisana pozycja")
    }

    /// Przełącznik przypomnienia o miejscu: przy włączeniu od razu prosi o zgodę na lokalizację.
    private func placeBinding(_ keyPath: WritableKeyPath<AppSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { store.settings[keyPath: keyPath] },
            set: { value in
                store.updateSettings { settings in
                    settings[keyPath: keyPath] = value
                }
                if value {
                    location.requestAccessIfNeeded()
                }
            }
        )
    }
}

// MARK: - Lista paczek

struct ListSettingsPage: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        Form {
            Section {
                Picker(L("Doręczone wśród aktywnych"), selection: store.binding(\.keepDeliveredMinutes)) {
                    ForEach(AppSettings.keepDeliveredOptions, id: \.self) { minutes in
                        Text(keepText(minutes)).tag(minutes)
                    }
                }
                .tint(DS.text2)
                Toggle(L("Ukrywaj martwe etykiety"), isOn: store.binding(\.hideDeadLabels))
                Picker(L("Historia paczek"), selection: store.binding(\.historyDays)) {
                    ForEach(AppSettings.historyOptions, id: \.self) { days in
                        Text(Phrases.days(days)).tag(days)
                    }
                }
                .tint(DS.text2)
            } header: {
                DSSectionLabel(title: L("Co jest na liście"))
            } footer: {
                Text(L("Doręczone paczki zostają wśród aktywnych przez wybrany czas, potem trafiają do zakończonych. Martwa etykieta to przesyłka utworzona przez sprzedawcę, która od tygodnia nie ruszyła z miejsca."))
            }
            .dsFormRow()

            Section {
                Toggle(L("Szacuj termin dostawy"), isOn: store.binding(\.showEstimates))
                Toggle(L("Etykieta z terminem dostawy"), isOn: store.binding(\.showETALabel))
            } header: {
                DSSectionLabel(title: L("Termin dostawy"))
            } footer: {
                Text(L("Szacowany termin (oznaczony „szac.”) aplikacja wylicza sama, gdy przewoźnik go nie podaje. Etykieta z terminem dostawy stoi po prawej stronie wiersza: wypełniona, gdy termin podał przewoźnik, z samym obrysem, gdy to szacunek. Po jej wyłączeniu termin wraca do linii statusu."))
            }
            .dsFormRow()

            Section {
                Toggle(L("Mapa trasy w szczegółach"), isOn: store.binding(\.showMap))
                Picker(L("Aplikacja do nawigacji"), selection: store.binding(\.navigationApp)) {
                    ForEach(navigationOptions, id: \.self) { value in
                        Text(NavigationChoice.title(forSetting: value)).tag(value)
                    }
                }
            } header: {
                DSSectionLabel(title: L("Szczegóły paczki"))
            } footer: {
                Text(L("Trasa na mapie powstaje z miejscowości w historii przesyłki. Miejscowości spoza Polski aplikacja wyszukuje w Mapach Apple. Przycisk „Nawiguj” otwiera trasę do punktu odbioru w wybranej aplikacji. Do wyboru są te, które masz na tym urządzeniu."))
            }
            .dsFormRow()
        }
        .dsForm()
        .navigationTitle(SettingsPage.list.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// „Pytaj za każdym razem” i aplikacje do nawigacji zainstalowane na tym urządzeniu.
    private var navigationOptions: [String] {
        NavigationChoice.settingOptions(preferred: store.settings.navigationApp, installed: InstalledNavigationApps.current())
    }

    private func keepText(_ minutes: Int) -> String {
        if minutes < 0 { return L("Zawsze") }
        if minutes == 0 { return L("Nie") }
        return Phrases.duration(minutes: minutes)
    }
}

// MARK: - Sprawdzanie paczek

struct RefreshSettingsPage: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        Form {
            Section {
                Picker(L("Gdy aplikacja jest otwarta"), selection: store.binding(\.foregroundRefreshMinutes)) {
                    ForEach(AppSettings.foregroundRefreshOptions, id: \.self) { minutes in
                        Text(Phrases.interval(minutes: minutes)).tag(minutes)
                    }
                }
                .tint(DS.text2)
                Picker(L("W tle"), selection: store.binding(\.backgroundRefreshMinutes)) {
                    ForEach(AppSettings.backgroundRefreshOptions, id: \.self) { minutes in
                        Text(Phrases.interval(minutes: minutes)).tag(minutes)
                    }
                }
                .tint(DS.text2)
            } header: {
                DSSectionLabel(title: L("Jak często"))
            } footer: {
                Text(L("Odstęp w tle to prośba do systemu: iOS sam decyduje, kiedy obudzi aplikację — zwykle kilka razy dziennie, a po wymuszonym zamknięciu aplikacji wcale. Częstsze sprawdzanie zapewni automatyzacja w aplikacji Skróty z akcją „Odśwież paczki”."))
            }
            .dsFormRow()

            Section {
                Button {
                    let appStore = store
                    Task {
                        _ = await appStore.refresh(reason: .manual)
                    }
                } label: {
                    HStack {
                        Label(L("Sprawdź teraz"), systemImage: "arrow.clockwise")
                        Spacer()
                        if store.isRefreshing {
                            ProgressView()
                        }
                    }
                }
                .disabled(store.isRefreshing)
            }
            .dsFormRow()
        }
        .dsForm()
        .navigationTitle(SettingsPage.refresh.title)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: store.settings.backgroundRefreshMinutes) { _, minutes in
            BackgroundRefresh.schedule(minutes: minutes)
        }
    }
}

// MARK: - Wygląd

struct AppearanceSettingsPage: View {
    @Environment(AppStore.self) private var store
    @State private var showsLogos: Bool = BrandMarks.isEnabled

    var body: some View {
        Form {
            Section {
                Picker(L("Motyw"), selection: store.binding(\.theme)) {
                    ForEach(ThemeMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                DSSectionLabel(title: L("Motyw"))
            }
            .dsFormRow()

            Section {
                Toggle(L("Ogranicz animacje"), isOn: store.binding(\.reduceMotion))
                Toggle(L("Haptyka"), isOn: store.binding(\.hapticsEnabled))
            } header: {
                DSSectionLabel(title: L("Ruch i dotyk"))
            }
            .dsFormRow()

            Section {
                Toggle(L("Logo przewoźników"), isOn: $showsLogos)
            } header: {
                DSSectionLabel(title: L("Przewoźnicy"))
            } footer: {
                Text(L("Po wyłączeniu zamiast logo przewoźnika zobaczysz kafelek z jego skrótem. Zmiana jest widoczna po ponownym otwarciu ekranu."))
            }
            .dsFormRow()
        }
        .dsForm()
        .navigationTitle(SettingsPage.appearance.title)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: showsLogos) { _, enabled in
            BrandMarks.isEnabled = enabled
            // Widżet rysuje te same znaki — przerysuje się przy najbliższej zmianie danych.
            store.rebuild()
        }
    }
}

// MARK: - Zakładka Konta

struct NumbersSettingsPage: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        Form {
            Section {
                Toggle(L("Plakietka na zakładce Konta"), isOn: store.binding(\.numbersTabBadge))
                Toggle(L("Licz ukryte paczki"), isOn: store.binding(\.countHiddenInNumbers))
            } footer: {
                Text(L("Plakietka na dolnym pasku pokazuje, ile kont wymaga ponownego logowania. Liczniki paczek przy kontach pomijają paczki ukryte — schowane przez Ciebie i martwe etykiety — dopóki nie włączysz ich liczenia."))
            }
            .dsFormRow()
        }
        .dsForm()
        .navigationTitle(SettingsPage.numbers.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Dane i iCloud

struct DataSettingsPage: View {
    @Environment(AppStore.self) private var store

    @State private var exportURL: URL?
    @State private var showsImporter: Bool = false
    @State private var showsEraseConfirmation: Bool = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                Toggle(L("Synchronizuj konfigurację przez iCloud"), isOn: store.binding(\.iCloudSyncEnabled))
                Button {
                    store.syncWithCloud()
                    message = L("Zsynchronizowano z iCloud.")
                } label: {
                    Label(L("Synchronizuj teraz"), systemImage: "arrow.triangle.2.circlepath.icloud")
                }
                .disabled(!store.settings.iCloudSyncEnabled)
            } header: {
                DSSectionLabel(title: "iCloud")
            } footer: {
                Text(L("iCloud przechowuje numery, aliasy, ustawienia, listę kont i paczki dodane ręcznie. Tokeny logowania nigdy nie opuszczają pęku kluczy tego urządzenia — na nowym telefonie zalogujesz się do przewoźników ponownie."))
            }
            .dsFormRow()

            Section {
                Button {
                    prepareExport()
                } label: {
                    Label(L("Eksportuj konfigurację do pliku"), systemImage: "square.and.arrow.up")
                }
                if let exportURL {
                    ShareLink(item: exportURL) {
                        Label(L("Udostępnij plik konfiguracji"), systemImage: "doc.badge.arrow.up")
                    }
                }
                Button {
                    showsImporter = true
                } label: {
                    Label(L("Importuj konfigurację z pliku"), systemImage: "square.and.arrow.down")
                }
            } header: {
                DSSectionLabel(title: L("Kopia w pliku"))
            }
            .dsFormRow()

            Section {
                Button(role: .destructive) {
                    showsEraseConfirmation = true
                } label: {
                    Label(L("Usuń wszystkie dane"), systemImage: "trash")
                        .labelStyle(DSRowLabelStyle(tone: .destructive))
                }
            }
            .dsFormRow()
        }
        .dsForm()
        .navigationTitle(SettingsPage.data.title)
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: [UTType.json]) { result in
            importConfig(result)
        }
        .confirmationDialog(L("Usunąć wszystkie dane aplikacji?"), isPresented: $showsEraseConfirmation, titleVisibility: .visible) {
            Button(L("Usuń numery, konta i paczki"), role: .destructive) {
                store.eraseAll()
                LoginWebData.removeAll()
            }
            Button(L("Anuluj"), role: .cancel) {}
        } message: {
            Text(L("Zostaniesz wylogowany ze wszystkich przewoźników. Tej operacji nie da się cofnąć."))
        }
        .settingsMessage($message)
    }

    private func prepareExport() {
        guard let data = store.exportConfig() else {
            message = L("Nie udało się przygotować pliku.")
            return
        }
        let url: URL = FileManager.default.temporaryDirectory.appendingPathComponent("MultiParcels-konfiguracja.json")
        do {
            try data.write(to: url, options: [.atomic])
            exportURL = url
        } catch {
            message = L("Nie udało się zapisać pliku: \(error.localizedDescription)")
        }
    }

    private func importConfig(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let scoped: Bool = url.startAccessingSecurityScopedResource()
            defer {
                if scoped {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            do {
                let data: Data = try Data(contentsOf: url)
                try store.importConfig(data)
                message = L("Zaimportowano konfigurację. Zaloguj się ponownie do przewoźników w zakładce Konta.")
            } catch {
                message = L("Ten plik nie zawiera konfiguracji Multi Parcels.")
            }
        case .failure(let error):
            message = error.localizedDescription
        }
    }
}

// MARK: - O aplikacji

struct AboutSettingsPage: View {
    @Environment(AppStore.self) private var store
    @Environment(AppSession.self) private var session
    /// Zapisany wybór trybu demonstracyjnego; działa od następnego uruchomienia aplikacji.
    @State private var demoMode: Bool = UserDefaults.standard.bool(forKey: LaunchOptions.demoKey)

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    AppMark(size: 52)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Multi Parcels")
                            .font(DSFont.heading)
                            .foregroundStyle(DS.text)
                        Text(L("Wszystkie paczki z wielu numerów w jednym miejscu"))
                            .font(DSFont.secondary)
                            .foregroundStyle(DS.text3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 4)
                LabeledContent(L("Wersja"), value: BuildInfo.versionText)
                Link(L("Polityka prywatności"), destination: ProLinks.privacy)
                Link(L("Warunki użytkowania"), destination: ProLinks.terms)
                if let expiry = BuildInfo.testFlightExpiry {
                    LabeledContent(L("Build TestFlight ważny do"), value: DayFormatter().fullDate(expiry))
                    Toggle(L("Przypomnij przed wygaśnięciem buildu"), isOn: store.binding(\.testFlightReminder))
                }
                if store.isDemo {
                    Label(L("Tryb demo — przykładowe dane, bez sieci"), systemImage: "play.rectangle")
                }
            }
            .dsFormRow()

            Section {
                Button {
                    session.replayOnboarding()
                } label: {
                    Label(L("Pokaż samouczek jeszcze raz"), systemImage: "sparkles")
                }
            }
            .dsFormRow()

            Section {
                Toggle(L("Tryb demonstracyjny"), isOn: $demoMode)
                    .onChange(of: demoMode) { _, enabled in
                        UserDefaults.standard.set(enabled, forKey: LaunchOptions.demoKey)
                    }
                Text(L("Przykładowe paczki zamiast Twoich. Twoje dane zostają nietknięte, a aplikacja nie łączy się z siecią."))
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text2)
                if demoMode != store.isDemo {
                    Label(L("Zamknij aplikację i otwórz ją ponownie, żeby zmiana zadziałała."), systemImage: "arrow.clockwise")
                        .font(DSFont.secondary)
                }
            }
            .dsFormRow()

            Section {
                Text(L("Multi Parcels korzysta z nieoficjalnych API przewoźników — tych samych, których używają ich aplikacje. Gdy coś przestanie działać, zajrzyj do dziennika synchronizacji."))
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text2)
                Text(L("Aplikacja nie jest powiązana z żadnym przewoźnikiem. Nazwy i znaki przewoźników należą do ich właścicieli i służą tylko do wskazania, skąd pochodzi paczka."))
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text2)
            } header: {
                DSSectionLabel(title: L("Informacje"))
            }
            .dsFormRow()
        }
        .dsForm()
        .navigationTitle(SettingsPage.about.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Klucze API

/// Własne klucze API do śledzenia paczek dodanych ręcznie (DHL, UPS, FedEx) — zapas dla stron przewoźników.
struct APIKeysScreen: View {
    @Environment(AppStore.self) private var store

    @State private var keys: APIKeys = APIKeys()
    @State private var didLoad: Bool = false
    @State private var saved: Bool = false

    var body: some View {
        Form {
            Section {
                Text(L("Paczki DHL, UPS i FedEx dodane po numerze są sprawdzane bez kluczy: aplikacja czyta status z publicznej strony przewoźnika, gdy jest otwarta. Klucze to zapas — z nimi paczki są sprawdzane także w tle i wtedy, gdy strona przewoźnika nie odpowie."))
                    .font(DSFont.body)
                    .foregroundStyle(DS.text2)
            }
            .dsFormRow()
            Section {
                SecureField("DHL-API-Key", text: $keys.dhlAPIKey)
            } header: {
                DSSectionLabel(title: "DHL")
            } footer: {
                Text(L("Opcjonalnie. Darmowy klucz „Shipment Tracking – Unified” z developer.dhl.com (250 zapytań dziennie). Paczki z konta DHL (logowanie numerem) działają bez klucza."))
            }
            .dsFormRow()
            Section {
                TextField("Client ID", text: $keys.upsClientID)
                SecureField("Client Secret", text: $keys.upsClientSecret)
            } header: {
                DSSectionLabel(title: "UPS")
            } footer: {
                Text(L("Opcjonalnie. Dane aplikacji z developer.ups.com (produkt Tracking) — UPS wydaje je tylko posiadaczom numeru konta nadawcy."))
            }
            .dsFormRow()
            Section {
                TextField("API Key", text: $keys.fedexClientID)
                SecureField("Secret Key", text: $keys.fedexClientSecret)
            } header: {
                DSSectionLabel(title: "FedEx")
            } footer: {
                Text(L("Opcjonalnie. Dane projektu z developer.fedex.com (Track API). Krajowe przesyłki FedEx Polska są sprawdzane bez nich także w tle."))
            }
            .dsFormRow()
            Section {
                Button {
                    store.setAPIKeys(keys)
                    saved.toggle()
                } label: {
                    Label(L("Zapisz klucze"), systemImage: "checkmark")
                }
                .disabled(keys == store.apiKeys)
            } footer: {
                Text(L("Klucze są przechowywane wyłącznie w pęku kluczy tego urządzenia."))
            }
            .dsFormRow()
        }
        .dsForm()
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .navigationTitle(L("Klucze API"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if !didLoad {
                didLoad = true
                keys = store.apiKeys
            }
        }
        .successHaptics(trigger: saved)
    }
}

// MARK: - Wspólne

private struct SettingsMessage: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content.alert(L("Ustawienia"), isPresented: isShown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private var isShown: Binding<Bool> {
        Binding(
            get: { message != nil },
            set: { shown in
                if !shown {
                    message = nil
                }
            }
        )
    }
}

extension View {
    /// Krótki komunikat strony ustawień w oknie alertu.
    func settingsMessage(_ message: Binding<String?>) -> some View {
        modifier(SettingsMessage(message: message))
    }
}
