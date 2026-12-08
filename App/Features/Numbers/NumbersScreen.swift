import SwiftUI
import ParcelKit
import ParcelAppCore

/// Co edytuje arkusz numeru: nowy numer albo istniejący.
struct ProfileEditorTarget: Identifiable {
    let id: String
    let profile: PhoneProfile?

    static var new: ProfileEditorTarget {
        ProfileEditorTarget(id: "new", profile: nil)
    }

    static func edit(_ profile: PhoneProfile) -> ProfileEditorTarget {
        ProfileEditorTarget(id: profile.id, profile: profile)
    }
}

/// Logowanie do przewoźnika dla danego numeru (nowe konto albo ponowne logowanie).
struct LoginTarget: Identifiable {
    let id: String
    let carrier: Carrier
    let profile: PhoneProfile
    let existingAccountID: String?

    init(carrier: Carrier, profile: PhoneProfile, existingAccountID: String? = nil) {
        self.id = carrier.rawValue + ":" + profile.id
        self.carrier = carrier
        self.profile = profile
        self.existingAccountID = existingAccountID
    }
}

/// Zakładka „Numery”: numery telefonów z aliasami i kolorami oraz konta przewoźników każdego numeru.
struct NumbersScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.motionEnabled) private var motionEnabled

    @State private var editorTarget: ProfileEditorTarget?
    @State private var loginTarget: LoginTarget?

    var body: some View {
        NavigationStack {
            List {
                if store.profiles.isEmpty {
                    intro
                }
                ForEach(store.profiles) { profile in
                    profileSection(profile)
                }
                if !store.profiles.isEmpty {
                    footerNote
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Numery")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        editorTarget = ProfileEditorTarget.new
                    } label: {
                        Label("Dodaj numer", systemImage: "plus")
                    }
                }
            }
            .sheet(item: $editorTarget) { target in
                ProfileEditorSheet(target: target)
            }
            .sheet(item: $loginTarget) { target in
                LoginFlowSheet(target: target)
            }
            .animation(motionEnabled ? Animation.snappy : nil, value: store.accounts)
            .onChange(of: router.demoPresentation, initial: true) { _, name in
                applyDemo(name)
            }
        }
    }

    /// Tryb demo: arkusze otwierane na żądanie skryptu robiącego zrzuty ekranu.
    private func applyDemo(_ name: String?) {
        guard store.isDemo else { return }
        switch name {
        case "number-edit":
            if let profile = store.profiles.first {
                editorTarget = ProfileEditorTarget.edit(profile)
            }
        case "login-sms":
            if let profile = store.profiles.first {
                loginTarget = LoginTarget(carrier: .dpd, profile: profile)
            }
        default:
            editorTarget = nil
            loginTarget = nil
        }
    }

    private var intro: some View {
        Section {
            ContentUnavailableView {
                Label("Dodaj numer telefonu", systemImage: "phone.badge.plus")
            } description: {
                Text("Każdy numer (np. prywatny i firmowy) dostaje własną nazwę i kolor. Potem logujesz się nim do przewoźników, a paczki z obu numerów trafiają na jedną listę.")
            } actions: {
                Button("Dodaj numer") {
                    editorTarget = ProfileEditorTarget.new
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.brandFill)
            }
        }
    }

    private var footerNote: some View {
        Section {
            EmptyView()
        } footer: {
            Text("UPS, FedEx i inni przewoźnicy bez logowania: dodaj paczkę ręcznie po numerze przesyłki w zakładce „Paczki”.")
        }
    }

    // MARK: Sekcja numeru

    private func profileSection(_ profile: PhoneProfile) -> some View {
        let accounts: [CarrierAccount] = store.accounts(forProfile: profile.id)
        return Section {
            profileHeader(profile)
            ForEach(accounts) { account in
                accountRow(account, profile: profile)
            }
            addCarrierMenu(profile, existing: accounts)
        }
    }

    private func profileHeader(_ profile: PhoneProfile) -> some View {
        HStack(spacing: 12) {
            Button {
                editorTarget = ProfileEditorTarget.edit(profile)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "phone.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.readable(onHex: profile.colorHex))
                        .frame(width: 40, height: 40)
                        .background {
                            Circle().fill(profile.color.gradient)
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile.displayName)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(PhoneNumber.formatted(profile.phone))
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Toggle("Pokazuj na liście", isOn: enabledBinding(profile))
                .labelsHidden()
        }
        .padding(.vertical, 4)
    }

    private func enabledBinding(_ profile: PhoneProfile) -> Binding<Bool> {
        Binding(
            get: { profile.isEnabled },
            set: { value in
                store.setProfileEnabled(profile.id, value)
            }
        )
    }

    private func accountRow(_ account: CarrierAccount, profile: PhoneProfile) -> some View {
        let state: AccountSyncState = store.syncState(account.id)
        return HStack(spacing: 12) {
            CarrierBadge(carrier: account.carrier, height: 28, columnWidth: 72)
                .opacity(account.isEnabled ? 1 : 0.45)
            VStack(alignment: .leading, spacing: 2) {
                Text(account.carrier.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(account.isEnabled ? Color.primary : Color.secondary)
                Text(statusText(account, state))
                    .font(.caption)
                    .foregroundStyle(statusColor(account, state))
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            if account.state == .needsLogin {
                Button("Zaloguj") {
                    loginTarget = LoginTarget(carrier: account.carrier, profile: profile, existingAccountID: account.id)
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.brandFill)
                .controlSize(.small)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                store.removeAccount(account.id)
                LoginWebData.remove(accountID: account.id)
            } label: {
                Label("Wyloguj", systemImage: "rectangle.portrait.and.arrow.right")
            }
        }
        .contextMenu {
            accountMenu(account, profile: profile)
        }
    }

    @ViewBuilder
    private func accountMenu(_ account: CarrierAccount, profile: PhoneProfile) -> some View {
        Button {
            let appStore = store
            Task {
                _ = await appStore.refreshAccount(account.id)
            }
        } label: {
            Label("Sprawdź teraz", systemImage: "arrow.clockwise")
        }
        Button {
            loginTarget = LoginTarget(carrier: account.carrier, profile: profile, existingAccountID: account.id)
        } label: {
            Label("Zaloguj ponownie", systemImage: "person.badge.key")
        }
        Button {
            store.setAccountEnabled(account.id, !account.isEnabled)
        } label: {
            Label(account.isEnabled ? "Wstrzymaj sprawdzanie" : "Wznów sprawdzanie",
                  systemImage: account.isEnabled ? "pause.circle" : "play.circle")
        }
        Button(role: .destructive) {
            store.removeAccount(account.id)
            LoginWebData.remove(accountID: account.id)
        } label: {
            Label("Wyloguj i usuń konto", systemImage: "trash")
        }
    }

    private func statusText(_ account: CarrierAccount, _ state: AccountSyncState) -> String {
        if account.state == .needsLogin { return "Wymaga logowania" }
        if !account.isEnabled { return "Sprawdzanie wstrzymane" }
        if let error = state.lastError { return "Błąd: \(error)" }
        guard let checked = state.lastSuccessAt else { return "Czeka na pierwsze sprawdzenie" }
        let count: Int = store.activeParcelCount(forAccount: account.id)
        let parcels: String = count == 0 ? "Brak paczek w drodze" : PolishText.parcels(count)
        return "\(parcels) · sprawdzono \(DayFormatter().ago(checked, now: Date()))"
    }

    private func statusColor(_ account: CarrierAccount, _ state: AccountSyncState) -> Color {
        if account.state == .needsLogin { return Color.orange }
        if !account.isEnabled { return Color.secondary }
        if state.lastError != nil { return Color.red }
        return Color.secondary
    }

    private func addCarrierMenu(_ profile: PhoneProfile, existing: [CarrierAccount]) -> some View {
        let used: Set<Carrier> = Set(existing.map { $0.carrier })
        let available: [Carrier] = Carrier.accountCarriers.filter { !used.contains($0) }
        return Menu {
            ForEach(available, id: \.self) { carrier in
                Button {
                    loginTarget = LoginTarget(carrier: carrier, profile: profile)
                } label: {
                    Label(carrier.isExperimental ? "\(carrier.displayName) (eksperymentalnie)" : carrier.displayName,
                          systemImage: carrier.skin.symbol)
                }
            }
        } label: {
            Label(existing.isEmpty ? "Zaloguj do przewoźnika" : "Dodaj przewoźnika", systemImage: "plus.circle.fill")
                .font(.subheadline.weight(.semibold))
        }
        .disabled(available.isEmpty)
    }
}

/// Dodawanie i edycja numeru: telefon, alias, kolor etykiety, powiadomienia.
struct ProfileEditorSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let target: ProfileEditorTarget

    @State private var phone: String = ""
    @State private var alias: String = ""
    @State private var colorHex: String = PhoneProfile.palette[0]
    @State private var notifications: NotificationMode = .inherit
    @State private var errorText: String?
    @State private var showsDeleteConfirmation: Bool = false
    @State private var didLoad: Bool = false

    private var isNew: Bool { target.profile == nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Numer telefonu", text: $phone)
                        .keyboardType(.phonePad)
                        .textContentType(.telephoneNumber)
                        .monospacedDigit()
                    TextField("Nazwa, np. Prywatny, Firma", text: $alias)
                } header: {
                    Text("Numer")
                } footer: {
                    Text("Nazwa pojawia się na kartach paczek jako kolorowa etykieta.")
                }
                Section("Kolor etykiety") {
                    palette
                    preview
                }
                Section {
                    Picker("Powiadomienia", selection: $notifications) {
                        Text("Jak w ustawieniach").tag(NotificationMode.inherit)
                        Text("Zawsze włączone").tag(NotificationMode.on)
                        Text("Wyłączone").tag(NotificationMode.off)
                    }
                } footer: {
                    Text("Ustawienie dla wszystkich paczek tego numeru. Pojedynczą paczkę możesz ustawić osobno w jej szczegółach.")
                }
                if let errorText {
                    Section {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Color.red)
                    }
                }
                if !isNew {
                    Section {
                        Button("Usuń numer", role: .destructive) {
                            showsDeleteConfirmation = true
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "Nowy numer" : "Edycja numeru")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Anuluj") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Zapisz") {
                        save()
                    }
                    .disabled(!PhoneNumber.isValid(phone))
                }
            }
            .confirmationDialog("Usunąć numer i jego konta przewoźników?", isPresented: $showsDeleteConfirmation,
                                titleVisibility: .visible) {
                Button("Usuń numer", role: .destructive) {
                    if let profile = target.profile {
                        store.deleteProfile(profile.id)
                    }
                    dismiss()
                }
                Button("Anuluj", role: .cancel) {}
            }
            .onAppear {
                load()
            }
        }
    }

    private var palette: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 40), spacing: 12)], spacing: 12) {
            ForEach(PhoneProfile.palette, id: \.self) { hex in
                Button {
                    colorHex = hex
                } label: {
                    Circle()
                        .fill(Color(hex: hex).gradient)
                        .frame(width: 36, height: 36)
                        .overlay {
                            if hex == colorHex {
                                Image(systemName: "checkmark")
                                    .font(.footnote.weight(.bold))
                                    .foregroundStyle(Color.readable(onHex: hex))
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }

    private var preview: some View {
        HStack {
            Text("Podgląd")
                .foregroundStyle(.secondary)
            Spacer()
            AliasCapsule(tag: ProfileTag(id: "preview", name: previewName, colorHex: colorHex))
        }
    }

    private var previewName: String {
        let trimmed: String = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? PhoneNumber.formatted(phone) : trimmed
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        if let profile = target.profile {
            phone = PhoneNumber.formatted(profile.phone)
            alias = profile.alias
            colorHex = profile.colorHex
            notifications = profile.notifications
        } else {
            let used: Set<String> = Set(store.profiles.map { $0.colorHex })
            colorHex = PhoneProfile.palette.first { !used.contains($0) } ?? PhoneProfile.palette[0]
        }
    }

    private func save() {
        let trimmedAlias: String = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if var profile = target.profile {
                profile.phone = PhoneNumber.normalize(phone)
                profile.alias = trimmedAlias
                profile.colorHex = colorHex
                profile.notifications = notifications
                try store.updateProfile(profile)
            } else {
                let created: PhoneProfile = try store.addProfile(phone: phone, alias: trimmedAlias, colorHex: colorHex)
                if notifications != .inherit {
                    store.setProfileNotifications(created.id, notifications)
                }
            }
            dismiss()
        } catch let error as StoreError {
            errorText = error.description
        } catch {
            errorText = error.userMessage
        }
    }
}
