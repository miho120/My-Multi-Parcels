import Foundation
import ParcelKit

/// Dane, które aplikacja zostawia widżetowi: tylko paczki z listy aktywnych, bez kodów odbioru i loginów.
///
/// Widżet sam układa z nich listę dla każdej chwili osi czasu — dzięki temu „jutro” zmienia się w „dziś”,
/// a doręczone paczki znikają także wtedy, gdy aplikacja nie była otwierana.
public struct WidgetData: Codable, Equatable, Sendable {
    public var parcels: [TrackedParcel]
    public var overrides: [ParcelOverride]
    public var profiles: [PhoneProfile]
    public var accounts: [CarrierAccount]
    public var manual: [ManualParcel]
    public var settings: AppSettings
    /// Kod języka, w którym działa aplikacja — widżet pokazuje teksty w tym samym (`nil` w plikach starszych wersji).
    public var language: String?

    /// Nazwa pliku we wspólnym katalogu aplikacji i widżetu.
    public static let fileName = "widget.json"
    /// Widżet pokazuje kilka paczek; limit pilnuje rozmiaru pliku przy bardzo długich listach.
    public static let parcelLimit = 60

    public init(parcels: [TrackedParcel] = [], overrides: [ParcelOverride] = [], profiles: [PhoneProfile] = [],
                accounts: [CarrierAccount] = [], manual: [ManualParcel] = [], settings: AppSettings = AppSettings(),
                language: String? = nil) {
        self.parcels = parcels
        self.overrides = overrides
        self.profiles = profiles
        self.accounts = accounts
        self.manual = manual
        self.settings = settings
        self.language = language
    }

    /// Chwile, w których zakończone paczki przestają być pokazywane wśród aktywnych (wg ustawienia czasu).
    func deliveredExpiryDates() -> [Date] {
        let keep = settings.keepDeliveredMinutes
        guard keep > 0 else { return [] }
        return parcels.compactMap { $0.finishedAt?.addingTimeInterval(Double(keep) * 60) }
    }

    /// Język dla widżetu: ten z aplikacji, a bez niego najlepiej pasujący do języków systemu.
    public static func language(of data: WidgetData?, preferred: [String]) -> AppLanguage {
        LanguageChoice.resolve(stored: data?.language, preferred: preferred)
    }

    /// Wybiera z danych aplikacji to, co widać na liście „Aktywne” przy domyślnym sortowaniu.
    public static func make(from input: ListInput) -> WidgetData {
        var source = input
        source.prefs = ListPreferences()
        source.searchText = ""
        source.parcels.removeAll(where: \.isPickupPending)
        let visible = ListOrganizer.organize(source).rows.prefix(parcelLimit).map(\.id)
        var order: [String: Int] = [:]
        for (offset, id) in visible.enumerated() where order[id] == nil {
            order[id] = offset
        }

        let parcels = input.parcels
            .filter { order[$0.id] != nil }
            .sorted { (order[$0.id] ?? 0) < (order[$1.id] ?? 0) }
            .map(stripped)
        let usedAccounts = Set(parcels.flatMap(\.accountIDs))
        let accounts = input.accounts
            .filter { usedAccounts.contains($0.id) }
            .sorted { $0.id < $1.id }
            .map { account in
                // Login (numer albo e-mail) nie jest widżetowi potrzebny; data utworzenia też nie.
                CarrierAccount(id: account.id, carrier: account.carrier, profileID: account.profileID, login: "",
                               createdAt: Date(timeIntervalSince1970: 0))
            }
        let overrides = visible.compactMap { input.overrides[$0] }.filter { !$0.isDefault }
        let manual = input.manual.filter { order[$0.id] != nil }.sorted { $0.id < $1.id }
        let profiles = input.profiles.sorted { lhs, rhs in
            lhs.sortIndex != rhs.sortIndex ? lhs.sortIndex < rhs.sortIndex : lhs.id < rhs.id
        }
        // Tylko ustawienia, od których zależy lista — zmiana motywu nie powinna przeładowywać widżetu.
        var settings = AppSettings()
        settings.keepDeliveredMinutes = input.settings.keepDeliveredMinutes
        settings.hideDeadLabels = input.settings.hideDeadLabels
        settings.showEstimates = input.settings.showEstimates
        return WidgetData(parcels: parcels, overrides: overrides, profiles: profiles, accounts: accounts,
                          manual: manual, settings: settings, language: L10n.language.rawValue)
    }

    /// Kopia paczki bez danych, których widżet nie pokazuje, i bez pól zmieniających się przy każdym odświeżeniu
    /// (inaczej plik — a z nim widżet — odświeżałby się bez widocznej zmiany).
    static func stripped(_ tracked: TrackedParcel) -> TrackedParcel {
        var copy = tracked
        copy.parcel.pickupCode = nil
        copy.parcel.pickupBarcode = nil
        copy.parcel.qrCode = nil
        copy.importedPickupQR = nil
        copy.importedPocztexPickup = nil
        if !copy.parcel.isOutgoing { copy.parcel.recipient = nil }
        copy.parcel.courierName = nil
        copy.parcel.courierPhone = nil
        copy.parcel.terminalListDigest = nil
        copy.parcel.codAmount = nil
        copy.parcel.manageURL = nil
        copy.parcel.pickupPoint?.hint = nil
        copy.parcel.pickupPoint?.location = nil
        copy.parcel.events = tracked.parcel.events.map { event in
            TrackingEvent(date: event.date, code: event.code, title: event.title, status: event.status)
        }
        // `finishedAt` w ostateczności sięga po `lastSeenAt` — zapisujemy tam gotowy wynik, żeby się nie zmieniał.
        copy.lastSeenAt = tracked.finishedAt ?? tracked.firstSeenAt
        copy.misses = [:]
        copy.changedAt = nil
        copy.seenAt = nil
        return copy
    }

    func listInput(now: Date, calendar: Calendar) -> ListInput {
        var byID: [String: ParcelOverride] = [:]
        for override in overrides {
            byID[override.id] = override
        }
        return ListInput(parcels: parcels, overrides: byID, profiles: profiles, accounts: accounts, manual: manual,
                         settings: settings, now: now, calendar: calendar)
    }
}

/// Jedna paczka w widżecie.
public struct WidgetRow: Identifiable, Hashable, Sendable {
    public var id: String
    public var carrier: Carrier
    public var title: String
    public var status: ParcelStatus
    public var statusText: String
    /// Etap 0…3 na pasku postępu.
    public var stage: Int
    public var timeText: String?
    /// Kończy się termin odbioru albo paczka ma problem.
    public var isUrgent: Bool
    public var isProblemResolved: Bool
    /// Etykieta numeru telefonu (pierwsza, gdy paczka należy do kilku).
    public var tag: ProfileTag?
    public var pickupPointName: String?

    public init(id: String, carrier: Carrier, title: String, status: ParcelStatus, statusText: String, stage: Int,
                timeText: String? = nil, isUrgent: Bool = false, isProblemResolved: Bool = false,
                tag: ProfileTag? = nil, pickupPointName: String? = nil) {
        self.id = id
        self.carrier = carrier
        self.title = title
        self.status = status
        self.statusText = statusText
        self.stage = stage
        self.timeText = timeText
        self.isUrgent = isUrgent
        self.isProblemResolved = isProblemResolved
        self.tag = tag
        self.pickupPointName = pickupPointName
    }

    /// Najkrótszy opis „co i kiedy”: termin, a gdy go brak — status.
    public var detailText: String {
        timeText ?? statusText
    }
}

/// Treść widżetu w wybranej chwili — policzona, widok tylko rysuje.
public struct WidgetContent: Hashable, Sendable {
    public enum State: String, Sendable, Hashable {
        /// Aplikacja nie zapisała jeszcze danych (pierwsze uruchomienie, brak wspólnego katalogu).
        case noData
        /// Brak numerów i paczek — trzeba skonfigurować aplikację.
        case setUp
        /// Dane są, ale nic nie jest w drodze.
        case empty
        case parcels
    }

    public var date: Date
    public var state: State
    public var rows: [WidgetRow]
    public var toPickupCount: Int
    public var onTheWayCount: Int

    public init(date: Date, state: State, rows: [WidgetRow] = [], toPickupCount: Int = 0, onTheWayCount: Int = 0) {
        self.date = date
        self.state = state
        self.rows = rows
        self.toPickupCount = toPickupCount
        self.onTheWayCount = onTheWayCount
    }

    /// Układa listę tak samo jak ekran „Paczki” z domyślnymi ustawieniami listy.
    public static func make(data: WidgetData?, now: Date, calendar: Calendar = .current) -> WidgetContent {
        guard let data else {
            return WidgetContent(date: now, state: .noData)
        }
        let snapshot = ListOrganizer.organize(data.listInput(now: now, calendar: calendar))
        let rows = snapshot.rows.filter { !$0.isPickupPending }.map { row in
            WidgetRow(id: row.id, carrier: row.carrier, title: row.title, status: row.status, statusText: row.statusText,
                      stage: row.stage, timeText: row.timeText, isUrgent: row.isUrgent,
                      isProblemResolved: row.isProblemResolved, tag: row.tags.first,
                      pickupPointName: row.pickupPointName)
        }
        let state: State
        if !rows.isEmpty {
            state = .parcels
        } else if data.profiles.isEmpty {
            state = .setUp
        } else {
            state = .empty
        }
        return WidgetContent(date: now, state: state, rows: rows,
                             toPickupCount: snapshot.scopeCounts[.toPickup] ?? 0,
                             onTheWayCount: snapshot.scopeCounts[.onTheWay] ?? 0)
    }

    /// Oś czasu: treść teraz, o każdej pełnej godzinie i w chwili, gdy doręczona paczka ma zejść z listy aktywnych
    /// (ustawienie może być krótsze niż godzina) — bez wpisów, które niczego nie zmieniają.
    public static func timeline(data: WidgetData?, from now: Date, hours: Int = 24, calendar: Calendar = .current) -> [WidgetContent] {
        var entries = [make(data: data, now: now, calendar: calendar)]
        guard let data, hours > 0 else { return entries }
        let startOfHour = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        var dates = (1...hours).compactMap { calendar.date(byAdding: .hour, value: $0, to: startOfHour) }
        if let end = dates.last {
            dates += data.deliveredExpiryDates().filter { $0 > now && $0 < end }
        }
        for date in Set(dates).sorted() {
            let entry = make(data: data, now: date, calendar: calendar)
            if let last = entries.last, entry.isSameContent(as: last) { continue }
            entries.append(entry)
        }
        return entries
    }

    /// Kiedy widżet ma poprosić o nową oś czasu (po ostatniej policzonej godzinie).
    public static func reloadDate(from now: Date, hours: Int = 24, calendar: Calendar = .current) -> Date {
        let startOfHour = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        return calendar.date(byAdding: .hour, value: max(hours, 1), to: startOfHour) ?? now.addingTimeInterval(3600)
    }

    /// Przykładowa treść: podgląd w galerii widżetów, zanim aplikacja zapisze własne dane.
    public static func sample(now: Date) -> WidgetContent {
        let home = ProfileTag(id: "sample-home", name: L("Prywatny"), colorHex: "#0A84FF")
        let work = ProfileTag(id: "sample-work", name: L("Firma"), colorHex: "#FF9F0A")
        let rows = [
            WidgetRow(id: "sample:1", carrier: .inpost, title: L("Buty zimowe"), status: .readyForPickup,
                      statusText: L("Gotowa do odbioru"), stage: 2, timeText: L("Odbierz do jutra, 18:00"), tag: home),
            WidgetRow(id: "sample:2", carrier: .dpd, title: L("Książki"), status: .outForDelivery,
                      statusText: L("W doręczeniu"), stage: 2, timeText: L("Dziś 12:00–15:00"), tag: work),
            WidgetRow(id: "sample:3", carrier: .dhl, title: L("Monitor"), status: .inTransit,
                      statusText: L("W drodze"), stage: 1, timeText: L("Jutro"), tag: work),
            WidgetRow(id: "sample:4", carrier: .orlen, title: L("Kawa"), status: .inTransit,
                      statusText: L("W drodze"), stage: 1, timeText: L("Szac. pojutrze"), tag: home),
        ]
        return WidgetContent(date: now, state: .parcels, rows: rows, toPickupCount: 1, onTheWayCount: 3)
    }

    func isSameContent(as other: WidgetContent) -> Bool {
        var copy = other
        copy.date = date
        return copy == self
    }

    public var isEmpty: Bool { rows.isEmpty }

    /// Paczka, która pierwsza wymaga uwagi.
    public var first: WidgetRow? { rows.first }

    /// Liczba pokazywana na małych widżetach: paczki do odbioru, a gdy ich nie ma — paczki w drodze.
    public var primaryCount: Int {
        toPickupCount > 0 ? toPickupCount : onTheWayCount
    }

    /// Symbol towarzyszący `primaryCount`.
    public var primarySymbol: String {
        toPickupCount > 0 ? ParcelStatus.readyForPickup.symbol : ParcelStatus.inTransit.symbol
    }

    /// Jednozdaniowe podsumowanie, np. „2 do odbioru · 3 w drodze”.
    public var summary: String {
        switch state {
        case .noData: return L("Otwórz aplikację")
        case .setUp: return L("Dodaj numer telefonu")
        case .empty: return L("Brak paczek w drodze")
        case .parcels:
            var parts: [String] = []
            if toPickupCount > 0 { parts.append(L("\(toPickupCount) do odbioru")) }
            if onTheWayCount > 0 { parts.append(L("\(onTheWayCount) w drodze")) }
            if parts.isEmpty {
                // Zostały tylko niedawno doręczone.
                parts.append(Phrases.parcels(rows.count))
            }
            return parts.joined(separator: " · ")
        }
    }

    /// Podpowiedź pod komunikatem pustego widżetu.
    public var emptyHint: String {
        switch state {
        case .noData: return L("Paczki pojawią się po pierwszym odświeżeniu.")
        case .setUp: return L("Dodaj numer i zaloguj się do przewoźnika.")
        case .empty: return L("Nowe przesyłki pojawią się tu same.")
        case .parcels: return ""
        }
    }
}

/// Adresy, którymi widżet otwiera aplikację.
public enum WidgetLink {
    public static let scheme = "mymultiparcels"

    /// Otwiera listę paczek.
    public static var list: URL {
        URL(string: "\(scheme)://parcels")!
    }

    /// Otwiera szczegóły paczki.
    public static func parcel(_ id: String) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "parcel"
        components.queryItems = [URLQueryItem(name: "id", value: id)]
        return components.url ?? list
    }

    public enum Target: Equatable, Sendable {
        case list
        case parcel(String)
    }

    public static func target(of url: URL) -> Target? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        guard url.host == "parcel" else { return .list }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        guard let id = components?.queryItems?.first(where: { $0.name == "id" })?.value, !id.isEmpty else { return .list }
        return .parcel(id)
    }
}
