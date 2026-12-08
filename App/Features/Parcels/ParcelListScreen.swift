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

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.parcelPath) {
            listContent
                .navigationTitle("Paczki")
                .navigationDestination(for: ParcelLink.self) { link in
                    ParcelDetailScreen(parcelID: link.id)
                        .navigationTransition(.zoom(sourceID: link.id, in: zoomNamespace))
                }
                .toolbar {
                    toolbarContent
                }
                .searchable(text: $searchText, prompt: Text("Szukaj paczki, nadawcy, numeru"))
                .onChange(of: searchText) { _, value in
                    store.setSearchText(value)
                }
                .sheet(isPresented: $router.showsAddParcel) {
                    AddParcelSheet()
                }
                .sheet(item: $renameTarget) { row in
                    RenameSheet(parcelID: row.id, currentName: row.hasCustomName ? row.title : "", suggestion: row.title)
                }
        }
    }

    // MARK: Lista

    private var listContent: some View {
        List {
            if !store.accountsNeedingLogin.isEmpty {
                LoginNeededBanner()
                    .plainCardRow()
            }
            if store.snapshot.isEmpty {
                EmptyParcelsView()
                    .plainCardRow()
            }
            ForEach(store.snapshot.sections) { section in
                Section {
                    if !section.isCollapsed {
                        ForEach(section.rows) { row in
                            rowView(row)
                        }
                    }
                } header: {
                    if store.listPrefs.grouping != .none {
                        ParcelSectionHeader(section: section) {
                            withMotion(motionEnabled) {
                                store.toggleSection(section.id)
                            }
                        }
                    }
                }
            }
            listFooter
                .plainCardRow()
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background {
            Theme.screenBackground.ignoresSafeArea()
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            // Przy pierwszym uruchomieniu (bez paczek i numerów) filtry nie mają czego filtrować.
            if !store.parcels.isEmpty || !store.profiles.isEmpty {
                FilterChipsBar()
            }
        }
        .refreshable {
            _ = await store.refresh(reason: .manual)
        }
        .animation(motionEnabled ? Animation.snappy(duration: 0.35) : nil, value: store.snapshot)
        .selectionHaptics(trigger: store.listPrefs)
    }

    private func rowView(_ row: ParcelRowModel) -> some View {
        Button {
            router.parcelPath.append(ParcelLink(id: row.id))
        } label: {
            ParcelCard(row: row)
        }
        .buttonStyle(CardButtonStyle())
        .matchedTransitionSource(id: row.id, in: zoomNamespace)
        .plainCardRow()
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button {
                toggleHidden(row)
            } label: {
                Label(row.isHidden ? "Pokaż" : "Ukryj", systemImage: row.isHidden ? "eye" : "eye.slash")
            }
            .tint(Color.gray)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button {
                renameTarget = row
            } label: {
                Label("Nazwa", systemImage: "pencil")
            }
            .tint(Color.indigo)
        }
        .contextMenu {
            rowMenu(row)
        }
    }

    @ViewBuilder
    private func rowMenu(_ row: ParcelRowModel) -> some View {
        Button {
            renameTarget = row
        } label: {
            Label("Zmień nazwę", systemImage: "pencil")
        }
        Button {
            toggleHidden(row)
        } label: {
            Label(row.isHidden ? "Pokaż na liście" : "Ukryj paczkę", systemImage: row.isHidden ? "eye" : "eye.slash")
        }
        Button {
            UIPasteboard.general.string = row.trackingNumber
        } label: {
            Label("Kopiuj numer przesyłki", systemImage: "doc.on.doc")
        }
        if let code = row.pickupCode {
            Button {
                UIPasteboard.general.string = code
            } label: {
                Label("Kopiuj kod odbioru", systemImage: "key")
            }
        }
        if row.isManual {
            Button(role: .destructive) {
                withMotion(motionEnabled) {
                    store.removeManualParcel(row.id)
                }
            } label: {
                Label("Usuń paczkę", systemImage: "trash")
            }
        }
    }

    private func toggleHidden(_ row: ParcelRowModel) {
        withMotion(motionEnabled) {
            store.setHidden(row.id, !row.isHidden)
        }
    }

    @ViewBuilder
    private var listFooter: some View {
        if store.snapshot.hiddenCount > 0 && !store.listPrefs.showHidden {
            Button {
                withMotion(motionEnabled) {
                    store.updateListPrefs { $0.showHidden = true }
                }
            } label: {
                Label("Ukryte: \(store.snapshot.hiddenCount) — pokaż", systemImage: "eye.slash")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
        }
        RefreshStatusLine()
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
                Label("Dodaj paczkę", systemImage: "plus")
            }
        }
    }
}

extension View {
    /// Wiersz listy bez separatorów i tła — treść sama rysuje kartę.
    func plainCardRow() -> some View {
        self
            .listRowInsets(EdgeInsets(top: 6, leading: Theme.screenPadding, bottom: 6, trailing: Theme.screenPadding))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

/// Lekkie „wciśnięcie” karty przy dotknięciu.
struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}

/// Nagłówek grupy: znak, tytuł, licznik i zwijanie.
struct ParcelSectionHeader: View {
    let section: ParcelSection
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                icon
                Text(section.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text("\(section.rows.count)")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(section.isCollapsed ? -90 : 0))
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .textCase(nil)
    }

    @ViewBuilder
    private var icon: some View {
        if let carrier = section.carrier {
            CarrierDot(carrier: carrier, size: 24)
        } else if let hex = section.colorHex {
            Circle()
                .fill(Color(hex: hex).gradient)
                .frame(width: 14, height: 14)
        } else if let symbol = section.symbol {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
        }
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
                Text("Sprawdzam paczki…")
            } else if let date = store.lastRefreshAt {
                Image(systemName: "checkmark.circle")
                TimelineView(.periodic(from: Date(), by: 30)) { context in
                    Text("Sprawdzono \(DayFormatter().ago(date, now: context.date))")
                }
            } else if store.isDemo {
                Image(systemName: "sparkles")
                Text("Tryb demo — przykładowe dane")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }
}

/// Baner: któreś konto wymaga ponownego logowania.
struct LoginNeededBanner: View {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router

    var body: some View {
        Button {
            router.tab = .numbers
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.badge.key.fill")
                    .font(.title3)
                    .foregroundStyle(Color.orange)
                    .symbolEffect(.wiggle, options: .nonRepeating)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Wymagane ponowne logowanie")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(names)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(Theme.cardPadding)
            .background {
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .fill(Color.orange.opacity(0.14))
            }
        }
        .buttonStyle(CardButtonStyle())
    }

    private var names: String {
        let carriers: [String] = store.accountsNeedingLogin.map { $0.carrier.displayName }
        var unique: [String] = []
        for name in carriers where !unique.contains(name) {
            unique.append(name)
        }
        return unique.joined(separator: ", ")
    }
}
