import SwiftUI
import UIKit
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

/// Zakładka „Konta”: numery telefonów z aliasami i kolorami oraz konta przewoźników każdego numeru.
struct NumbersScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.motionEnabled) private var motionEnabled
    @Environment(\.dynamicTypeSize) private var typeSize

    private var largeText: Bool { typeSize.isAccessibilitySize }

    private var rowLayout: AnyLayout {
        largeText ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
    }

    @State private var paywall: ProFeature?
    @State private var editorTarget: ProfileEditorTarget?
    @State private var loginTarget: LoginTarget?
    @State private var logoutTarget: CarrierAccount?
    @State private var showsConnectionHelp = false

    var body: some View {
        NavigationStack {
            List {
                if store.profiles.isEmpty {
                    intro
                        .dsListRow()
                }
                ForEach(store.profiles) { profile in
                    profileSection(profile)
                }
                if !store.profiles.isEmpty {
                    footerNote
                        .dsListRow()
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 10)
            // iPad i otwarty iPhone Duo: numery zostają w czytelnej kolumnie pośrodku.
            .dsReadableWidth()
            .dsScreenBackground()
            .navigationTitle(L("Konta"))
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        if store.canAddProfile {
                            editorTarget = ProfileEditorTarget.new
                        } else {
                            paywall = .numbers
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "plus")
                            if !store.canAddProfile { ProBadge() }
                        }
                        .accessibilityLabel(Text(L("Dodaj numer") + (store.canAddProfile ? "" : " Pro")))
                    }
                    .accessibilityInputLabels([Text(L("Dodaj numer"))])
                }
            }
            .sheet(item: $paywall) { feature in
                ProPaywall(feature: feature)
            }
            .sheet(item: $editorTarget) { target in
                ProfileEditorSheet(target: target)
            }
            .sheet(item: $loginTarget) { target in
                LoginFlowSheet(target: target)
            }
            .sheet(isPresented: $showsConnectionHelp) {
                CarrierConnectionHelp()
            }
            // Menu i przesunięcie należą do usuwanego wiersza. Zamknij je przed zmianą listy,
            // a samo wylogowanie potwierdź na ekranie, niezależnie od cyklu życia wiersza.
            .alert(L("Wyloguj i usuń konto"), isPresented: confirmingLogout, presenting: logoutTarget) { target in
                Button(L("Wyloguj"), role: .destructive) { logout(target) }
                Button(L("Anuluj"), role: .cancel) {}
            } message: { target in
                Text([target.carrier.displayName, store.profile(target.profileID)?.displayName]
                    .compactMap { $0 }.joined(separator: " · "))
            }
            .animation(motionEnabled ? Animation.snappy : nil, value: store.accounts)
            .onChange(of: router.demoPresentation, initial: true) { _, name in
                applyDemo(name)
            }
        }
    }

    private var confirmingLogout: Binding<Bool> {
        Binding(get: { logoutTarget != nil }, set: { if !$0 { logoutTarget = nil } })
    }

    private func logout(_ target: CarrierAccount) {
        // Synchronizacja mogła już usunąć konto, gdy pytanie było na ekranie.
        guard let current = store.account(target.id), current.carrier == target.carrier,
              current.profileID == target.profileID else { return }
        store.removeAccount(target.id)
        if target.carrier.loginMethod == .web {
            LoginWebData.remove(accountID: target.id)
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
        VStack(spacing: 14) {
            Image(systemName: "phone.badge.plus")
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(DS.text3)
                .accessibilityHidden(true)
            Text(L("Dodaj numer telefonu"))
                .font(DSFont.heading)
                .foregroundStyle(DS.text)
                .accessibilityAddTraits(.isHeader)
                .multilineTextAlignment(.center)
            Text(L("Każdy numer (np. prywatny i firmowy) dostaje własną nazwę i kolor. Potem logujesz się nim do przewoźników, a paczki z obu numerów trafiają na jedną listę."))
                .font(DSFont.body)
                .foregroundStyle(DS.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button(L("Dodaj numer")) {
                editorTarget = ProfileEditorTarget.new
            }
            .buttonStyle(DSButtonStyle(kind: .primary, expands: false))
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 28)
        .padding(.vertical, 56)
    }

    private var footerNote: some View {
        Text(L("UPS, FedEx i inni przewoźnicy bez logowania: dodaj paczkę ręcznie po numerze przesyłki w zakładce „Paczki”."))
            .font(DSFont.secondary)
            .foregroundStyle(DS.text3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DS.margin)
            .padding(.top, 22)
            .padding(.bottom, 28)
    }

    // MARK: Sekcja numeru

    /// Wcięcie wierszy kont: pod nazwą numeru, za kolorową kropką.
    private static let accountIndent: CGFloat = DS.margin + 20
    /// Bok znaku przewoźnika w wierszu konta (i miejsca na „+” pod spodem, żeby teksty stały w jednej kolumnie).
    private static let iconSize: CGFloat = 34

    private func profileSection(_ profile: PhoneProfile) -> some View {
        let accounts: [CarrierAccount] = store.accounts(forProfile: profile.id)
        return Section {
            profileHeader(profile)
                .dsListRow()
            ForEach(accounts) { account in
                accountRow(account, profile: profile)
                    .dsListRow()
            }
            addCarrierMenu(profile, existing: accounts)
                .dsListRow()
        }
        .listSectionSeparator(.hidden)
    }

    private func profileHeader(_ profile: PhoneProfile) -> some View {
        rowLayout {
            Button {
                editorTarget = ProfileEditorTarget.edit(profile)
            } label: {
                HStack(alignment: .top, spacing: 11) {
                    Circle()
                        .fill(profile.color)
                        .frame(width: 9, height: 9)
                        .padding(.top, 7)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        if profile.displayName != PhoneNumber.formatted(profile.phone) {
                            Text(profile.displayName)
                                .font(DSFont.heading)
                                .foregroundStyle(profile.isEnabled ? DS.text : DS.text2)
                        }
                        Text(PhoneNumber.formatted(profile.phone))
                            .font(profile.alias.isEmpty ? DSFont.heading.monospacedDigit() : DSFont.metaMono)
                            .foregroundStyle(DS.text2)
                            .privacySensitive()
                    }
                    Spacer(minLength: 8)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text([L("Edycja numeru"), profile.alias].filter { !$0.isEmpty }.joined(separator: " · ")))
            .accessibilityValue(Text(PhoneNumber.formatted(profile.phone)).speechSpellsOutCharacters(true))
            .accessibilityInputLabels([Text(profile.displayName), Text(L("Edycja numeru"))])
            .accessibilityAddTraits(.isHeader)
            Toggle(isOn: enabledBinding(profile)) {
                if largeText { Text(L("Pokazuj na liście")).font(DSFont.body) }
            }
            .fixedSize(horizontal: !largeText, vertical: true)
            .tint(DS.accentFill)
            .accessibilityLabel(Text(L("Pokazuj na liście") + " · " + profile.displayName))
        }
        .padding(.horizontal, DS.margin)
        .padding(.top, 20)
        .padding(.bottom, 8)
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
        let name = account.carrier.displayName
        let checking = store.refreshProgress?.activeAccountIDs.contains(account.id) == true
        let status = checking ? L("Sprawdzam paczki…") : statusText(account, state)
        return rowLayout {
            // Menu dostępne także dotknięciem i komendą głosową. Nie wymaga przytrzymania wiersza.
            Menu {
                menuActions(account, profile: profile)
            } label: {
                HStack(spacing: 12) {
                    if !largeText {
                        CarrierIcon(carrier: account.carrier, size: Self.iconSize)
                            .opacity(account.isEnabled ? 1 : 0.45)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                            .font(DSFont.rowTitle)
                            .foregroundStyle(account.isEnabled ? DS.text : DS.text2)
                        HStack(spacing: 5) {
                            if checking { ParcelRefreshIndicator() }
                            Text(status)
                                .font(DSFont.secondary)
                                .foregroundStyle(checking ? DS.accent : statusColor(account, state))
                                .lineLimit(largeText ? nil : 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "ellipsis")
                        .font(DSFont.bodyStrong)
                        .foregroundStyle(DS.text2)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(name + " · " + profile.displayName))
            .accessibilityValue(Text(status))
            .accessibilityInputLabels([Text(name + " " + profile.displayName), Text(name), Text(L("Więcej"))])
            if !store.canUseAccount(account) {
                Button {
                    paywall = store.canUseProfile(profile.id) ? .integrations : .numbers
                } label: {
                    ProBadge()
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Pro · " + name + " · " + profile.displayName))
            } else if account.state == .needsLogin {
                Button(L("Zaloguj")) {
                    loginTarget = LoginTarget(carrier: account.carrier, profile: profile, existingAccountID: account.id)
                }
                .buttonStyle(DSButtonStyle(kind: .primary, expands: false, height: 32))
                .accessibilityLabel(Text(L("Zaloguj") + " · " + name + " · " + profile.displayName))
            }
        }
        .padding(.leading, largeText ? DS.margin : Self.accountIndent)
        .padding(.trailing, DS.margin)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // Rola destructive zwinęłaby wiersz jeszcze przed potwierdzeniem.
            Button {
                logoutTarget = account
            } label: {
                Label(L("Wyloguj"), systemImage: "rectangle.portrait.and.arrow.right")
            }
            // Bez własnego koloru przycisk bierze neutralny kolor chromu (RootView: `.tint(DS.text)`),
            // a napis akcji jest zawsze biały — w trybie ciemnym wychodził biały napis na białym tle.
            .tint(DS.red)
        }
        .contextMenu {
            menuActions(account, profile: profile)
        }
    }

    @ViewBuilder
    private func menuActions(_ account: CarrierAccount, profile: PhoneProfile) -> some View {
        if store.canUseAccount(account) {
            accountMenu(account, profile: profile)
        } else {
            Button("Multi Parcels Pro") {
                paywall = store.canUseProfile(profile.id) ? .integrations : .numbers
            }
        }
        Button(role: .destructive) {
            logoutTarget = account
        } label: {
            Label(L("Wyloguj i usuń konto"), systemImage: "trash")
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
            Label(L("Sprawdź teraz"), systemImage: "arrow.clockwise")
        }
        .disabled(store.refreshProgress?.reservedAccountIDs.contains(account.id) == true)
        Button {
            loginTarget = LoginTarget(carrier: account.carrier, profile: profile, existingAccountID: account.id)
        } label: {
            Label(L("Zaloguj ponownie"), systemImage: "person.badge.key")
        }
        .disabled(store.refreshProgress?.reservedAccountIDs.contains(account.id) == true)
        Button {
            store.setAccountEnabled(account.id, !account.isEnabled)
        } label: {
            Label(account.isEnabled ? L("Wstrzymaj sprawdzanie") : L("Wznów sprawdzanie"),
                  systemImage: account.isEnabled ? "pause.circle" : "play.circle")
        }
    }

    private func statusText(_ account: CarrierAccount, _ state: AccountSyncState) -> String {
        if !store.canUseAccount(account) { return L("Sprawdzanie wstrzymane") }
        if account.state == .needsLogin { return L("Sesja wygasła — zaloguj się ponownie") }
        if !account.isEnabled { return L("Sprawdzanie wstrzymane") }
        if let error = state.lastError { return L("Błąd: \(error)") }
        guard let checked = state.lastSuccessAt else { return L("Czeka na pierwsze sprawdzenie") }
        let count: Int = store.activeParcelCount(forAccount: account.id)
        let sent: Int = store.activeSentCount(forAccount: account.id)
        var parts: [String] = [count == 0 ? L("Brak paczek w drodze") : Phrases.parcels(count)]
        if sent > 0 {
            parts.append(L("wysłane: \(sent)"))
        }
        parts.append(DayFormatter().ago(checked, now: Date()))
        return parts.joined(separator: " · ")
    }

    private func statusColor(_ account: CarrierAccount, _ state: AccountSyncState) -> Color {
        if account.state == .needsLogin { return DS.amberText }
        if !account.isEnabled { return DS.text2 }
        if state.lastError != nil { return DS.red }
        return DS.text2
    }

    @ViewBuilder
    private func addCarrierMenu(_ profile: PhoneProfile, existing: [CarrierAccount]) -> some View {
        let used: Set<Carrier> = Set(existing.map { $0.carrier })
        let available: [Carrier] = Carrier.accountCarriers.filter { !used.contains($0) }
        if !store.canAddIntegration(to: profile.id) && !available.isEmpty {
            Button {
                paywall = store.canUseProfile(profile.id) ? .integrations : .numbers
            } label: {
                rowLayout {
                    if !largeText {
                        Image(systemName: "plus")
                            .frame(width: Self.iconSize, height: Self.iconSize)
                    }
                    Text(L("Dodaj przewoźnika"))
                    ProBadge()
                    if !largeText { Spacer() }
                }
                .font(DSFont.body)
                .foregroundStyle(DS.text2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, largeText ? DS.margin : Self.accountIndent)
                .padding(.trailing, DS.margin)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(L("Dodaj przewoźnika") + " Pro · " + profile.displayName))
        } else {
            Menu {
                ForEach(available, id: \.self) { carrier in
                    Button {
                        loginTarget = LoginTarget(carrier: carrier, profile: profile)
                    } label: {
                        Label {
                            Text(carrier.isExperimental ? L("\(carrier.displayName) (eksperymentalnie)") : carrier.displayName)
                        } icon: {
                            if let image = CarrierIcon.menuImage(for: carrier) {
                                Image(uiImage: image)
                            } else {
                                Image(systemName: carrier.skin.symbol)
                            }
                        }
                    }
                }
                Divider()
                Button {
                    showsConnectionHelp = true
                } label: {
                    Label(L("Jak połączyć konto?"), systemImage: "questionmark.circle")
                }
            } label: {
                HStack(spacing: 12) {
                    if !largeText {
                        Image(systemName: "plus")
                            .font(DSFont.bodyStrong)
                            .frame(width: Self.iconSize, height: Self.iconSize)
                    }
                    Text(existing.isEmpty ? L("Zaloguj do przewoźnika") : L("Dodaj przewoźnika"))
                        .font(DSFont.body)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(DS.text2)
                .padding(.leading, largeText ? DS.margin : Self.accountIndent)
                .padding(.trailing, DS.margin)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(available.isEmpty)
            .accessibilityLabel(Text((existing.isEmpty ? L("Zaloguj do przewoźnika") : L("Dodaj przewoźnika")) + " · " + profile.displayName))
        }
    }
}

/// Dodawanie i edycja numeru: telefon, alias, kolor etykiety, powiadomienia.
struct ProfileEditorSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @AccessibilityFocusState private var errorFocused: Bool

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
            ScrollViewReader { reader in
                editorForm
                    .onChange(of: errorText) { _, error in
                        if error != nil { reader.scrollTo("profileError", anchor: .center) }
                    }
            }
            .scrollContentBackground(.hidden)
            .dsScreenBackground()
            .navigationTitle(isNew ? L("Nowy numer") : L("Edycja numeru"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Anuluj")) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Zapisz")) {
                        save()
                    }
                    .disabled(!PhoneNumber.isValid(phone))
                }
            }
            .confirmationDialog(L("Usunąć numer i jego konta przewoźników?"), isPresented: $showsDeleteConfirmation,
                                titleVisibility: .visible) {
                Button(L("Usuń numer"), role: .destructive) {
                    if let profile = target.profile {
                        store.deleteProfile(profile.id)
                    }
                    dismiss()
                }
                Button(L("Anuluj"), role: .cancel) {}
            }
            .onAppear {
                load()
            }
        }
    }

    private var editorForm: some View {
        Form {
            Section {
                profileField(L("Numer telefonu"), text: $phone)
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                    .monospacedDigit()
                profileField(L("Nazwa, np. Prywatny, Firma"), text: $alias)
            } header: {
                DSSectionLabel(title: L("Numer"))
            } footer: {
                Text(L("Nazwa pojawia się przy paczkach jako znacznik z kolorową kropką."))
                    .dsFooterText()
            }
            Section {
                palette
                    .dsFormRow()
                preview
                    .dsFormRow()
            } header: {
                DSSectionLabel(title: L("Kolor znacznika"))
            }
            Section {
                if typeSize.isAccessibilitySize {
                    notificationPicker.pickerStyle(.inline)
                } else {
                    notificationPicker
                }
            } footer: {
                Text(L("Ustawienie dla wszystkich paczek tego numeru. Pojedynczą paczkę możesz ustawić osobno w jej szczegółach."))
                    .dsFooterText()
            }
            if let errorText {
                Section {
                    Label(errorText, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(DS.red)
                        .accessibilityLabel(Text(L("Błąd: \(errorText)")))
                        .accessibilityFocused($errorFocused)
                        .task(id: errorText) { errorFocused = true }
                        .dsFormRow()
                        .id("profileError")
                }
            }
            if !isNew {
                Section {
                    Button(L("Usuń numer"), role: .destructive) {
                        showsDeleteConfirmation = true
                    }
                    .dsFormRow()
                }
            }
        }
    }

    private var notificationPicker: some View {
        Picker(L("Powiadomienia"), selection: $notifications) {
            Text(L("Jak w ustawieniach")).tag(NotificationMode.inherit)
            Text(L("Zawsze włączone")).tag(NotificationMode.on)
            Text(L("Wyłączone")).tag(NotificationMode.off)
        }
        .tint(DS.text2)
        .dsFormRow()
    }

    private func profileField(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if typeSize.isAccessibilitySize {
                Text(title).font(DSFont.body).foregroundStyle(DS.text2).accessibilityHidden(true)
            }
            TextField(typeSize.isAccessibilitySize ? "" : title, text: text)
                .accessibilityLabel(Text(title))
        }
        .dsFormRow()
    }

    private var palette: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 8)], spacing: 8) {
            ForEach(Array(PhoneProfile.palette.enumerated()), id: \.element) { index, hex in
                let name = UIColor(Color(hex: hex)).accessibilityName
                let title = L("Kolor znacznika") + " \(index + 1)"
                Button {
                    colorHex = hex
                } label: {
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 30, height: 30)
                        .padding(4)
                        .overlay {
                            // Zaznaczony kolor dostaje pierścień w kolorze tekstu — bez ikony w środku.
                            Circle().strokeBorder(hex == colorHex ? DS.text : Color.clear, lineWidth: 2)
                        }
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(title + " · " + name))
                .accessibilityInputLabels([Text(name), Text(title)])
                .accessibilityAddTraits(hex == colorHex ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }

    private var preview: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout())
        return layout {
            Text(L("Podgląd"))
                .foregroundStyle(DS.text2)
            if typeSize.isAccessibilitySize {
                Text(previewName).font(DSFont.bodyStrong)
            } else {
                Spacer()
                ProfileTagLabel(name: previewName, color: Color(hex: colorHex))
            }
        }
        .accessibilityElement(children: .combine)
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
