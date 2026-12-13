import SwiftUI
import MapKit
import CoreLocation
import UIKit
import ParcelKit
import ParcelAppCore

/// Nazwane miejsce przypomnienia: pinezka na mapie z okręgiem okolicy.
///
/// Pinezka stoi zawsze na środku mapy — ustawia się ją, przesuwając mapę, dotykając miejsca, wybierając adres
/// z podpowiedzi albo bieżącą pozycję telefonu. Nic nie zapisuje się samo: przesuwanie mapy to tylko oglądanie,
/// dopóki użytkownik nie dotknie „Zapisz”.
/// Okrąg rysuje się w wybranym miejscu, a pinezka na środku ekranu mapy — `HomePinSync` pilnuje, żeby to było
/// to samo miejsce: po każdym zatrzymaniu mapy ekran mierzy, co jest pod pinezką, i w razie potrzeby ją dosuwa.
/// Wyszukiwanie adresu ma własną regułę: pod wysuniętą klawiaturą mapa sama oddala i przesuwa kadr (bez
/// zgłaszania zmiany), więc dopóki zasłania ją lista podpowiedzi, ekran nic z niej nie bierze, a po wyborze
/// adresu albo „Anuluj” czeka, aż klawiatura zjedzie, i ustawia kadr od nowa.
/// Miejsce zostaje wyłącznie na tym urządzeniu — nie trafia do iCloud ani do eksportu konfiguracji.
struct HomePlaceScreen: View {
    enum Target: Hashable {
        case first
        case add
        case edit(String)
    }

    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(LocationService.self) private var location
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @Environment(\.motionEnabled) private var motionEnabled
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @Environment(\.dynamicTypeSize) private var typeSize
    @AccessibilityFocusState private var addressFocused: Bool

    @State private var completer: AddressCompleter = AddressCompleter()
    @State private var query: String = ""
    @State private var isSearching: Bool = false
    @State private var isResolving: Bool = false
    @FocusState private var searchFocused: Bool

    @State private var camera: MapCameraPosition = .automatic
    /// Wybrane miejsce i to, czy mapa ma je trzymać pod pinezką.
    @State private var pin: HomePinSync = HomePinSync(center: HomePlacePicker.fallbackCenter)
    /// Środek kamery mapy — nie musi być środkiem ekranu mapy, dlatego miejsce pod pinezką jest mierzone osobno.
    @State private var cameraCenter: GeoPoint = HomePlacePicker.fallbackCenter
    @State private var cameraDistance: Double = 0
    @State private var mapSize: CGSize = .zero
    /// Każda zmiana kadru albo otoczenia mapy; chwilę po ostatniej ekran sprawdza, co jest pod pinezką.
    @State private var settleRequest: Int = 0
    /// Środek kadru, tak jak mapa go zgłasza przy dobieraniu kadru do obszaru.
    @State private var framedCenter: GeoPoint = HomePlacePicker.fallbackCenter
    /// Wysokość kadru w metrach, o którą aplikacja poprosiła ostatnio; `nil`, gdy zbliżenie ma zostać, jakie jest.
    @State private var requestedSpan: Double?
    @State private var placedAt: Date = .distantPast
    @State private var keyboardShown: Bool = false
    @State private var focusedAt: Date = .distantPast
    /// Mapa leży pod listą podpowiedzi. Klawiatura zmienia wtedy jej kadr po cichu (oddala go i przesuwa),
    /// więc ekran nie bierze z niej nic, a po wyszukiwaniu ustawia kadr od nowa.
    @State private var mapOffDuty: Bool = false
    @State private var isClosingSearch: Bool = false
    @State private var restoreFlip: Bool = false
    /// Ile razy trzeba było dosunąć mapę pod pinezkę i co się po kolei działo (podgląd w trybie demo).
    @State private var correctionsMade: Int = 0
    @State private var pinLog: [String] = []
    @State private var eventsSinceNote: Int = 0
    @State private var startedAt: Date = Date()
    /// Wysokość widocznego kadru w metrach.
    @State private var visibleSpan: Double = HomePlacePicker.fallbackSpan
    /// Pozycja suwaka promienia (indeks w `AppSettings.homeRadiusOptions`).
    @State private var radiusStep: Double = 0
    /// Opis adresu i punkt, dla którego został ustalony.
    @State private var label: String?
    @State private var labelPoint: GeoPoint?
    @State private var labelTask: Task<Void, Never>?
    /// Mapa pokazuje już jakieś konkretne miejsce (dom, pozycję telefonu albo wybór użytkownika), a nie cały kraj.
    @State private var hasAnchor: Bool = false
    @State private var didStart: Bool = false
    @State private var isLocating: Bool = false
    @State private var message: String?
    @State private var offersSystemSettings: Bool = false
    @State private var savedCount: Int = 0
    @State private var placeName = ""
    @State private var showsDeleteConfirmation = false
    @State private var showsPro = false
    private let target: Target

    /// Wywoływane po zapisaniu miejsca — samouczek zamyka wtedy arkusz z mapą.
    private let onSaved: (() -> Void)?

    init(target: Target = .first, onSaved: (() -> Void)? = nil) {
        self.target = target
        self.onSaved = onSaved
    }

    private var saved: SavedPlace? {
        switch target {
        case .first: return store.homePlace
        case .add: return nil
        case .edit(let id): return store.savedPlaces.first { $0.id == id }
        }
    }

    private var trimmedName: String {
        placeName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Tyle sekund mapa może jechać do ustawionego miejsca (animacja z zapasem).
    private static let travelTime: TimeInterval = 0.8
    private static let searchFieldHeight: CGFloat = 44
    /// Wysokość paska wyszukiwania: pole z odstępem nad nim i pod nim.
    private static let searchBarHeight: CGFloat = searchFieldHeight + 16

    /// Wybrane miejsce: środek okręgu i to, co trafia do zapisu.
    private var center: GeoPoint {
        pin.center
    }

    private var radius: Int {
        HomePlacePicker.radius(at: Int(radiusStep.rounded()))
    }

    private var canPlace: Bool {
        HomePlacePicker.canPlace(visibleSpan: visibleSpan)
    }

    private var hasChanges: Bool {
        trimmedName != saved?.displayName ||
            HomePlacePicker.hasChanges(saved: saved, savedRadius: saved?.radius ?? radius, center: center, radius: radius)
    }

    /// Opis adresu tylko wtedy, gdy nadal dotyczy miejsca pod pinezką.
    private var shownLabel: String? {
        HomePlacePicker.labelStillFits(anchor: labelPoint, center: center) ? label : nil
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // Przy dużym tekście mapa i panel mogą razem przekroczyć wysokość ekranu.
    // Podczas szukania mapa zostaje zamontowana, żeby nie zgubić środka ani zbliżenia.
    private var scrollingEditor: some View {
        ScrollView {
            VStack(spacing: 0) {
                if !isSearching { nameBar }
                searchBar
                if isSearching { suggestionRows }
                mapArea
                    .frame(height: 300)
                    .frame(height: isSearching ? 0 : nil)
                    .clipped()
                    .allowsHitTesting(!isSearching)
                    .accessibilityHidden(isSearching)
                    .padding(.horizontal, DS.margin)
                if !isSearching { panel }
            }
            .frame(maxWidth: DSLayout.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder
    private var editorContent: some View {
        if typeSize >= .xxxLarge {
            scrollingEditor
        } else {
            standardEditor
        }
    }

    private var standardEditor: some View {
        // Niski ekran (telefon poziomo): mapa z lewej, ustawienia z prawej — inaczej mapa byłaby paskiem.
        let wide: Bool = verticalSizeClass == .compact
        let layout: AnyLayout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        return GeometryReader { proxy in
            layout {
                VStack(spacing: 0) {
                    nameBar
                    searchBar
                    mapArea
                        .accessibilityHidden(isSearching)
                }
                panelArea(wide: wide, width: proxy.size.width)
                    .accessibilityHidden(isSearching)
                    .disabled(isSearching)
            }
        }
        // Mapa i panel mają stały rozmiar: klawiatura wysuwa się nad nie, a nie je ściska.
        .ignoresSafeArea(.keyboard, edges: .bottom)
        // Podpowiedzi leżą nad mapą i panelem tylko na czas pisania — niczego pod spodem nie przesuwają.
        .overlay(alignment: .topLeading) {
            if isSearching {
                suggestions
                    .padding(.top, Self.searchBarHeight * 2)
                    .frame(width: wide && mapSize.width > 0 ? mapSize.width : nil)
                    .transition(.opacity)
            }
        }
    }

    var body: some View {
        editorContent
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardShown = true
            note("kb+")
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
            keyboardShown = false
            note("kb-")
        }
        .dsScreenBackground()
        // W edytorze ostatni przycisk musi pozostać dostępny obok mapy i suwaka.
        .toolbar(.hidden, for: .tabBar)
        .tint(DS.accentFill)
        .navigationTitle(saved?.displayName ?? L("Dodaj miejsce"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let saved {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) {
                        showsDeleteConfirmation = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel(Text(L("Usuń zapisane miejsce")))
                    .accessibilityValue(Text(saved.displayName))
                    .confirmationDialog(saved.displayName, isPresented: $showsDeleteConfirmation, titleVisibility: .visible) {
                        Button(L("Usuń zapisane miejsce"), role: .destructive) {
                            store.removePlace(saved.id)
                            dismiss()
                        }
                        Button(L("Anuluj"), role: .cancel) {}
                    }
                }
            }
        }
        .sheet(isPresented: $showsPro) {
            ProPaywall(feature: .places)
        }
        .alert(saved?.displayName ?? L("Dodaj miejsce"), isPresented: messageBinding) {
            if offersSystemSettings {
                Button(L("Otwórz ustawienia systemu")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
        .successHaptics(trigger: savedCount)
        .onAppear {
            start()
        }
        .onDisappear {
            labelTask?.cancel()
        }
        .onChange(of: query) { _, text in
            completer.update(text, around: hasAnchor ? region(center: center, span: max(visibleSpan, 30_000)) : nil)
        }
        .onChange(of: searchFocused) { _, focused in
            if focused {
                focusedAt = Date()
                beginSearch()
            }
            // Klawiatura wysuwa się albo chowa: cokolwiek mapa zrobi z kadrem, wybrane miejsce zostaje.
            surroundingsChanged()
        }
        .onChange(of: router.demoPresentation, initial: true) { _, name in
            // Tryb demo (zrzuty ekranu w CI): wpisany adres i lista podpowiedzi bez klawiatury („search”),
            // z klawiaturą („typing”) albo cały wybór adresu z listy („picked”, a bez klawiatury „picked-quiet”).
            guard store.isDemo, let name else { return }
            switch name {
            case "settings-home-search":
                beginSearch()
                query = "Marszałkowska 10"
            case "settings-home-typing":
                Task {
                    await demoType(withKeyboard: true)
                }
            case "settings-home-picked", "settings-home-picked-quiet":
                Task {
                    await demoPick(withKeyboard: name == "settings-home-picked")
                }
            case "settings-home-cancelled":
                Task {
                    await demoCancel()
                }
            default:
                break
            }
        }
    }

    /// Tryb demo: przechodzi drogę użytkownika — wpisuje adres, czeka na podpowiedzi i wybiera pierwszą.
    private func demoPick(withKeyboard: Bool) async {
        await demoType(withKeyboard: withKeyboard)
        for _ in 0..<40 where completer.suggestions.isEmpty {
            try? await Task.sleep(for: .milliseconds(200))
        }
        guard let first = completer.suggestions.first else { return }
        // Klawiatura ma zdążyć się wysunąć — tak jak wtedy, gdy adres wybiera człowiek.
        try? await Task.sleep(for: .milliseconds(900))
        await choose(first)
    }

    /// Tryb demo: wpisuje adres, czeka na podpowiedzi i rezygnuje — mapa ma wrócić dokładnie tam, gdzie była.
    private func demoCancel() async {
        await demoType(withKeyboard: true)
        for _ in 0..<40 where completer.suggestions.isEmpty {
            try? await Task.sleep(for: .milliseconds(200))
        }
        try? await Task.sleep(for: .milliseconds(1500))
        await cancelSearch()
    }

    /// Tryb demo: wpisuje adres. Pole dostaje kursor dopiero, gdy ekran już stoi — klawiatura wysuwana w trakcie
    /// wsuwania ekranu (i obrotu do poziomu) potrafi zgubić stos nawigacji.
    private func demoType(withKeyboard: Bool) async {
        try? await Task.sleep(for: .milliseconds(1200))
        if withKeyboard {
            searchFocused = true
        } else {
            beginSearch()
        }
        query = "Marszałkowska 10"
    }

    // MARK: Wyszukiwanie adresu

    private var nameBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "pencil")
                .foregroundStyle(DS.text3)
                .accessibilityHidden(true)
            TextField(L("Nazwa miejsca"), text: $placeName)
                .submitLabel(.done)
                .accessibilityLabel(Text(L("Nazwa miejsca")))
        }
        .font(DSFont.rowTitle)
        .padding(.horizontal, 12)
        .frame(minHeight: Self.searchFieldHeight)
        .background(DS.fill, in: RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous))
        .padding(.horizontal, DS.margin)
        .padding(.vertical, 8)
        .disabled(isSearching)
        .accessibilityHidden(isSearching)
    }

    private var searchBar: some View {
        let layout = typeSize >= .xxxLarge
            ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(DS.text3)
                    .accessibilityHidden(true)
                TextField(L("Ulica i numer, miasto"), text: $query)
                    .accessibilityLabel(Text(L("Ulica i numer, miasto")))
                    .accessibilityHint(Text(L("Zacznij pisać adres i wybierz go z podpowiedzi.")))
                    .textContentType(.fullStreetAddress)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($searchFocused)
                    .onSubmit {
                        Task {
                            await submitQuery()
                        }
                    }
                if isResolving {
                    ProgressView()
                } else if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(DS.text2)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(L("Wyczyść")))
                }
            }
            .font(DSFont.rowTitle)
            .padding(.horizontal, 12)
            .frame(minHeight: Self.searchFieldHeight)
            .background {
                RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                    .fill(DS.fill)
            }
            if isSearching {
                Button(L("Anuluj")) {
                    Task {
                        await cancelSearch()
                    }
                }
                .frame(minHeight: 44)
                .disabled(isClosingSearch)
                .font(DSFont.rowTitle)
                .foregroundStyle(DS.accent)
            }
        }
        .padding(.horizontal, DS.margin)
        .padding(.vertical, 8)
    }

    private var mapArea: some View {
        ZStack {
            if didStart {
                map
            } else {
                DS.surface
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    /// Ustawienia pod mapą, a na niskim ekranie — w kolumnie obok niej.
    @ViewBuilder
    private func panelArea(wide: Bool, width: CGFloat) -> some View {
        if wide {
            ScrollView {
                panel
            }
            // W wąskiej kolumnie (układ dwukolumnowy ustawień) panel oddaje miejsce mapie.
            .frame(width: min(320, width * 0.46))
            .frame(maxHeight: .infinity, alignment: .top)
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(DS.line)
                    .frame(width: DS.hairline)
            }
        } else {
            panel
                .frame(maxWidth: DSLayout.readableWidth)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .top) {
                    Hairline()
                }
        }
    }

    private var suggestions: some View {
        ScrollView {
            suggestionRows
        }
        .scrollDismissesKeyboard(.interactively)
        .background(DS.bg)
    }

    private var suggestionRows: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(completer.suggestions) { suggestion in
                Button {
                    Task {
                        await choose(suggestion)
                    }
                } label: {
                    SuggestionRow(suggestion: suggestion)
                }
                .buttonStyle(RowButtonStyle())
                .accessibilityInputLabels([Text(suggestion.title)])
                .disabled(isResolving || isClosingSearch)
                Hairline()
                    .padding(.leading, DS.margin + 34)
            }
            Text(suggestionsNote)
                .font(DSFont.secondary)
                .foregroundStyle(DS.text3)
                .padding(.horizontal, DS.margin)
                .padding(.vertical, 14)
        }
        .frame(maxWidth: DSLayout.readableWidth, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    private var suggestionsNote: String {
        switch completer.state {
        case .idle:
            return L("Zacznij pisać adres i wybierz go z podpowiedzi.")
        case .empty:
            return L("Nie znaleziono takiego adresu. Dopisz miasto albo kod pocztowy.")
        case .failed:
            return L("Nie udało się znaleźć adresu. Sprawdź połączenie z internetem i spróbuj ponownie.")
        case .searching, .results:
            return L("Podpowiedzi adresów podają Mapy Apple.")
        }
    }

    // MARK: Mapa

    private var map: some View {
        MapReader { proxy in
            Map(position: $camera, interactionModes: [.pan, .zoom]) {
                MapCircle(center: coordinate(center), radius: Double(radius))
                    .foregroundStyle(DS.accentFill.opacity(canPlace ? 0.16 : 0))
                    .stroke(DS.accentFill.opacity(canPlace ? 1 : 0), lineWidth: 1.5)
                UserAnnotation()
            }
            .mapStyle(.standard(elevation: .flat))
            .onMapCameraChange(frequency: .continuous) { context in
                track(context, proxy)
            }
            .onGeometryChange(for: CGSize.self) { geometry in
                geometry.size
            } action: { size in
                resized(to: size)
            }
            .task(id: settleRequest) {
                // Mapa stoi, kiedy przez chwilę nie przyszła żadna zmiana kadru — ale nie wcześniej, niż mogła
                // skończyć dojazd do miejsca, które właśnie ustawiła aplikacja.
                try? await Task.sleep(for: .milliseconds(350))
                let sincePlaced: TimeInterval = Date().timeIntervalSince(placedAt)
                if sincePlaced >= 0, sincePlaced < Self.travelTime {
                    try? await Task.sleep(for: .milliseconds(Int((Self.travelTime - sincePlaced) * 1000)))
                }
                // Pod listą podpowiedzi nie ma czego sprawdzać — kadr wraca po wyszukiwaniu.
                if Task.isCancelled || mapOffDuty { return }
                settle(proxy)
            }
            .onTapGesture { point in
                guard let tapped = proxy.convert(point, from: .local) else { return }
                let target = GeoPoint(latitude: tapped.latitude, longitude: tapped.longitude)
                guard target.isValid else { return }
                hasAnchor = true
                move(to: target, reframe: false)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(L("Wybrane miejsce")))
        .accessibilityValue(Text(mapPosition))
        .accessibilityActions { mapCommands }
        .overlay {
            HomePin(isActive: canPlace)
        }
        .overlay(alignment: .top) {
            if !canPlace {
                Text(L("Przybliż mapę, żeby ustawić pinezkę."))
                    .font(DSFont.secondaryStrong)
                    .foregroundStyle(DS.text)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background {
                        Capsule()
                            .fill(DS.bg)
                    }
                    .overlay {
                        Capsule()
                            .strokeBorder(DS.lineStrong, lineWidth: DS.hairline)
                    }
                    .padding(.top, 12)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) {
            HStack {
                Menu {
                    mapCommands
                } label: {
                    Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(DS.accent)
                        .frame(width: 44, height: 44)
                        .background(DS.bg, in: Circle())
                        .shadow(color: Color.black.opacity(0.12), radius: 6, y: 2)
                }
                .accessibilityLabel(Text(L("Przesuń pinezkę")))
                .accessibilityInputLabels([Text(L("Przesuń pinezkę")), Text(L("Wybrane miejsce"))])
                .accessibilityValue(Text(mapPosition))
                Spacer()
                locateButton
            }
            .padding(12)
        }
        .overlay(alignment: .topLeading) {
            // Tryb demo (zrzuty z CI): po wybraniu adresu mapa powinna trafić pod pinezkę od razu, bez dosuwania.
            if isPinDemo {
                Text(verbatim: pinDiagnostics)
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(DS.text)
                    .padding(4)
                    .background(DS.bg.opacity(0.8))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    /// Zrzuty z CI po wybraniu adresu pokazują, czy mapa trafiła pod pinezkę od razu, czy trzeba ją było dosuwać.
    private var isPinDemo: Bool {
        guard store.isDemo, let name = router.demoPresentation else { return false }
        return name.hasPrefix("settings-home-picked") || name == "settings-home-cancelled"
    }

    /// Stan pinezki dla zrzutów z CI: czy mapa stoi na wybranym miejscu, ile razy trzeba ją było dosuwać
    /// i co się po kolei działo.
    private var pinDiagnostics: String {
        let state: String = pin.arrived ? "ok" : "--"
        return (["pin \(state) / \(correctionsMade)"] + pinLog).joined(separator: "\n")
    }

    /// Dopisuje zdarzenie do przebiegu pokazywanego na zrzutach z CI. Poza trybem demo nic nie robi.
    private func note(_ text: String) {
        guard store.isDemo else { return }
        let elapsed: TimeInterval = Date().timeIntervalSince(startedAt)
        pinLog.append(String(format: "%5.2f ", elapsed) + text)
        if pinLog.count > 26 {
            pinLog.removeFirst(pinLog.count - 26)
        }
        eventsSinceNote = 0
    }

    /// Stan kadru do przebiegu: odległość miejsca pod pinezką od wybranego, od środka kamery i wysokość kamery.
    private func frameNote(_ underPin: GeoPoint) -> String {
        let off: Int = Int(underPin.distance(to: center).rounded())
        let inset: Int = Int(underPin.distance(to: cameraCenter).rounded())
        return "off\(off) in\(inset) d\(Int(cameraDistance)) s\(Int(visibleSpan))"
    }

    // Te same kroki są w menu na ekranie (Sterowanie głosowe, przełączniki)
    // i w czynnościach VoiceOver. Zmiana skali pozwala także zmniejszyć krok.
    private var mapPosition: String {
        if let shownLabel { return shownLabel }
        return String(format: "%.5f°, %.5f°", center.latitude, center.longitude)
    }

    @ViewBuilder
    private var mapCommands: some View {
        let interval = max(5, visibleSpan / 20)
        let increment: Double = interval < 100 ? 5 : (interval < 950 ? 10 : 100)
        let metres = (interval / increment).rounded() * increment
        let step = Phrases.distance(metres)
        Button(L("Na północ o \(step)")) { shiftPin(north: metres) }
        Button(L("Na południe o \(step)")) { shiftPin(north: -metres) }
        Button(L("Na wschód o \(step)")) { shiftPin(east: metres) }
        Button(L("Na zachód o \(step)")) { shiftPin(east: -metres) }
        Button(L("Przybliż mapę")) { zoom(0.5) }
        Button(L("Oddal mapę")) { zoom(2) }
    }

    private func shiftPin(north: Double = 0, east: Double = 0) {
        let origin = MKMapPoint(coordinate(center))
        let scale = MKMapPointsPerMeterAtLatitude(center.latitude)
        let moved = MKMapPoint(x: origin.x + east * scale, y: origin.y - north * scale).coordinate
        let point = GeoPoint(latitude: moved.latitude, longitude: moved.longitude)
        guard point.isValid else { return }
        hasAnchor = true
        // Przy drobnym ruchu także odświeżamy adres dla VoiceOver.
        labelPoint = nil
        move(to: point, reframe: false, distance: cameraDistance)
    }

    private func zoom(_ factor: Double) {
        guard cameraDistance > 0 else { return }
        hasAnchor = true
        move(to: center, reframe: false, distance: cameraDistance * factor)
    }

    private var locateButton: some View {
        Button {
            Task {
                await useCurrentLocation()
            }
        } label: {
            ZStack {
                if isLocating {
                    ProgressView()
                } else {
                    Image(systemName: "location.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(DS.accent)
                }
            }
            .frame(width: 44, height: 44)
            .background {
                Circle()
                    .fill(DS.bg)
            }
            .overlay {
                Circle()
                    .strokeBorder(DS.lineStrong, lineWidth: DS.hairline)
            }
            .shadow(color: Color.black.opacity(0.12), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .disabled(isLocating)
        .accessibilityLabel(Text(L("Użyj bieżącej lokalizacji")))
    }

    // MARK: Panel

    private var panel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "mappin")
                    .font(DSFont.body)
                    .foregroundStyle(DS.text2)
                    .frame(minWidth: 30, minHeight: 30)
                    .accessibilityHidden(true)
                    .background {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(DS.fill)
                    }
                VStack(alignment: .leading, spacing: 3) {
                    Text(placeTitle)
                        .font(DSFont.bodyStrong)
                        .foregroundStyle(DS.text)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($addressFocused)
                    Text(placeNote)
                        .font(DSFont.secondary)
                        .foregroundStyle(DS.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                let layout = typeSize >= .xxxLarge
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Text(L("Odległość od miejsca"))
                        .font(DSFont.body)
                        .foregroundStyle(DS.text)
                    if typeSize < .xxxLarge { Spacer(minLength: 0) }
                    Text(Phrases.distance(Double(radius)))
                        .font(DSFont.bodyStrong)
                        .monospacedDigit()
                        .foregroundStyle(DS.text)
                        .contentTransition(motionEnabled ? .numericText() : .identity)
                }
                .accessibilityHidden(true)
                Slider(value: $radiusStep, in: 0...Double(AppSettings.homeRadiusOptions.count - 1), step: 1,
                       onEditingChanged: { editing in
                           if !editing {
                               reframeForRadius()
                           }
                       })
                .accessibilityLabel(Text(L("Odległość od miejsca")))
                .accessibilityValue(Text(Phrases.distance(Double(radius))))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: radiusStep = min(radiusStep + 1, Double(AppSettings.homeRadiusOptions.count - 1))
                    case .decrement: radiusStep = max(radiusStep - 1, 0)
                    @unknown default: return
                    }
                    reframeForRadius()
                }
            }
            .selectionHaptics(trigger: radius)
            Button {
                save()
            } label: {
                Text(L("Zapisz"))
            }
            .buttonStyle(DSButtonStyle(kind: .primary))
            .disabled(!hasChanges || !canPlace || trimmedName.isEmpty)
        }
        .padding(.horizontal, DS.margin)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    private var placeTitle: String {
        if !hasChanges, let saved {
            return saved.label ?? L("Zapisana pozycja")
        }
        if !canPlace, !hasAnchor {
            return L("Nie ustawiono")
        }
        return shownLabel ?? L("Wybrane miejsce")
    }

    private var placeNote: String {
        if !hasChanges {
            return L("Zapisane miejsce")
        }
        return L("Przesuń mapę albo dotknij miejsca, żeby ustawić pinezkę. Okrąg to okolica, w której dostaniesz przypomnienie.")
    }

    private var messageBinding: Binding<Bool> {
        Binding(
            get: { message != nil },
            set: { shown in
                if !shown {
                    message = nil
                    offersSystemSettings = false
                }
            }
        )
    }

    // MARK: Start i kamera

    /// Kadr wyjściowy: zapisany dom, a bez niego pozycja telefonu (tylko jeśli aplikacja ma już zgodę) albo cały kraj.
    private func start() {
        guard !didStart else { return }
        startedAt = Date()
        placeName = saved?.displayName ?? (store.savedPlaces.isEmpty ? L("Dom") : "")
        radiusStep = Double(HomePlacePicker.radiusIndex(for: saved?.radius ?? store.settings.homeRadius))
        if let home = saved {
            pin.place(at: home.location)
            label = home.label
            labelPoint = home.location
            hasAnchor = true
            visibleSpan = HomePlacePicker.span(forRadius: radius)
            requestedSpan = visibleSpan
            camera = .region(region(center: home.location, span: visibleSpan))
        } else {
            camera = .region(region(center: HomePlacePicker.fallbackCenter, span: HomePlacePicker.fallbackSpan))
            if location.access == .allowed {
                Task {
                    await showCurrentLocationQuietly()
                }
            }
        }
        didStart = true
    }

    private func showCurrentLocationQuietly() async {
        guard let fix = await location.currentFix(accuracy: 100, timeout: 6), fix.accuracy <= 500 else { return }
        // Użytkownik mógł w tym czasie sam wybrać miejsce — wtedy mapa zostaje tam, gdzie ją ustawił.
        guard !hasAnchor, saved == nil else { return }
        hasAnchor = true
        move(to: fix.location, reframe: true)
    }

    private func track(_ context: MapCameraUpdateContext, _ proxy: MapProxy) {
        guard !mapOffDuty else {
            if store.isDemo {
                if eventsSinceNote == 0 {
                    note("x1 d\(Int(context.camera.distance))")
                }
                eventsSinceNote += 1
            }
            return
        }
        let middle: CLLocationCoordinate2D = context.camera.centerCoordinate
        let framed: CLLocationCoordinate2D = context.region.center
        let cameraPoint = GeoPoint(latitude: middle.latitude, longitude: middle.longitude)
        let framedPoint = GeoPoint(latitude: framed.latitude, longitude: framed.longitude)
        guard cameraPoint.isValid, framedPoint.isValid else { return }
        cameraCenter = cameraPoint
        framedCenter = framedPoint
        cameraDistance = context.camera.distance
        visibleSpan = context.region.span.latitudeDelta * 111_320
        let underPin: GeoPoint = coordinateUnderPin(proxy) ?? framedPoint
        pin.cameraMoved(underPin: underPin,
                        byUser: camera.positionedByUser,
                        tolerance: HomePinSync.tolerance(visibleSpan: visibleSpan),
                        now: Date())
        if pin.held == nil {
            // Mapę ustawia teraz użytkownik, więc jej zbliżenie też jest jego.
            requestedSpan = nil
        }
        if store.isDemo {
            if eventsSinceNote == 0 {
                note("c1 " + frameNote(underPin) + (camera.positionedByUser ? " u" : ""))
            }
            eventsSinceNote += 1
        }
        scheduleLabel()
        settleRequest &+= 1
    }

    /// Miejsce na mapie dokładnie pod grotem pinezki, czyli pod środkiem ekranu mapy.
    private func coordinateUnderPin(_ proxy: MapProxy) -> GeoPoint? {
        guard mapSize.width > 0, mapSize.height > 0 else { return nil }
        let middle = CGPoint(x: mapSize.width / 2, y: mapSize.height / 2)
        guard let found = proxy.convert(middle, from: .local) else { return nil }
        let point = GeoPoint(latitude: found.latitude, longitude: found.longitude)
        return point.isValid ? point : nil
    }

    private func resized(to size: CGSize) {
        let wasMeasured: Bool = mapSize.width > 0 && mapSize.height > 0
        mapSize = size
        note("size \(Int(size.width))x\(Int(size.height))")
        if wasMeasured, pin.held != nil {
            // Obrót, podział ekranu albo wyższy panel: mapa sama przestawia kadr, a miejsce ustawione przez
            // aplikację ma zostać pod pinezką. Gdy mapę prowadzi użytkownik, wybranym miejscem jest po prostu
            // to spod pinezki — nie ma czego trzymać (panel rośnie już przy pierwszym przesunięciu mapy).
            surroundingsChanged()
        } else {
            settleRequest &+= 1
        }
    }

    private func surroundingsChanged() {
        pin.layoutChanged(now: Date())
        note("env")
        settleRequest &+= 1
    }

    /// Mapa stanęła: jeśli pod pinezką jest inne miejsce niż wybrane przez aplikację, mapa dosuwa się do niego.
    private func settle(_ proxy: MapProxy) {
        // Bez pomiaru (mapa jeszcze bez rozmiaru) zostaje środek kamery — tak jak mapa sama go podaje.
        let underPin: GeoPoint = coordinateUnderPin(proxy) ?? cameraCenter
        let tolerance: Double = HomePinSync.tolerance(visibleSpan: visibleSpan)
        let before: GeoPoint = center
        let events: Int = eventsSinceNote
        guard let target = pin.cameraSettled(underPin: underPin, tolerance: tolerance) else {
            note("s\(events) " + frameNote(underPin) + (pin.arrived ? " ok" : " free"))
            if center != before {
                scheduleLabel()
            }
            return
        }
        // Mapa przesuwa się o tyle, o ile miejsce pod pinezką odbiega od wybranego. Zbliżenie zostaje takie,
        // o jakie prosiła aplikacja — wysokość kamery odczytana w trakcie dojazdu bywa przypadkowa.
        let position: MapCameraPosition
        if let span = requestedSpan {
            let middle: GeoPoint = HomePinSync.correctedCameraCenter(camera: framedCenter, underPin: underPin, target: target)
            guard middle.isValid else { return }
            position = .region(region(center: middle, span: span))
        } else {
            let middle: GeoPoint = HomePinSync.correctedCameraCenter(camera: cameraCenter, underPin: underPin, target: target)
            guard middle.isValid, cameraDistance > 0 else { return }
            position = .camera(MapCamera(centerCoordinate: coordinate(middle), distance: cameraDistance))
        }
        note("s\(events) " + frameNote(underPin) + " FIX")
        correctionsMade += 1
        placedAt = Date()
        withAnimation(motionEnabled ? .easeInOut(duration: 0.25) : nil) {
            camera = position
        }
        settleRequest &+= 1
    }

    /// Przenosi pinezkę (czyli środek mapy). `reframe` dobiera kadr do okręgu; bez niego zostaje bieżące zbliżenie.
    private func move(to point: GeoPoint, label known: String? = nil, reframe: Bool, animated: Bool = true, distance: Double? = nil) {
        let span: Double?
        if let distance, distance > 0 {
            span = nil
        } else if reframe {
            span = HomePlacePicker.span(forRadius: radius)
        } else if !canPlace || cameraDistance <= 0 {
            // Dotknięcie mapy oddalonej na cały kraj najpierw przybliża okolicę — pinezkę ustawia się potem.
            span = HomePlacePicker.approachSpan
        } else {
            span = nil
        }
        let position: MapCameraPosition
        if let span {
            position = .region(region(center: point, span: span))
        } else {
            position = .camera(MapCamera(centerCoordinate: coordinate(point), distance: distance ?? cameraDistance))
        }
        if let known {
            label = known
            labelPoint = point
        }
        // Wybór obowiązuje od razu; mapa dopiero do niego jedzie, a po zatrzymaniu ekran sprawdzi, czy trafiła.
        pin.place(at: point)
        requestedSpan = span
        placedAt = Date()
        note("place" + (span == nil ? "" : " span\(Int(span ?? 0))") + (animated ? "" : " now"))
        withAnimation(animated && motionEnabled ? .easeInOut(duration: 0.45) : nil) {
            camera = position
        }
        scheduleLabel()
        settleRequest &+= 1
    }

    /// Po zmianie promienia pokazuje cały okrąg, jeśli przestał się mieścić albo zrobił się ledwo widoczny.
    private func reframeForRadius() {
        guard canPlace || hasAnchor else { return }
        guard HomePlacePicker.shouldReframe(visibleSpan: visibleSpan, radius: radius) else { return }
        move(to: center, reframe: true)
    }

    private func region(center point: GeoPoint, span: Double) -> MKCoordinateRegion {
        MKCoordinateRegion(center: coordinate(point), latitudinalMeters: span, longitudinalMeters: span)
    }

    private func coordinate(_ point: GeoPoint) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)
    }

    // MARK: Opis adresu

    /// Ustala adres miejsca pod pinezką, gdy mapa na chwilę stanie. Opis służy tylko do pokazania w ustawieniach.
    private func scheduleLabel() {
        labelTask?.cancel()
        guard canPlace, !HomePlacePicker.labelStillFits(anchor: labelPoint, center: center) else { return }
        let point: GeoPoint = center
        labelTask = Task {
            try? await Task.sleep(for: .milliseconds(700))
            if Task.isCancelled { return }
            let text: String? = await Self.addressLabel(for: point)
            if Task.isCancelled { return }
            label = text
            labelPoint = text == nil ? nil : point
            adoptLabel(text, for: point)
        }
    }

    /// Miejsce zapisane, zanim adres zdążył się ustalić, dostaje go po fakcie. Opisu wybranego świadomie
    /// (adres z podpowiedzi, wcześniejszy zapis) nic nie nadpisuje bez „Zapisz”.
    private func adoptLabel(_ text: String?, for point: GeoPoint) {
        guard let text, var saved, saved.label == nil || saved.label == L("Zapisana pozycja") else { return }
        guard saved.location.distance(to: point) <= HomePlacePicker.moveTolerance else { return }
        saved.label = text
        store.savePlace(saved)
    }

    // MARK: Akcje

    private func save() {
        guard canPlace, center.isValid, !trimmedName.isEmpty else { return }
        // Subskrypcja mogła wygasnąć już po otwarciu mapy.
        guard saved.map({ store.canUsePlace($0.id) }) ?? store.canAddPlace else {
            showsPro = true
            return
        }
        let name = trimmedName == L("Dom") ? "" : trimmedName
        let place = SavedPlace(location: center, label: shownLabel, savedAt: Date(),
                               id: saved?.id ?? UUID().uuidString, name: name, radius: radius)
        guard store.savePlace(place) else {
            message = L("To miejsce jest już na liście.")
            return
        }
        savedCount += 1
        if let onSaved { onSaved() } else { dismiss() }
    }

    /// Lista podpowiedzi zasłania mapę; od tej chwili mapa jest poza grą aż do końca wyszukiwania.
    private func beginSearch() {
        isSearching = true
        mapOffDuty = true
    }

    private func endSearch() {
        searchFocused = false
        query = ""
        mapOffDuty = false
        withAnimation(motionEnabled ? .easeOut(duration: 0.2) : nil) {
            isSearching = false
        }
    }

    /// „Anuluj”: lista znika dopiero, gdy klawiatura zjedzie, a mapa wróci do kadru sprzed wyszukiwania.
    private func cancelSearch() async {
        guard isSearching, !isClosingSearch else { return }
        isClosingSearch = true
        defer { isClosingSearch = false }
        searchFocused = false
        await keyboardGone()
        restoreMap()
        try? await Task.sleep(for: .milliseconds(150))
        endSearch()
    }

    /// Ustawia mapę z powrotem na wybranym miejscu, w zbliżeniu sprzed wyszukiwania. Pod klawiaturą mapa
    /// zmienia kadr sama i po jej schowaniu sama go nie przywraca.
    private func restoreMap() {
        mapOffDuty = false
        guard cameraDistance > 0, center.isValid else { return }
        // Kadr identyczny z poprzednim mapa uznałaby za już ustawiony — stąd centymetr różnicy.
        restoreFlip.toggle()
        let distance: Double = cameraDistance + (restoreFlip ? 0.01 : -0.01)
        pin.place(at: center)
        requestedSpan = nil
        placedAt = Date()
        note("restore")
        camera = .camera(MapCamera(centerCoordinate: coordinate(center), distance: distance))
        settleRequest &+= 1
    }

    /// Czeka, aż klawiatura zjedzie z ekranu (najwyżej sekundę). Dopóki jest wysunięta, mapa ustawia miejsca
    /// w części, której klawiatura nie zasłania — po jej schowaniu byłyby obok pinezki.
    private func keyboardGone() async {
        // Klawiatura, która dopiero zaczęła się wysuwać, mogła jeszcze nie dać o sobie znać.
        let sinceFocus: TimeInterval = Date().timeIntervalSince(focusedAt)
        if sinceFocus >= 0, sinceFocus < 0.7 {
            try? await Task.sleep(for: .milliseconds(Int((0.7 - sinceFocus) * 1000)))
        }
        guard keyboardShown else { return }
        for _ in 0..<20 where keyboardShown {
            try? await Task.sleep(for: .milliseconds(50))
        }
        try? await Task.sleep(for: .milliseconds(100))
    }

    private func useCurrentLocation() async {
        if location.access == .denied || location.access == .restricted {
            offersSystemSettings = location.access == .denied
            message = L("Aplikacja nie ma dostępu do lokalizacji. Włącz go w ustawieniach systemu albo wpisz adres.")
            return
        }
        isLocating = true
        defer { isLocating = false }
        guard let fix = await location.currentFix(accuracy: 65, timeout: 15) else {
            message = location.access == .allowed
                ? L("Nie udało się ustalić pozycji. Spróbuj ponownie bliżej okna albo wpisz adres.")
                : L("Bez zgody na lokalizację wpisz adres ręcznie.")
            return
        }
        guard fix.accuracy <= 200 else {
            let hint: String = location.isPrecise
                ? L("Spróbuj ponownie bliżej okna albo wpisz adres.")
                : L("Aplikacja ma dostęp tylko do przybliżonej lokalizacji — włącz „Dokładna lokalizacja” w ustawieniach systemu albo wpisz adres.")
            message = L("Odczyt pozycji jest zbyt niedokładny (±\(Phrases.distance(fix.accuracy))). \(hint)")
            return
        }
        hasAnchor = true
        move(to: fix.location, reframe: true)
        addressFocused = true
    }

    /// Wybrana podpowiedź: Mapy Apple zamieniają ją na współrzędne, a pinezka przenosi się w to miejsce.
    private func choose(_ suggestion: AddressCompleter.Suggestion) async {
        guard !isResolving else { return }
        isResolving = true
        defer { isResolving = false }
        do {
            let response: MKLocalSearch.Response = try await MKLocalSearch(request: MKLocalSearch.Request(completion: suggestion.completion)).start()
            guard let item = response.mapItems.first else {
                message = L("Nie znaleziono takiego adresu. Dopisz miasto albo kod pocztowy.")
                return
            }
            await place(item, fallbackLabel: suggestion.title)
        } catch {
            message = L("Nie udało się znaleźć adresu. Sprawdź połączenie z internetem i spróbuj ponownie.")
        }
    }

    /// „Szukaj” na klawiaturze: pierwsza podpowiedź, a gdy ich nie ma — wpisany tekst w całości.
    private func submitQuery() async {
        if let first = completer.suggestions.first {
            await choose(first)
            return
        }
        let text: String = trimmedQuery
        guard text.count >= 3, !isResolving else { return }
        isResolving = true
        defer { isResolving = false }
        guard let request = MKGeocodingRequest(addressString: text) else {
            message = L("Nie znaleziono takiego adresu. Dopisz miasto albo kod pocztowy.")
            return
        }
        do {
            let items: [MKMapItem] = try await request.mapItems
            guard let item = items.first else {
                message = L("Nie znaleziono takiego adresu. Dopisz miasto albo kod pocztowy.")
                return
            }
            await place(item, fallbackLabel: text)
        } catch {
            message = L("Nie udało się znaleźć adresu. Sprawdź połączenie z internetem i spróbuj ponownie.")
        }
    }

    /// Znaleziony adres: najpierw chowa się klawiatura, potem mapa — jeszcze pod listą podpowiedzi — staje
    /// na adresie, i dopiero wtedy lista znika. Ustawiona w trakcie chowania klawiatury mapa trafiałaby obok.
    private func place(_ item: MKMapItem, fallbackLabel: String) async {
        let found: CLLocationCoordinate2D = item.location.coordinate
        let point = GeoPoint(latitude: found.latitude, longitude: found.longitude)
        guard point.isValid else {
            message = L("Nie znaleziono takiego adresu. Dopisz miasto albo kod pocztowy.")
            return
        }
        // „Anuluj” w trakcie szukania adresu: wyszukiwanie już się skończyło i mapa ma zostać, gdzie była.
        guard isSearching, !isClosingSearch else { return }
        searchFocused = false
        await keyboardGone()
        guard isSearching, !isClosingSearch else { return }
        hasAnchor = true
        mapOffDuty = false
        move(to: point, label: Self.label(for: item) ?? fallbackLabel, reframe: true, animated: false)
        // Chwila dla mapy na narysowanie nowego miejsca, zanim odsłoni je lista.
        try? await Task.sleep(for: .milliseconds(150))
        endSearch()
        addressFocused = true
    }

    /// Adres dla współrzędnych — tylko do opisu w ustawieniach; bez niego zostaje „Zapisana pozycja”.
    private static func addressLabel(for point: GeoPoint) async -> String? {
        let place = CLLocation(latitude: point.latitude, longitude: point.longitude)
        guard let request = MKReverseGeocodingRequest(location: place) else { return nil }
        guard let items = try? await request.mapItems, let item = items.first else { return nil }
        return label(for: item)
    }

    private static func label(for item: MKMapItem) -> String? {
        let text: String? = item.address?.shortAddress ?? item.address?.fullAddress
        guard let text else { return nil }
        let oneLine: String = text.split(whereSeparator: \.isNewline).joined(separator: ", ")
        return oneLine.isEmpty ? nil : oneLine
    }
}

// MARK: - Klocki ekranu

/// Pinezka domu nad środkiem mapy. Nieruchoma: to mapa przesuwa się pod nią, a grot wskazuje zapisywany punkt.
private struct HomePin: View {
    /// `false`, gdy mapa jest zbyt oddalona, żeby pinezka cokolwiek dokładnie wskazywała.
    let isActive: Bool

    private static let head: CGFloat = 36
    private static let stem: CGFloat = 12

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.white)
                .frame(width: 7, height: 7)
                .overlay {
                    Circle()
                        .strokeBorder(DS.accentFill, lineWidth: 2)
                }
            VStack(spacing: 0) {
                Image(systemName: "house.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: Self.head, height: Self.head)
                    .background {
                        Circle()
                            .fill(DS.accentFill)
                    }
                    .overlay {
                        Circle()
                            .strokeBorder(Color.white, lineWidth: 2)
                    }
                Rectangle()
                    .fill(DS.accentFill)
                    .frame(width: 3, height: Self.stem)
            }
            .shadow(color: Color.black.opacity(0.22), radius: 4, y: 2)
            // Dolny koniec trzonka trafia dokładnie w środek mapy.
            .offset(y: -(Self.head + Self.stem) / 2)
        }
        .opacity(isActive ? 1 : 0.45)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct SuggestionRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let suggestion: AddressCompleter.Suggestion

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "mappin")
                .font(DSFont.body)
                .foregroundStyle(DS.text3)
                .frame(minWidth: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.title)
                    .font(DSFont.rowTitle)
                    .foregroundStyle(DS.text)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                if !suggestion.subtitle.isEmpty {
                    Text(suggestion.subtitle)
                        .font(DSFont.secondary)
                        .foregroundStyle(DS.text3)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, DS.margin)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: - Podpowiedzi adresów

/// Odbiorca zdarzeń `MKLocalSearchCompleter`. Osobny, zwykły obiekt — tak jak przy `CLLocationManager`.
private final class CompleterDelegate: NSObject, MKLocalSearchCompleterDelegate {
    var onResults: (([MKLocalSearchCompletion]) -> Void)?
    var onFailure: (() -> Void)?

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        onResults?(completer.results)
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        onFailure?()
    }
}

/// Podpowiedzi adresów z Map Apple dla wpisywanego tekstu. Do Map trafia tylko ten tekst i okolica, którą pokazuje mapa.
@MainActor
@Observable
final class AddressCompleter {
    struct Suggestion: Identifiable {
        let id: Int
        let title: String
        let subtitle: String
        let completion: MKLocalSearchCompletion
    }

    enum State: Equatable {
        /// Za mało znaków, żeby pytać.
        case idle
        case searching
        case results
        case empty
        case failed
    }

    /// Od tylu znaków zaczynają się podpowiedzi.
    static let minimumLength: Int = 2

    private(set) var suggestions: [Suggestion] = []
    private(set) var state: State = .idle

    @ObservationIgnored private let completer: MKLocalSearchCompleter = MKLocalSearchCompleter()
    @ObservationIgnored private let delegate: CompleterDelegate = CompleterDelegate()

    init() {
        completer.resultTypes = .address
        // Obiekt powstaje na głównym wątku, więc tam też system woła odbiorcę zdarzeń.
        delegate.onResults = { [weak self] results in
            MainActor.assumeIsolated {
                if let model = self {
                    model.accept(results)
                }
            }
        }
        delegate.onFailure = { [weak self] in
            MainActor.assumeIsolated {
                if let model = self {
                    model.fail()
                }
            }
        }
        completer.delegate = delegate
    }

    /// Nowy tekst z pola wyszukiwania. `region` przybliża wyniki do okolicy widocznej na mapie.
    func update(_ text: String, around region: MKCoordinateRegion?) {
        let fragment: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard fragment.count >= Self.minimumLength else {
            completer.cancel()
            suggestions = []
            state = .idle
            return
        }
        if let region {
            completer.region = region
        }
        if suggestions.isEmpty {
            state = .searching
        }
        completer.queryFragment = fragment
    }

    private func accept(_ results: [MKLocalSearchCompletion]) {
        guard state != .idle else { return }
        var items: [Suggestion] = []
        for (index, result) in results.prefix(12).enumerated() {
            items.append(Suggestion(id: index, title: result.title, subtitle: result.subtitle, completion: result))
        }
        suggestions = items
        state = items.isEmpty ? .empty : .results
    }

    private func fail() {
        guard state != .idle, suggestions.isEmpty else { return }
        state = .failed
    }
}
