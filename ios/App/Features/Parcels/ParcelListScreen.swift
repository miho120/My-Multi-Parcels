import SwiftUI
import ParcelKit
import ParcelAppCore

/// Wspólna akcja listy i szczegółów. Dotyk jest sygnalizowany na ekranie nadrzędnym,
/// bo oznaczenie może natychmiast przenieść paczkę poza bieżący filtr.
struct ParcelMarkButton: View {
    enum Mark {
        case pickup(pending: Bool)
        case problem(resolved: Bool)
    }

    @Environment(AppStore.self) private var store
    @Environment(\.motionEnabled) private var motionEnabled
    let parcelID: String
    let mark: Mark
    @Binding var changeCount: Int

    var body: some View {
        Button {
            withMotion(motionEnabled) {
                switch mark {
                case .pickup(let pending): store.setPickedUp(parcelID, pickedUp: !pending)
                case .problem(let resolved): store.setProblemResolved(parcelID, resolved: !resolved)
                }
            }
            changeCount += 1
        } label: {
            switch mark {
            case .pickup(let pending):
                Label(pending ? L("Cofnij oznaczenie") : L("Oznacz jako odebraną"),
                      systemImage: pending ? "arrow.uturn.backward" : "checkmark.circle")
            case .problem(let resolved):
                Label(resolved ? L("Cofnij rozwiązanie") : L("Problem rozwiązany"),
                      systemImage: resolved ? "arrow.uturn.backward" : "checkmark.circle")
            }
        }
    }
}

private extension ParcelRowModel {
    var markAction: ParcelMarkButton.Mark? {
        if canMarkPickedUp || isPickupPending { return .pickup(pending: isPickupPending) }
        if canResolveProblem || isProblemResolved { return .problem(resolved: isProblemResolved) }
        return nil
    }
}

/// Ekran główny: lista paczek ze skórkami przewoźników, filtrami, sortowaniem i grupowaniem.
struct ParcelListScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.motionEnabled) private var motionEnabled
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Namespace private var zoomNamespace
    @State private var searchText: String = ""
    @State private var isSearching = false
    @State private var renameTarget: ParcelRowModel?
    @State private var shareTarget: ShareTarget?
    @State private var markChangeCount = 0
    @State private var refresher = PullRefreshModel()
    @State private var columns: NavigationSplitViewVisibility = .all

    private var isBusy: Bool {
        renameTarget != nil || shareTarget != nil || isSearching || !searchText.isEmpty
    }

    var body: some View {
        @Bindable var router = router
        // Arkusze i tekst wyszukiwania należą do całej zakładki, a nie do jednego z układów:
        // zostają na miejscu, gdy okno zmienia szerokość (obrót, otwarcie iPhone'a Duo, okna na iPadzie).
        AdaptiveColumns { isWide in
            if isWide {
                // Szeroko: lista z lewej, szczegóły wybranej paczki z prawej. Systemowy widok dzielony
                // sam układa paski — także pionowo na iPhonie Duo — i zgadza się z paskiem zakładek iPada.
                NavigationSplitView(columnVisibility: $columns) {
                    listColumn(isWide: true)
                        .navigationSplitViewColumnWidth(min: 320, ideal: 400, max: 480)
                } detail: {
                    NavigationStack {
                        detailColumn
                    }
                }
                .navigationSplitViewStyle(.balanced)
            } else {
                // Wąsko: jedna kolumna, szczegóły wsuwają się na listę.
                NavigationStack(path: $router.parcelPath) {
                    listColumn(isWide: false)
                        .navigationDestination(for: ParcelLink.self) { link in
                            if motionEnabled {
                                ParcelDetailScreen(parcelID: link.id)
                                    .navigationTransition(.zoom(sourceID: link.id, in: zoomNamespace))
                            } else {
                                ParcelDetailScreen(parcelID: link.id)
                            }
                        }
                }
            }
        }
        .selectionHaptics(trigger: markChangeCount)
        .modifier(WhatsNewAfterUpdate(isBusy: isBusy))
        .modifier(ReviewAfterDelivery(isBusy: isBusy))
        .sheet(isPresented: $router.showsAddParcel) {
            AddParcelSheet()
        }
        .sheet(item: $renameTarget) { row in
            RenameSheet(parcelID: row.id, currentName: row.hasCustomName ? row.title : "", suggestion: row.title)
        }
        .sheet(item: $shareTarget) { target in
            ShareParcelSheet(parcelID: target.id)
        }
        .onChange(of: router.demoPresentation, initial: true) { _, name in
            // Tryb demo: szczegóły na całą szerokość, jak po schowaniu listy przyciskiem paska bocznego.
            if name == "detail-wide" {
                columns = .detailOnly
            }
        }
    }

    /// Kolumna z listą: ta sama w obu układach, różni się tylko zaznaczeniem wybranej paczki.
    private func listColumn(isWide: Bool) -> some View {
        listContent(isWide: isWide)
            .navigationTitle(L("Paczki"))
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                toolbarContent
            }
            // Częściowe odsłanianie wyszukiwarki przy wolnym przewijaniu zmieniało
            // górny margines listy i przesuwało przypięte zakładki w obie strony.
            .searchable(text: $searchText, isPresented: $isSearching,
                        placement: .navigationBarDrawer(displayMode: .always),
                        prompt: typeSize >= .xxLarge || isWide ? nil : Text(L("Szukaj paczki, nadawcy, numeru")))
            .onChange(of: searchText) { _, value in
                store.setSearchText(value)
            }
    }

    /// Prawa kolumna układu szerokiego: szczegóły paczki wskazanej przez router albo podpowiedź.
    /// Wybór trzyma ten sam `router.parcelPath`, którym w wąskim układzie steruje stos — dlatego
    /// widżet, powiadomienie i zwężenie okna trafiają na tę samą paczkę.
    @ViewBuilder
    private var detailColumn: some View {
        if let link = router.parcelPath.last, store.tracked(link.id) != nil {
            ParcelDetailScreen(parcelID: link.id)
                .id(link.id)
        } else {
            NoParcelSelectedView(hasParcels: !store.snapshot.isEmpty)
        }
    }

    // MARK: Lista

    private var hasFilters: Bool { !store.parcels.isEmpty || !store.profiles.isEmpty }
    private var showsRefresh: Bool {
        refresher.isRefreshing || store.isRefreshing || store.refreshProgress != nil
            || (store.isDemo && router.demoPresentation == "list-sync")
    }

    private var inlineFilters: Bool { hasFilters && typeSize.isAccessibilitySize }

    @ViewBuilder
    private func listContent(isWide: Bool) -> some View {
        if store.isDemo {
            ScrollViewReader { proxy in
                parcelList(isWide: isWide)
                    .task(id: router.demoAnchor) {
                        guard router.demoAnchor == "parcelFooter" else { return }
                        try? await Task.sleep(for: .milliseconds(500))
                        if !Task.isCancelled { proxy.scrollTo("parcelFooter", anchor: .bottom) }
                    }
            }
        } else {
            parcelList(isWide: isWide)
        }
    }

    private func parcelList(isWide: Bool) -> some View {
        List {
            // W dużym tekście nagłówek przewija się z listą. W poziomie mieści się wtedy cała paczka.
            if inlineFilters {
                FilterChipsBar()
                    .dsListRow()
            }
            if !store.accountsNeedingLogin.isEmpty {
                LoginNeededBanner()
                    .dsListRow()
            }
            if store.snapshot.isEmpty {
                EmptyParcelsView()
                    .opacity(showsRefresh ? 0 : 1)
                    .allowsHitTesting(!showsRefresh)
                    .accessibilityHidden(showsRefresh)
                    .dsListRow()
            }
            // Nagłówki grup to zwykłe wiersze: odstępy ustala projekt, a nie systemowy styl sekcji.
            ForEach(store.snapshot.sections) { section in
                if store.listPrefs.grouping != .none {
                    ParcelSectionHeader(section: section, direction: store.listPrefs.direction) {
                        withMotion(motionEnabled) {
                            store.toggleSection(section.id)
                        }
                    }
                    .dsListRow()
                }
                if !section.isCollapsed {
                    ForEach(section.rows) { row in
                        rowView(row, isSelected: isWide && router.parcelPath.last?.id == row.id)
                    }
                }
            }
            listFooter
                .dsListRow()
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 10)
        .animation(motionEnabled ? Animation.snappy(duration: 0.35) : nil, value: store.snapshot)
        // Własny gest zamiast `refreshable`: systemowy wskaźnik rysuje pasek nawigacji
        // i przy tym układzie tytułu wypada on na polu wyszukiwania. Modyfikator stoi przed
        // nagłówkiem z filtrami, bo śledzi pierwszy przewijany widok w swoim poddrzewie —
        // a filtry przewijają się w poziomie.
        .pullToRefresh(refresher) {
            await refreshNow()
        }
        .dsScreenBackground()
        // Zakładki, filtry i linia należą do tej samej krawędzi przewijania co pasek nawigacji.
        // Jednolite rozmycie do dolnej krawędzi. Gradient odsłania tekst wierszy za filtrami.
        .scrollEdgeEffectStyle(.hard, for: .top)
        .safeAreaBar(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                if hasFilters && !inlineFilters {
                    FilterChipsBar()
                }
                ParcelRefreshLine(model: refresher, isRefreshing: showsRefresh)
            }
            .frame(maxWidth: .infinity)
            .background {
                if reduceTransparency || contrast == .increased {
                    DS.bg
                }
            }
        }
        .selectionHaptics(trigger: store.listPrefs)
    }

    private func rowView(_ row: ParcelRowModel, isSelected: Bool) -> some View {
        Button {
            // Jedna paczka naraz: w wąskim układzie to wsunięcie szczegółów, w szerokim — zmiana wyboru.
            router.parcelPath = [ParcelLink(id: row.id)]
        } label: {
            ParcelRow(row: row)
        }
        .buttonStyle(RowButtonStyle())
        .matchedTransitionSource(id: row.id, in: zoomNamespace)
        .dsListRow(isSelected: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        // Ten sam zestaw co w menu długiego naciśnięcia, również bez gestów przesuwania.
        .accessibilityActions {
            rowMenu(row)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if !voiceOver {
                Button {
                    toggleHidden(row)
                } label: {
                    Label(row.isHidden ? L("Pokaż") : L("Ukryj"), systemImage: row.isHidden ? "eye" : "eye.slash")
                }
                .tint(DS.text3)
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if !voiceOver {
                if let mark = row.markAction {
                    ParcelMarkButton(parcelID: row.id, mark: mark, changeCount: $markChangeCount)
                        .tint(DS.accentFill)
                }
                Button {
                    renameTarget = row
                } label: {
                    Label(L("Nazwa"), systemImage: "pencil")
                }
                .tint(row.markAction != nil ? DS.text3 : DS.accentFill)
            }
        }
        .contextMenu {
            rowMenu(row)
        }
    }

    @ViewBuilder
    private func rowMenu(_ row: ParcelRowModel) -> some View {
        if let mark = row.markAction {
            ParcelMarkButton(parcelID: row.id, mark: mark, changeCount: $markChangeCount)
        }
        if !row.isPickupPending {
            Button {
                shareTarget = ShareTarget(id: row.id)
            } label: {
                Label(L("Udostępnij paczkę"), systemImage: "square.and.arrow.up")
            }
        }
        Button {
            renameTarget = row
        } label: {
            Label(L("Zmień nazwę"), systemImage: "pencil")
        }
        Button {
            toggleHidden(row)
        } label: {
            Label(row.isHidden ? L("Pokaż na liście") : L("Ukryj paczkę"), systemImage: row.isHidden ? "eye" : "eye.slash")
        }
        Button {
            AppClipboard.copy(row.trackingNumber)
        } label: {
            Label(L("Kopiuj numer przesyłki"), systemImage: "doc.on.doc")
        }
        if !row.isPickupPending, let code = row.pickupCode {
            Button {
                AppClipboard.copy(code)
            } label: {
                Label(row.direction == .outgoing ? L("Kopiuj kod nadania") : L("Kopiuj kod odbioru"), systemImage: "key")
            }
        }
        if row.isManual {
            Button(role: .destructive) {
                withMotion(motionEnabled) {
                    store.removeManualParcel(row.id)
                }
            } label: {
                Label(L("Usuń paczkę"), systemImage: "trash")
            }
        }
    }

    private func refreshNow() async {
        _ = await store.refresh(reason: .manual)
    }

    private func toggleHidden(_ row: ParcelRowModel) {
        withMotion(motionEnabled) {
            store.setHidden(row.id, !row.isHidden)
        }
    }

    /// Stopka listy: przełącznik ukrytych paczek z bieżącego widoku (w obie strony) i czas ostatniego sprawdzenia.
    @ViewBuilder
    private var listFooter: some View {
        let hidden: Int = store.snapshot.hiddenInViewCount
        if hidden > 0 {
            let shown: Bool = store.listPrefs.showHidden
            Button {
                withMotion(motionEnabled) {
                    store.updateListPrefs { $0.showHidden.toggle() }
                }
            } label: {
                Label(shown ? L("Ukryte: \(hidden) — schowaj") : L("Ukryte: \(hidden) — pokaż"),
                      systemImage: shown ? "eye" : "eye.slash")
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text3)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 14)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        // Dotknięcie stopki sprawdza paczki od razu — także jako czynność VoiceOver,
        // bo własny gest nie ma systemowego odpowiednika dla czytnika ekranu.
        Button {
            refresher.start {
                await refreshNow()
            }
        } label: {
            RefreshStatusLine()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(showsRefresh)
        .accessibilityInputLabels([Text(L("Odśwież"))])
        .accessibilityHint(Text(L("Sprawdza paczki teraz")))
        .id("parcelFooter")
    }

    // MARK: Pasek narzędzi

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            ListOptionsMenu()
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                router.showsAddParcel = true
            } label: {
                Label(L("Dodaj paczkę"), systemImage: "plus")
            }
            .keyboardShortcut("n", modifiers: .command)
        }
    }
}

/// Prawa kolumna, gdy żadna paczka nie jest wybrana (iPad, otwarty iPhone Duo).
struct NoParcelSelectedView: View {
    let hasParcels: Bool

    var body: some View {
        Group {
            if hasParcels {
                ContentUnavailableView(L("Wybierz paczkę"), systemImage: "shippingbox",
                                       description: Text(L("Szczegóły wybranej paczki pojawią się tutaj.")))
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dsScreenBackground()
    }
}

/// Nagłówek grupy: znak, tytuł, licznik i zwijanie.
struct ParcelSectionHeader: View {
    let section: ParcelSection
    var direction: ParcelDirection = .incoming
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 7) {
                icon
                DSSectionLabel(title: section.title, count: section.rows.count)
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(DS.text4)
                    .rotationEffect(.degrees(section.isCollapsed ? -90 : 0))
            }
            .padding(.horizontal, DS.margin)
            .padding(.top, 16)
            .padding(.bottom, 5)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
        .accessibilityLabel(Text(section.title))
        .accessibilityValue(Text(LN("parcels", section.rows.count)))
        .accessibilityHint(Text(section.isCollapsed ? L("Pokaż") : L("Ukryj")))
        .accessibilityInputLabels([Text(section.title)])
    }

    /// Znak grupy: status (dla grup po statusie), znak przewoźnika albo kropka numeru.
    @ViewBuilder
    private var icon: some View {
        if let carrier = section.carrier {
            CarrierIcon(carrier: carrier, size: 18)
        } else if let hex = section.colorHex {
            Circle()
                .fill(Color(hex: hex))
                .frame(width: 8, height: 8)
        } else if let status = sectionStatus {
            StatusRing(status: status, direction: direction, size: 13)
        } else if let symbol = section.symbol {
            Image(systemName: symbol)
                .font(DSFont.meta)
                .foregroundStyle(DS.text3)
        }
    }

    /// Status reprezentujący grupę „po statusie” (identyfikator sekcji to `status:<ranga>`).
    private var sectionStatus: ParcelStatus? {
        guard section.id.hasPrefix("status:"), let row = section.rows.first,
              !row.isPickupPending else { return nil }
        return row.status
    }
}

/// Informacja, kiedy ostatnio sprawdzano paczki.
struct RefreshStatusLine: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        HStack(spacing: 6) {
            if let date = store.lastRefreshAt {
                TimelineView(.periodic(from: Date(), by: 30)) { context in
                    Text(L("Sprawdzono \(DayFormatter().ago(date, now: context.date))"))
                }
            } else if store.isDemo {
                Text(L("Tryb demo — przykładowe dane"))
            } else {
                Text(L("Odśwież"))
            }
        }
        .font(DSFont.meta)
        .foregroundStyle(DS.text3)
        .frame(maxWidth: .infinity)
        .padding(.top, 18)
        .padding(.bottom, 8)
        .frame(minHeight: 44)
    }
}

/// Wiersz-ostrzeżenie: któreś konto wymaga ponownego logowania.
struct LoginNeededBanner: View {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router

    var body: some View {
        Button {
            router.tab = .numbers
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(DSFont.bodyStrong)
                    .foregroundStyle(DS.amberText)
                Text(message)
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(DS.text4)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .dsCard(radius: DS.controlRadius)
            .padding(.horizontal, DS.margin - 2)
            .padding(.top, 4)
            .padding(.bottom, 2)
        }
        .buttonStyle(.plain)
    }

    private var message: String {
        let carriers: [String] = store.accountsNeedingLogin.map { $0.carrier.displayName }
        var unique: [String] = []
        for name in carriers where !unique.contains(name) {
            unique.append(name)
        }
        let names: String = unique.joined(separator: ", ")
        return unique.count == 1 ? L("\(names) wymaga ponownego logowania") : L("\(names) wymagają ponownego logowania")
    }
}
