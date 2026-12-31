import Foundation
import ParcelKit

/// Kolorowa etykieta numeru telefonu na karcie paczki.
public struct ProfileTag: Hashable, Sendable, Identifiable {
    /// Początek identyfikatora etykiety paczki udostępnionej przez inną osobę.
    public static let sharedPrefix = "shared:"
    public static let sharedColorHex = "#8E8E93"

    public var id: String
    public var name: String
    public var colorHex: String

    /// Etykieta z numerem osoby, która udostępniła paczkę — nie numerem użytkownika.
    public var isShared: Bool { id.hasPrefix(ProfileTag.sharedPrefix) }

    public init(id: String, name: String, colorHex: String) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
    }
}

/// Rodzaj informacji o czasie pokazywanej na karcie.
public enum RowTimeKind: String, Sendable, Hashable {
    /// Termin od przewoźnika.
    case eta
    /// Termin wyliczony przez aplikację.
    case estimated
    /// Termin odbioru z punktu / automatu.
    case deadline
    /// Data doręczenia lub zakończenia.
    case finished
    /// Informacja bez daty (np. „Czeka na nadanie”).
    case info
}

/// Wiersz listy paczek — wszystko policzone, widok tylko rysuje.
public struct ParcelRowModel: Identifiable, Hashable, Sendable {
    public var id: String
    public var carrier: Carrier
    public var direction: ParcelDirection
    public var title: String
    public var subtitle: String
    public var sender: String?
    /// Odbiorca paczki nadanej przez użytkownika.
    public var recipient: String?
    public var trackingNumber: String
    /// Rzeczywisty status przewoźnika. Przy ręcznym odbiorze widok używa `statusText`.
    public var status: ParcelStatus
    public var statusText: String
    public var isPickupPending: Bool = false
    public var canMarkPickedUp: Bool = false
    public var canResolveProblem: Bool = false
    public var isProblemResolved: Bool = false
    /// Etap 0…3 na pasku postępu.
    public var stage: Int
    public var timeText: String?
    public var timeKind: RowTimeKind
    /// Kończy się termin odbioru albo paczka ma problem.
    public var isUrgent: Bool
    public var tags: [ProfileTag]
    /// Kod do pokazania na liście: kod odbioru paczki czekającej w punkcie albo kod nadania paczki do wysłania.
    public var pickupCode: String?
    /// Termin dostawy do pokazania jako etykieta po prawej stronie wiersza („Jutro”, „Szac. pt., 11 gru”).
    /// Puste, gdy etykieta jest wyłączona w ustawieniach, paczka nie ma terminu albo jej miejsce zajmuje kod.
    public var etaLabel: String?
    public var pickupPointName: String?
    public var isHidden: Bool
    public var isManual: Bool
    public var isUnread: Bool
    public var hasCustomName: Bool
    public var eta: ETAEstimate?
    /// Czas na odbiór paczki czekającej w punkcie — wiersz rysuje z niego pasek. Puste dla pozostałych paczek.
    public var countdown: PickupCountdown? = nil
    /// Ulica i miasto punktu odbioru: ekran samochodu dopisuje je do wiersza paczki czekającej w punkcie.
    public var pickupStreet: String? = nil
    public var pickupCity: String? = nil
    /// Krótsza wersja `timeText` na ekran samochodu („do jutra, 18:00”). Pusta, gdy krótszej nie ma.
    public var shortTimeText: String? = nil
    /// Liczba fizycznych przesyłek w skrytce, niezależna od filtrów listy.
    public var compartmentCount: Int? = nil
    public var startsCompartment: Bool = false
    public var endsCompartment: Bool = false

    /// Paczka udostępniona przez inną osobę (etykieta pokazuje jej numer).
    public var isShared: Bool { tags.contains(where: \.isShared) }
}

/// Sekcja listy (grupa paczek).
public struct ParcelSection: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    /// Kolor nagłówka (dla grup po numerze telefonu).
    public var colorHex: String?
    /// Przewoźnik (dla grup po przewoźniku — do pokazania logotypu).
    public var carrier: Carrier?
    public var symbol: String?
    public var isCollapsed: Bool
    public var rows: [ParcelRowModel]
}

/// Wynik organizowania listy: sekcje i liczniki do chipów filtrów.
public struct ListSnapshot: Sendable, Equatable {
    public var sections: [ParcelSection] = []
    /// Potwierdzone powiązania brakujące w pojedynczych rekordach InPost,
    /// także dla szczegółów otwieranych spoza aktualnego filtra listy.
    fileprivate var compartmentPeers: [String: MultiCompartment] = [:]

    func withCompartment(_ tracked: TrackedParcel) -> TrackedParcel {
        guard let group = compartmentPeers[tracked.id] else { return tracked }
        var copy = tracked
        copy.parcel.multiCompartment = group
        return copy
    }

    public var visibleCount: Int = 0
    /// Paczki ukryte przez użytkownika lub automatycznie (martwe etykiety) — wszystkie, niezależnie od filtrów.
    public var hiddenCount: Int = 0
    /// Ukryte paczki pasujące do bieżącego widoku (kierunek, numer, przewoźnik, szukana fraza, zakres) —
    /// tyle wierszy pojawia się i znika po przełączeniu „pokaż ukryte”. Nie zależy od tego, czy są akurat pokazane.
    public var hiddenInViewCount: Int = 0
    public var toPickupCount: Int = 0
    /// Aktywne paczki w każdym kierunku — do przełącznika „Odbierane / Wysłane”.
    public var directionCounts: [ParcelDirection: Int] = [:]
    public var scopeCounts: [StatusScope: Int] = [:]
    public var profileCounts: [String: Int] = [:]
    public var carrierCounts: [Carrier: Int] = [:]
    /// Łączna liczba paczek w pamięci (do pustych stanów).
    public var totalCount: Int = 0

    public init() {}

    public var isEmpty: Bool { visibleCount == 0 }
    public var rows: [ParcelRowModel] { sections.flatMap(\.rows) }
}

/// Dane wejściowe organizera listy.
public struct ListInput: Sendable {
    public var parcels: [TrackedParcel]
    public var overrides: [String: ParcelOverride]
    public var profiles: [PhoneProfile]
    public var accounts: [CarrierAccount]
    public var manual: [ManualParcel]
    public var prefs: ListPreferences
    public var settings: AppSettings
    public var searchText: String
    public var now: Date
    public var calendar: Calendar

    public init(parcels: [TrackedParcel], overrides: [String: ParcelOverride] = [:], profiles: [PhoneProfile] = [],
                accounts: [CarrierAccount] = [], manual: [ManualParcel] = [], prefs: ListPreferences = ListPreferences(),
                settings: AppSettings = AppSettings(), searchText: String = "", now: Date, calendar: Calendar = .current) {
        self.parcels = parcels
        self.overrides = overrides
        self.profiles = profiles
        self.accounts = accounts
        self.manual = manual
        self.prefs = prefs
        self.settings = settings
        self.searchText = searchText
        self.now = now
        self.calendar = calendar
    }
}

/// Filtr → sortowanie → grupowanie. Czysta funkcja: te same dane wejściowe dają tę samą listę.
public enum ListOrganizer {
    /// Najdłuższy opis statusu od przewoźnika, który mieści się na etykiecie w jednej linii.
    static let statusTextLimit = 30
    /// Dotychczasowe identyfikatory sekcji są zapisane w preferencjach użytkownika.
    private static let pendingPickupRank = 8

    public static func organize(_ input: ListInput) -> ListSnapshot {
        let resolver = ProfileResolver(profiles: input.profiles, accounts: input.accounts, manual: input.manual)
        let formatter = DayFormatter(calendar: input.calendar)
        var snapshot = ListSnapshot()
        snapshot.totalCount = input.parcels.count
        snapshot.compartmentPeers = CompartmentScope.confirmedPeers(in: input.parcels)

        var items: [Item] = []
        items.reserveCapacity(input.parcels.count)
        // Ukryte paczki, których lista teraz nie pokazuje: nie trafiają do wierszy ani liczników chipów,
        // ale przechodzą przez te same filtry, żeby było wiadomo, ile z nich należy do bieżącego widoku.
        var concealed: [Item] = []
        for record in input.parcels {
            let tracked = snapshot.withCompartment(record)
            let override = input.overrides[tracked.id]
            let profiles = resolver.profiles(for: tracked)
            // Numer wyłączony na liście: paczka znika, chyba że należy też do włączonego numeru.
            if !profiles.isEmpty, !profiles.contains(where: \.isEnabled) {
                continue
            }
            let hidden = isHidden(tracked, override: override, settings: input.settings, now: input.now)
            let item = makeItem(tracked, override: override, profiles: profiles, hidden: hidden, input: input, formatter: formatter,
                                sharedOrigin: resolver.sharedOrigin(for: tracked))
            if hidden {
                snapshot.hiddenCount += 1
                if !input.prefs.showHidden {
                    concealed.append(item)
                    continue
                }
            }
            items.append(item)
        }

        for item in items where matches(item, scope: .active, input: input) {
            snapshot.directionCounts[item.row.direction, default: 0] += 1
        }
        items = items.filter { $0.row.direction == input.prefs.direction }

        // Liczniki chipów liczone przed zawężeniem do wybranego numeru / przewoźnika / zakresu.
        for item in items where matches(item, scope: .active, input: input) {
            for profile in item.profileIDs {
                snapshot.profileCounts[profile, default: 0] += 1
            }
            snapshot.carrierCounts[item.row.carrier, default: 0] += 1
        }

        let query = StatusNormalizer.fold(input.searchText).trimmingCharacters(in: .whitespaces)
        items = items.filter { narrowed($0, input: input, query: query) }

        for scope in StatusScope.allCases {
            snapshot.scopeCounts[scope] = items.reduce(0) { $0 + (matches($1, scope: scope, input: input) ? 1 : 0) }
        }
        snapshot.toPickupCount = snapshot.scopeCounts[.toPickup] ?? 0

        items = items.filter { matches($0, scope: input.prefs.scope, input: input) }
        let concealedInView = concealed.reduce(0) { count, item in
            let inView = item.row.direction == input.prefs.direction && narrowed(item, input: input, query: query)
                && matches(item, scope: input.prefs.scope, input: input)
            return count + (inView ? 1 : 0)
        }
        snapshot.hiddenInViewCount = concealedInView + items.reduce(0) { $0 + ($1.row.isHidden ? 1 : 0) }
        items.sort { lhs, rhs in ordered(lhs, rhs, prefs: input.prefs) }
        snapshot.visibleCount = items.count
        snapshot.sections = group(items, input: input, resolver: resolver)
        return snapshot
    }

    /// Czy paczka jest ukryta: ręcznie przez użytkownika albo automatycznie jako martwa etykieta.
    public static func isHidden(_ tracked: TrackedParcel, override: ParcelOverride?, settings: AppSettings, now: Date) -> Bool {
        if override?.isHidden == true {
            return true
        }
        return !tracked.isPickupPending && settings.hideDeadLabels && ETAEstimator.isDeadLabel(tracked.parcel, now: now)
    }

    /// Liczba paczek do odbioru widocznych dla użytkownika — na plakietkę ikony.
    /// Paczki nadane przez użytkownika nie liczą się: odbiera je ktoś inny.
    public static func badgeCount(_ input: ListInput) -> Int {
        var copy = input
        copy.prefs = ListPreferences()
        copy.searchText = ""
        return organize(copy).toPickupCount
    }

    // MARK: Wiersz

    struct Item {
        var row: ParcelRowModel
        var tracked: TrackedParcel
        var profileIDs: [String]
        var searchText: String
        var rank: Int
        var primaryDate: Date?
        var bucket: DateBucket
        var estimatedPickupText: String?
    }

    static func makeItem(_ tracked: TrackedParcel, override: ParcelOverride?, profiles: [PhoneProfile], hidden: Bool,
                         input: ListInput, formatter: DayFormatter, sharedOrigin: SharedOrigin? = nil) -> Item {
        let parcel = tracked.displayParcel
        let now = input.now
        let customName = override?.customName?.nilIfBlank
        let outgoing = parcel.isOutgoing
        let showRecipient = outgoing || (input.settings.showRecipient && !tracked.accountIDs.isEmpty)
        let title = customName ?? parcel.carrierTitle?.nilIfBlank ?? parcel.counterparty
            ?? (outgoing ? L("Przesyłka \(parcel.carrier.displayName)") : L("Paczka \(parcel.carrier.displayName)"))
        var subtitleParts: [String] = []
        if let counterparty = parcel.counterparty, counterparty != title {
            subtitleParts.append(outgoing ? L("do \(counterparty)") : L("od \(counterparty)"))
        }
        // Identyfikator zamówienia nic użytkownikowi nie mówi — numer pojawi się po nadaniu.
        subtitleParts.append(parcel.isOrderPlaceholder ? L("zamówienie") : shortNumber(parcel.trackingNumber))
        let finished = tracked.isFinished
        let pending = tracked.isPickupPending
        let resolved = tracked.isProblemResolved

        var eta: ETAEstimate?
        if !finished && !pending {
            eta = ETAEstimator.estimate(for: parcel, now: now, calendar: input.calendar)
            if let found = eta, found.isEstimated, !input.settings.showEstimates {
                eta = nil
            }
        }

        var timeText: String?
        var timeKind = RowTimeKind.info
        var urgent = tracked.canResolveProblem
        var countdown: PickupCountdown?
        var shortTimeText: String?
        var estimate: PickupEstimate?
        var estimatedPickupText: String?
        if pending {
            // Wystarczy lokalny opis, bez nieaktualnego komunikatu przewoźnika.
            timeKind = .finished
        } else if tracked.goneAt != nil, !parcel.status.isTerminal {
            timeText = L("Usunięta u przewoźnika")
            timeKind = .finished
        } else {
            switch parcel.status {
            case .readyForPickup where outgoing:
                // Paczka czeka na odbiorcę — użytkownik nie ma tu nic do zrobienia.
                if let stored = parcel.storedAt ?? parcel.statusChangedAt {
                    timeText = L("Czeka na odbiorcę od \(formatter.relativeDay(stored, now: now))")
                } else {
                    timeText = L("Czeka na odbiorcę")
                }
            case .readyForPickup:
                if let deadline = parcel.pickupDeadline {
                    let left = deadline.timeIntervalSince(now)
                    urgent = left <= PickupCountdown.endingWindow
                    if left <= 0 {
                        timeText = L("Termin odbioru minął")
                    } else if let date = parcel.pickupDayLabel(now: now) {
                        timeText = date
                    } else {
                        timeText = formatter.pickupDeadline(deadline, now: now)
                        shortTimeText = formatter.pickupDeadlineShort(deadline, now: now)
                    }
                    timeKind = .deadline
                    countdown = PickupCountdown(parcel: parcel)
                } else if input.settings.showEstimates, tracked.isWaitingForPickup,
                          let pickup = PickupEstimate(parcel: parcel, now: now) {
                    estimate = pickup
                    countdown = pickup.countdown
                    let display = pickup.display(now: now)
                    estimatedPickupText = display.detail
                    timeText = display.row
                    shortTimeText = display.short
                    timeKind = .estimated
                } else if let stored = parcel.storedAt ?? parcel.statusChangedAt {
                    timeText = L("Czeka od \(formatter.relativeDay(stored, now: now))")
                } else {
                    timeText = L("Czeka na odbiór")
                }
            case .delivered:
                if let date = parcel.deliveredAt ?? parcel.statusChangedAt {
                    timeText = L("Doręczona \(formatter.relativeDay(date, now: now))")
                }
                timeKind = .finished
            case .returned:
                timeText = parcel.statusChangedAt.map { L("Zwrócona \(formatter.relativeDay($0, now: now))") }
                timeKind = .finished
            case .cancelled:
                timeText = parcel.statusChangedAt.map { L("Anulowana \(formatter.relativeDay($0, now: now))") }
                timeKind = .finished
            case .created:
                timeText = outgoing ? L("Do nadania") : L("Czeka na nadanie")
            case .inTransit, .outForDelivery, .exception, .unknown:
                if let eta {
                    timeText = Phrases.capitalized(formatter.etaText(eta, now: now))
                    timeKind = eta.isEstimated ? .estimated : .eta
                } else if let changed = parcel.statusChangedAt {
                    timeText = L("Zmiana \(formatter.ago(changed, now: now))")
                }
            }
        }

        var tags = profiles.map { ProfileTag(id: $0.id, name: $0.displayName, colorHex: $0.colorHex) }
        // Paczka udostępniona przez kogoś: zamiast własnego numeru pokazujemy numer tej osoby.
        if tags.isEmpty, let origin = sharedOrigin {
            tags = [ProfileTag(id: ProfileTag.sharedPrefix + (origin.phone ?? ""), name: origin.label, colorHex: ProfileTag.sharedColorHex)]
        }
        // Opis od przewoźnika bywa długi („Umieszczona w automacie Paczkomat…”) — na etykiecie statusu zostaje wtedy
        // krótka nazwa znormalizowanego statusu, a pełny opis jest na osi czasu.
        var statusText = LT(parcel.statusText?.nilIfBlank
            ?? StatusNormalizer.displayText(raw: parcel.rawStatus, carrier: parcel.carrier, status: parcel.status))
        if pending {
            statusText = L("Odebrano · czeka na potwierdzenie")
        } else if resolved && parcel.status == .unknown {
            statusText = L("Problem rozwiązany")
        } else if statusText.count > ListOrganizer.statusTextLimit {
            statusText = parcel.status.label
        }
        // Kod na liście: dla paczki odbieranej — gdy czeka w punkcie; dla nadawanej — dopóki nie została nadana.
        let codeStatus: ParcelStatus = outgoing ? .created : .readyForPickup
        let code = !pending && tracked.parcel.status == codeStatus ? parcel.pickupCode?.nilIfBlank : nil
        let point = pending ? nil : parcel.pickupPoint
        // Etykieta z terminem stoi tam, gdzie kod, więc nie pokazuje się razem z nim. `timeText` zostaje bez zmian —
        // korzystają z niego widżet i szczegóły paczki, a wiersz listy sam pomija termin powtórzony w etykiecie.
        var etaLabel: String?
        if input.settings.showETALabel, code == nil, let eta {
            etaLabel = Phrases.capitalized(formatter.etaText(eta, now: now))
        }
        let row = ParcelRowModel(
            id: tracked.id,
            carrier: parcel.carrier,
            direction: parcel.direction,
            title: title,
            subtitle: subtitleParts.joined(separator: " · "),
            sender: parcel.sender?.nilIfBlank,
            recipient: showRecipient ? parcel.recipient?.nilIfBlank : nil,
            trackingNumber: parcel.trackingNumber,
            status: parcel.status,
            statusText: statusText,
            isPickupPending: pending,
            canMarkPickedUp: tracked.canMarkPickedUp,
            canResolveProblem: tracked.canResolveProblem,
            isProblemResolved: resolved,
            stage: parcel.status.stage,
            timeText: timeText,
            timeKind: timeKind,
            isUrgent: urgent,
            tags: tags,
            pickupCode: code,
            etaLabel: etaLabel,
            pickupPointName: point?.name?.nilIfBlank,
            isHidden: hidden,
            isManual: tracked.isManual && tracked.accountIDs.isEmpty,
            isUnread: tracked.isUnread,
            hasCustomName: customName != nil,
            eta: eta,
            countdown: countdown,
            pickupStreet: point?.street?.nilIfBlank,
            pickupCity: point?.city?.nilIfBlank,
            shortTimeText: shortTimeText,
            compartmentCount: tracked.activeMultiCompartment?.count
        )

        let searchParts: [String?] = [title, parcel.sender, row.recipient, parcel.trackingNumber, parcel.carrier.displayName,
                                      parcel.pickupPoint?.name, parcel.pickupPoint?.city, statusText, parcel.carrierTitle]
            + tags.map { Optional($0.name) }
        let search = StatusNormalizer.fold(searchParts.compactMap { $0 }.joined(separator: " "))

        let rank: Int
        let primaryDate: Date?
        if pending {
            rank = pendingPickupRank
            primaryDate = tracked.markedPickedUpAt
        } else {
            rank = finished && !parcel.status.isTerminal ? 7 : statusRank(parcel.status, direction: parcel.direction)
            switch parcel.status {
            case .readyForPickup where outgoing: primaryDate = parcel.storedAt ?? parcel.statusChangedAt
            case .readyForPickup: primaryDate = parcel.pickupDeadline ?? estimate?.date ?? parcel.storedAt
            case .delivered, .returned, .cancelled: primaryDate = tracked.finishedAt
            default: primaryDate = eta?.from
            }
        }
        let bucket = dateBucket(tracked: tracked, status: row.status, eta: eta, now: now, formatter: formatter)
        return Item(row: row, tracked: tracked, profileIDs: profiles.map(\.id), searchText: search, rank: rank,
                    primaryDate: primaryDate, bucket: bucket, estimatedPickupText: estimatedPickupText)
    }

    /// Długie numery skracamy do końcówki — pełny numer jest w szczegółach.
    static func shortNumber(_ number: String) -> String {
        number.count > 14 ? "…\(number.suffix(10))" : number
    }

    /// Kolejność statusów na liście: najpierw to, co wymaga działania.
    /// Dla paczki nadanej działaniem jest jej nadanie, a „do odbioru” znaczy tylko tyle, że czeka na odbiorcę.
    static func statusRank(_ status: ParcelStatus, direction: ParcelDirection = .incoming) -> Int {
        let outgoing = direction == .outgoing
        switch status {
        case .readyForPickup: return outgoing ? 4 : 0
        case .exception: return 1
        case .outForDelivery: return 2
        case .inTransit: return 3
        case .created: return outgoing ? 0 : 4
        case .unknown: return 5
        case .delivered: return 6
        case .returned, .cancelled: return 7
        }
    }

    // MARK: Zakres

    /// Zawężenie do wybranych numerów i przewoźników oraz do szukanej frazy (już znormalizowanej).
    static func narrowed(_ item: Item, input: ListInput, query: String) -> Bool {
        if !input.prefs.profileIDs.isEmpty, !item.profileIDs.contains(where: input.prefs.profileIDs.contains) {
            return false
        }
        if !input.prefs.carriers.isEmpty, !input.prefs.carriers.contains(item.row.carrier) {
            return false
        }
        return query.isEmpty || item.searchText.contains(query)
    }

    static func matches(_ item: Item, scope: StatusScope, input: ListInput) -> Bool {
        let tracked = item.tracked
        // Ręczne oznaczenie można cofnąć w widoku głównym i w historii, także po ukryciu doręczonych.
        if item.row.isPickupPending {
            return scope == .active || scope == .finished || scope == .all
        }
        switch scope {
        case .all:
            return true
        case .finished:
            return tracked.isFinished
        case .toPickup:
            // „Wymaga działania”: paczka do odebrania albo — na liście wysłanych — do nadania.
            return !tracked.isFinished && item.row.status == (tracked.parcel.isOutgoing ? .created : .readyForPickup)
        case .onTheWay:
            guard !tracked.isFinished else { return false }
            switch item.row.status {
            case .created: return !tracked.parcel.isOutgoing
            case .readyForPickup: return tracked.parcel.isOutgoing
            case .inTransit, .outForDelivery, .exception, .unknown: return true
            default: return false
            }
        case .active:
            guard tracked.isFinished else { return true }
            let keep = input.settings.keepDeliveredMinutes
            if keep < 0 { return true }
            guard keep > 0, let finishedAt = tracked.finishedAt else { return false }
            return input.now.timeIntervalSince(finishedAt) < Double(keep) * 60
        }
    }

    // MARK: Sortowanie

    static func ordered(_ lhs: Item, _ rhs: Item, prefs: ListPreferences) -> Bool {
        let descending = prefs.sortDescending
        switch prefs.sort {
        case .eta:
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            // Zakończone: najnowsze pierwsze; pozostałe: najbliższy termin pierwszy.
            let finished = lhs.rank >= 6
            if let result = compare(lhs.primaryDate, rhs.primaryDate, ascending: finished ? descending : !descending) {
                return result
            }
        case .shipped:
            let l = lhs.tracked.parcel.shippedAt ?? lhs.tracked.firstSeenAt
            let r = rhs.tracked.parcel.shippedAt ?? rhs.tracked.firstSeenAt
            if l != r { return descending ? l < r : l > r }
        case .lastChange:
            let l = lhs.tracked.parcel.statusChangedAt ?? lhs.tracked.firstSeenAt
            let r = rhs.tracked.parcel.statusChangedAt ?? rhs.tracked.firstSeenAt
            if l != r { return descending ? l < r : l > r }
        case .carrier:
            let l = lhs.row.carrier.displayName.lowercased()
            let r = rhs.row.carrier.displayName.lowercased()
            if l != r { return descending ? l > r : l < r }
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
        case .name:
            let l = StatusNormalizer.fold(lhs.row.title)
            let r = StatusNormalizer.fold(rhs.row.title)
            if l != r { return descending ? l > r : l < r }
        }
        // Stabilne rozstrzyganie remisów: ostatnia zmiana, potem identyfikator.
        let lChanged = lhs.tracked.parcel.statusChangedAt ?? lhs.tracked.firstSeenAt
        let rChanged = rhs.tracked.parcel.statusChangedAt ?? rhs.tracked.firstSeenAt
        if lChanged != rChanged { return lChanged > rChanged }
        return lhs.row.id < rhs.row.id
    }

    /// Porównanie dat z brakami na końcu; `nil`, gdy daty są równe.
    static func compare(_ lhs: Date?, _ rhs: Date?, ascending: Bool) -> Bool? {
        switch (lhs, rhs) {
        case let (l?, r?):
            if l == r { return nil }
            return ascending ? l < r : l > r
        case (_?, nil): return true
        case (nil, _?): return false
        case (nil, nil): return nil
        }
    }

    // MARK: Grupowanie

    enum DateBucket: Int, CaseIterable {
        case pickup, today, tomorrow, soon, later, noDate, pendingPickup = 7, finished = 6

        func title(for direction: ParcelDirection) -> String {
            switch self {
            case .pickup: return direction == .outgoing ? L("Do nadania") : L("Do odbioru")
            case .today: return L("Dziś")
            case .tomorrow: return L("Jutro")
            case .soon: return L("Najbliższe dni")
            case .later: return L("Później")
            case .noDate: return L("Bez terminu")
            case .pendingPickup: return L("Czeka na potwierdzenie")
            case .finished: return L("Zakończone")
            }
        }

        func symbol(for direction: ParcelDirection) -> String {
            switch self {
            case .pickup: return direction == .outgoing ? "tray.and.arrow.up" : "tray.and.arrow.down"
            case .today: return "sun.max"
            case .tomorrow: return "sunrise"
            case .soon: return "calendar"
            case .later: return "calendar.badge.clock"
            case .noDate: return "questionmark.circle"
            case .pendingPickup: return "clock"
            case .finished: return "checkmark.circle"
            }
        }
    }

    static func dateBucket(tracked: TrackedParcel, status: ParcelStatus, eta: ETAEstimate?, now: Date, formatter: DayFormatter) -> DateBucket {
        if tracked.isPickupPending { return .pendingPickup }
        if tracked.isFinished { return .finished }
        if status == (tracked.parcel.isOutgoing ? .created : .readyForPickup) { return .pickup }
        guard let eta else { return .noDate }
        let offset = formatter.dayOffset(of: eta.from, from: now)
        if offset <= 0 { return .today }
        if offset == 1 { return .tomorrow }
        if offset <= 6 { return .soon }
        return .later
    }

    static func statusSectionTitle(rank: Int, direction: ParcelDirection = .incoming) -> (title: String, symbol: String) {
        let outgoing = direction == .outgoing
        switch rank {
        case 0: return outgoing ? (L("Do nadania"), ParcelStatus.created.symbol) : (L("Do odbioru"), ParcelStatus.readyForPickup.symbol)
        case 1: return (L("Wymaga uwagi"), ParcelStatus.exception.symbol)
        case 2: return (L("W doręczeniu"), ParcelStatus.outForDelivery.symbol)
        case 3: return (L("W drodze"), ParcelStatus.inTransit.symbol)
        case 4: return outgoing ? (L("Czeka na odbiorcę"), ParcelStatus.readyForPickup.symbol)
                                : (L("Czeka na nadanie"), ParcelStatus.created.symbol)
        case 5: return (L("Status nieznany"), ParcelStatus.unknown.symbol)
        case 6: return (L("Doręczone"), ParcelStatus.delivered.symbol)
        case pendingPickupRank: return (L("Czeka na potwierdzenie"), "clock")
        default: return (L("Zwroty i anulowane"), ParcelStatus.returned.symbol)
        }
    }

    /// Dopiero po filtrowaniu i sortowaniu. W obrębie sekcji paczki zajmują
    /// miejsce pierwszej widocznej, z niezależnym wyborem, kodami i gestami.
    private static func pickupRows(_ items: [Item]) -> [ParcelRowModel] {
        struct Key: Hashable {
            let compartment: MultiCompartment
            let scope: CompartmentScope
        }
        func key(_ item: Item) -> Key? {
            guard let group = item.tracked.activeMultiCompartment,
                  let scope = CompartmentScope(item.tracked) else { return nil }
            return Key(compartment: group, scope: scope)
        }
        var groups: [Key: [ParcelRowModel]] = [:]
        for item in items {
            if let key = key(item) { groups[key, default: []].append(item.row) }
        }
        var rows: [ParcelRowModel] = []
        rows.reserveCapacity(items.count)
        for item in items {
            if let key = key(item) {
                guard var members = groups.removeValue(forKey: key) else { continue }
                members[0].startsCompartment = true
                members[members.count - 1].endsCompartment = true
                rows.append(contentsOf: members)
            } else {
                var row = item.row
                row.startsCompartment = row.compartmentCount != nil
                row.endsCompartment = row.startsCompartment
                rows.append(row)
            }
        }
        return rows
    }

    static func group(_ items: [Item], input: ListInput, resolver: ProfileResolver) -> [ParcelSection] {
        guard !items.isEmpty else { return [] }
        let collapsed = input.prefs.collapsedSections
        func section(id: String, title: String, colorHex: String? = nil, carrier: Carrier? = nil, symbol: String? = nil,
                     _ members: [Item]) -> ParcelSection {
            ParcelSection(id: id, title: title, colorHex: colorHex, carrier: carrier, symbol: symbol,
                          isCollapsed: collapsed.contains(id), rows: pickupRows(members))
        }

        switch input.prefs.grouping {
        case .none:
            return [section(id: "all", title: "", items)]
        case .profile:
            var sections: [ParcelSection] = []
            var remaining = items
            for profile in resolver.sortedProfiles {
                // Paczka z dwóch numerów trafia do pierwszego z nich (według kolejności numerów).
                let members = remaining.filter { $0.profileIDs.first == profile.id }
                guard !members.isEmpty else { continue }
                remaining.removeAll { $0.profileIDs.first == profile.id }
                sections.append(section(id: "profile:\(profile.id)", title: profile.displayName, colorHex: profile.colorHex,
                                        symbol: "phone.fill", members))
            }
            // Paczki udostępnione przez inne osoby: osobna grupa, bo ich numery nie należą do użytkownika.
            let shared = remaining.filter { $0.row.isShared }
            if !shared.isEmpty {
                remaining.removeAll { $0.row.isShared }
                sections.append(section(id: "profile:shared", title: L("Udostępnione"), colorHex: ProfileTag.sharedColorHex,
                                        symbol: "square.and.arrow.down", shared))
            }
            if !remaining.isEmpty {
                sections.append(section(id: "profile:none", title: L("Bez numeru"), symbol: "number", remaining))
            }
            return sections
        case .carrier:
            return Carrier.allCases.compactMap { carrier in
                let members = items.filter { $0.row.carrier == carrier }
                guard !members.isEmpty else { return nil }
                return section(id: "carrier:\(carrier.rawValue)", title: carrier.displayName, carrier: carrier, members)
            }
        case .date:
            return DateBucket.allCases.compactMap { bucket in
                let members = items.filter { $0.bucket == bucket }
                guard !members.isEmpty else { return nil }
                let direction = input.prefs.direction
                return section(id: "date:\(bucket.rawValue)", title: bucket.title(for: direction),
                               symbol: bucket.symbol(for: direction), members)
            }
        case .status:
            return [0, 1, 2, 3, 4, 5, pendingPickupRank, 6, 7].compactMap { rank in
                let members = items.filter { $0.rank == rank }
                guard !members.isEmpty else { return nil }
                let info = statusSectionTitle(rank: rank, direction: input.prefs.direction)
                return section(id: "status:\(rank)", title: info.title, symbol: info.symbol, members)
            }
        }
    }
}

/// Ustala, do których numerów telefonu należy paczka.
public struct ProfileResolver: Sendable {
    public let sortedProfiles: [PhoneProfile]
    private let accountProfile: [String: String]
    private let manualProfile: [String: String]
    private let profileByPhone: [String: String]
    private let sharedOrigins: [String: SharedOrigin]

    public init(profiles: [PhoneProfile], accounts: [CarrierAccount], manual: [ManualParcel]) {
        sortedProfiles = profiles.sorted { lhs, rhs in
            lhs.sortIndex != rhs.sortIndex ? lhs.sortIndex < rhs.sortIndex : lhs.id < rhs.id
        }
        var byAccount: [String: String] = [:]
        for account in accounts {
            byAccount[account.id] = account.profileID
        }
        accountProfile = byAccount
        var byManual: [String: String] = [:]
        for parcel in manual {
            if let profile = parcel.profileID {
                byManual[parcel.id] = profile
            }
        }
        manualProfile = byManual
        var shared: [String: SharedOrigin] = [:]
        for parcel in manual {
            if let origin = parcel.sharedFrom {
                shared[parcel.id] = origin
            }
        }
        sharedOrigins = shared
        var byPhone: [String: String] = [:]
        for profile in profiles where byPhone[profile.phone] == nil {
            byPhone[profile.phone] = profile.id
        }
        profileByPhone = byPhone
    }

    /// Skąd przyszła paczka dodana z udostępnienia; `nil` dla pozostałych oraz dla paczek, które użytkownik
    /// ma też na własnym koncie przewoźnika.
    public func sharedOrigin(for tracked: TrackedParcel) -> SharedOrigin? {
        guard tracked.accountIDs.isEmpty else { return nil }
        return sharedOrigins[tracked.id]
    }

    /// Numery paczki w kolejności ustawionej przez użytkownika.
    public func profiles(for tracked: TrackedParcel) -> [PhoneProfile] {
        var ids = Set<String>()
        for account in tracked.accountIDs {
            if let profile = accountProfile[account] {
                ids.insert(profile)
            }
        }
        if let profile = manualProfile[tracked.id] {
            ids.insert(profile)
        }
        // Telefon odbiorcy wskazuje numer użytkownika tylko dla paczek, które do niego jadą.
        if !tracked.parcel.isOutgoing, let phone = tracked.parcel.recipientPhone.map(PhoneNumber.normalize),
           let profile = profileByPhone[phone] {
            ids.insert(profile)
        }
        guard !ids.isEmpty else { return [] }
        return sortedProfiles.filter { ids.contains($0.id) }
    }
}
