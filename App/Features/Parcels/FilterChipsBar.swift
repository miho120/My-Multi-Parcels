import SwiftUI
import ParcelKit
import ParcelAppCore

/// Pasek chipów w Liquid Glass: zakres statusów oraz włączanie i wyłączanie numerów telefonów na liście.
struct FilterChipsBar: View {
    @Environment(AppStore.self) private var store
    @Environment(\.motionEnabled) private var motionEnabled
    @Namespace private var glassNamespace

    var body: some View {
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(StatusScope.allCases, id: \.self) { scope in
                        scopeChip(scope)
                    }
                    if !store.profiles.isEmpty {
                        Divider()
                            .frame(height: 22)
                        ForEach(store.profiles) { profile in
                            profileChip(profile)
                        }
                    }
                }
                .padding(.horizontal, Theme.screenPadding)
                .padding(.vertical, 8)
            }
        }
        .scrollIndicators(.hidden)
    }

    private func scopeChip(_ scope: StatusScope) -> some View {
        let selected: Bool = store.listPrefs.scope == scope
        let count: Int = store.snapshot.scopeCounts[scope] ?? 0
        return Button {
            withMotion(motionEnabled) {
                store.updateListPrefs { $0.scope = scope }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: scope.symbol)
                Text(scope.title)
                if count > 0 {
                    Text("\(count)")
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .opacity(0.7)
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .glassCapsule(tint: selected ? Color.accentColor : nil)
        .glassEffectID(scope.rawValue, in: glassNamespace)
        .accessibilityAddTraits(selected ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }

    /// Chip numeru: dotknięcie włącza albo wyłącza paczki tego numeru na liście.
    private func profileChip(_ profile: PhoneProfile) -> some View {
        let enabled: Bool = profile.isEnabled
        let count: Int = store.snapshot.profileCounts[profile.id] ?? 0
        return Button {
            withMotion(motionEnabled) {
                store.setProfileEnabled(profile.id, !enabled)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: enabled ? "checkmark.circle.fill" : "circle")
                    .contentTransition(.symbolEffect(.replace))
                Text(profile.displayName)
                    .strikethrough(!enabled)
                if enabled && count > 0 {
                    Text("\(count)")
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .opacity(0.7)
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(enabled ? Color.readable(onHex: profile.colorHex) : Color.secondary)
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .glassCapsule(tint: enabled ? profile.color : nil)
        .glassEffectID("profile-" + profile.id, in: glassNamespace)
        .accessibilityLabel(Text("\(profile.displayName): \(enabled ? "widoczny" : "wyłączony")"))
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
        } label: {
            Label("Sortowanie i filtry",
                  systemImage: store.listPrefs.hasActiveFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
        }
    }

    private var sortSection: some View {
        Section("Sortowanie") {
            Picker("Sortuj według", selection: sortBinding) {
                ForEach(ParcelSortOrder.allCases, id: \.self) { order in
                    Label(order.title, systemImage: order.symbol).tag(order)
                }
            }
            Toggle(isOn: descendingBinding) {
                Label("Odwrócona kolejność", systemImage: "arrow.up.arrow.down")
            }
        }
    }

    private var groupSection: some View {
        Section("Grupowanie") {
            Picker("Grupuj według", selection: groupBinding) {
                ForEach(GroupKey.allCases, id: \.self) { key in
                    Label(key.title, systemImage: key.symbol).tag(key)
                }
            }
        }
    }

    private var filterSection: some View {
        Section("Filtry") {
            Menu {
                ForEach(carriersInUse, id: \.self) { carrier in
                    Toggle(isOn: carrierBinding(carrier)) {
                        Text(carrier.displayName)
                    }
                }
            } label: {
                Label("Przewoźnicy", systemImage: "truck.box")
            }
            Toggle(isOn: hiddenBinding) {
                Label("Pokaż ukryte (\(store.snapshot.hiddenCount))", systemImage: "eye.slash")
            }
            if store.listPrefs.hasActiveFilters {
                Button(role: .destructive) {
                    withMotion(motionEnabled) {
                        store.clearFilters()
                    }
                } label: {
                    Label("Wyczyść filtry", systemImage: "xmark.circle")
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
