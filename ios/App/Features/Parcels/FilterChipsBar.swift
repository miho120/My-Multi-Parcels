import SwiftUI
import ParcelKit
import ParcelAppCore

/// Nagłówek listy: zakładki „Odbierane | Wysłane”, a pod nimi chipy zakresu statusów i numerów telefonów.
struct FilterChipsBar: View {
    @Environment(AppStore.self) private var store
    @Environment(\.motionEnabled) private var motionEnabled
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if typeSize >= .xxLarge {
                ScrollView(.horizontal) {
                    directionTabs
                }
                .scrollIndicators(.hidden)
                .defaultScrollAnchor(store.listPrefs.direction == .outgoing ? .trailing : .leading)
            } else {
                directionTabs
            }
            chips
        }
        .background {
            DS.bg
        }
    }

    // MARK: Kierunek

    private var directionTabs: some View {
        HStack(spacing: 4) {
            ForEach(ParcelDirection.allCases, id: \.self) { direction in
                TextTab(title: direction.title,
                        count: store.snapshot.directionCounts[direction] ?? 0,
                        isOn: store.listPrefs.direction == direction) {
                    withMotion(motionEnabled) {
                        store.updateListPrefs { prefs in
                            prefs.direction = direction
                        }
                    }
                }
                .accessibilityLabel(Text(direction.title))
                .accessibilityValue(Text(LN("parcels", store.snapshot.directionCounts[direction] ?? 0)))
                .accessibilityInputLabels([Text(direction.title)])
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, DS.margin - 6)
        .padding(.top, 4)
    }

    // MARK: Chipy

    private var chips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(StatusScope.allCases, id: \.self) { scope in
                        scopeChip(scope)
                            .id(scope)
                    }
                    if !store.profiles.isEmpty {
                        Rectangle()
                            .fill(DS.lineStrong)
                            .frame(width: 1, height: 18)
                            .padding(.horizontal, 4)
                        ForEach(store.profiles) { profile in
                            profileChip(profile)
                        }
                    }
                }
                .padding(.horizontal, DS.margin)
                .padding(.top, 8)
                .padding(.bottom, 10)
            }
            .scrollIndicators(.hidden)
            .onChange(of: store.listPrefs.scope, initial: true) { _, scope in
                // Wybrany zakres ma być widoczny także po przywróceniu zapisanego stanu listy.
                withMotion(motionEnabled) {
                    proxy.scrollTo(scope, anchor: .center)
                }
            }
        }
    }

    private func scopeChip(_ scope: StatusScope) -> some View {
        let selected: Bool = store.listPrefs.scope == scope
        let count: Int = store.snapshot.scopeCounts[scope] ?? 0
        let showsCount: Bool = count > 0 && scope != .active && scope != .all
        return FilterChip(isOn: selected) {
            withMotion(motionEnabled) {
                store.updateListPrefs { $0.scope = scope }
            }
        } content: {
            Text(scope.title(for: store.listPrefs.direction))
            if showsCount {
                Text("\(count)")
                    .monospacedDigit()
                    .contentTransition(motionEnabled ? .numericText() : .identity)
            }
        }
        .accessibilityLabel(Text(scope.title(for: store.listPrefs.direction)))
        .accessibilityValue(Text(LN("parcels", count)))
        .accessibilityInputLabels([Text(scope.title(for: store.listPrefs.direction))])
    }

    /// Chip numeru: dotknięcie włącza albo wyłącza paczki tego numeru na liście.
    private func profileChip(_ profile: PhoneProfile) -> some View {
        let enabled: Bool = profile.isEnabled
        return Button {
            withMotion(motionEnabled) {
                store.setProfileEnabled(profile.id, !enabled)
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(enabled ? profile.color : DS.text4)
                    .frame(width: 7, height: 7)
                Text(profile.displayName)
                    .strikethrough(!enabled)
            }
            .font(DSFont.label)
            .lineLimit(1)
            .foregroundStyle(enabled ? DS.text : DS.text3)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(minWidth: 44, minHeight: 30)
            .overlay {
                RoundedRectangle(cornerRadius: DS.chipRadius, style: .continuous)
                    .strokeBorder(DS.lineStrong, lineWidth: DS.hairline)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(enabled ? L("\(profile.displayName): widoczny") : L("\(profile.displayName): wyłączony")))
        .accessibilityInputLabels([Text(profile.displayName)])
        .accessibilityAddTraits(enabled ? .isSelected : [])
    }
}

/// Menu sortowania, grupowania i filtrów. Każda zmiana jest od razu zapisywana.
struct ListOptionsMenu: View {
    @Environment(AppStore.self) private var store
    @Environment(\.motionEnabled) private var motionEnabled

    var body: some View {
        Menu {
            sortSection
            groupSection
            filterSection
            if store.parcels.contains(where: { $0.isUnread }) {
                Button {
                    withMotion(motionEnabled) {
                        store.markAllSeen()
                    }
                } label: {
                    Label(L("Oznacz wszystkie jako przeczytane"), systemImage: "checkmark.circle")
                }
            }
        } label: {
            Label(L("Sortowanie i filtry"),
                  systemImage: store.listPrefs.hasActiveFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
        }
    }

    private var sortSection: some View {
        Section(L("Sortowanie")) {
            Picker(L("Sortuj według"), selection: sortBinding) {
                ForEach(ParcelSortOrder.allCases, id: \.self) { order in
                    Label(order.title, systemImage: order.symbol).tag(order)
                }
            }
            Toggle(isOn: descendingBinding) {
                Label(L("Odwrócona kolejność"), systemImage: "arrow.up.arrow.down")
            }
        }
    }

    private var groupSection: some View {
        Section(L("Grupowanie")) {
            Picker(L("Grupuj według"), selection: groupBinding) {
                ForEach(GroupKey.allCases, id: \.self) { key in
                    Label(key.title, systemImage: key.symbol).tag(key)
                }
            }
        }
    }

    private var filterSection: some View {
        Section(L("Filtry")) {
            Menu {
                ForEach(carriersInUse, id: \.self) { carrier in
                    Toggle(isOn: carrierBinding(carrier)) {
                        Text(carrier.displayName)
                    }
                }
            } label: {
                Label(L("Przewoźnicy"), systemImage: "truck.box")
            }
            Toggle(isOn: hiddenBinding) {
                Label(L("Pokaż ukryte (\(store.snapshot.hiddenCount))"), systemImage: "eye.slash")
            }
            if store.listPrefs.hasActiveFilters {
                Button(role: .destructive) {
                    withMotion(motionEnabled) {
                        store.clearFilters()
                    }
                } label: {
                    Label(L("Wyczyść filtry"), systemImage: "xmark.circle")
                }
            }
        }
    }

    private var carriersInUse: [Carrier] {
        let used: Set<Carrier> = Set(store.parcels.map { $0.parcel.carrier })
        return Carrier.allCases.filter { used.contains($0) }
    }

    private var sortBinding: Binding<ParcelSortOrder> {
        Binding(
            get: { store.listPrefs.sort },
            set: { value in
                withMotion(motionEnabled) {
                    store.updateListPrefs { $0.sort = value }
                }
            }
        )
    }

    private var descendingBinding: Binding<Bool> {
        Binding(
            get: { store.listPrefs.sortDescending },
            set: { value in
                withMotion(motionEnabled) {
                    store.updateListPrefs { $0.sortDescending = value }
                }
            }
        )
    }

    private var groupBinding: Binding<GroupKey> {
        Binding(
            get: { store.listPrefs.grouping },
            set: { value in
                withMotion(motionEnabled) {
                    store.updateListPrefs { $0.grouping = value }
                }
            }
        )
    }

    private var hiddenBinding: Binding<Bool> {
        Binding(
            get: { store.listPrefs.showHidden },
            set: { value in
                withMotion(motionEnabled) {
                    store.updateListPrefs { $0.showHidden = value }
                }
            }
        )
    }

    private func carrierBinding(_ carrier: Carrier) -> Binding<Bool> {
        Binding(
            get: { store.listPrefs.carriers.contains(carrier) },
            set: { _ in
                withMotion(motionEnabled) {
                    store.toggleCarrierFilter(carrier)
                }
            }
        )
    }
}
