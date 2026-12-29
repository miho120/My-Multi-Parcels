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
                    .dsFooterText()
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
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(LocationService.self) private var location
    @Environment(\.openURL) private var openURL

    @State private var editor: HomePlaceScreen.Target?
    @State private var showsPro = false
    @State private var pendingRemoval: SavedPlace?

    private var remindersOn: Bool {
        store.settings.nearPickupReminderEnabled || (store.settings.homeReminderEnabled && !store.savedPlaces.isEmpty)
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
                } footer: {
                    if location.access == .allowed, !location.isAlways {
                        Text(L("Wystarczy dokładna lokalizacja podczas używania aplikacji. Dostęp „Zawsze” jest opcjonalny."))
                            .dsFooterText()
                    }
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
                    .dsFooterText()
            }
            .dsFormRow()

            savedPlacesSection
        }
        .dsForm()
        .navigationTitle(SettingsPage.places.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $editor) { target in
            HomePlaceScreen(target: target) {
                if target == .add, store.savedPlaces.count == 1 {
                    placeBinding(\.homeReminderEnabled).wrappedValue = true
                }
                editor = nil
            }
        }
        .sheet(isPresented: $showsPro) {
            ProPaywall(feature: .places)
        }
        .confirmationDialog(pendingRemoval?.displayName ?? "", isPresented: Binding(
            get: { pendingRemoval != nil },
            set: { if !$0 { pendingRemoval = nil } }
        ), titleVisibility: .visible, presenting: pendingRemoval) { place in
            Button(L("Usuń zapisane miejsce"), role: .destructive) {
                store.removePlace(place.id)
            }
            Button(L("Anuluj"), role: .cancel) {}
        }
        .onChange(of: router.demoPresentation, initial: true) { _, name in
            if store.isDemo, let name, name.hasPrefix("settings-home") {
                editor = .first
            }
        }
    }

    private var savedPlacesSection: some View {
        Section {
            if !store.savedPlaces.isEmpty {
                Toggle(L("Gdy dotrę na miejsce"), isOn: placeBinding(\.homeReminderEnabled))
                ForEach(store.savedPlaces) { place in
                    savedPlaceRow(place)
                }
            }
            if store.savedPlaces.count < NotificationPlanner.maxSavedPlaces {
                Button {
                    if store.canAddPlace {
                        editor = .add
                    } else {
                        showsPro = true
                    }
                } label: {
                    HStack {
                        Label(L("Dodaj miejsce"), systemImage: "plus.circle")
                            .font(DSFont.rowTitle)
                        Spacer()
                        if !store.canAddPlace { ProBadge() }
                    }
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                }
                .accessibilityInputLabels([Text(L("Dodaj miejsce"))])
            }
        } header: {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout())
            layout {
                DSSectionLabel(title: L("Zapisane miejsca"))
                if !typeSize.isAccessibilitySize { Spacer() }
                if store.hasPro {
                    Text("\(store.savedPlaces.count) / \(NotificationPlanner.maxSavedPlaces)")
                        .font(DSFont.label)
                        .foregroundStyle(DS.text2)
                        .monospacedDigit()
                }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if !store.hasPro, store.savedPlaces.count > 1 {
                    Text(L("W wersji bezpłatnej działa pierwsze miejsce. Pozostałe pozostają zapisane."))
                        .dsFooterText()
                }
                Text(L("Przypomnimy Ci o czekających paczkach, gdy dotrzesz do jednego z zapisanych miejsc. Adresy zostają tylko na tym urządzeniu."))
                    .dsFooterText()
            }
        }
        .dsFormRow()
    }

    /// Po wygaśnięciu Pro można nadal usunąć każde z miejsc, także nieaktywne.
    private func savedPlaceRow(_ place: SavedPlace) -> some View {
        let unlocked = store.canUsePlace(place.id)
        let summary = (place.label ?? L("Zapisana pozycja")) + " · " + Phrases.distance(Double(place.radius))
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Button {
                if unlocked {
                    editor = .edit(place.id)
                } else {
                    showsPro = true
                }
            } label: {
                layout {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(place.displayName)
                            .font(DSFont.rowTitle)
                            .foregroundStyle(DS.text)
                            .lineLimit(typeSize >= .xxxLarge ? nil : 2)
                        Text(summary)
                            .font(DSFont.secondary)
                            .foregroundStyle(DS.text2)
                            .lineLimit(typeSize >= .xxxLarge ? nil : 2)
                    }
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    if unlocked && !typeSize.isAccessibilitySize {
                        Image(systemName: "chevron.right")
                            .font(Font.caption.weight(.semibold))
                            .foregroundStyle(DS.text3)
                            .accessibilityHidden(true)
                    } else if !unlocked {
                        ProBadge()
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(place.displayName))
            .accessibilityValue(Text(unlocked ? summary : "Pro · " + summary))
            .accessibilityInputLabels([Text(place.displayName), Text(summary)])
            if !unlocked {
                Button(role: .destructive) {
                    pendingRemoval = place
                } label: {
                    if typeSize.isAccessibilitySize {
                        Label(L("Usuń zapisane miejsce"), systemImage: "trash")
                            .frame(minHeight: 44)
                    } else {
                        Image(systemName: "trash")
                            .frame(width: 44, height: 44)
                    }
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text(L("Usuń zapisane miejsce") + " · " + place.displayName))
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
            if !location.isAlways, location.isPrecise {
                Button {
                    // System pyta o „Zawsze” tylko raz — potem zostaje zmiana w Ustawieniach.
                    if !location.requestAlwaysAccess(), let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                } label: {
                    Label(location.canRequestAlways ? L("Zezwalaj zawsze") : L("Otwórz ustawienia systemu"), systemImage: "location.fill")
                }
            }
        }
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
                    .dsFooterText()
            }
            .dsFormRow()

            Section {
                Toggle(L("Pokazuj odbiorcę paczki"), isOn: store.binding(\.showRecipient))
            } footer: {
                Text(L("Jeśli przewoźnik poda dane odbiorcy, zobaczysz je na liście i w szczegółach paczki. Możesz też wyszukać paczkę po imieniu lub nazwisku."))
                    .dsFooterText()
            }
            .dsFormRow()

            Section {
                Toggle(L("Szacuj termin dostawy"), isOn: store.binding(\.showEstimates))
                Toggle(L("Etykieta z terminem dostawy"), isOn: store.binding(\.showETALabel))
            } header: {
                DSSectionLabel(title: L("Termin dostawy"))
            } footer: {
                Text(L("Szacowany termin (oznaczony „szac.”) aplikacja wylicza sama, gdy przewoźnik go nie podaje. Etykieta z terminem dostawy stoi po prawej stronie wiersza: wypełniona, gdy termin podał przewoźnik, z samym obrysem, gdy to szacunek. Po jej wyłączeniu termin wraca do linii statusu."))
                    .dsFooterText()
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
                    .dsFooterText()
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
                    .dsFooterText()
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
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppStore.self) private var store
    @State private var showsLogos: Bool = BrandMarks.isEnabled

    var body: some View {
        Form {
            Section {
                let picker = Picker(L("Motyw"), selection: store.binding(\.theme)) {
                    ForEach(ThemeMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                if typeSize >= .xxLarge {
                    picker.pickerStyle(.inline)
                } else {
                    picker.pickerStyle(.segmented)
                }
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
                    .dsFooterText()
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
                    .dsFooterText()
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
                    .dsFooterText()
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
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppStore.self) private var store
    @Environment(AppSession.self) private var session
    /// Zapisany wybór trybu demonstracyjnego; działa od następnego uruchomienia aplikacji.
    @State private var demoMode: Bool = UserDefaults.standard.bool(forKey: LaunchOptions.demoKey)

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    if !typeSize.isAccessibilitySize { AppMark(size: 52) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Multi Parcels")
                            .font(DSFont.heading)
                            .foregroundStyle(DS.text)
                            .accessibilityAddTraits(.isHeader)
                        Text(L("Wszystkie paczki z wielu numerów w jednym miejscu"))
                            .font(DSFont.secondary)
                            .foregroundStyle(DS.text3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 4)
                LabeledContent(L("Wersja"), value: BuildInfo.versionText)
                InAppBrowserLink(destination: ProLinks.privacy) { Text(L("Polityka prywatności")) }
                InAppBrowserLink(destination: ProLinks.terms) { Text(L("Warunki użytkowania")) }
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
    @Environment(\.scenePhase) private var phase

    @State private var keys: APIKeys = APIKeys()
    @State private var revealed: WritableKeyPath<APIKeys, String>?
    @State private var didLoad: Bool = false
    @State private var saved: Bool = false

    var body: some View {
        Form {
            Section {
                Text(L("Paczki DHL, UPS i FedEx dodane po numerze są sprawdzane bez kluczy: aplikacja czyta status z publicznej strony przewoźnika, gdy jest otwarta. Klucze to zapas — z nimi paczki są sprawdzane także w tle i wtedy, gdy strona przewoźnika nie odpowie."))
                    .font(DSFont.body)
                    .foregroundStyle(DS.text2)
            } footer: {
                Text(L("Pokazuj klucze tylko wtedy, gdy nikt inny nie widzi ekranu."))
                    .dsFooterText()
            }
            .dsFormRow()
            Section {
                keyField("DHL-API-Key", \.dhlAPIKey)
            } header: {
                DSSectionLabel(title: "DHL")
            } footer: {
                Text(L("Opcjonalnie. Darmowy klucz „Shipment Tracking – Unified” z developer.dhl.com (250 zapytań dziennie). Paczki z konta DHL (logowanie numerem) działają bez klucza."))
                    .dsFooterText()
            }
            .dsFormRow()
            Section {
                keyField("Client ID", \.upsClientID)
                keyField("Client Secret", \.upsClientSecret)
            } header: {
                DSSectionLabel(title: "UPS")
            } footer: {
                Text(L("Opcjonalnie. Dane aplikacji z developer.ups.com (produkt Tracking) — UPS wydaje je tylko posiadaczom numeru konta nadawcy."))
                    .dsFooterText()
            }
            .dsFormRow()
            Section {
                keyField("API Key", \.fedexClientID)
                keyField("Secret Key", \.fedexClientSecret)
            } header: {
                DSSectionLabel(title: "FedEx")
            } footer: {
                Text(L("Opcjonalnie. Dane projektu z developer.fedex.com (Track API). Krajowe przesyłki FedEx Polska są sprawdzane bez nich także w tle."))
                    .dsFooterText()
            }
            .dsFormRow()
            Section {
                Button {
                    revealed = nil
                    store.setAPIKeys(keys)
                    saved.toggle()
                } label: {
                    Label(L("Zapisz klucze"), systemImage: "checkmark")
                }
                .disabled(keys == store.apiKeys)
            } footer: {
                Text(L("Klucze są przechowywane wyłącznie w pęku kluczy tego urządzenia."))
                    .dsFooterText()
            }
            .dsFormRow()
        }
        .dsForm()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(L("Klucze API"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if !didLoad {
                didLoad = true
                keys = store.apiKeys
            }
        }
        .onChange(of: phase) { _, phase in
            if phase != .active { revealed = nil }
        }
        .onDisappear { revealed = nil }
        .successHaptics(trigger: saved)
    }

    private func keyField(_ title: String, _ path: WritableKeyPath<APIKeys, String>) -> some View {
        let visible = revealed == path && phase == .active
        return HStack {
            APIKeyInput(title: title, text: $keys[dynamicMember: path], secure: !visible) {
                if revealed != path { revealed = nil }
            }
            .privacySensitive()
            Button {
                revealed = visible ? nil : path
            } label: {
                Image(systemName: visible ? "eye.slash" : "eye")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text((visible ? L("Ukryj") : L("Pokaż")) + " " + title))
        }
    }
}

/// Jeden UITextField zachowuje klawiaturę, zaznaczenie i wpisany tekst po zmianie maskowania.
private struct APIKeyInput: UIViewRepresentable {
    let title: String
    @Binding var text: String
    let secure: Bool
    let onFocus: () -> Void

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.placeholder = title
        field.accessibilityLabel = title
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.keyboardType = .asciiCapable
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.inlinePredictionType = .no
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.returnKeyType = .done
        field.addAction(UIAction { [weak field] _ in
            if let field { prepareSecureEditing(field) }
            onFocus()
        }, for: .editingDidBegin)
        field.addAction(UIAction { [weak field] _ in
            if let value = field?.text, value != text { text = value }
        }, for: .editingChanged)
        field.addAction(UIAction { [weak field] _ in field?.resignFirstResponder() }, for: .editingDidEndOnExit)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        if field.isSecureTextEntry != secure {
            let selection = field.selectedTextRange
            field.isSecureTextEntry = secure
            field.text = text
            prepareSecureEditing(field)
            if let selection { field.selectedTextRange = selection }
        } else if field.text != text {
            field.text = text
        }
    }

    /// Po włączeniu maskowania UIKit potrafi zastąpić całą przypisaną wartość
    /// pierwszym wpisanym znakiem. Wprowadź ją przez ten sam mechanizm co klawiatura.
    private func prepareSecureEditing(_ field: UITextField) {
        guard field.isSecureTextEntry, field.isFirstResponder,
              let value = field.text, !value.isEmpty else { return }
        let selection = field.selectedTextRange
        field.text = ""
        field.insertText(value)
        if let selection { field.selectedTextRange = selection }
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
