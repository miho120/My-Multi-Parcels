import SwiftUI
import Observation
import ParcelKit
import ParcelAppCore

/// Paczka z udostępnienia, która czeka na decyzję użytkownika.
struct IncomingShare: Identifiable {
    let id: String
    let parcel: SharedParcel
}

/// Stan aplikacji ponad ekranami: język, blokada, samouczek i paczki przychodzące z udostępnienia.
@MainActor
@Observable
final class AppSession {
    @ObservationIgnored private let store: AppStore
    @ObservationIgnored private let router: AppRouter
    @ObservationIgnored private let lockWindow: LockWindow = LockWindow()
    /// Po zablokowaniu okno systemowe pokazuje się samo tylko raz — potem czeka na przycisk.
    @ObservationIgnored private var shouldAutoPrompt: Bool = true

    /// Język, w którym działa interfejs. Zmiana przebudowuje widoki.
    private(set) var language: AppLanguage
    private(set) var lock: AppLockState
    private(set) var biometry: BiometryKind
    private(set) var isAuthenticating: Bool = false
    /// Komunikat pod przyciskiem na ekranie blokady.
    var lockMessage: String?
    var incomingShare: IncomingShare?
    /// Krótka informacja w oknie alertu (np. błąd odczytu udostępnionej paczki).
    var notice: String?
    var showsOnboarding: Bool
    let updates: AppUpdates

    init(store: AppStore, router: AppRouter, language: AppLanguage) {
        self.store = store
        self.router = router
        self.language = language
        let isDemo: Bool = store.isDemo
        self.updates = AppUpdates(currentVersion: BuildInfo.marketingVersion,
                                  wasOnboarded: store.device.onboardingCompleted, isDemo: isDemo)
        self.biometry = isDemo ? BiometryKind.faceID : DeviceAuthenticator.kind()
        self.lock = AppLockState(enabled: store.device.appLockEnabled && !isDemo)
        let hasData: Bool = !store.profiles.isEmpty || !store.parcels.isEmpty
        let shows: Bool = OnboardingFlow.shouldShow(device: store.device, hasData: hasData, isDemo: isDemo)
        self.showsOnboarding = shows
        // Kto ma już numery albo paczki (aktualizacja, dane z iCloud), samouczka nie potrzebuje — także później.
        if !shows, !isDemo, !store.device.onboardingCompleted {
            store.updateDevice { device in
                device.onboardingCompleted = true
            }
        }
    }

    // MARK: Język

    /// Wybrany język albo `nil` — wtedy aplikacja idzie za językiem systemu.
    var languageChoice: AppLanguage? {
        store.device.language
    }

    func setLanguage(_ choice: AppLanguage?) {
        store.updateDevice { device in
            device.language = choice
        }
        let resolved: AppLanguage = LanguageChoice.resolve(stored: choice?.rawValue, preferred: Locale.preferredLanguages)
        apply(language: resolved)
    }

    /// Tryb demo i zrzuty ekranu: język bez zapisywania wyboru.
    func apply(language resolved: AppLanguage) {
        guard resolved != language else { return }
        L10n.use(resolved)
        language = resolved
        if !store.isDemo { AppEnvironment.shared.poster.registerCategories() }
        store.languageDidChange()
    }

    // MARK: Blokada

    private var lockEnabled: Bool {
        store.device.appLockEnabled && !store.isDemo
    }

    func refreshBiometry() {
        guard !store.isDemo else { return }
        biometry = DeviceAuthenticator.kind()
    }

    func sceneBecameInactive() {
        lock.becameInactive(enabled: lockEnabled)
        syncLockWindow()
    }

    func sceneEnteredBackground() {
        lock.enteredBackground(enabled: lockEnabled, now: Date())
        syncLockWindow()
    }

    func sceneBecameActive() {
        let wasLocked: Bool = lock.isLocked
        lock.becameActive(enabled: lockEnabled, delay: store.device.appLockDelay, now: Date())
        if lock.isLocked, !wasLocked {
            shouldAutoPrompt = true
            lockMessage = nil
        }
        syncLockWindow()
        refreshBiometry()
        if lock.isLocked, shouldAutoPrompt, !isAuthenticating {
            shouldAutoPrompt = false
            Task {
                await self.unlock()
            }
        }
    }

    /// Prosi o Face ID / Touch ID / kod urządzenia i po sukcesie odsłania aplikację.
    func unlock() async {
        guard lock.isLocked, !isAuthenticating else { return }
        if store.isDemo {
            lock.unlock()
            syncLockWindow()
            return
        }
        isAuthenticating = true
        lockMessage = nil
        let outcome: AppLockOutcome = await DeviceAuthenticator.authenticate(reason: L("Odblokuj Multi Parcels"))
        isAuthenticating = false
        lock.apply(outcome)
        if case .failed(let message) = outcome {
            lockMessage = message
        }
        syncLockWindow()
    }

    /// Włącza albo wyłącza blokadę — po potwierdzeniu tożsamości. Zwraca `false`, gdy zmiana się nie udała.
    func setLockEnabled(_ enabled: Bool) async -> Bool {
        guard enabled != store.device.appLockEnabled else { return true }
        if !store.isDemo {
            let reason: String = enabled ? L("Włącz blokadę Multi Parcels") : L("Wyłącz blokadę Multi Parcels")
            let outcome: AppLockOutcome = await DeviceAuthenticator.authenticate(reason: reason)
            switch outcome {
            case .success:
                break
            case .cancelled:
                return false
            case .unavailable:
                notice = L("To urządzenie nie ma ustawionego kodu ani Face ID / Touch ID. Ustaw je w ustawieniach systemu, żeby włączyć blokadę.")
                return false
            case .failed(let message):
                notice = message
                return false
            }
        }
        store.updateDevice { device in
            device.appLockEnabled = enabled
        }
        lock.settingChanged(enabled: enabled && !store.isDemo)
        syncLockWindow()
        return true
    }

    /// Tryb demo: pokazuje ekran blokady do zrzutu ekranu (bez pytania systemu o tożsamość).
    func showDemoLock(_ shown: Bool) {
        guard store.isDemo else { return }
        lock = AppLockState(enabled: shown)
        syncLockWindow()
    }

    /// Zasłona nad wszystkim, co aplikacja ma na ekranie — także nad otwartymi arkuszami.
    private func syncLockWindow() {
        if lock.isCovered {
            lockWindow.show(session: self, theme: store.settings.theme)
        } else {
            lockWindow.hide()
        }
    }

    // MARK: Udostępnione paczki

    /// Obsługuje odnośnik `mymultiparcels://share?…` albo plik `.mmparcel`. Zwraca `false` dla innych adresów.
    func open(_ url: URL) -> Bool {
        guard ParcelShareCodec.canOpen(url) else { return false }
        do {
            let parcel: SharedParcel
            if url.isFileURL {
                parcel = try readSharedFile(url)
            } else {
                parcel = try ParcelShareCodec.decode(link: url, now: Date())
            }
            incomingShare = IncomingShare(id: parcel.id, parcel: parcel)
        } catch let failure as ParcelShareError {
            notice = failure.message
        } catch {
            notice = ParcelShareError.damaged.message
        }
        return true
    }

    private func readSharedFile(_ url: URL) throws -> SharedParcel {
        let scoped: Bool = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
            // System kopiuje otwierany plik do skrzynki aplikacji — po odczycie kopia nie jest potrzebna.
            if url.path.contains("/Inbox/") {
                try? FileManager.default.removeItem(at: url)
            }
        }
        let size: Int = (try? url.resourceValues(forKeys: [URLResourceKey.fileSizeKey]).fileSize) ?? 0
        guard size <= ParcelShareCodec.maxBytes else {
            throw ParcelShareError.tooLarge
        }
        let data: Data = try Data(contentsOf: url)
        return try ParcelShareCodec.decode(data, now: Date())
    }

    /// Dodaje udostępnioną paczkę do listy i otwiera jej szczegóły.
    func accept(_ share: IncomingShare) {
        let result: SharedImportResult = store.importShared(share.parcel)
        incomingShare = nil
        router.open(parcelID: result.parcelID)
        if case .alreadyTracked = result {
            notice = L("Tę paczkę masz już na liście ze swojego konta przewoźnika.")
            return
        }
        guard !store.isDemo else { return }
        let appStore: AppStore = store
        Task {
            _ = await appStore.refreshManualParcel(result.parcelID)
        }
    }

    // MARK: Samouczek

    func finishOnboarding() {
        store.updateDevice { device in
            device.onboardingCompleted = true
        }
        showsOnboarding = false
    }

    func replayOnboarding() {
        showsOnboarding = true
    }
}
