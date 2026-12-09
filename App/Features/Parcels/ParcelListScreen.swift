import SwiftUI
import ParcelKit
import ParcelAppCore

/// Ekran główny: lista paczek ze skórkami przewoźników, filtrami, sortowaniem i grupowaniem.
struct ParcelListScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.motionEnabled) private var motionEnabled
    @Namespace private var zoomNamespace
    @State private var searchText: String = ""
    @State private var renameTarget: ParcelRowModel?
    @State private var shareTarget: ShareTarget?
    @State private var refresher = PullRefreshModel()

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.parcelPath) {
            listContent
                .navigationTitle(L("Paczki"))
                .toolbarTitleDisplayMode(.inlineLarge)
                .navigationDestination(for: ParcelLink.self) { link in
                    ParcelDetailScreen(parcelID: link.id)
                        .navigationTransition(.zoom(sourceID: link.id, in: zoomNamespace))
                }
                .toolbar {
                    toolbarContent
                }
                .searchable(text: $searchText, prompt: Text(L("Szukaj paczki, nadawcy, numeru")))
                .onChange(of: searchText) { _, value in
                    store.setSearchText(value)
                }
                .sheet(isPresented: $router.showsAddParcel) {
                    AddParcelSheet()
                }
                .sheet(item: $renameTarget) { row in
                    RenameSheet(parcelID: row.id, currentName: row.hasCustomName ? row.title : "", suggestion: row.title)
                }
                .sheet(item: $shareTarget) { target in
                    ShareParcelSheet(parcelID: target.id)
                }
        }
    }

    // MARK: Lista

    private var listContent: some View {
        List {
            if refresher.isRefreshing {
                PullRefreshRow()
                    .dsListRow()
            }
            if !store.accountsNeedingLogin.isEmpty {
                LoginNeededBanner()
                    .dsListRow()
            }
            if store.snapshot.isEmpty {
                EmptyParcelsView()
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
                        rowView(row)
                    }
                }
            }
            listFooter
                .dsListRow()
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 10)
        // Własny gest zamiast `refreshable`: systemowy wskaźnik rysuje pasek nawigacji
        // i przy tym układzie tytułu wypada on na polu wyszukiwania. Modyfikator stoi przed
        // nagłówkiem z filtrami, bo śledzi pierwszy przewijany widok w swoim poddrzewie —
        // a filtry przewijają się w poziomie.
        .pullToRefresh(refresher) {
            await refreshNow()
        }
        .dsScreenBackground()
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                // Przy pierwszym uruchomieniu (bez paczek i numerów) filtry nie mają czego filtrować.
                if !store.parcels.isEmpty || !store.profiles.isEmpty {
                    FilterChipsBar()
                }
            }
            .frame(maxWidth: .infinity)
            .pullRefreshProgress(refresher)
        }
        .animation(motionEnabled ? Animation.snappy(duration: 0.35) : nil, value: store.snapshot)
        .selectionHaptics(trigger: store.listPrefs)
    }

    private func rowView(_ row: ParcelRowModel) -> some View {
        Button {
            router.parcelPath.append(ParcelLink(id: row.id))
        } label: {
            ParcelRow(row: row)
        }
        .buttonStyle(RowButtonStyle())
        .matchedTransitionSource(id: row.id, in: zoomNamespace)
        .dsListRow()
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button {
                toggleHidden(row)
            } label: {
                Label(row.isHidden ? L("Pokaż") : L("Ukryj"), systemImage: row.isHidden ? "eye" : "eye.slash")
            }
            .tint(DS.text3)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button {
                renameTarget = row
            } label: {
                Label(L("Nazwa"), systemImage: "pencil")
            }
            .tint(DS.accentFill)
        }
        .contextMenu {
            rowMenu(row)
        }
    }

    @ViewBuilder
    private func rowMenu(_ row: ParcelRowModel) -> some View {
        Button {
            shareTarget = ShareTarget(id: row.id)
        } label: {
            Label(L("Udostępnij paczkę"), systemImage: "square.and.arrow.up")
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
            UIPasteboard.general.string = row.trackingNumber
        } label: {
            Label(L("Kopiuj numer przesyłki"), systemImage: "doc.on.doc")
        }
        if let code = row.pickupCode {
            Button {
                UIPasteboard.general.string = code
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
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        // Dotknięcie stopki sprawdza paczki od razu — także jako czynność VoiceOver,
        // bo własny gest nie ma systemowego odpowiednika dla czytnika ekranu.
        Button {
            refresher.start(animated: motionEnabled) {
                await refreshNow()
            }
        } label: {
            RefreshStatusLine()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text(L("Sprawdza paczki teraz")))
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
        }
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
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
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
        guard section.id.hasPrefix("status:") else { return nil }
        return section.rows.first?.status
    }
}

/// Informacja, kiedy ostatnio sprawdzano paczki.
struct RefreshStatusLine: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        HStack(spacing: 6) {
            if store.isRefreshing {
                ProgressView()
                    .controlSize(.small)
                Text(L("Sprawdzam paczki…"))
            } else if let date = store.lastRefreshAt {
                TimelineView(.periodic(from: Date(), by: 30)) { context in
                    Text(L("Sprawdzono \(DayFormatter().ago(date, now: context.date))"))
                }
            } else if store.isDemo {
                Text(L("Tryb demo — przykładowe dane"))
            }
        }
        .font(DSFont.meta)
        .foregroundStyle(DS.text4)
        .frame(maxWidth: .infinity)
        .padding(.top, 18)
        .padding(.bottom, 8)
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
                    .lineLimit(2)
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
