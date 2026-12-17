import Foundation
import ParcelKit

/// Wiersz listy na ekranie samochodu: dwie krótkie linie, bez kodów.
public struct CarPlayRow: Hashable, Sendable, Identifiable {
    public var id: String
    public var carrier: Carrier
    public var title: String
    /// Paczka do odbioru: „Prywatny · WAW123M · Polna 5 · do jutra, 18:00”; pozostałe: „Prywatny · InPost · W drodze”.
    public var detail: String
    public var status: ParcelStatus
    public var isUrgent: Bool
    public var isProblemResolved: Bool = false
    /// Czyja to paczka: nazwa numeru (albo numerów), do którego należy, lub osoba, która ją udostępniła.
    /// Puste, gdy użytkownik ma jeden numer — wtedy nie ma czego rozróżniać.
    public var owner: String?
}

public struct CarPlaySection: Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var rows: [CarPlayRow]
}

/// Lista paczek dla CarPlay.
public struct CarPlayContent: Equatable, Sendable {
    public var title: String
    public var sections: [CarPlaySection]
    /// Teksty pustego ekranu (brak paczek albo brak konfiguracji).
    public var emptyTitle: String
    public var emptySubtitle: String

    public var rowCount: Int { sections.reduce(0) { $0 + $1.rows.count } }
}

public struct CarPlayFact: Hashable, Sendable, Identifiable {
    public var id: String
    public var label: String
    public var value: String
}

/// Karta paczki na ekranie samochodu.
public struct CarPlayDetail: Equatable, Sendable {
    public var id: String
    public var title: String
    public var facts: [CarPlayFact]
    /// Punkt odbioru — do „Prowadź do punktu”.
    public var destinationName: String?
    public var destination: GeoPoint?
    /// Skrytkę da się otworzyć poleceniem z aplikacji (te same warunki co w telefonie: 100 m od automatu).
    public var canOpenRemotely: Bool
    /// Pytanie w oknie potwierdzenia otwarcia — z nazwą automatu.
    public var openConfirmation: String
    /// Krótsza wersja pytania: ekran samochodu sam wybiera najdłuższą, która się mieści.
    public var openConfirmationShort: String

    public var canNavigate: Bool { destination != nil }

    /// Cel dla aplikacji do nawigacji.
    public var pickupDestination: PickupDestination? {
        destination.map { PickupDestination(location: $0, name: destinationName) }
    }
}

/// Układa dane aplikacji pod szablony CarPlay. Czysta logika — warstwa CarPlay tylko tworzy z tego szablony.
public enum CarPlayModel {
    /// CarPlay pokazuje na karcie informacji najwyżej tyle wierszy.
    public static let maxFacts = 8

    public static var navigateTitle: String { L("Prowadź do punktu") }
    public static var openTitle: String { L("Otwórz skrytkę") }
    public static var refreshTitle: String { L("Odśwież") }

    /// Na ekranie samochodu są paczki z listy „Aktywne” poza ręcznie oznaczonymi jako odebrane. Najpierw
    /// paczki, po które można podjechać (pilne na górze), potem wymagające uwagi, w doręczeniu, w drodze i reszta.
    /// Ekran auta mieści mało wierszy i sekcji (limity podaje system): nadmiarowe wiersze odpadają od końca, czyli
    /// od najmniej pilnych, a nadmiarowe sekcje łączą się w jedną — nic, co się mieści, nie znika bez śladu.
    /// `showsNumbers` dopisuje do wiersza nazwę numeru, do którego należy paczka (przy więcej niż jednym numerze).
    /// `iconCarriers` to przewoźnicy, których logo stoi przy wierszu: ich nazwa ustępuje miejsca adresowi punktu.
    public static func content(sections: [ParcelSection], hasNumbers: Bool, showsNumbers: Bool = false,
                               iconCarriers: Set<Carrier> = [], maxRows: Int = 24, maxSections: Int = 8) -> CarPlayContent {
        let showsCity = pickupCities(sections.flatMap(\.rows)).count > 1
        var remaining = max(0, maxRows)
        var result: [CarPlaySection] = []
        for section in sections where remaining > 0 {
            let visible = section.rows.filter { !$0.isPickupPending }
            let ordered = visible.filter(\.isUrgent) + visible.filter { !$0.isUrgent }
            let rows = ordered.prefix(remaining).map {
                row($0, showsNumbers: showsNumbers, hasCarrierIcon: iconCarriers.contains($0.carrier), showsCity: showsCity)
            }
            guard !rows.isEmpty else { continue }
            remaining -= rows.count
            result.append(CarPlaySection(id: section.id, title: section.title, rows: rows))
        }
        let limit = max(1, maxSections)
        if result.count > limit {
            let rest = result[(limit - 1)...].flatMap(\.rows)
            // Jedyna sekcja nie potrzebuje nagłówka: status każdej paczki jest w jej wierszu.
            result = Array(result.prefix(limit - 1))
                + [CarPlaySection(id: restSectionID, title: limit == 1 ? "" : L("Pozostałe"), rows: rest)]
        }
        return CarPlayContent(
            title: L("Paczki"),
            sections: result,
            // Teksty opisują stan; ekran samochodu nie może odsyłać kierowcy do telefonu.
            emptyTitle: hasNumbers ? L("Brak paczek w drodze") : L("Brak paczek"),
            emptySubtitle: hasNumbers ? L("Nowe przesyłki pojawią się tu same.") : L("Brak kont przewoźników"))
    }

    /// Sekcja zbiorcza, gdy ekran samochodu mieści mniej sekcji, niż jest grup paczek.
    public static let restSectionID = "rest"

    /// Druga linia wiersza. Ekran samochodu ucina jej koniec, więc kolejność jest od najważniejszego: czyja to
    /// paczka, dokąd po nią jechać (punkt i adres), na końcu termin, który i tak widać po kolejności na liście.
    static func row(_ row: ParcelRowModel, showsNumbers: Bool = false, hasCarrierIcon: Bool = false,
                    showsCity: Bool = false) -> CarPlayRow {
        let ownerName = owner(row.tags, showsNumbers: showsNumbers)
        let isWaiting = row.status == .readyForPickup
        let point = isWaiting ? row.pickupPointName?.nilIfBlank : nil
        let address = isWaiting ? pickupAddress(row, showsCity: showsCity) : nil
        var parts: [String] = []
        if let count = row.compartmentCount {
            parts.append(Phrases.multiCompartment(count))
        }
        if let ownerName {
            parts.append(ownerName)
        }
        // Na dwie nazwy i adres linia jest za krótka. Przewoźnika pokazuje już logo przy wierszu, więc jego nazwa
        // oddaje miejsce adresowi; bez logo (wyłączone znaki marek) zostaje, bo inaczej nie byłoby go widać wcale.
        if address == nil || !hasCarrierIcon {
            parts.append(row.carrier.displayName)
        }
        if let point {
            parts.append(point)
        }
        if let address {
            parts.append(address)
        }
        if point == nil, address == nil {
            parts.append(row.statusText)
        }
        // Termin odbioru w krótkiej formie: „Odbierz” mówi już nagłówek sekcji.
        if let time = (row.shortTimeText ?? row.timeText)?.nilIfBlank, !parts.contains(time) {
            parts.append(time)
        }
        return CarPlayRow(id: row.id, carrier: row.carrier, title: row.title, detail: parts.joined(separator: " · "),
                          status: row.status, isUrgent: row.isUrgent, isProblemResolved: row.isProblemResolved, owner: ownerName)
    }

    /// Adres punktu w wierszu listy: sama ulica z numerem, bo punkty jednej osoby są zwykle w jednym mieście.
    /// Miasto dochodzi dopiero, gdy paczki czekają w różnych miastach (`showsCity`). Kodu pocztowego na ekranie
    /// samochodu nie ma: pełny adres jest na karcie paczki.
    static func pickupAddress(_ row: ParcelRowModel, showsCity: Bool) -> String? {
        var parts: [String] = []
        // Część punktów (sklepy, kioski) ma ulicę już w nazwie: nie powtarzamy jej.
        if let street = row.pickupStreet?.nilIfBlank,
           row.pickupPointName?.localizedCaseInsensitiveContains(street) != true {
            parts.append(street)
        }
        if showsCity, let city = row.pickupCity?.nilIfBlank {
            parts.append(city)
        }
        return parts.joined(separator: ", ").nilIfBlank
    }

    /// Miasta, w których czekają paczki do odbioru.
    static func pickupCities(_ rows: [ParcelRowModel]) -> Set<String> {
        Set(rows.filter { $0.status == .readyForPickup }.compactMap { $0.pickupCity?.nilIfBlank }.map(StatusNormalizer.fold))
    }

    /// Nazwy numerów, do których należy paczka. Paczkę udostępnioną przez kogoś opisujemy zawsze — to nie jest
    /// żaden z numerów użytkownika.
    static func owner(_ tags: [ProfileTag], showsNumbers: Bool) -> String? {
        guard showsNumbers || tags.contains(where: \.isShared) else { return nil }
        return tags.compactMap { $0.name.nilIfBlank }.joined(separator: ", ").nilIfBlank
    }

    /// Karta paczki. Kod odbioru pojawia się tylko, gdy użytkownik na to pozwolił i aplikacja nie jest zablokowana.
    public static func detail(_ model: ParcelDetailModel, showsCodes: Bool, isLocked: Bool,
                              showsNumbers: Bool = false) -> CarPlayDetail {
        var facts: [CarPlayFact] = []
        func fact(_ id: String, _ label: String, _ value: String?) {
            guard let value = value?.nilIfBlank, facts.count < maxFacts else { return }
            facts.append(CarPlayFact(id: id, label: label, value: value))
        }
        fact("status", L("Status"), model.statusText)
        if model.status == .readyForPickup {
            fact("deadline", L("Odbierz do"), model.deadlineText)
        } else {
            fact("eta", model.summaryCaption ?? L("Termin"), model.summaryValue)
        }
        if let count = model.compartmentCount {
            fact("multi", L("Multiskrytka"), Phrases.parcels(count))
        }
        fact("point", L("Punkt odbioru"), model.pickupPoint?.name)
        fact("address", L("Adres"), model.pickupPoint?.addressLine)
        if let code = model.pickupCode?.nilIfBlank {
            if isLocked {
                fact("code", model.codeLabel, L("Aplikacja jest zablokowana"))
            } else if showsCodes {
                fact("code", model.codeLabel, code)
            } else {
                fact("code", model.codeLabel, L("Ukryty"))
            }
        }
        // Przed przewoźnikiem i nadawcą: gdy wierszy jest za dużo, odpada koniec listy, a nie to, czyja to paczka.
        fact("owner", model.tags.contains(where: \.isShared) ? L("Udostępniona przez") : L("Numer telefonu"),
             owner(model.tags, showsNumbers: showsNumbers))
        fact("carrier", L("Przewoźnik"), model.carrier.displayName)
        fact("sender", model.direction == .outgoing ? L("Odbiorca") : L("Nadawca"),
             model.facts.first { $0.id == (model.direction == .outgoing ? "recipient" : "sender") }?.value)
        fact("number", L("Numer przesyłki"), model.facts.first { $0.id == "number" }.map { shortNumber($0.value) })

        let location = model.pickupPoint?.location.flatMap { $0.isValid ? $0 : nil }
        let name = model.pickupPoint?.name?.nilIfBlank ?? model.carrier.displayName
        let prefix = model.compartmentCount.map { Phrases.multiCompartment($0) + ". " } ?? ""
        return CarPlayDetail(
            id: model.id,
            title: model.title,
            facts: facts,
            destinationName: location == nil ? nil : name,
            destination: location,
            // Otwieranie wymaga odblokowanej aplikacji — tak jak w telefonie.
            canOpenRemotely: model.canOpenRemotely && !isLocked,
            openConfirmation: prefix + L("Otworzyć skrytkę w \(name)? Zrób to dopiero, gdy stoisz przy automacie."),
            openConfirmationShort: prefix + L("Otworzyć skrytkę w automacie \(name)?"))
    }

    /// Długie numery skracamy do końcówki — na ekranie auta i tak nikt ich nie przepisuje.
    static func shortNumber(_ number: String) -> String {
        number.count > 12 ? "…" + number.suffix(8) : number
    }
}

extension AppStore {
    /// Lista paczek dla CarPlay: wszystkie aktywne paczki odbierane, w sekcjach według statusu — niezależnie od
    /// filtrów, sortowania i grupowania ustawionych na liście w telefonie.
    public func carPlayContent(iconCarriers: Set<Carrier> = [], maxRows: Int = 24, maxSections: Int = 8) -> CarPlayContent {
        var input = listInput()
        input.searchText = ""
        var prefs = ListPreferences()
        prefs.grouping = .status
        prefs.scope = .active
        prefs.direction = .incoming
        input.prefs = prefs
        return CarPlayModel.content(sections: ListOrganizer.organize(input).sections, hasNumbers: !profiles.isEmpty,
                                    showsNumbers: carPlayShowsNumbers, iconCarriers: iconCarriers,
                                    maxRows: maxRows, maxSections: maxSections)
    }

    /// Przy jednym numerze jego nazwa na każdym wierszu tylko zabierałaby miejsce.
    var carPlayShowsNumbers: Bool {
        profiles.count > 1
    }

    public func carPlayDetail(for id: String, isLocked: Bool) -> CarPlayDetail? {
        guard let model = detail(for: id), !model.isPickupPending else { return nil }
        return CarPlayModel.detail(model, showsCodes: device.carPlayShowsCodes, isLocked: isLocked,
                                   showsNumbers: carPlayShowsNumbers)
    }
}
