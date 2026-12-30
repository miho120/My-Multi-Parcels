import SwiftUI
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
        VStack(alignment: .leading, spacing: 16) {
            if !onboarding && !store.isDemo {
                Menu {
                    ForEach([BackupCipher.Mode.password, .recovery, .passkey], id: \.rawValue) { mode in
                        Button(mode.label) { configure(mode) }
                    }
                    if backup.enabled {
                        Button(L("Wyłącz i usuń kopię"), role: .destructive) { disabling = true }
                    }
                } label: {
                    LabeledContent(L("Szyfrowana kopia kont")) {
                        Text(backup.mode?.label ?? (backup.enabled ? "…" : L("Wyłączone")))
                        Image(systemName: "chevron.up.chevron.down")
                    }
                }
                Text(backup.enabled ? L("Kopia systemowa i eksport obejmą sesje i klucze API. Zapis zastąpi poprzednią kopię.")
                                    : L("Eksport bez szyfrowania zawiera tylko konfigurację."))
                    .font(.footnote).foregroundStyle(.secondary)
                if backup.unavailable {
                    Text(L("Nie udało się zaktualizować kopii. Wyeksportuj plik."))
                        .foregroundStyle(.orange).font(.footnote)
                }
                if let file = backup.available {
                    Button { restore(file) } label: {
                        Label(L("Przywróć") + " · iCloud", systemImage: "icloud.and.arrow.down")
                    }
                }
                Button {
                    do {
                        document = BackupDocument(try backup.export(store))
                        exporting = true
                    } catch { message = L("Nie udało się przygotować pliku.") }
                } label: {
                    Label(L("Eksportuj konfigurację do pliku"), systemImage: "square.and.arrow.up")
                }
            }
            if !store.isDemo {
                Button { importing = true } label: {
                    Label(L("Importuj konfigurację z pliku"), systemImage: "square.and.arrow.down")
                }
            }
        }
        .buttonStyle(.borderless)
        .confirmationDialog(L("Wyłącz i usuń kopię"), isPresented: $disabling, titleVisibility: .visible) {
            Button(L("Wyłącz i usuń kopię"), role: .destructive) { backup.disable() }
            Button(L("Anuluj"), role: .cancel) {}
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "MultiParcels.json") { result in
            document = nil
            if case .failure = result { message = L("Nie udało się przygotować pliku.") }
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
        Task {
            let result = await DeviceAuthenticator.authenticate(reason: L("Szyfrowana kopia kont"))
            guard result == .success else {
                if result != .cancelled { message = L("Nie udało się potwierdzić tożsamości.") }
                return
            }
            do {
                let key = mode == .password ? "" : try BackupCipher.recoveryKey()
                prompt = BackupPrompt(mode: mode, file: nil, generated: key)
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
    let item: BackupPrompt
    let complete: () -> Void
    @State private var input = ""
    @State private var repeatInput = ""
    @State private var failure: String?
    @State private var busy = false

    private var restoring: Bool { item.file != nil }
    private var password: Bool { item.mode == .password }
    private var valid: Bool {
        if restoring { return !input.isEmpty }
        if password { return BackupCipher.validPassword(input) && input == repeatInput }
        return input.filter { !$0.isWhitespace && $0 != "-" }.uppercased() == item.generated
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(restoring ? L("Odtworzyć zaszyfrowaną kopię?") :
                            L("Kopia systemowa i eksport obejmą sesje i klucze API. Zapis zastąpi poprzednią kopię."))
                    if !restoring && password {
                        Text(L("Minimum 15 znaków, w tym 5 różnych.")).font(.footnote)
                    }
                    if !item.generated.isEmpty {
                        Text(L("Zapisz klucz poza telefonem i wpisz go ponownie. Bez niego możesz utracić dostęp do kopii."))
                        Text(item.generated).font(.system(.body, design: .monospaced))
                            .textSelection(.enabled).privacySensitive().redacted(reason: phase == .active ? [] : .privacy)
                    }
                    if restoring && item.mode == .passkey {
                        Button("Passkey") { submit(usePasskey: true) }.buttonStyle(.borderedProminent)
                    }
                    SecureField(password ? L("Hasło") : L("Klucz odzyskiwania"), text: $input)
                        .autocorrectionDisabled().textInputAutocapitalization(.never).privacySensitive()
                    if !restoring && password {
                        SecureField(L("Powtórz hasło"), text: $repeatInput).privacySensitive()
                    }
                    if let failure { Text(failure).foregroundStyle(.red) }
                    if busy { ProgressView() }
                    Button(restoring ? L("Przywróć") : L("Zapisz")) { submit(usePasskey: false) }
                        .disabled(!valid)
                }
            }
            .disabled(busy)
            .navigationTitle(item.mode.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Anuluj")) { dismiss() }.disabled(busy)
                }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func submit(usePasskey: Bool) {
        guard !busy else { return }
        busy = true
        failure = nil
        let text = input
        let mode = item.mode
        Task {
            defer { busy = false }
            do {
                if let file = item.file {
                    let data: Data
                    if usePasskey {
                        guard let authenticator = BackupPasskey(application: .shared) else { throw StoreError.importFailed }
                        data = try await authenticator.unlock(file)
                    } else {
                        data = try await Task.detached(priority: .userInitiated) {
                            try BackupCipher.open(file, input: text)
                        }.value
                    }
                    try store.restoreDecryptedBackup(data)
                } else {
                    var cipher = try await Task.detached(priority: .userInitiated) {
                        try BackupCipher(mode: mode == .passkey ? .recovery : mode, input: text)
                    }.value
                    if mode == .passkey {
                        guard let authenticator = BackupPasskey(application: .shared) else { throw StoreError.importFailed }
                        cipher = try await authenticator.attach(to: cipher)
                    }
                    try SessionBackups.shared.enable(cipher, store: store)
                }
                input = ""
                repeatInput = ""
                complete()
            } catch {
                failure = usePasskey || (!restoring && mode == .passkey)
                    ? L("Passkey jest niedostępny. Użyj klucza odzyskiwania.")
                    : L("Nie można odblokować kopii. Sprawdź hasło lub klucz i plik.")
            }
        }
    }
}
