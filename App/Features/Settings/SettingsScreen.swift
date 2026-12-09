import SwiftUI
import UserNotifications
import UniformTypeIdentifiers
import ParcelKit
import ParcelAppCore

/// Zakładka „Ustawienia”.
struct SettingsScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(LocationService.self) private var location
    @Environment(\.openURL) private var openURL

    @State private var authorization: UNAuthorizationStatus = .notDetermined
    @State private var exportURL: URL?
    @State private var showsImporter: Bool = false
    @State private var showsEraseConfirmation: Bool = false
    @State private var message: String?
    @State private var testSent: Bool = false

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    appearanceSection
                        .dsFormRow()
                    notificationSection
                        .dsFormRow()
                    placeSection
                        .dsFormRow()
                    refreshSection
                        .dsFormRow()
                    listSection
                        .dsFormRow()
                    numbersSection
                        .dsFormRow()
                    moreSection
                        .dsFormRow()
                    dataSection
                        .dsFormRow()
                    aboutSection
                        .dsFormRow()
                }
                .dsForm()
                .task(id: router.demoAnchor) {
                    await scrollToDemoAnchor(proxy)
                }
            }
            .navigationTitle("Ustawienia")
            .toolbarTitleDisplayMode(.inlineLarge)
            .navigationDestination(isPresented: router.demoBinding("api-keys")) {
                APIKeysScreen()
            }
            .navigationDestination(isPresented: router.demoBinding("diagnostics")) {
                DiagnosticsScreen()
            }
            .navigationDestination(isPresented: router.demoBinding("widgets")) {
                WidgetGalleryScreen()
            }
            .task {
                await loadAuthorization()
            }
            .onChange(of: store.settings.backgroundRefreshMinutes) { _, minutes in
                BackgroundRefresh.schedule(minutes: minutes)
            }
            .fileImporter(isPresented: $showsImporter, allowedContentTypes: [UTType.json]) { result in
                importConfig(result)
            }
            .confirmationDialog("Usunąć wszystkie dane aplikacji?", isPresented: $showsEraseConfirmation, titleVisibility: .visible) {
                Button("Usuń numery, konta i paczki", role: .destructive) {
                    store.eraseAll()
                    LoginWebData.removeAll()
                }
                Button("Anuluj", role: .cancel) {}
            } message: {
                Text("Zostaniesz wylogowany ze wszystkich przewoźników. Tej operacji nie da się cofnąć.")
            }
            .alert("Ustawienia", isPresented: messageBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
            .successHaptics(trigger: testSent)
        }
    }

    /// Tryb demo: przewija do wskazanej sekcji, żeby zrzut ekranu pokazał dalszą część ustawień.
    private func scrollToDemoAnchor(_ proxy: ScrollViewProxy) async {
        guard store.isDemo, let anchor = router.demoAnchor else { return }
        try? await Task.sleep(for: .milliseconds(600))
        if Task.isCancelled { return }
        proxy.scrollTo(anchor, anchor: .top)
    }

    // MARK: Wygląd

    private var appearanceSection: some View {
        Section {
            Picker("Motyw", selection: binding(\.theme)) {
                ForEach(ThemeMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            Toggle("Ogranicz animacje", isOn: binding(\.reduceMotion))
            Toggle("Haptyka", isOn: binding(\.hapticsEnabled))
        } header: {
            DSSectionLabel(title: "Wygląd")
        }
    }

    // MARK: Powiadomienia

    private var notificationSection: some View {
        Section {
            if authorization == .denied {
                Button {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        openURL(url)
                    }
                } label: {
                    Label("Powiadomienia są wyłączone w systemie — otwórz Ustawienia", systemImage: "bell.slash")
                        .labelStyle(DSRowLabelStyle(tone: .warning))
                }
            } else if authorization == .notDetermined {
                Button {
                    Task {
                        await requestAuthorization()
                    }
                } label: {
                    Label("Zezwól na powiadomienia", systemImage: "bell.badge")
                }
            }
            Toggle("Powiadomienia o paczkach", isOn: binding(\.notificationsEnabled))
            if store.settings.notificationsEnabled {
                Picker("Powiadamiaj o", selection: binding(\.notificationLevel)) {
                    ForEach(NotificationLevel.allCases, id: \.self) { level in
                        Text(level.title).tag(level)
                    }
                }
                .tint(DS.text2)
                Toggle("Nowa paczka na koncie", isOn: binding(\.notifyNewParcel))
                Toggle("Paczki wysłane", isOn: binding(\.notifySentParcels))
                Toggle("Kod odbioru w treści powiadomienia", isOn: binding(\.showPickupCodeInNotification))
                Toggle("Przypomnienie o terminie odbioru", isOn: binding(\.pickupReminderEnabled))
                if store.settings.pickupReminderEnabled {
                    Picker("Przypomnij przed terminem", selection: binding(\.pickupReminderHours)) {
                        ForEach(AppSettings.pickupReminderOptions, id: \.self) { hours in
                            Text(PolishText.hours(hours)).tag(hours)
                        }
                    }
                    .tint(DS.text2)
                }
            }
            Toggle("Plakietka z liczbą paczek do odbioru", isOn: binding(\.badgeEnabled))
            Button {
                Task {
                    await sendTest()
                }
            } label: {
                Label("Wyślij testowe powiadomienie", systemImage: "paperplane")
            }
        } header: {
            DSSectionLabel(title: "Powiadomienia")
        } footer: {
            Text("Ustawienia ogólne. Każdy numer (zakładka Numery) i każdą paczkę (szczegóły paczki) możesz ustawić osobno. „Paczki wysłane” to zmiany statusu przesyłek, które nadajesz Ty.")
        }
    }

    // MARK: Przypomnienia o miejscu

    private var placeRemindersOn: Bool {
        store.settings.nearPickupReminderEnabled || store.settings.homeReminderEnabled
    }

    private var placeSection: some View {
        Section {
            if placeRemindersOn {
                locationAccessRow
                if !store.settings.notificationsEnabled {
                    Label("Powiadomienia o paczkach są wyłączone — przypomnienia dotyczą tylko numerów i paczek z włączonymi powiadomieniami", systemImage: "bell.slash")
                        .labelStyle(DSRowLabelStyle(tone: .warning))
                }
            }
            Toggle("W pobliżu punktu odbioru", isOn: placeBinding(\.nearPickupReminderEnabled))
            if store.settings.nearPickupReminderEnabled {
                Picker("Odległość od punktu", selection: binding(\.nearPickupRadius)) {
                    ForEach(AppSettings.nearPickupRadiusOptions, id: \.self) { meters in
                        Text(PolishText.distance(Double(meters))).tag(meters)
                    }
                }
                .tint(DS.text2)
            }
            Toggle("Po powrocie do domu", isOn: placeBinding(\.homeReminderEnabled))
            if store.settings.homeReminderEnabled {
                NavigationLink {
                    HomePlaceScreen()
                } label: {
                    LabeledContent("Dom") {
                        Text(homeText)
                            .foregroundStyle(store.homePlace == nil ? DS.amberText : DS.text2)
                            .lineLimit(1)
                    }
                }
                Picker("Odległość od domu", selection: binding(\.homeRadius)) {
                    ForEach(AppSettings.homeRadiusOptions, id: \.self) { meters in
                        Text(PolishText.distance(Double(meters))).tag(meters)
                    }
                }
                .tint(DS.text2)
            }
            locationLevelRows
        } header: {
            DSSectionLabel(title: "Przypomnienia o miejscu")
                .id("settings-places")
        } footer: {
            Text("Dwa osobne przypomnienia o paczkach czekających na odbiór: gdy znajdziesz się w pobliżu punktu, w którym leży paczka, i gdy wrócisz do domu. Okolic pilnuje system — aplikacja nie śledzi Twojej pozycji i nie musi być otwarta; wystarcza zgoda na dokładną lokalizację „Podczas używania aplikacji”, a „Zawsze” możesz nadać, jeśli wolisz. Przy jeździe samochodem wybierz większą odległość, bo system zauważa wjazd w okolicę z opóźnieniem. Położenie punktu odbioru podają InPost, DHL, DPD i Allegro. Po odbiorze paczki przypomnienie znika przy najbliższym sprawdzeniu paczek. Adres domu zostaje wyłącznie na tym urządzeniu.")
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
                    Label("Włączona jest tylko przybliżona lokalizacja, a przypomnienia wymagają dokładnej — otwórz Ustawienia", systemImage: "scope")
                        .labelStyle(DSRowLabelStyle(tone: .warning))
                }
            }
        case .undetermined:
            Button {
                location.requestAccessIfNeeded()
            } label: {
                Label("Zezwól na dostęp do lokalizacji", systemImage: "location")
            }
        case .denied:
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            } label: {
                Label("Lokalizacja jest wyłączona dla aplikacji — otwórz Ustawienia", systemImage: "location.slash")
                    .labelStyle(DSRowLabelStyle(tone: .warning))
            }
        case .restricted:
            Label("Lokalizacja jest zablokowana przez ograniczenia tego urządzenia", systemImage: "location.slash")
                .labelStyle(DSRowLabelStyle(tone: .warning))
        }
    }

    /// Poziom zgody na lokalizację i przycisk rozszerzenia jej do „Zawsze”.
    @ViewBuilder
    private var locationLevelRows: some View {
        if location.access == .allowed {
            LabeledContent("Dostęp do lokalizacji") {
                Text(location.isAlways ? "Zawsze" : "Podczas używania aplikacji")
                    .foregroundStyle(DS.text2)
            }
            if !location.isAlways {
                Button {
                    // System pyta o „Zawsze” tylko raz — potem zostaje zmiana w Ustawieniach.
                    if !location.requestAlwaysAccess(), let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                } label: {
                    Label("Zezwalaj zawsze", systemImage: "location.fill")
                }
            }
        }
    }

    private var homeText: String {
        guard let home = store.homePlace else { return "Nie ustawiono" }
        return home.label ?? "Zapisana pozycja"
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

    // MARK: Odświeżanie

    private var refreshSection: some View {
        Section {
            Picker("Gdy aplikacja jest otwarta", selection: binding(\.foregroundRefreshMinutes)) {
                ForEach(AppSettings.foregroundRefreshOptions, id: \.self) { minutes in
                    Text(PolishText.interval(minutes: minutes)).tag(minutes)
                }
            }
            .tint(DS.text2)
            .id("settings-refresh")
            Picker("W tle", selection: binding(\.backgroundRefreshMinutes)) {
                ForEach(AppSettings.backgroundRefreshOptions, id: \.self) { minutes in
                    Text(PolishText.interval(minutes: minutes)).tag(minutes)
                }
            }
            .tint(DS.text2)
            Button {
                let appStore = store
                Task {
                    _ = await appStore.refresh(reason: .manual)
                }
            } label: {
                HStack {
                    Label("Sprawdź teraz", systemImage: "arrow.clockwise")
                    Spacer()
                    if store.isRefreshing {
                        ProgressView()
                    }
                }
            }
            .disabled(store.isRefreshing)
        } header: {
            DSSectionLabel(title: "Sprawdzanie paczek")
        } footer: {
            Text("Odstęp w tle to prośba do systemu: iOS sam decyduje, kiedy obudzi aplikację — zwykle kilka razy dziennie, a po wymuszonym zamknięciu aplikacji wcale. Częstsze sprawdzanie zapewni automatyzacja w aplikacji Skróty z akcją „Odśwież paczki”.")
        }
    }

    // MARK: Lista

    private var listSection: some View {
        Section {
            Picker("Doręczone wśród aktywnych", selection: binding(\.keepDeliveredDays)) {
                ForEach(AppSettings.keepDeliveredOptions, id: \.self) { days in
                    Text(keepText(days)).tag(days)
                }
            }
            .tint(DS.text2)
            Toggle("Ukrywaj martwe etykiety", isOn: binding(\.hideDeadLabels))
            Toggle("Szacuj termin dostawy", isOn: binding(\.showEstimates))
            Toggle("Etykieta z terminem dostawy", isOn: binding(\.showETALabel))
            Toggle("Mapa trasy w szczegółach", isOn: binding(\.showMap))
            Picker("Historia paczek", selection: binding(\.historyDays)) {
                ForEach(AppSettings.historyOptions, id: \.self) { days in
                    Text(PolishText.days(days)).tag(days)
                }
            }
            .tint(DS.text2)
        } header: {
            DSSectionLabel(title: "Lista paczek")
        } footer: {
            Text("Doręczone paczki zostają wśród aktywnych przez wybrany czas, potem trafiają do zakończonych. Martwa etykieta to przesyłka utworzona przez sprzedawcę, która od tygodnia nie ruszyła z miejsca. Szacowany termin (oznaczony „szac.”) aplikacja wylicza sama, gdy przewoźnik go nie podaje. Etykieta z terminem dostawy stoi po prawej stronie wiersza: wypełniona, gdy termin podał przewoźnik, z samym obrysem, gdy to szacunek. Po jej wyłączeniu termin wraca do linii statusu.")
        }
    }

    // MARK: Zakładka Numery

    private var numbersSection: some View {
        Section {
            Toggle("Plakietka na zakładce Numery", isOn: binding(\.numbersTabBadge))
            Toggle("Licz ukryte paczki", isOn: binding(\.countHiddenInNumbers))
        } header: {
            DSSectionLabel(title: "Zakładka Numery")
        } footer: {
            Text("Plakietka na dolnym pasku pokazuje, ile kont wymaga ponownego logowania. Liczniki paczek przy kontach pomijają paczki ukryte — schowane przez Ciebie i martwe etykiety — dopóki nie włączysz ich liczenia.")
        }
    }

    private func keepText(_ days: Int) -> String {
        if days < 0 { return "Zawsze" }
        if days == 0 { return "Nie" }
        return PolishText.days(days)
    }

    // MARK: Więcej

    private var moreSection: some View {
        Section {
            NavigationLink {
                WidgetGalleryScreen()
            } label: {
                Label("Widżety", systemImage: "square.grid.2x2")
            }
            NavigationLink {
                APIKeysScreen()
            } label: {
                Label("Śledzenie po numerze (klucze API)", systemImage: "key.horizontal")
            }
            NavigationLink {
                DiagnosticsScreen()
            } label: {
                Label("Dziennik synchronizacji", systemImage: "stethoscope")
            }
        } header: {
            DSSectionLabel(title: "Więcej")
        }
    }

    // MARK: Dane

    private var dataSection: some View {
        Section {
            Toggle("Synchronizuj konfigurację przez iCloud", isOn: binding(\.iCloudSyncEnabled))
                .id("settings-data")
            Button {
                store.syncWithCloud()
                message = "Zsynchronizowano z iCloud."
            } label: {
                Label("Synchronizuj teraz", systemImage: "arrow.triangle.2.circlepath.icloud")
            }
            .disabled(!store.settings.iCloudSyncEnabled)
            Button {
                prepareExport()
            } label: {
                Label("Eksportuj konfigurację do pliku", systemImage: "square.and.arrow.up")
            }
            if let exportURL {
                ShareLink(item: exportURL) {
                    Label("Udostępnij plik konfiguracji", systemImage: "doc.badge.arrow.up")
                }
            }
            Button {
                showsImporter = true
            } label: {
                Label("Importuj konfigurację z pliku", systemImage: "square.and.arrow.down")
            }
            Button(role: .destructive) {
                showsEraseConfirmation = true
            } label: {
                Label("Usuń wszystkie dane", systemImage: "trash")
                    .labelStyle(DSRowLabelStyle(tone: .destructive))
            }
        } header: {
            DSSectionLabel(title: "Dane")
        } footer: {
            Text("iCloud przechowuje numery, aliasy, ustawienia, listę kont i paczki dodane ręcznie. Tokeny logowania nigdy nie opuszczają pęku kluczy tego urządzenia — na nowym telefonie zalogujesz się do przewoźników ponownie.")
        }
    }

    // MARK: O aplikacji

    private var aboutSection: some View {
        Section {
            LabeledContent("Wersja", value: BuildInfo.versionText)
            if let expiry = BuildInfo.testFlightExpiry {
                LabeledContent("Build TestFlight ważny do", value: DayFormatter().fullDate(expiry))
                Toggle("Przypomnij przed wygaśnięciem buildu", isOn: binding(\.testFlightReminder))
            }
            if store.isDemo {
                Label("Tryb demo — przykładowe dane, bez sieci", systemImage: "play.rectangle")
            }
        } header: {
            DSSectionLabel(title: "O aplikacji")
        } footer: {
            Text("Multi Parcels korzysta z nieoficjalnych API przewoźników — tych samych, których używają ich aplikacje. Gdy coś przestanie działać, zajrzyj do dziennika synchronizacji.")
        }
    }

    // MARK: Akcje

    private func binding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { store.settings[keyPath: keyPath] },
            set: { value in
                store.updateSettings { settings in
                    settings[keyPath: keyPath] = value
                }
            }
        )
    }

    private var messageBinding: Binding<Bool> {
        Binding(
            get: { message != nil },
            set: { shown in
                if !shown {
                    message = nil
                }
            }
        )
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
            message = "Powiadomienia są wyłączone w ustawieniach systemu."
            return
        }
        await AppEnvironment.shared.poster.sendTest()
        testSent.toggle()
    }

    private func prepareExport() {
        guard let data = store.exportConfig() else {
            message = "Nie udało się przygotować pliku."
            return
        }
        let url: URL = FileManager.default.temporaryDirectory.appendingPathComponent("MultiParcels-konfiguracja.json")
        do {
            try data.write(to: url, options: [.atomic])
            exportURL = url
        } catch {
            message = "Nie udało się zapisać pliku: \(error.localizedDescription)"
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
                message = "Zaimportowano konfigurację. Zaloguj się ponownie do przewoźników w zakładce Numery."
            } catch {
                message = "Ten plik nie zawiera konfiguracji Multi Parcels."
            }
        case .failure(let error):
            message = error.localizedDescription
        }
    }
}

/// Informacje o buildzie: wersja i przybliżona data wygaśnięcia buildu TestFlight (90 dni od zbudowania).
enum BuildInfo {
    static var versionText: String {
        let info: [String: Any] = Bundle.main.infoDictionary ?? [:]
        let version: String = info["CFBundleShortVersionString"] as? String ?? "1.0"
        let build: String = info["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }

    /// Buildy uruchamiane z Xcode mają wbudowany profil; build z TestFlight go nie ma.
    /// (Aplikacja nie trafia do App Store, więc brak profilu oznacza TestFlight.)
    static var isTestFlight: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return Bundle.main.path(forResource: "embedded", ofType: "mobileprovision") == nil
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

/// Własne klucze API do śledzenia paczek dodanych ręcznie (DHL, UPS, FedEx) — zapas dla stron przewoźników.
struct APIKeysScreen: View {
    @Environment(AppStore.self) private var store

    @State private var keys: APIKeys = APIKeys()
    @State private var didLoad: Bool = false
    @State private var saved: Bool = false

    var body: some View {
        Form {
            Section {
                Text("Paczki DHL, UPS i FedEx dodane po numerze są sprawdzane bez kluczy: aplikacja czyta status z publicznej strony przewoźnika, gdy jest otwarta. Klucze to zapas — z nimi paczki są sprawdzane także w tle i wtedy, gdy strona przewoźnika nie odpowie.")
                    .font(DSFont.body)
                    .foregroundStyle(DS.text2)
            }
            .dsFormRow()
            Section {
                SecureField("DHL-API-Key", text: $keys.dhlAPIKey)
            } header: {
                DSSectionLabel(title: "DHL")
            } footer: {
                Text("Opcjonalnie. Darmowy klucz „Shipment Tracking – Unified” z developer.dhl.com (250 zapytań dziennie). Paczki z konta DHL (logowanie numerem) działają bez klucza.")
            }
            .dsFormRow()
            Section {
                TextField("Client ID", text: $keys.upsClientID)
                SecureField("Client Secret", text: $keys.upsClientSecret)
            } header: {
                DSSectionLabel(title: "UPS")
            } footer: {
                Text("Opcjonalnie. Dane aplikacji z developer.ups.com (produkt Tracking) — UPS wydaje je tylko posiadaczom numeru konta nadawcy.")
            }
            .dsFormRow()
            Section {
                TextField("API Key", text: $keys.fedexClientID)
                SecureField("Secret Key", text: $keys.fedexClientSecret)
            } header: {
                DSSectionLabel(title: "FedEx")
            } footer: {
                Text("Opcjonalnie. Dane projektu z developer.fedex.com (Track API). Krajowe przesyłki FedEx Polska są sprawdzane bez nich także w tle.")
            }
            .dsFormRow()
            Section {
                Button {
                    store.setAPIKeys(keys)
                    saved.toggle()
                } label: {
                    Label("Zapisz klucze", systemImage: "checkmark")
                }
                .disabled(keys == store.apiKeys)
            } footer: {
                Text("Klucze są przechowywane wyłącznie w pęku kluczy tego urządzenia.")
            }
            .dsFormRow()
        }
        .dsForm()
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .navigationTitle("Klucze API")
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
