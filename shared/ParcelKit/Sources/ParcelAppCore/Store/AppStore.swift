import Foundation
import Observation
import ParcelKit

/// Usługi platformy, z których korzysta magazyn stanu.
public struct AppDependencies: Sendable {
    public var files: FileStore
    public var secrets: SecretStore
    public var cloud: KeyValueSync?
    public var notifications: NotificationPoster
    public var engine: RefreshEngine
    public var httpLog: HTTPLogBuffer?
    public var widget: WidgetPublisher?
    public var now: @Sendable () -> Date
    public var calendar: Calendar

    public init(files: FileStore, secrets: SecretStore, cloud: KeyValueSync?, notifications: NotificationPoster,
                engine: RefreshEngine, httpLog: HTTPLogBuffer? = nil, widget: WidgetPublisher? = nil,
                now: @escaping @Sendable () -> Date = { Date() }, calendar: Calendar = .current) {
        self.files = files
        self.secrets = secrets
        self.cloud = cloud
        self.notifications = notifications
        self.engine = engine
        self.httpLog = httpLog
        self.widget = widget
        self.now = now
        self.calendar = calendar
    }
}

/// Co wywołało odświeżanie — od tego zależy minimalny odstęp między odpytaniami.
public enum RefreshReason: String, Sendable {
    /// Użytkownik pociągnął listę albo nacisnął „Odśwież”.
    case manual
    /// Aplikacja wróciła na ekran.
    case appOpened
    /// Timer przy otwartej aplikacji.
    case foreground
    /// Zadanie w tle systemu.
    case background
    /// Akcja „Odśwież paczki” z aplikacji Skróty.
    case shortcut
}

public struct RefreshSummary: Sendable, Equatable {
    public var accountsChecked: Int = 0
    public var failures: Int = 0
    public var changes: Int = 0
    public var notifications: Int = 0
    /// Nic nie było do zrobienia (za wcześnie albo trwa inne odświeżanie).
    public var skipped: Bool = false

    public init() {}
}

/// Wynik dodania udostępnionej paczki.
public enum SharedImportResult: Equatable, Sendable {
    case added(String)
    case updated(String)
    /// Paczka jest już na liście z własnego konta przewoźnika — nic nie zmieniono.
    case alreadyTracked(String)

    public var parcelID: String {
        switch self {
        case .added(let id), .updated(let id), .alreadyTracked(let id): return id
        }
    }
}

public enum StoreError: Error, Equatable, CustomStringConvertible {
    case proRequired
    case invalidPhone
    case duplicatePhone
    case invalidNumber
    case duplicateParcel(String)
    case importFailed

    public var description: String {
        switch self {
        case .proRequired: return "Multi Parcels Pro"
        case .invalidPhone: return L("Numer telefonu powinien mieć 9 cyfr")
        case .duplicatePhone: return L("Ten numer jest już dodany")
        case .invalidNumber: return L("Wpisz numer przesyłki")
        case .duplicateParcel: return L("Ta paczka jest już na liście")
        case .importFailed: return L("Nie udało się odczytać pliku konfiguracji")
        }
    }
}

// JVM obsługuje główny wątek Androida własną pętlą zdarzeń. Zadania magazynu
// w bibliotece JNI wymagają seryjnego wykonawcy niezależnego od tej pętli.
#if os(Android) || PARCEL_JNI
@globalActor public actor ParcelStoreActor {
    public static let shared = ParcelStoreActor()
}
#else
public typealias ParcelStoreActor = MainActor
#endif

/// Główny magazyn stanu aplikacji: numery, konta, paczki, ustawienia i gotowa do wyświetlenia lista.
@ParcelStoreActor
@Observable
public final class AppStore {
    // MARK: Stan obserwowany przez widoki

    public private(set) var config: SyncedConfig
    public private(set) var parcels: [TrackedParcel]
    public private(set) var snapshot = ListSnapshot()
    public private(set) var syncStates: [String: AccountSyncState]
    public private(set) var log: [SyncLogEntry]
    public private(set) var isRefreshing = false
    public private(set) var refreshProgress: RefreshProgress?
    @ObservationIgnored public var onBackupChange: (@ParcelStoreActor () -> Void)?
    @ObservationIgnored public var onBackupErase: (@ParcelStoreActor () -> Void)?
    @ObservationIgnored public var onRefreshProgress: (@ParcelStoreActor @Sendable (RefreshProgress?) -> Void)?
    public private(set) var lastRefreshAt: Date?
    public private(set) var searchText = ""
    public private(set) var apiKeys: APIKeys
    /// Kolejność zapisu określa, które miejsce pozostaje aktywne po wygaśnięciu Pro.
    public private(set) var savedPlaces: [SavedPlace]
    public var homePlace: SavedPlace? { savedPlaces.first }
    public var canAddPlace: Bool {
        savedPlaces.isEmpty || (hasPro && savedPlaces.count < NotificationPlanner.maxSavedPlaces)
    }

    public func canUsePlace(_ id: String) -> Bool {
        guard let index = savedPlaces.firstIndex(where: { $0.id == id }) else { return false }
        return index == 0 || hasPro
    }

    /// Miejsca z tras paczek rozpoznane przez geokoder (zagraniczne miejscowości). Tylko na tym urządzeniu.
    public private(set) var placeBook: PlaceBook
    /// Ustawienia tego urządzenia (blokada, język, samouczek) — poza synchronizacją iCloud.
    public private(set) var device: DeviceSettings
    public let isDemo: Bool
    // Uprawnienia pochodzą ze StoreKit na tym urządzeniu, nigdy z eksportu ani z iCloud.
    public private(set) var hasPro: Bool

    public func setProAccess(_ active: Bool) {
        hasPro = isDemo || active
    }

    public var canAddProfile: Bool { hasPro || profiles.isEmpty }

    public func canUseProfile(_ id: String) -> Bool {
        hasPro || profiles.first?.id == id
    }

    // Po wygaśnięciu zachowujemy historię, sesje i preferencje. Nadal odświeżamy trzy
    // najstarsze integracje pierwszego numeru. Kolejność jest stabilna po scaleniu z iCloud.
    private func freeAccounts(_ profileID: String) -> [CarrierAccount] {
        accounts.filter { $0.profileID == profileID }.sorted {
            $0.createdAt == $1.createdAt ? $0.id < $1.id : $0.createdAt < $1.createdAt
        }
    }

    public func canAddIntegration(to profileID: String) -> Bool {
        hasPro || (canUseProfile(profileID) && freeAccounts(profileID).count < 3)
    }

    public func canUseAccount(_ account: CarrierAccount) -> Bool {
        hasPro || (canUseProfile(account.profileID) &&
            freeAccounts(account.profileID).prefix(3).contains { $0.id == account.id })
    }

    @ObservationIgnored public let deps: AppDependencies
    @ObservationIgnored private var activity = RefreshActivity()
    @ObservationIgnored private var replacedSessions = Set<String>()
    @ObservationIgnored private var afterLogin = [String: CheckedContinuation<Void, Never>]()
    @ObservationIgnored private var manualAttempts: [String: Date]
    @ObservationIgnored private var manualBaselines: Set<String>
    /// Paczki ręczne czekające na sprawdzenie przez stronę przewoźnika (poza zwykłym odświeżaniem).
    @ObservationIgnored private var browserQueue: [ManualParcel] = []
    @ObservationIgnored private var browserCurrentID: String?
    @ObservationIgnored private var browserTask: Task<Void, Never>?
    /// Ostatnio zlecone planowanie przypomnień — następne czeka na jego koniec.
    @ObservationIgnored private var reminderUpdate: Task<Void, Never>?
    @ObservationIgnored private var overridesByID: [String: ParcelOverride] = [:]
    @ObservationIgnored private var parcelIndex: [String: Int] = [:]
    @ObservationIgnored private var publishedWidgetData: WidgetData?

    static let stateFile = "state.json"
    static let parcelsFile = "parcels.json"
    static let logFile = "log.json"
    static let placesFile = "places.json"
    static let placeBookFile = "placebook.json"
    static let logLimit = 200

    /// Miejsca użytkownika. Osobny plik, bo nie należą do konfiguracji synchronizowanej przez iCloud.
    struct LocalPlaces: Codable {
        // Format sprzed wprowadzenia listy. Promień był wówczas w ustawieniach.
        struct LegacyHome: Codable {
            var location: GeoPoint
            var label: String?
            var savedAt: Date
        }
        var home: LegacyHome?
        var places: [SavedPlace]?

        func decoded(legacyRadius: Int) -> [SavedPlace] {
            if let places { return places }
            guard let home else { return [] }
            return [SavedPlace(location: home.location, label: home.label, savedAt: home.savedAt,
                               id: "home", radius: legacyRadius)]
        }
    }

    struct LocalState: Codable {
        var config = SyncedConfig()
        var syncStates: [String: AccountSyncState] = [:]
        var manualAttempts: [String: Date] = [:]
        var manualBaselines: Set<String> = []
        var lastRefreshAt: Date?
    }

    public init(deps: AppDependencies, isDemo: Bool = false, hasPro: Bool = false) {
        self.hasPro = isDemo || hasPro
        self.deps = deps
        self.isDemo = isDemo
        var state = LocalState()
        if let data = deps.files.read(Self.stateFile), let decoded = try? AppJSON.decode(LocalState.self, from: data) {
            state = decoded
        }
        config = state.config
        manualAttempts = state.manualAttempts
        manualBaselines = state.manualBaselines
        lastRefreshAt = state.lastRefreshAt
        if let data = deps.files.read(Self.parcelsFile), var decoded = try? AppJSON.decode([TrackedParcel].self, from: data) {
            for index in decoded.indices {
                switch decoded[index].parcel.carrier {
                case .ups: UPSNumberTracker.normalizeStoredParcel(&decoded[index].parcel)
                case .dpd: DPDProvider.normalizeStoredParcel(&decoded[index].parcel)
                default: break
                }
            }
            parcels = decoded
        } else {
            parcels = []
            // A cursor is only valid with the parcel file it describes.
            for id in state.syncStates.keys {
                state.syncStates[id]?.incomingCheckpoint = nil
                state.syncStates[id]?.outgoingCheckpoint = nil
            }
        }
        syncStates = state.syncStates
        if let data = deps.files.read(Self.logFile), let decoded = try? AppJSON.decode([SyncLogEntry].self, from: data) {
            log = decoded
        } else {
            log = []
        }
        apiKeys = deps.secrets.apiKeys()
        var migratedHome = false
        if let data = deps.files.read(Self.placesFile), let decoded = try? AppJSON.decode(LocalPlaces.self, from: data) {
            savedPlaces = decoded.decoded(legacyRadius: state.config.settings.value.homeRadius)
            migratedHome = decoded.home != nil && decoded.places == nil
        } else {
            savedPlaces = []
        }
        if let data = deps.files.read(Self.placeBookFile), let decoded = try? AppJSON.decode(PlaceBook.self, from: data) {
            placeBook = decoded
        } else {
            placeBook = PlaceBook()
        }
        device = DeviceSettings.load(from: deps.files)
        // Późniejsze scalenie ustawień iCloud nie może zmienić promienia po ponownym uruchomieniu.
        if migratedHome { savePlaces() }
        reconcileAccountStates()
        reindex()
        rebuild()
    }

    // MARK: Odczyt

    public var profiles: [PhoneProfile] {
        config.profiles.items.sorted { lhs, rhs in
            lhs.sortIndex != rhs.sortIndex ? lhs.sortIndex < rhs.sortIndex : lhs.id < rhs.id
        }
    }

    public var accounts: [CarrierAccount] { config.accounts.items }
    public var manualParcels: [ManualParcel] { config.manual.items }
    public var settings: AppSettings {
        var settings = config.settings.value
        if let homePlace { settings.homeRadius = homePlace.radius }
        return settings
    }
    public var listPrefs: ListPreferences { config.listPrefs.value }
    public var overrides: [String: ParcelOverride] { overridesByID }

    public func profile(_ id: String?) -> PhoneProfile? {
        guard let id else { return nil }
        return config.profiles.items.first { $0.id == id }
    }

    public func account(_ id: String) -> CarrierAccount? {
        config.accounts.items.first { $0.id == id }
    }

    public func accounts(forProfile profileID: String) -> [CarrierAccount] {
        config.accounts.items.filter { $0.profileID == profileID }.sorted { $0.carrier.displayName < $1.carrier.displayName }
    }

    public func tracked(_ id: String) -> TrackedParcel? {
        guard let index = parcelIndex[id], index < parcels.count, parcels[index].id == id else {
            return parcels.first { $0.id == id }
        }
        return parcels[index]
    }

    public func override(for id: String) -> ParcelOverride {
        overridesByID[id] ?? ParcelOverride(id: id)
    }

    public func manualParcel(_ id: String) -> ManualParcel? {
        config.manual.items.first { $0.id == id }
    }

    public var resolver: ProfileResolver {
        ProfileResolver(profiles: config.profiles.items, accounts: config.accounts.items, manual: config.manual.items)
    }

    public func profiles(for tracked: TrackedParcel) -> [PhoneProfile] {
        resolver.profiles(for: tracked)
    }

    public func syncState(_ accountID: String) -> AccountSyncState {
        syncStates[accountID] ?? AccountSyncState()
    }

    /// Ile niezakończonych paczek pochodzi z danego konta przewoźnika (licznik w zakładce „Konta”).
    public func activeParcelCount(forAccount accountID: String) -> Int {
        countedParcels(forAccount: accountID).count
    }

    /// Niezakończone paczki konta liczone w zakładce „Konta”. Paczki ukryte — ręcznie albo jako martwe
    /// etykiety — wchodzą do licznika tylko wtedy, gdy użytkownik włączył ich liczenie.
    private func countedParcels(forAccount accountID: String) -> [TrackedParcel] {
        let settings = self.settings
        let now = deps.now()
        return parcels.filter { tracked in
            guard tracked.accountIDs.contains(accountID), !tracked.isFinished, !tracked.isPickupPending else { return false }
            if settings.countHiddenInNumbers {
                return true
            }
            return !ListOrganizer.isHidden(tracked, override: overridesByID[tracked.id], settings: settings, now: now)
        }
    }

    /// Paczki czekające na odbiór — niezależnie od tego, co akurat pokazuje lista (kierunek, filtry, wyszukiwanie).
    public var toPickupCount: Int {
        ListOrganizer.badgeCount(listInput())
    }

    /// Ile z niezakończonych paczek konta użytkownik sam nadał (na tych samych zasadach co licznik konta).
    public func activeSentCount(forAccount accountID: String) -> Int {
        countedParcels(forAccount: accountID).filter { $0.parcel.isOutgoing }.count
    }

    /// Konta wymagające ponownego logowania.
    public var accountsNeedingLogin: [CarrierAccount] {
        config.accounts.items.filter { $0.state == .needsLogin && canUseAccount($0) }
    }

    /// Liczba na plakietce zakładki „Konta”: konta wymagające ponownego logowania; zero, gdy plakietka jest wyłączona.
    public var numbersBadgeCount: Int {
        settings.numbersTabBadge ? accountsNeedingLogin.count : 0
    }

    /// Czy powiadomienia dla paczki są włączone po uwzględnieniu wszystkich poziomów ustawień.
    public func notificationsEffective(for id: String) -> Bool {
        guard let record = tracked(id) else { return settings.notificationsEnabled }
        return NotificationPolicy.isEnabled(override: overridesByID[id], profiles: profiles(for: record), settings: settings)
    }

    /// Czy aplikacja potrafi sama śledzić tę paczkę ręczną (inaczej tylko link do strony przewoźnika).
    public func canAutoTrack(_ manual: ManualParcel) -> Bool {
        deps.engine.canTrack(manual, keys: apiKeys)
    }

    /// Czy status tej paczki ręcznej jest czytany ze strony przewoźnika — a więc tylko przy otwartej aplikacji
    /// (w tle sprawdza ją wyłącznie zapas: klucz API użytkownika).
    public func usesCarrierSite(_ manual: ManualParcel) -> Bool {
        deps.engine.usesBrowser(manual, keys: apiKeys)
    }

    public func row(for id: String) -> ParcelRowModel? {
        snapshot.rows.first { $0.id == id } ?? {
            guard let record = tracked(id).map(snapshot.withCompartment) else { return nil }
            let formatter = DayFormatter(calendar: deps.calendar)
            return ListOrganizer.makeItem(record, override: overridesByID[id], profiles: profiles(for: record),
                                          hidden: overridesByID[id]?.isHidden ?? false, input: listInput(), formatter: formatter,
                                          sharedOrigin: resolver.sharedOrigin(for: record)).row
        }()
    }

    // MARK: Numery telefonów

    @discardableResult
    public func addProfile(phone: String, alias: String, colorHex: String? = nil) throws -> PhoneProfile {
        guard canAddProfile else { throw StoreError.proRequired }
        let normalized = PhoneNumber.normalize(phone)
        guard normalized.count == 9 else { throw StoreError.invalidPhone }
        guard !config.profiles.items.contains(where: { $0.phone == normalized }) else { throw StoreError.duplicatePhone }
        let used = Set(config.profiles.items.map(\.colorHex))
        let color = colorHex ?? PhoneProfile.palette.first { !used.contains($0) } ?? PhoneProfile.palette[config.profiles.items.count % PhoneProfile.palette.count]
        let nextIndex = (config.profiles.items.map(\.sortIndex).max() ?? -1) + 1
        let profile = PhoneProfile(phone: normalized, alias: alias.trimmingCharacters(in: .whitespacesAndNewlines), colorHex: color,
                                   sortIndex: nextIndex)
        mutate { config, now in config.profiles.upsert(profile, at: now) }
        return profile
    }

    public func updateProfile(_ profile: PhoneProfile) throws {
        guard self.profile(profile.id) != nil else { throw StoreError.invalidPhone }
        var updated = profile
        updated.phone = PhoneNumber.normalize(profile.phone)
        guard updated.phone.count == 9 else { throw StoreError.invalidPhone }
        guard !config.profiles.items.contains(where: { $0.phone == updated.phone && $0.id != updated.id }) else {
            throw StoreError.duplicatePhone
        }
        updated.alias = profile.alias.trimmingCharacters(in: .whitespacesAndNewlines)
        mutate { config, now in config.profiles.upsert(updated, at: now) }
    }

    public func setProfileEnabled(_ id: String, _ enabled: Bool) {
        guard var profile = profile(id), profile.isEnabled != enabled else { return }
        profile.isEnabled = enabled
        mutate { config, now in config.profiles.upsert(profile, at: now) }
    }

    public func setProfileNotifications(_ id: String, _ mode: NotificationMode) {
        guard var profile = profile(id), profile.notifications != mode else { return }
        profile.notifications = mode
        mutate { config, now in config.profiles.upsert(profile, at: now) }
    }

    /// Zmienia kolejność numerów (parametry jak w `onMove` listy SwiftUI).
    public func moveProfiles(fromOffsets source: IndexSet, toOffset destination: Int) {
        var ordered = profiles
        let moving = source.sorted().map { ordered[$0] }
        let insertion = destination - source.filter { $0 < destination }.count
        ordered.removeAll { item in moving.contains { $0.id == item.id } }
        ordered.insert(contentsOf: moving, at: max(0, min(insertion, ordered.count)))
        mutate { config, now in
            for (index, item) in ordered.enumerated() where item.sortIndex != index {
                var copy = item
                copy.sortIndex = index
                config.profiles.upsert(copy, at: now)
            }
        }
    }

    /// Usuwa numer razem z jego kontami przewoźników i zapisanymi sesjami.
    public func deleteProfile(_ id: String) {
        let removedAccounts = config.accounts.items.filter { $0.profileID == id }
        for account in removedAccounts {
            deps.engine.removeSession(account.id)
            syncStates[account.id] = nil
        }
        let removedIDs = Set(removedAccounts.map(\.id))
        detach(accountIDs: removedIDs)
        mutate { config, now in
            for account in removedAccounts {
                config.accounts.remove(id: account.id, at: now)
            }
            for manual in config.manual.items where manual.profileID == id {
                var copy = manual
                copy.profileID = nil
                config.manual.upsert(copy, at: now)
            }
            var prefs = config.listPrefs.value
            if prefs.profileIDs.remove(id) != nil {
                config.listPrefs = Stamped(prefs, modifiedAt: now)
            }
            config.profiles.remove(id: id, at: now)
        }
        saveParcels()
    }

    // MARK: Konta przewoźników

    /// Rejestruje konto po udanym logowaniu (nowe albo ponownie zalogowane).
    @discardableResult
    public func completeLogin(_ pending: PendingLogin, loginName: String? = nil) throws -> CarrierAccount {
        // Limity mogły zmienić się podczas logowania, np. po scaleniu z iCloud.
        let existing = account(pending.accountID)
        // Ponowne logowanie nie może odtworzyć w międzyczasie usuniętego konta.
        if existing == nil, pending.confirmation == nil {
            deps.secrets.removeSecrets(for: pending.accountID)
            throw CarrierError.loginRejected(L("Warunki korzystania"))
        }
        guard profile(pending.profileID) != nil,
              existing.map({ canUseAccount($0) }) ?? canAddIntegration(to: pending.profileID) else {
            if existing == nil { deps.secrets.removeSecrets(for: pending.accountID) }
            throw StoreError.proRequired
        }
        if let confirmation = pending.confirmation {
            guard var session = deps.secrets.secrets(for: pending.accountID), !session.isEmpty else {
                deps.secrets.removeSecrets(for: pending.accountID)
                throw CarrierError.loginRejected(L("Logowanie nie powiodło się"))
            }
            session.connectionConfirmation = confirmation
            deps.secrets.save(session, for: pending.accountID)
        }
        var account = existing
            ?? CarrierAccount(id: pending.accountID, carrier: pending.carrier, profileID: pending.profileID, login: pending.login,
                              createdAt: deps.now())
        account.state = .active
        account.isEnabled = true
        account.login = loginName?.nilIfBlank ?? pending.login
        var state = syncStates[account.id] ?? AccountSyncState()
        state.lastError = nil
        state.failureCount = 0
        state.nextAllowedAt = nil
        state.lastAttemptAt = nil
        state.incomingCheckpoint = nil
        state.outgoingCheckpoint = nil
        syncStates[account.id] = state
        if activity.contains(.account(account.id)) { replacedSessions.insert(account.id) }
        let saved = account
        mutate { config, now in config.accounts.upsert(saved, at: now) }
        appendLog(SyncLogEntry(date: deps.now(), carrier: saved.carrier, title: accountTitle(saved), message: L("Zalogowano")))
        return saved
    }

    public func setAccountEnabled(_ id: String, _ enabled: Bool) {
        guard var account = account(id), account.isEnabled != enabled else { return }
        account.isEnabled = enabled
        mutate { config, now in config.accounts.upsert(account, at: now) }
    }

    /// Usuwa konto, jego sesję i paczki, które pochodziły wyłącznie z niego.
    public func removeAccount(_ id: String) {
        deps.engine.removeSession(id)
        syncStates[id] = nil
        detach(accountIDs: [id])
        mutate { config, now in config.accounts.remove(id: id, at: now) }
        saveParcels()
    }

    /// Czy istnieje już konto tego przewoźnika dla numeru.
    public func existingAccount(carrier: Carrier, profileID: String) -> CarrierAccount? {
        config.accounts.items.first { $0.carrier == carrier && $0.profileID == profileID }
    }

    private func detach(accountIDs: Set<String>) {
        guard !accountIDs.isEmpty else { return }
        parcels = parcels.compactMap { tracked in
            guard tracked.accountIDs.contains(where: accountIDs.contains) else { return tracked }
            var copy = tracked
            for id in tracked.accountIDs where accountIDs.contains(id) { copy.detachAccount(id) }
            if copy.accountIDs.isEmpty, !copy.isManual { return nil }
            return copy
        }
        reindex()
    }

    // MARK: Paczki

    public func rename(_ id: String, to name: String?) {
        updateOverride(id) { $0.customName = name?.nilIfBlank }
    }

    public func setHidden(_ id: String, _ hidden: Bool) {
        updateOverride(id) { $0.isHidden = hidden }
    }

    /// Tylko treść QR od użytkownika. Nie wnioskujemy formatu z PIN-u i nie wykonujemy treści kodu.
    @discardableResult
    public func setOrlenPickupQR(_ id: String, payload: String?) -> Bool {
        guard let index = parcels.firstIndex(where: { $0.id == id }), parcels[index].canUseOrlenApp else {
            return false
        }
        if let payload {
            guard parcels[index].parcel.qrCode?.nilIfBlank == nil,
                  parcels[index].importedPickupQR == nil,
                  payload.utf8.count <= 1024, payload.nilIfBlank != nil, !payload.utf8.contains(0),
                  !parcels.contains(where: { $0.importedPickupQR == payload }) else { return false }
        }
        parcels[index].importedPickupQR = payload
        saveParcels()
        return true
    }

    @discardableResult
    public func setPocztexPickupSMS(_ id: String, message: String?) -> Bool {
        guard let index = parcels.firstIndex(where: { $0.id == id }) else { return false }
        let tracked = parcels[index]
        if let message {
            guard tracked.canImportPocztexSMS,
                  let sms = PocztexPickupMessage.parse(message, for: tracked.parcel.trackingNumber, now: deps.now()),
                  tracked.parcel.pickupCode?.nilIfBlank.map({ $0 == sms.code }) ?? true else { return false }
            parcels[index].importedPocztexPickup = sms
        } else {
            guard tracked.importedPocztexPickup != nil else { return false }
            parcels[index].importedPocztexPickup = nil
        }
        guard saveParcels() else {
            parcels[index] = tracked
            return false
        }
        rebuild()
        return true
    }

    /// Oznaczenie na tym urządzeniu. Przewoźnik potwierdzi odbiór przy synchronizacji.
    public func setPickedUp(_ id: String, pickedUp: Bool) {
        guard let index = parcels.firstIndex(where: { $0.id == id }),
              pickedUp ? parcels[index].canMarkPickedUp : parcels[index].isPickupPending else { return }
        let now = deps.now()
        parcels[index].markedPickedUpAt = pickedUp ? now : nil
        parcels[index].seenAt = now
        saveParcels()
        rebuild()
        Task { await self.updateRemindersAndBadge() }
    }

    /// Wycisza tylko to zdarzenie. Przesyłka pozostaje aktywna i dalej się synchronizuje.
    public func setProblemResolved(_ id: String, resolved: Bool) {
        guard let index = parcels.firstIndex(where: { $0.id == id }),
              resolved ? parcels[index].canResolveProblem : parcels[index].isProblemResolved else { return }
        let now = deps.now()
        parcels[index].resolvedProblemAt = resolved ? now : nil
        parcels[index].seenAt = now
        saveParcels()
        rebuild()
        Task { await self.updateRemindersAndBadge() }
    }

    public func setParcelNotifications(_ id: String, _ mode: NotificationMode) {
        updateOverride(id) { $0.notifications = mode }
    }

    private func updateOverride(_ id: String, _ change: (inout ParcelOverride) -> Void) {
        var override = overridesByID[id] ?? ParcelOverride(id: id)
        let before = override
        change(&override)
        guard override != before else { return }
        let saved = override
        mutate { config, now in config.overrides.upsert(saved, at: now) }
    }

    /// Oznacza zmianę jako obejrzaną (po otwarciu szczegółów).
    public func markSeen(_ id: String) {
        guard let index = parcels.firstIndex(where: { $0.id == id }), parcels[index].isUnread else { return }
        parcels[index].seenAt = deps.now()
        saveParcels()
        rebuild()
    }

    public func markAllSeen() {
        let now = deps.now()
        var changed = false
        for index in parcels.indices where parcels[index].isUnread {
            parcels[index].seenAt = now
            changed = true
        }
        guard changed else { return }
        saveParcels()
        rebuild()
    }

    /// Dodaje paczkę ręcznie po numerze. Zwraca identyfikator paczki.
    @discardableResult
    public func addManualParcel(carrier: Carrier, number: String, profileID: String? = nil, name: String? = nil,
                                direction: ParcelDirection = .incoming) throws -> String {
        let cleaned = CarrierNumber.clean(number)
        guard cleaned.count >= 6 else { throw StoreError.invalidNumber }
        let manual = ManualParcel(carrier: carrier, number: cleaned, profileID: profileID, addedAt: deps.now(),
                                  direction: direction)
        if config.manual.items.contains(where: { $0.id == manual.id }) {
            throw StoreError.duplicateParcel(manual.id)
        }
        if let index = parcels.firstIndex(where: { $0.id == manual.id }) {
            // Paczka jest już na liście z konta przewoźnika — tylko dopisujemy źródło ręczne.
            parcels[index].isManual = true
        } else {
            parcels.append(ParcelMerger.placeholder(for: manual, now: deps.now()))
        }
        reindex()
        saveParcels()
        mutate { config, now in
            config.manual.upsert(manual, at: now)
            if let name = name?.nilIfBlank {
                var override = config.overrides.items.first { $0.id == manual.id } ?? ParcelOverride(id: manual.id)
                override.customName = name
                config.overrides.upsert(override, at: now)
            }
        }
        return manual.id
    }

    public func assignManualParcel(_ id: String, toProfile profileID: String?) {
        guard var manual = manualParcel(id), manual.profileID != profileID else { return }
        manual.profileID = profileID
        mutate { config, now in config.manual.upsert(manual, at: now) }
    }

    /// Usuwa paczkę dodaną ręcznie (paczki z kont można tylko ukryć — wróciłyby przy następnym odświeżeniu).
    public func removeManualParcel(_ id: String) {
        guard manualParcel(id) != nil else { return }
        manualAttempts[id] = nil
        manualBaselines.remove(id)
        if let index = parcels.firstIndex(where: { $0.id == id }) {
            if parcels[index].accountIDs.isEmpty {
                parcels.remove(at: index)
            } else {
                parcels[index].isManual = false
            }
        }
        reindex()
        saveParcels()
        mutate { config, now in
            config.manual.remove(id: id, at: now)
            config.overrides.remove(id: id, at: now)
        }
    }

    // MARK: Udostępnianie

    /// Stan paczki do przekazania innej osobie (AirDrop, komunikator, SMS, kod QR).
    public func sharedParcel(_ id: String, options: ParcelShareOptions = ParcelShareOptions()) -> SharedParcel? {
        guard let record = tracked(id), !record.isPickupPending else { return nil }
        let parcel = record.displayParcel
        let name = overridesByID[id]?.customName?.nilIfBlank ?? parcel.carrierTitle?.nilIfBlank
        // Numer telefonu, do którego paczka jest przypisana u udostępniającego; cudzego numeru nie przekazujemy dalej.
        let phone = options.includesPhone ? profiles(for: record).first?.phone : nil
        return SharedParcel(
            carrier: parcel.carrier, number: parcel.trackingNumber, name: name, status: parcel.status,
            statusText: parcel.statusText?.nilIfBlank
                ?? StatusNormalizer.displayText(raw: parcel.rawStatus, carrier: parcel.carrier, status: parcel.status),
            sender: parcel.sender?.nilIfBlank,
            pickupCode: options.includesPickupCode ? parcel.pickupCode?.nilIfBlank : nil,
            qrCode: options.includesPickupCode ? parcel.qrCode?.nilIfBlank : nil,
            pickupDeadline: parcel.pickupDeadline, pickupDeadlineIsDay: parcel.pickupDeadlineIsDay,
            pickupPoint: parcel.pickupPoint, phone: phone, sharedAt: deps.now())
    }

    /// Dodaje paczkę udostępnioną przez inną osobę. Numer tej osoby jest etykietą na liście paczek,
    /// ale nie staje się numerem w zakładce „Konta”.
    @discardableResult
    public func importShared(_ shared: SharedParcel) -> SharedImportResult {
        let id = shared.id
        let now = deps.now()
        // Paczkę z własnego konta przewoźnika znamy lepiej niż z cudzego opisu.
        if let existing = tracked(id), !existing.accountIDs.isEmpty {
            return .alreadyTracked(id)
        }
        let snapshot = shared.makeParcel()
        let result: SharedImportResult
        if let index = parcels.firstIndex(where: { $0.id == id }) {
            let previous = parcels[index].parcel
            parcels[index].parcel = ParcelMerger.applyingShared(snapshot, to: previous)
            parcels[index].isManual = true
            parcels[index].goneAt = nil
            parcels[index].reconcileLocalMarks(previous: previous)
            parcels[index].changedAt = now
            result = .updated(id)
        } else {
            var record = TrackedParcel(parcel: snapshot, isManual: true, firstSeenAt: now)
            record.changedAt = now
            parcels.append(record)
            result = .added(id)
        }
        reindex()
        saveParcels()
        let origin = SharedOrigin(phone: shared.phone, sharedAt: shared.sharedAt)
        mutate { config, now in
            var manual = config.manual.items.first { $0.id == id }
                ?? ManualParcel(carrier: shared.carrier, number: shared.number, addedAt: now)
            manual.sharedFrom = origin
            config.manual.upsert(manual, at: now)
            if let name = shared.name?.nilIfBlank {
                var override = config.overrides.items.first { $0.id == id } ?? ParcelOverride(id: id)
                if override.customName?.nilIfBlank == nil {
                    override.customName = name
                    config.overrides.upsert(override, at: now)
                }
            }
        }
        rebuild()
        return result
    }

    // MARK: Lista i ustawienia

    public func setSearchText(_ text: String) {
        guard text != searchText else { return }
        searchText = text
        rebuild()
    }

    public func updateListPrefs(_ change: (inout ListPreferences) -> Void) {
        var prefs = config.listPrefs.value
        change(&prefs)
        guard prefs != config.listPrefs.value else { return }
        mutate { config, now in config.listPrefs = Stamped(prefs, modifiedAt: now) }
    }

    public func toggleSection(_ id: String) {
        updateListPrefs { prefs in
            if prefs.collapsedSections.remove(id) == nil {
                prefs.collapsedSections.insert(id)
            }
        }
    }

    public func toggleProfileFilter(_ id: String) {
        updateListPrefs { prefs in
            if prefs.profileIDs.remove(id) == nil {
                prefs.profileIDs.insert(id)
            }
        }
    }

    public func toggleCarrierFilter(_ carrier: Carrier) {
        updateListPrefs { prefs in
            if prefs.carriers.remove(carrier) == nil {
                prefs.carriers.insert(carrier)
            }
        }
    }

    public func clearFilters() {
        updateListPrefs { prefs in
            prefs.carriers = []
            prefs.profileIDs = []
            prefs.showHidden = false
            prefs.scope = .active
        }
    }

    public func updateSettings(_ change: (inout AppSettings) -> Void) {
        var settings = self.settings
        change(&settings)
        guard settings != self.settings else { return }
        // Starsze ekrany wciąż zmieniają promień przez ustawienia. Po migracji jest lokalny.
        if let homePlace {
            if settings.homeRadius != homePlace.radius {
                savedPlaces[0].radius = settings.homeRadius
                savePlaces()
            }
            settings.homeRadius = config.settings.value.homeRadius
        }
        if settings != config.settings.value {
            let cloudWasEnabled = config.settings.value.iCloudSyncEnabled
            mutate { config, now in config.settings = Stamped(settings, modifiedAt: now) }
            if settings.iCloudSyncEnabled, !cloudWasEnabled {
                syncWithCloud()
            }
        }
        Task { await self.updateRemindersAndBadge() }
    }

    /// Zmienia ustawienia tego urządzenia (blokada, język, samouczek, CarPlay).
    public func updateDevice(_ change: (inout DeviceSettings) -> Void) {
        var updated = device
        change(&updated)
        guard updated != device else { return }
        device = updated
        saveDevice()
    }

    /// Po zmianie języka: lista, widżet i zaplanowane przypomnienia dostają teksty w nowym języku.
    public func languageDidChange() {
        rebuild()
        Task { await self.updateRemindersAndBadge() }
    }

    /// Pierwsze miejsce jest dostępne bez subskrypcji. Zmiana nazwy lub pinezki zachowuje jego kolejność.
    @discardableResult
    public func savePlace(_ place: SavedPlace) -> Bool {
        guard place.isValid else { return false }
        let key = NotificationPlanner.placeKey(place.location)
        guard !savedPlaces.contains(where: { $0.id != place.id && NotificationPlanner.placeKey($0.location) == key })
        else { return false }
        if let index = savedPlaces.firstIndex(where: { $0.id == place.id }) {
            guard canUsePlace(place.id) else { return false }
            if savedPlaces[index] == place { return true }
            savedPlaces[index] = place
        } else {
            guard canAddPlace else { return false }
            savedPlaces.append(place)
        }
        savePlaces()
        Task { await self.updateRemindersAndBadge() }
        return true
    }

    /// Usunąć można także nieaktywne miejsce. Po usunięciu pierwszego jego rolę przejmuje kolejne.
    public func removePlace(_ id: String) {
        guard let index = savedPlaces.firstIndex(where: { $0.id == id }) else { return }
        savedPlaces.remove(at: index)
        savePlaces()
        if savedPlaces.isEmpty && settings.homeReminderEnabled {
            updateSettings { $0.homeReminderEnabled = false }
        } else {
            Task { await self.updateRemindersAndBadge() }
        }
    }

    /// Zgodność z samouczkiem i trybem demo, które operują na pierwszym miejscu.
    public func setHomePlace(_ place: SavedPlace?) {
        if let place {
            savePlace(SavedPlace(location: place.location, label: place.label, savedAt: place.savedAt,
                                 id: homePlace?.id ?? place.id, name: place.name, radius: settings.homeRadius))
        } else if let homePlace {
            removePlace(homePlace.id)
        }
    }

    /// Wynik sprawdzenia miejsca w geokoderze; `location == nil` — nie znaleziono.
    public struct LocatedPlace: Sendable {
        public var place: PlaceResolver.QualifiedPlace
        public var name: String?
        public var location: GeoPoint?

        public init(place: PlaceResolver.QualifiedPlace, name: String?, location: GeoPoint?) {
            self.place = place
            self.name = name
            self.location = location
        }
    }

    /// Zapamiętuje sprawdzone miejsca; szczegóły paczki od razu dostają pełniejszą trasę.
    public func recordLocatedPlaces(_ results: [LocatedPlace]) {
        guard !results.isEmpty else { return }
        var updated = placeBook
        let now = deps.now()
        for result in results {
            updated.record(result.place, name: result.name, location: result.location, at: now)
        }
        guard updated != placeBook else { return }
        placeBook = updated
        savePlaceBook()
    }

    public func setAPIKeys(_ keys: APIKeys) {
        guard keys != apiKeys else { return }
        apiKeys = keys
        deps.secrets.save(keys)
        onBackupChange?()
    }

    // MARK: Odświeżanie

    private func publishProgress() {
        let progress = activity.progress
        guard progress != refreshProgress else { return }
        refreshProgress = progress
        onRefreshProgress?(progress)
    }

    private func endRefresh(_ work: [RefreshWork]) {
        activity.end(work)
        for case .account(let id) in work {
            replacedSessions.remove(id)
            afterLogin.removeValue(forKey: id)?.resume()
        }
        publishProgress()
    }

    /// Pulling the list checks for changes. The separate single-account action
    /// always starts from scratch, as does the first successful check after 24 h.
    private func refreshPlan(for account: CarrierAccount, now: Date) -> AccountRefreshPlan {
        guard let state = syncStates[account.id], state.hasBaseline else { return AccountRefreshPlan() }
        var plan = AccountRefreshPlan()
        if let checkpoint = state.incomingCheckpoint, checkpoint.usable(at: now, days: settings.historyDays) {
            plan.incoming = checkpoint
        }
        if state.hasSentBaseline, let checkpoint = state.outgoingCheckpoint, checkpoint.usable(at: now, days: settings.historyDays) {
            plan.outgoing = checkpoint
        }
        if account.carrier != .inpost {
            for record in parcels where record.accountIDs == [account.id] && !record.isManual &&
                record.parcel.status.isTerminal && record.parcel.terminalListDigest != nil {
                if (record.parcel.isOutgoing ? plan.outgoing : plan.incoming) != nil {
                    plan.previous[record.id] = record.parcel
                }
            }
        }
        return plan
    }

    func isDue(_ account: CarrierAccount, reason: RefreshReason, now: Date) -> Bool {
        guard canUseAccount(account), account.isEnabled, account.state == .active,
              !activity.contains(.account(account.id)) else { return false }
        let state = syncStates[account.id] ?? AccountSyncState()
        if let next = state.nextAllowedAt, next > now, reason != .manual { return false }
        guard let last = state.lastAttemptAt else { return true }
        return now.timeIntervalSince(last) >= minimumInterval(reason)
    }

    func minimumInterval(_ reason: RefreshReason) -> TimeInterval {
        switch reason {
        case .manual: return 10
        case .appOpened: return 60
        case .foreground: return max(60, Double(settings.foregroundRefreshMinutes) * 60 - 5)
        case .background, .shortcut: return 120
        }
    }

    func dueManualParcels(reason: RefreshReason, now: Date) -> [ManualParcel] {
        let interval: TimeInterval = reason == .manual ? 10 : 15 * 60
        return config.manual.items.filter { manual in
            guard !activity.contains(.manual(manual.id)), deps.engine.canTrack(manual, keys: apiKeys) else { return false }
            if let record = tracked(manual.id), record.parcel.status.isTerminal { return false }
            // Paczkę widoczną na koncie przewoźnika odświeża konto.
            if let record = tracked(manual.id), !record.accountIDs.isEmpty { return false }
            guard let last = manualAttempts[manual.id] else { return true }
            return now.timeIntervalSince(last) >= interval
        }
    }

    /// Odpytuje konta i paczki ręczne, którym minął minimalny odstęp, i stosuje wyniki.
    @discardableResult
    public func refresh(reason: RefreshReason) async -> RefreshSummary {
        var summary = RefreshSummary()
        guard !isRefreshing else {
            summary.skipped = true
            return summary
        }
        if isDemo {
            isRefreshing = true
            try? await Task.sleep(nanoseconds: 900_000_000)
            lastRefreshAt = deps.now()
            isRefreshing = false
            return summary
        }
        let now = deps.now()
        let dueAccounts = config.accounts.items.filter { isDue($0, reason: reason, now: now) }
        var dueManual = dueManualParcels(reason: reason, now: now)
        // Strony przewoźników ładują się po kilka–kilkanaście sekund, więc przy aplikacji na ekranie takie paczki
        // idą osobną kolejką i nie wstrzymują reszty. W tle strona nie jest otwierana: paczki zostają w zwykłym
        // przebiegu, gdzie od razu odpowiada za nie klucz API (zapas) albo są odkładane do następnego otwarcia.
        var viaBrowser: [ManualParcel] = []
        if Self.allowsBrowser(reason) {
            viaBrowser = dueManual.filter { deps.engine.usesBrowser($0, keys: apiKeys) }
            let ids = Set(viaBrowser.map(\.id))
            dueManual.removeAll { ids.contains($0.id) }
        }
        for manual in dueManual + viaBrowser {
            manualAttempts[manual.id] = now
        }
        enqueueBrowserTracking(viaBrowser)
        guard !dueAccounts.isEmpty || !dueManual.isEmpty else {
            summary.skipped = viaBrowser.isEmpty
            return summary
        }
        isRefreshing = true
        let work = dueAccounts.map { RefreshWork.account($0.id) } + dueManual.map { RefreshWork.manual($0.id) }
        activity.begin(work)
        publishProgress()
        defer { endRefresh(work); isRefreshing = false }
        var plans: [String: AccountRefreshPlan] = [:]
        for account in dueAccounts {
            plans[account.id] = refreshPlan(for: account, now: now)
            var state = syncStates[account.id] ?? AccountSyncState()
            state.lastAttemptAt = now
            syncStates[account.id] = state
        }
        let report = await deps.engine.refresh(accounts: dueAccounts, manual: dueManual, keys: apiKeys, plans: plans) { [weak self] task in
            await self?.completeRefreshTask(task)
        }
        summary = await apply(report)
        return summary
    }

    private func completeRefreshTask(_ task: RefreshWork) {
        activity.completed(task)
        publishProgress()
    }

    /// Odświeża jedno konto od razu (po zalogowaniu).
    @discardableResult
    public func refreshAccount(_ id: String) async -> RefreshSummary {
        // Let the previous batch release this account, then use the new session exactly once.
        if replacedSessions.contains(id), afterLogin[id] == nil {
            await withCheckedContinuation { afterLogin[id] = $0 }
        }
        guard let account = account(id), canUseAccount(account), !isDemo else { return RefreshSummary() }
        if activity.contains(.account(id)) {
            var skipped = RefreshSummary()
            skipped.skipped = true
            return skipped
        }
        activity.begin([.account(id)])
        publishProgress()
        defer { endRefresh([.account(id)]) }
        var state = syncStates[id] ?? AccountSyncState()
        state.lastAttemptAt = deps.now()
        syncStates[id] = state
        let outcome = await deps.engine.fetch(account)
        // Udany odczyt z wcześniej zablokowanego konta potwierdza ważność lokalnej
        // sesji. Nie zmieniaj ustawień konta ani znaczników synchronizacji z iCloud.
        if !replacedSessions.contains(id), account.carrier == .dpd, account.state == .needsLogin, outcome.isSuccess,
           let index = config.accounts.items.firstIndex(where: { $0.id == id && $0.state == .needsLogin }) {
            config.accounts.items[index].state = .active
        }
        let now = deps.now()
        return await apply(RefreshReport(accounts: [outcome], manual: [], startedAt: now, finishedAt: now))
    }

    /// Odświeża jedną paczkę ręczną od razu (po dodaniu).
    @discardableResult
    public func refreshManualParcel(_ id: String) async -> RefreshSummary {
        guard let manual = manualParcel(id), !isDemo, deps.engine.canTrack(manual, keys: apiKeys) else { return RefreshSummary() }
        guard !activity.contains(.manual(id)) else {
            var skipped = RefreshSummary()
            skipped.skipped = true
            return skipped
        }
        activity.begin([.manual(id)])
        publishProgress()
        defer { endRefresh([.manual(id)]) }
        manualAttempts[id] = deps.now()
        let outcome = await deps.engine.track(manual, keys: apiKeys)
        let now = deps.now()
        return await apply(RefreshReport(accounts: [], manual: [outcome], startedAt: now, finishedAt: now))
    }

    // MARK: Paczki sprawdzane przez stronę przewoźnika

    /// Powody odświeżania, przy których aplikacja jest na ekranie i może otworzyć stronę przewoźnika.
    static func allowsBrowser(_ reason: RefreshReason) -> Bool {
        switch reason {
        case .manual, .appOpened, .foreground: return true
        case .background, .shortcut: return false
        }
    }

    /// Dokłada paczki do kolejki sprawdzanej po jednej stronie naraz. Paczka czekająca albo właśnie sprawdzana
    /// nie jest dokładana drugi raz.
    func enqueueBrowserTracking(_ items: [ManualParcel]) {
        var known = Set(browserQueue.map(\.id))
        if let browserCurrentID {
            known.insert(browserCurrentID)
        }
        for item in items where known.insert(item.id).inserted && !activity.contains(.manual(item.id)) {
            browserQueue.append(item)
            activity.begin([.manual(item.id)])
        }
        publishProgress()
        guard browserTask == nil, !browserQueue.isEmpty else { return }
        browserTask = Task { [weak self] in
            await self?.runBrowserTracking()
        }
    }

    private func runBrowserTracking() async {
        while !browserQueue.isEmpty {
            let queued = browserQueue.removeFirst()
            defer { endRefresh([.manual(queued.id)]) }
            // Paczka mogła w międzyczasie zniknąć z listy albo dostać inny numer.
            guard let manual = manualParcel(queued.id) else { continue }
            browserCurrentID = manual.id
            let outcome = await deps.engine.track(manual, keys: apiKeys)
            browserCurrentID = nil
            let now = deps.now()
            _ = await apply(RefreshReport(accounts: [], manual: [outcome], startedAt: now, finishedAt: now))
        }
        browserTask = nil
    }

    /// Czeka, aż kolejka stron przewoźników się opróżni — dla ekranów, które pokazują komplet wyników, i dla testów.
    public func waitForCarrierSites() async {
        while let task = browserTask {
            await task.value
        }
    }

    func apply(_ report: RefreshReport) async -> RefreshSummary {
        var summary = RefreshSummary()
        let now = deps.now()
        var fetches: [AccountFetch] = []
        var relogin: [CarrierAccount] = []
        var entries: [SyncLogEntry] = []
        var partialEntry: [String: Int] = [:]

        func counts(_ total: Int, sent: Int) -> String {
            var message = Phrases.parcels(total - sent)
            if sent > 0 { message += " · " + L("wysłane: \(sent)") }
            return message
        }

        for outcome in report.accounts {
            // Użytkownik mógł usunąć konto w trakcie pobierania paczek.
            guard !replacedSessions.contains(outcome.accountID),
                  let account = account(outcome.accountID), account.carrier == outcome.carrier else { continue }
            summary.accountsChecked += 1
            var state = syncStates[outcome.accountID] ?? AccountSyncState()
            let title = accountTitle(account)
            // Zachowaj pobrane paczki przychodzące, ale uszanuj limit również przy wysłanych.
            if !outcome.isSuccess || outcome.rateLimited {
                state.failureCount += 1
                let factor = pow(2.0, Double(min(state.failureCount - 1, 6)))
                let backoff = outcome.rateLimited ? min(3600, 300 * factor) : min(900, 30 * factor)
                state.nextAllowedAt = now.addingTimeInterval(backoff)
            } else {
                state.failureCount = 0
                state.nextAllowedAt = nil
            }
            if let parcels = outcome.parcels {
                fetches.append(AccountFetch(accountID: outcome.accountID, carrier: outcome.carrier, parcels: parcels,
                                            isBaseline: !state.hasBaseline, includesSent: outcome.includesSent,
                                            isSentBaseline: !state.hasSentBaseline,
                                            incomingIsPartial: outcome.incomingIsPartial, sentIsPartial: outcome.sentIsPartial))
                state.lastSuccessAt = now
                state.lastError = nil
                state.hasBaseline = true
                state.incomingCheckpoint = outcome.incomingCheckpoint
                if outcome.includesSent {
                    state.hasSentBaseline = true
                    state.outgoingCheckpoint = outcome.outgoingCheckpoint
                }
                state.parcelCount = parcels.count
                let sentCount = parcels.reduce(0) { $0 + ($1.isOutgoing ? 1 : 0) }
                if outcome.incomingIsPartial || outcome.sentIsPartial || !outcome.includesSent {
                    partialEntry[outcome.accountID] = entries.count
                }
                entries.append(SyncLogEntry(date: now, carrier: outcome.carrier, title: title, message: counts(parcels.count, sent: sentCount),
                                            durationMs: outcome.durationMs))
                if let sentError = outcome.sentErrorMessage {
                    entries.append(SyncLogEntry(date: now, carrier: outcome.carrier, title: title,
                                                message: L("Paczki wysłane: \(sentError)"), isError: true))
                }
            } else {
                summary.failures += 1
                state.lastError = outcome.errorMessage
                if outcome.needsLogin, account.state != .needsLogin {
                    relogin.append(account)
                }
                entries.append(SyncLogEntry(date: now, carrier: outcome.carrier, title: title,
                                            message: outcome.errorMessage ?? L("Nieznany błąd"), isError: true,
                                            durationMs: outcome.durationMs))
            }
            syncStates[outcome.accountID] = state
        }

        var manualFetches: [ManualFetch] = []
        for outcome in report.manual {
            if outcome.completed {
                manualFetches.append(ManualFetch(manual: outcome.manual, parcel: outcome.parcel,
                                                 isBaseline: !manualBaselines.contains(outcome.manual.id)))
                if outcome.parcel != nil {
                    manualBaselines.insert(outcome.manual.id)
                }
            } else if outcome.deferred {
                // Nie było próby (strona przewoźnika działa tylko przy aplikacji na ekranie) — następne otwarcie
                // sprawdza paczkę od razu, bez czekania na zwykły odstęp.
                manualAttempts[outcome.manual.id] = nil
            } else if let message = outcome.errorMessage {
                summary.failures += 1
                entries.append(SyncLogEntry(date: now, carrier: outcome.manual.carrier,
                                            title: "\(outcome.manual.carrier.displayName) · \(ListOrganizer.shortNumber(outcome.manual.number))",
                                            message: message, isError: true))
            }
        }

        let merged = ParcelMerger.merge(existing: parcels, accounts: fetches, manual: manualFetches, now: now)
        let manualIDs = Set(config.manual.items.map(\.id))
        parcels = ParcelMerger.prune(merged.parcels, historyDays: settings.historyDays, manualIDs: manualIDs, now: now)
        // Pruning also affects accounts that were not due in this batch.
        for id in syncStates.keys {
            syncStates[id]?.incomingCheckpoint?.retainHistory(days: settings.historyDays)
            syncStates[id]?.outgoingCheckpoint?.retainHistory(days: settings.historyDays)
        }
        for (id, index) in partialEntry {
            // A delta can legitimately be empty while the account still has many parcels.
            let records = parcels.filter { $0.accountIDs.contains(id) }
            syncStates[id]?.parcelCount = records.count
            entries[index].message = counts(records.count, sent: records.filter { $0.isOutgoing(for: id) }.count)
        }
        reindex()
        summary.changes = merged.changes.count
        lastRefreshAt = now

        // mutate() below also persists state. Always write the data before its cursors.
        if !saveParcels() {
            for id in syncStates.keys {
                syncStates[id]?.incomingCheckpoint = nil
                syncStates[id]?.outgoingCheckpoint = nil
            }
        }
        if !relogin.isEmpty {
            mutate { config, stamp in
                for var account in relogin {
                    account.state = .needsLogin
                    config.accounts.upsert(account, at: stamp)
                }
            }
        }
        for entry in entries {
            appendLog(entry, save: false)
        }
        saveLog()
        saveState()
        rebuild()

        var notifications = NotificationPlanner.notifications(
            for: merged.changes, overrides: overridesByID, resolver: resolver,
            tracked: Dictionary(parcels.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }),
            settings: settings, carShowsCodes: device.carPlayShowsCodes, now: now, calendar: deps.calendar)
        for account in relogin where settings.notificationsEnabled {
            notifications.append(LocalNotification(
                id: NotificationPlanner.stableID(prefix: "relogin", account.id, String(Int(now.timeIntervalSince1970 / 86_400))),
                kind: .info,
                title: "\(account.carrier.displayName) · \(L("Zaloguj się ponownie"))",
                body: L("Sesja konta \(accountTitle(account)) wygasła. Otwórz aplikację i zaloguj się, żeby dalej śledzić paczki.")))
        }
        summary.notifications = notifications.count
        if !notifications.isEmpty {
            await deps.notifications.deliver(notifications)
        }
        await updateRemindersAndBadge()
        return summary
    }

    /// Planuje przypomnienia o terminie odbioru i ustawia plakietkę ikony.
    public func updateRemindersAndBadge() async {
        guard !isDemo else { return }
        // Planowanie najpierw czyta zaplanowane powiadomienia, a dopiero potem je wymienia. Dwa przebiegi naraz
        // zostawiłyby w systemie przypomnienia z obu stanów, więc każdy następny czeka na poprzedni
        // i układa plan z danych aktualnych w chwili, gdy przychodzi jego kolej.
        let previous = reminderUpdate
        let update = Task { @ParcelStoreActor [weak self] in
            await previous?.value
            await self?.planRemindersAndBadge()
        }
        reminderUpdate = update
        await update.value
    }

    private func planRemindersAndBadge() async {
        let now = deps.now()
        let reminders = NotificationPlanner.pickupReminders(parcels: parcels, overrides: overridesByID, resolver: resolver,
                                                            settings: settings, now: now, calendar: deps.calendar)
        await deps.notifications.replacePending(withPrefix: NotificationPlanner.reminderPrefix, by: reminders)
        let active = hasPro ? savedPlaces : Array(savedPlaces.prefix(1))
        let places = NotificationPlanner.placeReminders(parcels: parcels, overrides: overridesByID, resolver: resolver,
                                                        settings: settings, savedPlaces: active, now: now,
                                                        calendar: deps.calendar)
        await deps.notifications.replacePending(withPrefix: NotificationPlanner.placePrefix, by: places)
        let badge = settings.badgeEnabled ? ListOrganizer.badgeCount(listInput()) : 0
        await deps.notifications.setBadge(badge)
    }

    func accountTitle(_ account: CarrierAccount) -> String {
        if let profile = profile(account.profileID) {
            return "\(account.carrier.displayName) · \(profile.displayName)"
        }
        return account.carrier.displayName
    }

    // MARK: iCloud

    /// Scala konfigurację z kopią w iCloud i zapisuje wynik po obu stronach.
    public func syncWithCloud() {
        guard !isDemo, settings.iCloudSyncEnabled, let cloud = deps.cloud else { return }
        cloud.synchronize()
        let now = deps.now()
        if let remote = SyncedConfig.read(from: cloud), (try? remote.validateImport(into: config)) != nil {
            let merged = SyncedConfig.merge(local: config, remote: remote, now: now)
            if merged != config {
                // Stan konta (zalogowane / wymaga logowania) jest lokalny — zależy od tokenów w Keychain tego urządzenia.
                config = merged
                removeOrphanedData()
                reconcileAccountStates()
                rebuildOverrides()
                saveState()
                rebuild()
            }
        }
        config.write(to: cloud)
    }

    /// Wywoływane, gdy iCloud zgłosi zmianę z innego urządzenia.
    public func cloudDidChange() {
        syncWithCloud()
    }

    private func removeOrphanedData() {
        let accountIDs = Set(config.accounts.items.map(\.id))
        let manualIDs = Set(config.manual.items.map(\.id))
        parcels = parcels.compactMap { tracked in
            var copy = tracked
            for id in tracked.accountIDs where !accountIDs.contains(id) { copy.detachAccount(id) }
            if copy.isManual, !manualIDs.contains(copy.id) {
                copy.isManual = false
            }
            if copy.accountIDs.isEmpty, !copy.isManual, tracked.goneAt == nil, !tracked.accountIDs.isEmpty || tracked.isManual {
                return nil
            }
            return copy
        }
        for manual in config.manual.items where !parcels.contains(where: { $0.id == manual.id }) {
            parcels.append(ParcelMerger.placeholder(for: manual, now: deps.now()))
        }
        for id in syncStates.keys where !accountIDs.contains(id) {
            syncStates[id] = nil
        }
        reindex()
        saveParcels()
    }

    /// Konto bez zapisanej sesji (np. przywrócone z iCloud na nowym telefonie) wymaga logowania.
    private func reconcileAccountStates() {
        guard !isDemo else { return }
        for index in config.accounts.items.indices {
            let account = config.accounts.items[index]
            let hasSecrets = !(deps.secrets.secrets(for: account.id)?.isEmpty ?? true)
            if !hasSecrets, account.state == .active {
                config.accounts.items[index].state = .needsLogin
            }
        }
    }

    // MARK: Eksport / import / reset

    struct ConfigExport: Codable {
        var version = 1
        var exportedAt: Date
        var config: SyncedConfig
    }

    /// Konfiguracja w JSON (numery, konta bez tokenów, paczki ręczne, nazwy, ustawienia).
    public func exportConfig() -> Data? {
        try? AppJSON.encode(ConfigExport(exportedAt: deps.now(), config: config))
    }

    /// Wczytuje konfigurację z pliku, scalając ją z obecną (nowsze zapisy wygrywają).
    public func importConfig(_ data: Data) throws {
        guard data.count <= 4_000_000, let imported = try? AppJSON.decode(ConfigExport.self, from: data),
              imported.version == 1 else { throw StoreError.importFailed }
        try imported.config.validateImport(into: config)
        config = SyncedConfig.merge(local: config, remote: imported.config, now: deps.now())
        removeOrphanedData()
        reconcileAccountStates()
        rebuildOverrides()
        saveState()
        pushCloud()
        rebuild()
    }

    /// Only call after successful authenticated decryption. Preserve already
    /// working local sessions, including credentials rotated since the backup.
    public func restoreDecryptedBackup(_ data: Data) throws {
        guard !isDemo, data.count <= 4_000_000,
              let backup = try? AppJSON.decode(SessionBackup.self, from: data),
              backup.version == 2 else { throw StoreError.importFailed }
        try backup.config.validateImport(into: config)
        var merged = SyncedConfig.merge(local: config, remote: backup.config, now: deps.now())
        // Importing a file cannot opt the device into cloud sync.
        merged.settings.value.iCloudSyncEnabled = settings.iCloudSyncEnabled
        let saved = Dictionary(uniqueKeysWithValues: backup.config.accounts.items.map { ($0.id, $0) })
        let phones = Dictionary(uniqueKeysWithValues: backup.config.profiles.items.map { ($0.id, $0.phone) })
        var additions: [String: AccountSecrets] = [:]
        for (id, credentials) in backup.sessions {
            guard let source = saved[id], source.state == .active, !credentials.isEmpty,
                  let phone = phones[source.profileID],
                  credentials.connectionConfirmation.map({ $0.carrier == source.carrier }) ?? true
            else { throw StoreError.importFailed }
            // Respect a more recent deletion on this device.
            guard let index = merged.accounts.items.firstIndex(where: { $0.id == id }) else { continue }
            let target = merged.accounts.items[index]
            guard target.carrier == source.carrier, target.profileID == source.profileID, target.login == source.login,
                  merged.profiles.items.contains(where: { $0.id == target.profileID && $0.phone == phone }),
                  profile(target.profileID).map({ $0.phone == phone }) ?? true
            else { throw StoreError.importFailed }
            if account(id)?.state != .active || deps.secrets.secrets(for: id)?.isEmpty != false {
                additions[id] = credentials
            }
            merged.accounts.items[index].state = .active
        }
        let previousKeys = apiKeys
        let restoreKeys = previousKeys == APIKeys() && backup.apiKeys != APIKeys()
        let previous = additions.keys.map { ($0, deps.secrets.secrets(for: $0)) }
        let before = config
        do {
            for (id, secrets) in additions {
                deps.engine.replaceSession(id, with: secrets)
                guard deps.secrets.secrets(for: id) == secrets else { throw StoreError.importFailed }
            }
            if restoreKeys {
                deps.secrets.save(backup.apiKeys)
                guard deps.secrets.apiKeys() == backup.apiKeys else { throw StoreError.importFailed }
            }
            config = merged
            reconcileAccountStates()
            let next = LocalState(config: config, syncStates: syncStates, manualAttempts: manualAttempts,
                                  manualBaselines: manualBaselines, lastRefreshAt: lastRefreshAt)
            try deps.files.write(Self.stateFile, AppJSON.encode(next))
        } catch {
            config = before
            for (id, old) in previous {
                if let old { deps.engine.replaceSession(id, with: old) }
                else { deps.engine.removeSession(id) }
            }
            if restoreKeys { deps.secrets.save(previousKeys) }
            throw StoreError.importFailed
        }
        if restoreKeys { apiKeys = backup.apiKeys }
        for id in additions.keys {
            if activity.contains(.account(id)) { replacedSessions.insert(id) }
            syncStates[id] = nil
        }
        removeOrphanedData()
        rebuildOverrides()
        saveState()
        pushCloud()
        rebuild()
    }

    /// Usuwa wszystkie dane aplikacji z tego urządzenia (i z iCloud, jeśli synchronizacja jest włączona).
    public func eraseAll() {
        onBackupErase?()
        for account in config.accounts.items {
            deps.engine.removeSession(account.id)
        }
        deps.secrets.save(APIKeys())
        apiKeys = APIKeys()
        let now = deps.now()
        var cleared = config
        for profile in config.profiles.items { cleared.profiles.remove(id: profile.id, at: now) }
        for account in config.accounts.items { cleared.accounts.remove(id: account.id, at: now) }
        for manual in config.manual.items { cleared.manual.remove(id: manual.id, at: now) }
        for override in config.overrides.items { cleared.overrides.remove(id: override.id, at: now) }
        cleared.settings = Stamped(AppSettings(), modifiedAt: now)
        cleared.listPrefs = Stamped(ListPreferences(), modifiedAt: now)
        config = cleared
        parcels = []
        syncStates = [:]
        manualAttempts = [:]
        manualBaselines = []
        log = []
        lastRefreshAt = nil
        savedPlaces = []
        savePlaces()
        placeBook = PlaceBook()
        savePlaceBook()
        // Język zostaje — to preferencja telefonu, nie dane. Blokada i samouczek wracają do stanu początkowego.
        var freshDevice = DeviceSettings()
        freshDevice.languageCode = device.languageCode
        device = freshDevice
        saveDevice()
        reindex()
        rebuildOverrides()
        saveParcels()
        saveLog()
        saveState()
        pushCloud()
        rebuild()
        Task { await self.updateRemindersAndBadge() }
    }

    public func clearLog() {
        log = []
        deps.httpLog?.clear()
        saveLog()
    }

    // MARK: Wnętrze

    /// Jedyna droga zmiany konfiguracji: zapis lokalny, iCloud i przeliczenie listy.
    private func mutate(_ change: (inout SyncedConfig, Date) -> Void) {
        var copy = config
        change(&copy, deps.now())
        guard copy != config else { return }
        config = copy
        rebuildOverrides()
        saveState()
        pushCloud()
        rebuild()
    }

    private func pushCloud() {
        guard !isDemo, settings.iCloudSyncEnabled, let cloud = deps.cloud else { return }
        config.write(to: cloud)
    }

    private func rebuildOverrides() {
        var map: [String: ParcelOverride] = [:]
        for override in config.overrides.items {
            map[override.id] = override
        }
        overridesByID = map
    }

    private func reindex() {
        var index: [String: Int] = [:]
        for (offset, tracked) in parcels.enumerated() {
            index[tracked.id] = offset
        }
        parcelIndex = index
        if overridesByID.isEmpty, !config.overrides.items.isEmpty {
            rebuildOverrides()
        }
    }

    func listInput() -> ListInput {
        ListInput(parcels: parcels, overrides: overridesByID, profiles: config.profiles.items, accounts: config.accounts.items,
                  manual: config.manual.items, prefs: config.listPrefs.value, settings: config.settings.value,
                  searchText: searchText, now: deps.now(), calendar: deps.calendar)
    }

    /// Przelicza listę do wyświetlenia. Wywoływane po każdej zmianie danych oraz co minutę przez widok
    /// (żeby „dziś / jutro” i odliczanie terminów były aktualne).
    public func rebuild() {
        var expired = false
        for index in parcels.indices {
            if let sms = parcels[index].importedPocztexPickup, sms.expiresAt <= deps.now() {
                parcels[index].importedPocztexPickup = nil
                expired = true
            }
        }
        if expired { saveParcels() }
        let input = listInput()
        let fresh = ListOrganizer.organize(input)
        if fresh != snapshot {
            snapshot = fresh
        }
        publishWidgetData(input)
    }

    /// Treść widżetu dla bieżących danych (podgląd w ustawieniach).
    public func widgetContent() -> WidgetContent {
        let input = listInput()
        return WidgetContent.make(data: WidgetData.make(from: input), now: input.now, calendar: input.calendar)
    }

    /// Zostawia widżetowi aktualne paczki — tylko wtedy, gdy coś się w nich zmieniło.
    private func publishWidgetData(_ input: ListInput) {
        guard !isDemo, let widget = deps.widget else { return }
        let data = WidgetData.make(from: input)
        guard data != publishedWidgetData else { return }
        publishedWidgetData = data
        widget.publish(data)
    }

    private func appendLog(_ entry: SyncLogEntry, save: Bool = true) {
        log.insert(entry, at: 0)
        if log.count > Self.logLimit {
            log.removeLast(log.count - Self.logLimit)
        }
        if save { saveLog() }
    }

    private func saveState() {
        guard !isDemo else { return }
        let state = LocalState(config: config, syncStates: syncStates, manualAttempts: manualAttempts,
                               manualBaselines: manualBaselines, lastRefreshAt: lastRefreshAt)
        if let data = try? AppJSON.encode(state) {
            try? deps.files.write(Self.stateFile, data)
            onBackupChange?()
        }
    }

    @discardableResult
    private func saveParcels() -> Bool {
        guard !isDemo else { return true }
        do {
            try deps.files.write(Self.parcelsFile, AppJSON.encode(parcels))
            return true
        } catch { return false }
    }

    private func saveDevice() {
        guard !isDemo else { return }
        if let data = try? AppJSON.encode(device) {
            try? deps.files.write(DeviceSettings.fileName, data)
        }
    }

    private func savePlaces() {
        guard !isDemo else { return }
        guard !savedPlaces.isEmpty else {
            deps.files.remove(Self.placesFile)
            return
        }
        if let data = try? AppJSON.encode(LocalPlaces(home: nil, places: savedPlaces)) {
            try? deps.files.write(Self.placesFile, data)
        }
    }

    private func savePlaceBook() {
        guard !isDemo else { return }
        guard !placeBook.isEmpty else {
            deps.files.remove(Self.placeBookFile)
            return
        }
        if let data = try? AppJSON.encode(placeBook) {
            try? deps.files.write(Self.placeBookFile, data)
        }
    }

    private func saveLog() {
        guard !isDemo else { return }
        if let data = try? AppJSON.encode(log) {
            try? deps.files.write(Self.logFile, data)
        }
    }

    /// Zastępuje cały stan danymi demonstracyjnymi (tylko w trybie demo).
    func loadDemo(config: SyncedConfig, parcels: [TrackedParcel], syncStates: [String: AccountSyncState], log: [SyncLogEntry]) {
        self.config = config
        self.parcels = parcels
        self.syncStates = syncStates
        self.log = log
        lastRefreshAt = deps.now().addingTimeInterval(-140)
        rebuildOverrides()
        reindex()
        rebuild()
    }
}

/// Czyszczenie numeru przesyłki wpisanego przez użytkownika.
public enum CarrierNumber {
    /// Usuwa spacje i myślniki, zamienia na wielkie litery.
    public static func clean(_ input: String) -> String {
        Parcel.normalizeNumber(input)
    }
}
