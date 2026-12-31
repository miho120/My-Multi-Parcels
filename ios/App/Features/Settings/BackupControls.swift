import AuthenticationServices
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import ParcelAppCore
import ParcelKit

private struct BackupDocument: FileDocument {
    static let readableContentTypes = [UTType.json]
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents, data.count <= BackupCipher.maxBytes else {
            throw StoreError.importFailed
        }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

private extension BackupCipher.Mode {
    var label: String {
        switch self {
        case .password: L("Hasło")
        case .recovery: L("Klucz odzyskiwania")
        case .passkey: "Passkey"
        }
    }
}

private struct BackupPrompt: Identifiable {
    let id = UUID()
    let mode: BackupCipher.Mode
    let file: Data?
    let generated: String
    // Keep an independent key when switching between standalone and passkey setup.
    var passkeyRecovery = ""
    let entry = BackupManagerEntry()
    #if DEBUG && targetEnvironment(simulator)
    var previewMissingPRF = false
    #endif
}

struct BackupControls: View {
    @Environment(AppStore.self) private var store
    @Environment(AppSession.self) private var session
    let onboarding: Bool
    private let backup = SessionBackups.shared
    @State private var document: BackupDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var prompt: BackupPrompt?
    @State private var message: String?
    @State private var disabling = false

    var body: some View {
        if onboarding {
            importControl.buttonStyle(.borderless)
        } else if store.isDemo {
            #if DEBUG && targetEnvironment(simulator)
            Section {
                methodMenu(selection: "Passkey").allowsHitTesting(false).accessibilityHidden(true)
                Label(L("Przywróć") + " · iCloud", systemImage: "icloud.and.arrow.down")
            } header: {
                DSSectionLabel(title: L("Szyfrowana kopia kont") + " · iCloud")
            } footer: {
                Text(L("Kopia i eksport zawierają zaszyfrowane sesje i klucze API.")).dsFooterText()
            }
            .dsFormRow()
            #endif
        } else {
            Section {
                methodMenu(selection: backup.mode?.label ?? (backup.enabled ? L("Status nieznany") : L("Wyłączone")))
                if let file = backup.available {
                    Button { restore(file) } label: {
                        Label(L("Przywróć") + " · iCloud", systemImage: "icloud.and.arrow.down")
                    }
                }
            } header: {
                DSSectionLabel(title: L("Szyfrowana kopia kont") + " · iCloud")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if backup.unavailable {
                        Label(L("Nie udało się zaktualizować kopii. Wyeksportuj plik."),
                              systemImage: "exclamationmark.triangle")
                            .foregroundStyle(DS.red)
                    }
                    Text(backup.enabled ? L("Kopia i eksport zawierają zaszyfrowane sesje i klucze API.")
                                        : L("Włącz kopię, aby przenieść zalogowane konta na nowy telefon."))
                }
                .dsFooterText()
            }
            .dsFormRow()

            Section {
                Button {
                    do {
                        document = BackupDocument(try backup.export(store))
                        exporting = true
                    } catch { message = L("Nie udało się przygotować pliku.") }
                } label: {
                    Label(backup.enabled ? L("Eksportuj zaszyfrowaną kopię") : L("Eksportuj konfigurację do pliku"),
                          systemImage: "square.and.arrow.up")
                }
                .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "MultiParcels.json") { result in
                    document = nil
                    if case .failure = result { message = L("Nie udało się przygotować pliku.") }
                }
                importControl
            } header: {
                DSSectionLabel(title: L("Kopia w pliku"))
            } footer: {
                if !backup.enabled {
                    Text(L("Eksport bez szyfrowania zawiera tylko konfigurację.")).dsFooterText()
                }
            }
            .dsFormRow()
        }
    }

    private func methodMenu(selection: String) -> some View {
        Menu {
            ForEach([BackupCipher.Mode.passkey, .password, .recovery], id: \.rawValue) { mode in
                Button { configure(mode) } label: {
                    if mode == (store.isDemo ? .passkey : backup.mode) { Label(mode.label, systemImage: "checkmark") }
                    else { Text(mode.label) }
                }
            }
            if !store.isDemo && backup.enabled {
                Divider()
                Button(L("Wyłącz i usuń kopię"), role: .destructive) { disabling = true }
            }
        } label: {
            SettingsChoiceRow(title: L("Szyfrowanie"), value: selection)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("Szyfrowanie"))
        .accessibilityValue(selection)
        .confirmationDialog(L("Wyłącz i usuń kopię"), isPresented: $disabling, titleVisibility: .visible) {
            Button(L("Wyłącz i usuń kopię"), role: .destructive) { backup.disable() }
            Button(L("Anuluj"), role: .cancel) {}
        }
    }

    private var importControl: some View {
        Button { importing = true } label: {
            Label(L("Importuj kopię z pliku"), systemImage: "square.and.arrow.down")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            if onboarding { backup.didOfferRestore() }
            Task {
                do {
                    let bytes = try await Task.detached(priority: .userInitiated) {
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        let handle = try FileHandle(forReadingFrom: url)
                        defer { try? handle.close() }
                        var data = Data()
                        while let part = try handle.read(upToCount: 65_536), !part.isEmpty {
                            guard data.count + part.count <= BackupCipher.maxBytes else { throw StoreError.importFailed }
                            data.append(part)
                        }
                        return data
                    }.value
                    if bytes.first(where: { ![9, 10, 13, 32].contains($0) }) == 123 {
                        try store.importConfig(bytes)
                        if onboarding { session.finishOnboarding() }
                        session.notice = L("Zaimportowano konfigurację. Zaloguj się ponownie do przewoźników w zakładce Konta.")
                    } else { restore(bytes) }
                } catch { message = L("Nie udało się odczytać pliku konfiguracji") }
            }
        }
        .sheet(item: $prompt) { item in
            BackupUnlockSheet(item: item) {
                prompt = nil
                if item.file != nil {
                    if onboarding { session.finishOnboarding() }
                    session.notice = L("Odtworzono kopię. Wygasłe sesje wymagają logowania.")
                    Task { await store.refresh(reason: .appOpened) }
                }
            }
        }
        .alert(L("Szyfrowana kopia kont"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(L("Gotowe"), role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    private func configure(_ mode: BackupCipher.Mode) {
        guard !store.isDemo else { return }
        Task {
            let result = await DeviceAuthenticator.authenticate(reason: L("Szyfrowana kopia kont"))
            guard result == .success else {
                if result != .cancelled { message = L("Nie udało się potwierdzić tożsamości.") }
                return
            }
            do {
                let key = mode == .password ? "" : try BackupCipher.recoveryKey()
                prompt = BackupPrompt(mode: mode, file: nil, generated: key,
                                      passkeyRecovery: mode == .passkey ? try BackupCipher.recoveryKey() : "")
            } catch { message = L("Nie udało się przygotować pliku.") }
        }
    }

    private func restore(_ file: Data) {
        do { prompt = BackupPrompt(mode: try BackupCipher.mode(of: file), file: file, generated: "") }
        catch { message = L("Nie udało się odczytać pliku konfiguracji") }
    }
}

/// Attached outside the step-specific ScrollView so a late iCloud delivery
/// can be offered after the welcome page or a device migration.
struct BackupRestoreOffer: View {
    @Environment(AppStore.self) private var store
    @Environment(AppSession.self) private var session
    @Environment(\.scenePhase) private var phase
    @State private var prompt: BackupPrompt?
    private let backup = SessionBackups.shared
    var ready: Bool

    private var candidate: Data? {
        guard ready, phase == .active, !session.lock.isCovered, !store.isDemo,
              backup.pendingInitialRestore, prompt == nil else { return nil }
        return backup.available
    }

    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .onChange(of: candidate, initial: true) { _, file in
                guard backup.pendingInitialRestore, let file, let mode = try? BackupCipher.mode(of: file) else { return }
                prompt = BackupPrompt(mode: mode, file: file, generated: "")
            }
            .sheet(item: $prompt) { item in
                BackupUnlockSheet(item: item) {
                    prompt = nil
                    if session.showsOnboarding { session.finishOnboarding() }
                    session.notice = L("Odtworzono kopię. Wygasłe sesje wymagają logowania.")
                    Task { await store.refresh(reason: .appOpened) }
                }
                .onAppear { backup.didOfferRestore() }
            }
    }
}

private struct BackupUnlockSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.isSceneCaptured) private var captured
    @Environment(\.dynamicTypeSize) private var typeSize
    let item: BackupPrompt
    let complete: () -> Void
    @State private var input = ""
    @State private var repeatInput = ""
    @State private var failure: String?
    @State private var busy = false
    @State private var manual = false
    @State private var registration: BackupPasskeyRegistration?
    @State private var prepared: BackupCipher?
    @State private var revealed = false
    @State private var accessed = false
    @State private var confirmed = false
    @State private var copied = false
    @State private var offeringSave = false
    @State private var checkingSave = false
    @State private var checkedSave = false
    @State private var checkInput = ""
    private var recovery: String { passkey ? item.passkeyRecovery : item.generated }
    @State private var sheetHeight: CGFloat = 490

    private var restoring: Bool { item.file != nil }
    private var password: Bool { item.mode == .password }
    private var passkey: Bool { item.mode == .passkey && !manual }
    private var usePasskey: Bool { passkey && prepared == nil }
    private var needsAlternative: Bool { usePasskey && !restoring && registration?.needsAlternative == true }
    private var savingKey: Bool { !restoring && !password && !usePasskey }
    private var valid: Bool {
        if usePasskey { return true }
        if restoring { return !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if password { return BackupCipher.validPassword(input) && input == repeatInput }
        return accessed && confirmed
    }
    private var action: String {
        if usePasskey {
            if restoring { return L("Użyj passkey") }
            if registration == .unavailable { return L("Utwórz inny passkey") }
            return registration == nil ? L("Utwórz passkey") : L("Zweryfikuj passkey")
        }
        return restoring ? L("Przywróć") : L("Włącz kopię")
    }
    private var heading: String {
        if restoring { return L("Odtworzyć zaszyfrowaną kopię?") }
        if savingKey { return L("Klucz odzyskiwania") }
        return L("Szyfrowana kopia kont")
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                HStack {
                    if passkey && !restoring && !needsAlternative {
                        let step = prepared == nil ? 1 : 2
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("Krok \(step) z \(2)")).font(DSFont.secondaryStrong).foregroundStyle(DS.text2)
                            HStack(spacing: 4) {
                                Capsule().fill(DS.accent)
                                Capsule().fill(step == 2 ? DS.accent : DS.fillStrong)
                            }
                            .frame(width: 76, height: 4).accessibilityHidden(true)
                        }
                    }
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(DSFont.bodyStrong)
                            .frame(width: 38, height: 38).background(DS.fill, in: Circle())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("Anuluj"))
                }
                VStack(spacing: 12) {
                    Image(systemName: usePasskey ? "person.badge.key.fill" : password ? "lock.fill" : "key.fill")
                        .font(.system(size: 29, weight: .medium)).foregroundStyle(DS.accent)
                        .frame(width: 64, height: 64).background(DS.accent.opacity(0.11), in: Circle())
                        .accessibilityHidden(true)
                    Text(heading).font(DSFont.title).accessibilityAddTraits(.isHeader)
                    if needsAlternative {
                        Text(L("Passkey został zapisany, ale menedżer nie potwierdził obsługi szyfrowania (PRF). Kopia pozostaje bez zmian."))
                            .font(DSFont.rowTitle).foregroundStyle(DS.text2)
                    } else if !restoring {
                        Text(usePasskey ? L("Wybierz menedżer haseł z obsługą szyfrowania (PRF). Możesz też użyć klucza odzyskiwania.") :
                                savingKey ? L("Zachowaj klucz poza telefonem, np. w menedżerze haseł. Pozwoli Ci odzyskać dostęp do kopii.") :
                                L("Minimum 15 znaków, w tym 5 różnych."))
                            .font(DSFont.rowTitle).foregroundStyle(DS.text2)
                    }
                }
                .multilineTextAlignment(.center)
                if savingKey {
                    recoveryPanel
                } else if !usePasskey {
                    credentials
                }
                if !restoring && !usePasskey {
                    Text(SessionBackups.shared.available != nil
                         ? L("Kopia systemowa i eksport obejmą sesje i klucze API. Zapis zastąpi poprzednią kopię.")
                         : L("Kopia i eksport zawierają zaszyfrowane sesje i klucze API."))
                        .dsFooterText().multilineTextAlignment(.center)
                }
                if let failure {
                    Text(failure).foregroundStyle(DS.red).font(DSFont.body).multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isStaticText)
                }
                VStack(spacing: 8) {
                    if needsAlternative { alternativeButton }
                    Button { submit() } label: {
                        if busy { ProgressView().tint(needsAlternative ? DS.text : DS.bg) }
                        else { Text(action) }
                    }
                    .buttonStyle(DSButtonStyle(kind: needsAlternative ? .secondary : .primary, height: 52))
                    .accessibilityLabel(action)
                    .disabled(!valid)
                    if item.mode == .passkey && prepared == nil && !needsAlternative {
                        alternativeButton
                    }
                }
            }
            .disabled(busy)
            .foregroundStyle(DS.text)
            .padding(.horizontal, 22)
            .padding(.top, 12).padding(.bottom, 24)
            .frame(maxWidth: 540)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { sheetHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .background(DS.bg.ignoresSafeArea())
        .presentationDetents([.height(sheetHeight), .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(busy)
        #if DEBUG && targetEnvironment(simulator)
        .onAppear {
            if store.isDemo && item.previewMissingPRF { registration = .unconfirmed(Data([1])) }
        }
        #endif
        .onChange(of: phase) { if phase != .active { revealed = false } }
        .onChange(of: captured) { if captured { revealed = false } }
        .onChange(of: failure) {
            if let failure { UIAccessibility.post(notification: .announcement, argument: failure) }
        }
    }

    private var alternativeButton: some View {
        Button(manual ? L("Użyj passkey") : L("Użyj klucza odzyskiwania")) {
            manual.toggle()
            checkInput = ""
            checkingSave = false
            checkedSave = false
            copied = false
            input = ""
            failure = nil
            revealed = false
            confirmed = false
            accessed = false
        }
        .buttonStyle(DSButtonStyle(kind: needsAlternative ? .primary : .secondary, height: 52))
    }

    @ViewBuilder private var recoveryPanel: some View {
        VStack(spacing: 12) {
            let visible = revealed && phase == .active && !captured
            let key = visible ? recovery : String(repeating: "•", count: 64)
            let groups = stride(from: 0, to: key.count, by: 4).map { String(key.dropFirst($0).prefix(4)) }
            let columns = typeSize.isAccessibilitySize ? 1 : typeSize >= .xxLarge ? 2 : 4
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 7) {
                ForEach(groups.indices, id: \.self) { i in
                    Text(verbatim: groups[i])
                        .font(.body.monospaced().weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(visible ? DS.text : DS.text2)
                        .privacySensitive()
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityHidden(!visible)
            Divider()
            let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
            layout {
                Button {
                    revealed.toggle()
                    if revealed { accessed = true }
                } label: {
                    Label(revealed ? L("Ukryj") : L("Pokaż"), systemImage: revealed ? "eye.slash" : "eye")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .disabled(captured)
                Button {
                    UIPasteboard.general.setItems([[UTType.plainText.identifier: recovery]],
                        options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)])
                    accessed = true
                    copied = true
                    UIAccessibility.post(notification: .announcement, argument: L("Skopiowano"))
                } label: {
                    Label(copied ? L("Skopiowano") : L("Kopiuj"), systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .task(id: copied) {
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(3))
                    if !Task.isCancelled { copied = false }
                }
            }
            .font(DSFont.bodyStrong)
            .buttonStyle(.plain)
            .foregroundStyle(DS.accent)
        }
        .padding(.horizontal, 14).padding(.top, 18).padding(.bottom, 6)
        .background(DS.surface, in: RoundedRectangle(cornerRadius: DS.radius, style: .continuous))
        if #available(iOS 26.2, *), prepared == nil {
            managerPanel
        }
        Toggle(L("Klucz jest zapisany w bezpiecznym miejscu"), isOn: $confirmed)
            .font(DSFont.body).tint(DS.accentFill).disabled(!accessed)
    }

    @available(iOS 26.2, *)
    @ViewBuilder private var managerPanel: some View {
        if checkedSave {
            Label(L("Klucz zweryfikowany"), systemImage: "checkmark.circle.fill")
                .font(DSFont.bodyStrong).foregroundStyle(DS.accent)
        } else {
            Button(L("Zapisz w menedżerze haseł")) {
                revealed = false
                offeringSave = true
            }
            .buttonStyle(DSButtonStyle(kind: .secondary, height: 48))
            .alert(L("Zapisz w menedżerze haseł"), isPresented: $offeringSave) {
                Button(L("Anuluj"), role: .cancel) {}
                Button(L("Zapisz")) { saveInManager() }
            } message: {
                Text(L("Klucz zostanie przekazany jako hasło dla Multi Parcels. Używaj go tylko w aplikacji, nigdy na stronie.") + "\n\nmultiparcels.home-labs.pl\n" + item.entry.name)
            }
            if checkingSave {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: item.entry.name).font(DSFont.secondary).foregroundStyle(DS.text2)
                    // Password AutoFill also allows keyboard extensions such as Bitwarden.
                    secretField(L("Wybierz zapisany klucz z menedżera haseł"), text: $checkInput)
                        .onChange(of: checkInput) {
                            if item.entry.matches(checkInput, expected: item.generated) {
                                checkInput = ""
                                checkedSave = true
                                accessed = true
                                failure = nil
                            }
                        }
                    if !checkInput.isEmpty && !checkedSave {
                        Text(L("Nie udało się potwierdzić klucza. Sprawdź wpis w menedżerze haseł."))
                            .font(DSFont.secondary).foregroundStyle(DS.red)
                    }
                }
            }
        }
    }

    @available(iOS 26.2, *)
    private func saveInManager() {
        guard !busy, !store.isDemo, savingKey, prepared == nil,
              let url = URL(string: "https://multiparcels.home-labs.pl/"),
              let scope = ASAutoFillURLScope(url: url),
              let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                  .first(where: { $0.activationState == .foregroundActive })?.keyWindow else { return }
        busy = true
        failure = nil
        checkInput = ""
        Task {
            defer { busy = false }
            do {
                let credential = ASPasswordCredential(user: item.entry.name, password: item.generated)
                try await ASCredentialDataManager().save(password: credential, for: scope, title: item.entry.name, anchor: window)
                // Accepted request does not mean the user saved the key.
                checkingSave = true
            } catch {
                if (error as? ASAuthorizationError)?.code != .canceled { failure = L("Nie udało się potwierdzić klucza. Sprawdź wpis w menedżerze haseł.") }
            }
        }
    }

    private var credentials: some View {
        VStack(alignment: .leading, spacing: 12) {
            secretField(password ? L("Hasło") : L("Klucz odzyskiwania"), text: $input)
            if !restoring && password {
                secretField(L("Powtórz hasło"), text: $repeatInput)
                if !repeatInput.isEmpty && repeatInput != input {
                    Text(L("Hasła się różnią.")).font(DSFont.secondary).foregroundStyle(DS.red)
                }
            }
        }
    }

    private func secretField(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(DSFont.bodyStrong).accessibilityHidden(true)
            SecureField("", text: text)
                .accessibilityLabel(label)
                .textContentType(password && !restoring ? .newPassword : .password)
                .textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive()
                .padding(14).background(DS.surface, in: RoundedRectangle(cornerRadius: DS.controlRadius))
                .overlay(RoundedRectangle(cornerRadius: DS.controlRadius).strokeBorder(DS.lineStrong))
                .onChange(of: text.wrappedValue) { failure = nil }
        }
    }

    private func submit() {
        guard !busy, valid, !store.isDemo else { return }
        busy = true
        failure = nil
        let text = savingKey || (usePasskey && !restoring) ? recovery : input
        let registering = usePasskey
        Task {
            defer { busy = false }
            do {
                if let file = item.file {
                    let data: Data
                    if registering {
                        guard let authenticator = BackupPasskey(application: .shared) else { throw StoreError.importFailed }
                        data = try await authenticator.unlock(file)
                    } else {
                        data = try await Task.detached(priority: .userInitiated) {
                            try BackupCipher.open(file, input: text)
                        }.value
                    }
                    try store.restoreDecryptedBackup(data)
                } else if registering {
                    guard let authenticator = BackupPasskey(application: .shared) else { throw StoreError.importFailed }
                    // Remember the public ID before the second system sheet.
                    // A cancelled or failed assertion must not create duplicates.
                    if registration == nil || registration == .unavailable {
                        let created = try await authenticator.register()
                        registration = created
                        if created.needsAlternative { return }
                    }
                    guard let id = registration?.verificationID else { return }
                    let key = try await Task.detached(priority: .userInitiated) {
                        try BackupCipher(mode: .recovery, input: text)
                    }.value
                    prepared = try await authenticator.verify(id: id, for: key)
                    return
                } else {
                    let mode: BackupCipher.Mode = password ? .password : .recovery
                    let cipher: BackupCipher
                    if let prepared { cipher = prepared }
                    else {
                        cipher = try await Task.detached(priority: .userInitiated) {
                            try BackupCipher(mode: mode, input: text)
                        }.value
                    }
                    try SessionBackups.shared.enable(cipher, store: store)
                }
                input = ""
                repeatInput = ""
                prepared = nil
                complete()
            } catch is CancellationError {
                return
            } catch BackupPasskeyRegistration.Failure.noPRF {
                if restoring {
                    failure = L("Menedżer nie zwrócił klucza szyfrowania (PRF). Użyj klucza odzyskiwania.")
                } else {
                    registration = .unavailable
                }
            } catch {
                failure = registering ? L("Passkey jest niedostępny. Użyj klucza odzyskiwania.") :
                    restoring ? L("Nie można odblokować kopii. Sprawdź hasło lub klucz i plik.") :
                    L("Nie udało się przygotować pliku.")
            }
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
/// Visual fixtures for the existing CI demo. No live key, vault or account access.
struct BackupSheetSample: View {
    @Environment(AppRouter.self) private var router
    @Environment(AppStore.self) private var store
    @State private var sample: BackupPrompt?

    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .onChange(of: router.demoPresentation, initial: true) { _, screen in
                guard store.isDemo, let screen, screen.hasPrefix("backup-") else { sample = nil; return }
                let mode: BackupCipher.Mode = screen == "backup-recovery" ? .recovery : .passkey
                var preview = BackupPrompt(mode: mode, file: screen == "backup-restore" ? Data() : nil,
                                           generated: String(repeating: "0", count: 64), passkeyRecovery: String(repeating: "0", count: 64))
                preview.previewMissingPRF = screen == "backup-no-prf"
                sample = preview
            }
            .sheet(item: $sample) { item in
                BackupUnlockSheet(item: item, complete: {}).allowsHitTesting(false)
            }
    }
}
#endif
