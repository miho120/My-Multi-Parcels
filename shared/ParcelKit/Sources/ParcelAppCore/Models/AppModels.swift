import Foundation
import ParcelKit

/// Paczka w pamięci aplikacji: dane od przewoźnika plus informacje o tym, skąd i kiedy je mamy.
public struct TrackedParcel: Codable, Identifiable, Hashable, Sendable {
    public var parcel: Parcel
    /// Konta przewoźników, które zwracają tę paczkę.
    public var accountIDs: [String]
    /// Ten sam numer przesyłki może być widoczny z obu stron, nawet na jednym koncie.
    enum AccountRole: String, Codable, Hashable, Sendable {
        case incoming, outgoing, both

        var receives: Bool { self != .outgoing }
        var sends: Bool { self != .incoming }
    }
    /// Tylko dla wspólnych przesyłek. Starszy zapis nie rozróżniał ról poszczególnych kont.
    private var accountRoles: [String: AccountRole]?
    /// Czy paczka została dodana ręcznie po numerze.
    public var isManual: Bool
    public var firstSeenAt: Date
    /// Ostatnie udane odpytanie, w którym paczka była obecna.
    public var lastSeenAt: Date
    /// Liczba kolejnych udanych odpytań konta bez tej paczki (per konto).
    public var misses: [String: Int]
    /// Paczka zniknęła u przewoźnika (nie zwraca jej już żadne konto).
    public var goneAt: Date?
    /// Kiedy aplikacja ostatnio zauważyła zmianę statusu.
    public var changedAt: Date?
    /// Kiedy użytkownik ostatnio otworzył szczegóły.
    public var seenAt: Date?
    /// Lokalne oznaczenie odbioru. Status w `parcel` nadal pochodzi od przewoźnika.
    public var markedPickedUpAt: Date?
    /// Potwierdzenie bieżącego problemu na tym urządzeniu. Nie zmienia danych przewoźnika.
    var resolvedProblemAt: Date? {
        didSet {
            if isProblemResolved { stageBeforeProblem = lastActiveStage }
        }
    }
    /// Ostatni znany etap, gdy przewoźnik przysyła sam status bez pełnej historii.
    private var stageBeforeProblem: ActiveStage?
    /// Kod z obrazu wybranego na tym urządzeniu, poza danymi otrzymanymi od przewoźnika.
    var importedPickupQR: String?
    var importedPocztexPickup: PocztexPickupMessage?

    public var id: String { parcel.id }

    public init(parcel: Parcel, accountIDs: [String] = [], isManual: Bool = false, firstSeenAt: Date, lastSeenAt: Date? = nil) {
        self.parcel = parcel
        self.accountIDs = accountIDs
        self.isManual = isManual
        self.firstSeenAt = firstSeenAt
        self.lastSeenAt = lastSeenAt ?? firstSeenAt
        self.misses = [:]
    }

    func role(for accountID: String) -> AccountRole? {
        guard accountIDs.contains(accountID) else { return nil }
        if let role = accountRoles?[accountID] { return role }
        if accountRoles == nil, parcel.isOutgoing { return .outgoing }
        // Przy kilku numerach nie wiadomo jeszcze, który był odbiorcą. Poczekaj na odczyt.
        guard accountIDs.count == 1 else { return nil }
        return parcel.isOutgoing ? .outgoing : .incoming
    }

    func isOutgoing(for accountID: String) -> Bool {
        role(for: accountID) == .outgoing
    }

    mutating func recordAccount(_ accountID: String, role: AccountRole) {
        if !accountIDs.contains(accountID) {
            if accountIDs.count == 1, let first = accountIDs.first, accountRoles?[first] == nil {
                accountRoles = [first: parcel.isOutgoing ? .outgoing : .incoming]
            }
            accountIDs.append(accountID)
            accountIDs.sort()
        }
        if accountIDs.count > 1 || role == .both {
            if accountRoles == nil {
                accountRoles = [:]
                if parcel.isOutgoing {
                    for id in accountIDs { accountRoles?[id] = .outgoing }
                }
            }
            accountRoles?[accountID] = role
        } else {
            accountRoles = nil
        }
        misses[accountID] = nil
    }

    /// Po odłączeniu konta wpis może zostać na liście z innego źródła.
    /// Nazwę adresata musi wtedy ponownie potwierdzić jedno z pozostałych kont.
    mutating func detachAccount(_ accountID: String) {
        let removed = role(for: accountID)
        accountRoles?[accountID] = nil
        accountIDs.removeAll { $0 == accountID }
        misses[accountID] = nil
        if removed == .outgoing, !parcel.isOutgoing { return }
        importedPickupQR = nil
        importedPocztexPickup = nil
        parcel.multiCompartment = nil
        parcel.courierPhone = nil
        parcel.courierName = nil
        if !parcel.isOutgoing {
            parcel.recipient = nil
            if isManual || !accountIDs.isEmpty { parcel.recipientPhone = nil }
            if !accountIDs.isEmpty || parcel.carrier == .pocztex,
               !accountIDs.contains(where: { accountRoles?[$0]?.receives == true }) {
                // Kod odbioru nie jest kodem nadania. Po utracie odbiorcy usuń też
                // uprawnienie do otwierania i linki dostępne z jego konta.
                parcel.pickupCode = nil
                parcel.pickupBarcode = nil
                parcel.qrCode = nil
                parcel.canOpenRemotely = nil
                parcel.pickupDeadline = nil
                parcel.pickupDeadlineIsDay = nil
                parcel.manageURL = nil
                parcel.terminalListDigest = nil
                markedPickedUpAt = nil
                if !accountIDs.isEmpty, accountIDs.allSatisfy({ accountRoles?[$0] == .outgoing }) {
                    parcel.direction = .outgoing
                }
            }
        }
    }

    /// Paczka zakończona: doręczona, zwrócona, anulowana, zarchiwizowana albo usunięta u przewoźnika.
    public var isFinished: Bool {
        parcel.status.isTerminal || parcel.archivedByCarrier || goneAt != nil
    }

    public var canMarkPickedUp: Bool {
        guard !isFinished, !parcel.isOutgoing, markedPickedUpAt == nil else { return false }
        switch parcel.status {
        case .readyForPickup: return true
        case .outForDelivery:
            return parcel.deliveryMethod == .door || (parcel.deliveryMethod == nil && parcel.pickupPoint == nil)
        default: return false
        }
    }

    public var isPickupPending: Bool {
        markedPickedUpAt != nil && !isFinished && !parcel.isOutgoing && !parcel.status.isProblem
    }

    public var canResolveProblem: Bool {
        !isFinished && parcel.status == .exception && resolvedProblemAt == nil
    }

    public var isProblemResolved: Bool {
        !isFinished && parcel.status == .exception && resolvedProblemAt != nil
    }

    private struct ActiveStage: Codable, Hashable, Sendable {
        let status: ParcelStatus
        let date: Date?

        init?(_ status: ParcelStatus, at date: Date?) {
            guard !status.isTerminal, status != .unknown, status != .exception else { return nil }
            self.status = status
            self.date = date
        }
    }

    /// Zdarzenia są zapisane od najnowszego. Niektóre starsze wpisy mają tylko opis.
    private var lastActiveStage: ActiveStage? {
        for event in parcel.events {
            var status = event.status ?? .unknown
            if status == .unknown {
                status = StatusNormalizer.normalize(event.code, carrier: parcel.carrier)
                if status == .unknown { status = StatusNormalizer.generic(event.title) }
            }
            guard let stage = ActiveStage(status, at: event.date) else { continue }
            if let saved = stageBeforeProblem, let date = saved.date, date > (event.date ?? .distantPast) {
                return saved
            }
            return stage
        }
        if let stageBeforeProblem { return stageBeforeProblem }
        // Sam wpis o problemie może wypełnić shippedAt przy parsowaniu historii.
        // Nie wyprowadzamy z niego domniemanego nadania.
        if let shipped = parcel.shippedAt, shipped < (parcel.statusChangedAt ?? .distantPast) {
            return ActiveStage(.inTransit, at: shipped)
        }
        return nil
    }

    /// Tylko do wyświetlania i udostępniania. Synchronizacja, uprawnienia do odbioru
    /// i cofnięcie rozwiązania nadal opierają się na oryginalnym odczycie.
    public var displayParcel: Parcel {
        var result = parcel.carrier == .pocztex ? pocztexDisplayParcel : parcel
        guard isProblemResolved else { return result }
        let stage = lastActiveStage
        result.status = stage?.status ?? .unknown
        result.statusChangedAt = stage?.date
        result.rawStatus = nil
        result.statusText = nil
        return result
    }

    /// Kolejna próba doręczenia może mieć ten sam kod. Samo odświeżenie listy,
    /// brak szczegółów w skróconej odpowiedzi lub pobranie starszej historii nie wystarczą.
    private func hasNewProblem(since previous: Parcel, resolvedAt: Date) -> Bool {
        func changed(_ old: String?, _ new: String?) -> Bool {
            guard let old = old?.nilIfBlank, let new = new?.nilIfBlank else { return false }
            return old.caseInsensitiveCompare(new) != .orderedSame
        }
        let last = previous.events.first { $0.status == .exception }
        let latest = parcel.events.first { $0.status == .exception }
        if changed(previous.rawStatus, parcel.rawStatus) || changed(last?.code, latest?.code) { return true }
        if let date = parcel.statusChangedAt, date > (previous.statusChangedAt ?? resolvedAt) { return true }
        if let date = latest?.date, date > (last?.date ?? previous.statusChangedAt ?? resolvedAt) { return true }
        if let shipped = parcel.shippedAt, shipped != previous.shippedAt && shipped > resolvedAt { return true }
        if parcel.rawStatus == nil && latest?.code == nil {
            return changed(previous.statusText, parcel.statusText) || changed(last?.title, latest?.title)
        }
        return false
    }

    var isWaitingForPickup: Bool {
        parcel.status == .readyForPickup && canMarkPickedUp
    }

    var activeMultiCompartment: MultiCompartment? {
        guard isWaitingForPickup, parcel.carrier == .inpost, parcel.deliveryMethod == .locker,
              !accountIDs.isEmpty else { return nil }
        return parcel.multiCompartment
    }

    /// Opóźniony odczyt może pokazać wcześniejszy etap przesyłki. Oznaczenie znika dopiero po
    /// rozstrzygnięciu przez przewoźnika albo przy ponownym wykorzystaniu numeru.
    mutating func reconcileLocalMarks(previous: Parcel) {
        if parcel.status != .exception || isFinished {
            stageBeforeProblem = nil
        } else {
            if let stage = ActiveStage(previous.status, at: previous.statusChangedAt) {
                stageBeforeProblem = stage
            }
            // Kolejny odczyt może już zawierać tylko wpis o problemie.
            stageBeforeProblem = lastActiveStage
        }
        if let resolvedProblemAt, !isProblemResolved || hasNewProblem(since: previous, resolvedAt: resolvedProblemAt) {
            self.resolvedProblemAt = nil
        }
        if let sms = importedPocztexPickup {
            let changedPoint = previous.pickupPoint != nil && previous.pickupPoint != parcel.pickupPoint
            let changedCode = parcel.pickupCode.map { $0 != sms.code } ?? false
            let newShipment = previous.shippedAt != nil && previous.shippedAt != parcel.shippedAt
            if isFinished || parcel.isOutgoing || parcel.status != .readyForPickup || changedPoint
                || changedCode || newShipment || lastSeenAt >= sms.expiresAt {
                importedPocztexPickup = nil
            }
        }
        if importedPickupQR != nil {
            let changedCode = previous.pickupCode != nil && previous.pickupCode != parcel.pickupCode
            let changedLocker = previous.pickupPoint?.name != nil && previous.pickupPoint?.name != parcel.pickupPoint?.name
            if isFinished || parcel.isOutgoing || parcel.status != .readyForPickup || parcel.deliveryMethod != .locker
                || parcel.qrCode?.nilIfBlank != nil || changedCode || changedLocker {
                importedPickupQR = nil
            }
        }
        guard let markedPickedUpAt else { return }
        let newShipment = parcel.shippedAt != previous.shippedAt && (parcel.shippedAt ?? .distantPast) > markedPickedUpAt
        let newLabel = parcel.status == .created && (parcel.statusChangedAt ?? .distantPast) > markedPickedUpAt
        if !isPickupPending || newShipment || newLabel {
            self.markedPickedUpAt = nil
        }
    }

    /// Data zakończenia — do chowania starych paczek z listy aktywnych.
    public var finishedAt: Date? {
        guard isFinished else { return nil }
        return parcel.deliveredAt ?? goneAt ?? parcel.statusChangedAt ?? lastSeenAt
    }

    /// Zmiana, której użytkownik jeszcze nie widział.
    public var isUnread: Bool {
        guard !isPickupPending, !isProblemResolved, let changedAt else { return false }
        guard let seenAt else { return true }
        return changedAt > seenAt
    }
}

/// Ustawienia użytkownika dla pojedynczej paczki (synchronizowane przez iCloud).
public struct ParcelOverride: Codable, Identifiable, Hashable, Sendable {
    /// Identyfikator paczki (`przewoźnik:numer`).
    public var id: String
    public var customName: String?
    public var isHidden: Bool
    public var notifications: NotificationMode

    public init(id: String, customName: String? = nil, isHidden: Bool = false, notifications: NotificationMode = .inherit) {
        self.id = id
        self.customName = customName
        self.isHidden = isHidden
        self.notifications = notifications
    }

    /// Brak jakichkolwiek zmian względem domyślnych.
    public var isDefault: Bool {
        customName?.nilIfBlank == nil && !isHidden && notifications == .inherit
    }
}

/// Paczka dodana ręcznie po numerze (synchronizowana przez iCloud).
public struct ManualParcel: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var carrier: Carrier
    public var number: String
    /// Numer telefonu (profil), do którego użytkownik przypisał paczkę.
    public var profileID: String?
    public var addedAt: Date
    /// `true`, gdy użytkownik dodał numer paczki, którą sam nadał (brak pola = paczka do użytkownika).
    public var outgoing: Bool?
    /// Paczka przyszła z udostępnienia od innej osoby (brak pola = dodana zwyczajnie po numerze).
    public var sharedFrom: SharedOrigin?

    public init(carrier: Carrier, number: String, profileID: String? = nil, addedAt: Date,
                direction: ParcelDirection = .incoming, sharedFrom: SharedOrigin? = nil) {
        self.id = Parcel.makeID(carrier: carrier, number: number)
        self.carrier = carrier
        self.number = number
        self.profileID = profileID
        self.addedAt = addedAt
        self.outgoing = direction == .outgoing ? true : nil
        self.sharedFrom = sharedFrom
    }

    public var direction: ParcelDirection { outgoing == true ? .outgoing : .incoming }
}

public enum ThemeMode: String, Codable, CaseIterable, Sendable {
    case system
    case light
    case dark

    public var title: String {
        switch self {
        case .system: return L("Systemowy")
        case .light: return L("Jasny")
        case .dark: return L("Ciemny")
        }
    }
}

/// O których zmianach statusu aplikacja powiadamia.
public enum NotificationLevel: String, Codable, CaseIterable, Sendable {
    /// Każda zmiana statusu u przewoźnika.
    case all
    /// Tylko kluczowe: w doręczeniu, do odbioru, doręczona, problem.
    case important

    public var title: String {
        switch self {
        case .all: return L("Każda zmiana statusu")
        case .important: return L("Tylko najważniejsze")
        }
    }
}

/// Ustawienia aplikacji (synchronizowane przez iCloud jako całość).
public struct AppSettings: Codable, Equatable, Sendable {
    public var theme: ThemeMode = .system
    public var notificationsEnabled: Bool = true
    public var notificationLevel: NotificationLevel = .all
    public var notifyNewParcel: Bool = true
    public var showPickupCodeInNotification: Bool = false
    public var pickupReminderEnabled: Bool = true
    /// Ile godzin przed końcem terminu odbioru przypomnieć.
    public var pickupReminderHours: Int = 6
    public var badgeEnabled: Bool = true
    /// Odświeżanie przy otwartej aplikacji, w minutach.
    public var foregroundRefreshMinutes: Int = 5
    /// Prośba o odświeżanie w tle, w minutach (0 = wyłączone). O faktycznej częstotliwości decyduje iOS.
    public var backgroundRefreshMinutes: Int = 30
    /// Ile minut doręczone paczki zostają na liście aktywnych (-1 = zawsze, 0 = znikają od razu).
    public var keepDeliveredMinutes: Int = 2880
    /// Ukrywaj etykiety bez ruchu od ponad 7 dni.
    public var hideDeadLabels: Bool = true
    /// Po ilu dniach zakończone paczki są usuwane z historii.
    public var historyDays: Int = 90
    public var reduceMotion: Bool = false
    public var hapticsEnabled: Bool = true
    public var showMap: Bool = true
    /// Pokazuj szacowany termin, gdy przewoźnik go nie podał.
    public var showEstimates: Bool = true
    /// Termin dostawy na liście paczek jako osobna etykieta po prawej stronie wiersza (zamiast tekstu w linii statusu).
    public var showETALabel: Bool = true
    /// Odbiorcy z połączonych kont są widoczni i wyszukiwalni po włączeniu tej opcji.
    public var showRecipient: Bool = false
    /// Powiadamiaj także o paczkach nadanych przez użytkownika.
    public var notifySentParcels: Bool = true
    public var iCloudSyncEnabled: Bool = true
    public var testFlightReminder: Bool = true
    /// Plakietka na zakładce „Konta” w dolnym pasku: liczba kont wymagających ponownego logowania.
    public var numbersTabBadge: Bool = true
    /// Czy liczniki paczek przy kontach w zakładce „Konta” obejmują paczki ukryte.
    public var countHiddenInNumbers: Bool = false
    /// Przypomnienie, gdy telefon znajdzie się w pobliżu punktu, w którym czeka paczka. Wymaga zgody na lokalizację.
    public var nearPickupReminderEnabled: Bool = false
    /// Promień „w pobliżu punktu odbioru”, w metrach.
    public var nearPickupRadius: Int = 500
    /// Przypomnienie o czekających paczkach w miejscach zapisanych na urządzeniu.
    public var homeReminderEnabled: Bool = false
    /// Promień pierwszego miejsca ze starszych wersji. Nowe miejsca mają własne promienie.
    public var homeRadius: Int = 200
    /// Aplikacja otwierana przyciskiem „Nawiguj” (`NavigationApp.rawValue`); pusty tekst — pytaj za każdym razem.
    public var navigationApp: String = NavigationChoice.askEveryTime

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        theme = c.value(.theme, default: d.theme)
        notificationsEnabled = c.value(.notificationsEnabled, default: d.notificationsEnabled)
        notificationLevel = c.value(.notificationLevel, default: d.notificationLevel)
        notifyNewParcel = c.value(.notifyNewParcel, default: d.notifyNewParcel)
        showPickupCodeInNotification = c.value(.showPickupCodeInNotification, default: d.showPickupCodeInNotification)
        pickupReminderEnabled = c.value(.pickupReminderEnabled, default: d.pickupReminderEnabled)
        pickupReminderHours = c.value(.pickupReminderHours, default: d.pickupReminderHours)
        badgeEnabled = c.value(.badgeEnabled, default: d.badgeEnabled)
        foregroundRefreshMinutes = c.value(.foregroundRefreshMinutes, default: d.foregroundRefreshMinutes)
        backgroundRefreshMinutes = c.value(.backgroundRefreshMinutes, default: d.backgroundRefreshMinutes)
        if let minutes = try? c.decodeIfPresent(Int.self, forKey: .keepDeliveredMinutes) {
            keepDeliveredMinutes = minutes
        } else if let legacy = try? decoder.container(keyedBy: LegacyKeys.self),
                  let days = try? legacy.decodeIfPresent(Int.self, forKey: .keepDeliveredDays) {
            // Starszy zapis: czas w dniach.
            keepDeliveredMinutes = days < 0 ? -1 : min(days, 365) * 1440
        } else {
            keepDeliveredMinutes = d.keepDeliveredMinutes
        }
        hideDeadLabels = c.value(.hideDeadLabels, default: d.hideDeadLabels)
        historyDays = c.value(.historyDays, default: d.historyDays)
        reduceMotion = c.value(.reduceMotion, default: d.reduceMotion)
        hapticsEnabled = c.value(.hapticsEnabled, default: d.hapticsEnabled)
        showMap = c.value(.showMap, default: d.showMap)
        showEstimates = c.value(.showEstimates, default: d.showEstimates)
        showETALabel = c.value(.showETALabel, default: d.showETALabel)
        showRecipient = c.value(.showRecipient, default: d.showRecipient)
        notifySentParcels = c.value(.notifySentParcels, default: d.notifySentParcels)
        iCloudSyncEnabled = c.value(.iCloudSyncEnabled, default: d.iCloudSyncEnabled)
        testFlightReminder = c.value(.testFlightReminder, default: d.testFlightReminder)
        numbersTabBadge = c.value(.numbersTabBadge, default: d.numbersTabBadge)
        countHiddenInNumbers = c.value(.countHiddenInNumbers, default: d.countHiddenInNumbers)
        nearPickupReminderEnabled = c.value(.nearPickupReminderEnabled, default: d.nearPickupReminderEnabled)
        nearPickupRadius = c.value(.nearPickupRadius, default: d.nearPickupRadius)
        homeReminderEnabled = c.value(.homeReminderEnabled, default: d.homeReminderEnabled)
        homeRadius = c.value(.homeRadius, default: d.homeRadius)
        navigationApp = c.value(.navigationApp, default: d.navigationApp)
    }

    /// Pola z wcześniejszych wersji, czytane przy wczytywaniu starszych zapisów (plik, iCloud, eksport konfiguracji).
    private enum LegacyKeys: String, CodingKey {
        /// Czas trzymania doręczonych paczek liczony w dniach — dziś `keepDeliveredMinutes`.
        case keepDeliveredDays
    }

    public static let foregroundRefreshOptions: [Int] = [1, 2, 5, 10, 15, 30]
    public static let backgroundRefreshOptions: [Int] = [0, 15, 30, 60, 120, 240]
    /// W minutach: od razu, 10 i 30 minut, 1, 3, 6 i 12 godzin, 1, 2, 3, 7 i 14 dni, zawsze.
    public static let keepDeliveredOptions: [Int] = [0, 10, 30, 60, 180, 360, 720, 1440, 2880, 4320, 10_080, 20_160, -1]
    public static let pickupReminderOptions: [Int] = [2, 6, 12, 24]
    public static let historyOptions: [Int] = [30, 90, 180, 365]
    /// Im większy promień, tym wcześniej system zdąży zauważyć przejazd obok punktu.
    public static let nearPickupRadiusOptions: [Int] = [200, 500, 1000, 2000]
    /// Skoki suwaka na ekranie wyboru domu: gęściej przy małych okolicach, gdzie różnica jest widoczna.
    public static let homeRadiusOptions: [Int] = [100, 150, 200, 300, 400, 500, 750, 1000, 1500, 2000]
}

/// Miejsce zapisane wyłącznie na tym urządzeniu, poza iCloud i eksportem konfiguracji.
public struct SavedPlace: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public var name: String
    /// Pusta nazwa oznacza dom ze starszej wersji. Tłumaczenie podąża za językiem aplikacji.
    public var displayName: String { name.nilIfBlank ?? L("Dom") }
    public var radius: Int
    public var location: GeoPoint
    var isValid: Bool { id.nilIfBlank != nil && location.isValid && (100...2000).contains(radius) }
    /// Opis do pokazania w ustawieniach (adres albo „bieżąca lokalizacja”).
    public var label: String?
    public var savedAt: Date

    public init(location: GeoPoint, label: String? = nil, savedAt: Date, id: String = UUID().uuidString,
                name: String = "", radius: Int = 200) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.radius = radius
        self.location = location
        self.label = label?.nilIfBlank
        self.savedAt = savedAt
    }
}

public enum ParcelSortOrder: String, Codable, CaseIterable, Sendable {
    case eta
    case shipped
    case lastChange
    case carrier
    case name

    public var title: String {
        switch self {
        case .eta: return L("Oczekiwana dostawa")
        case .shipped: return L("Data nadania")
        case .lastChange: return L("Ostatnia zmiana")
        case .carrier: return L("Przewoźnik")
        case .name: return L("Nazwa")
        }
    }

    public var symbol: String {
        switch self {
        case .eta: return "calendar.badge.clock"
        case .shipped: return "paperplane"
        case .lastChange: return "clock.arrow.circlepath"
        case .carrier: return "truck.box"
        case .name: return "textformat"
        }
    }
}

public enum GroupKey: String, Codable, CaseIterable, Sendable {
    case none
    case profile
    case carrier
    case date
    case status

    public var title: String {
        switch self {
        case .none: return L("Bez grupowania")
        case .profile: return L("Numer telefonu")
        case .carrier: return L("Przewoźnik")
        case .date: return L("Termin dostawy")
        case .status: return L("Status")
        }
    }

    public var symbol: String {
        switch self {
        case .none: return "list.bullet"
        case .profile: return "phone"
        case .carrier: return "truck.box"
        case .date: return "calendar"
        case .status: return "circle.dotted.circle"
        }
    }
}

/// Zakres statusów pokazywany na liście.
public enum StatusScope: String, Codable, CaseIterable, Sendable {
    case active
    case toPickup
    case onTheWay
    case finished
    case all

    public var title: String {
        switch self {
        case .active: return L("Aktywne")
        case .toPickup: return L("Do odbioru")
        case .onTheWay: return L("W drodze")
        case .finished: return L("Historia")
        case .all: return L("Wszystkie")
        }
    }

    public var symbol: String {
        switch self {
        case .active: return "shippingbox"
        case .toPickup: return "tray.and.arrow.down"
        case .onTheWay: return "truck.box"
        case .finished: return "checkmark.circle"
        case .all: return "square.stack.3d.up"
        }
    }

    /// Na liście paczek wysłanych „do odbioru” zastępuje „do nadania”: to wtedy użytkownik ma coś do zrobienia.
    public func title(for direction: ParcelDirection) -> String {
        self == .toPickup && direction == .outgoing ? L("Do nadania") : title
    }

    public func symbol(for direction: ParcelDirection) -> String {
        self == .toPickup && direction == .outgoing ? "tray.and.arrow.up" : symbol
    }
}

/// Stan listy paczek zapamiętywany między uruchomieniami (i synchronizowany przez iCloud).
public struct ListPreferences: Codable, Equatable, Sendable {
    public var sort: ParcelSortOrder = .eta
    public var sortDescending: Bool = false
    public var grouping: GroupKey = .status
    public var scope: StatusScope = .active
    /// Która lista jest otwarta: paczki do użytkownika czy nadane przez niego.
    public var direction: ParcelDirection = .incoming
    /// Wybrani przewoźnicy (pusty zbiór = wszyscy).
    public var carriers: Set<Carrier> = []
    /// Wybrane numery (pusty zbiór = wszystkie włączone).
    public var profileIDs: Set<String> = []
    public var showHidden: Bool = false
    public var collapsedSections: Set<String> = []

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ListPreferences()
        sort = c.value(.sort, default: d.sort)
        sortDescending = c.value(.sortDescending, default: d.sortDescending)
        grouping = c.value(.grouping, default: d.grouping)
        scope = c.value(.scope, default: d.scope)
        direction = c.value(.direction, default: d.direction)
        carriers = c.value(.carriers, default: d.carriers)
        profileIDs = c.value(.profileIDs, default: d.profileIDs)
        showHidden = c.value(.showHidden, default: d.showHidden)
        collapsedSections = c.value(.collapsedSections, default: d.collapsedSections)
    }

    /// Czy aktywny jest jakikolwiek filtr poza domyślnym zakresem.
    /// Wybór listy (odbierane / wysłane) nie jest filtrem — to osobny widok.
    public var hasActiveFilters: Bool {
        !carriers.isEmpty || !profileIDs.isEmpty || showHidden || scope != .active
    }
}

/// Stan synchronizacji jednego konta przewoźnika (tylko lokalnie).
public struct AccountSyncState: Codable, Equatable, Sendable {
    public var lastAttemptAt: Date?
    public var lastSuccessAt: Date?
    public var lastError: String?
    public var failureCount: Int = 0
    /// Nie odpytuj przed tą chwilą (backoff po błędach i limitach).
    public var nextAllowedAt: Date?
    /// Pierwsza udana synchronizacja już była — kolejne zmiany generują powiadomienia.
    public var hasBaseline: Bool = false
    /// Paczki nadane były już raz pobrane (osobna linia bazowa: konta sprzed tej funkcji mają już `hasBaseline`).
    public var hasSentBaseline: Bool = false
    public var parcelCount: Int = 0
    var incomingCheckpoint: SyncCheckpoint?
    var outgoingCheckpoint: SyncCheckpoint?

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lastAttemptAt = c.value(.lastAttemptAt, default: nil)
        lastSuccessAt = c.value(.lastSuccessAt, default: nil)
        lastError = c.value(.lastError, default: nil)
        failureCount = c.value(.failureCount, default: 0)
        nextAllowedAt = c.value(.nextAllowedAt, default: nil)
        hasBaseline = c.value(.hasBaseline, default: false)
        hasSentBaseline = c.value(.hasSentBaseline, default: false)
        parcelCount = c.value(.parcelCount, default: 0)
        incomingCheckpoint = c.value(.incomingCheckpoint, default: nil)
        outgoingCheckpoint = c.value(.outgoingCheckpoint, default: nil)
    }
}

/// Wpis dziennika synchronizacji (ekran diagnostyki).
public struct SyncLogEntry: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var date: Date
    public var carrier: Carrier?
    public var title: String
    public var message: String
    public var isError: Bool
    public var durationMs: Int

    public init(id: String = UUID().uuidString, date: Date, carrier: Carrier? = nil, title: String, message: String,
                isError: Bool = false, durationMs: Int = 0) {
        self.id = id
        self.date = date
        self.carrier = carrier
        self.title = title
        self.message = message
        self.isError = isError
        self.durationMs = durationMs
    }
}

extension KeyedDecodingContainer {
    /// Wartość pola albo domyślna, gdy pola brak lub ma nieznany format (zgodność między wersjami).
    func value<T: Decodable>(_ key: Key, default fallback: T) -> T {
        guard let decoded = try? decodeIfPresent(T.self, forKey: key) else { return fallback }
        return decoded
    }
}

/// Wspólna konfiguracja JSON dla plików aplikacji i iCloud.
public enum AppJSON {
    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(type, from: data)
    }
}
