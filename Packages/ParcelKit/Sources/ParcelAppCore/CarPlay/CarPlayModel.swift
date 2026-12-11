import Foundation
import ParcelKit

/// Wiersz listy na ekranie samochodu: dwie krótkie linie, bez kodów.
public struct CarPlayRow: Hashable, Sendable, Identifiable {
    public var id: String
    public var carrier: Carrier
    public var title: String
    /// „InPost · WAW123M · do jutra 18:00”.
    public var detail: String
    public var status: ParcelStatus
    public var isUrgent: Bool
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

    /// Na ekranie samochodu jest to samo co na liście „Aktywne” w telefonie i w tych samych sekcjach: najpierw
    /// paczki, po które można podjechać (pilne na górze), potem wymagające uwagi, w doręczeniu, w drodze i reszta.
    /// Ekran auta mieści mało wierszy i sekcji (limity podaje system): nadmiarowe wiersze odpadają od końca, czyli
    /// od najmniej pilnych, a nadmiarowe sekcje łączą się w jedną — nic, co się mieści, nie znika bez śladu.
    public static func content(sections: [ParcelSection], hasNumbers: Bool, maxRows: Int = 24,
                               maxSections: Int = 8) -> CarPlayContent {
        var remaining = max(0, maxRows)
        var result: [CarPlaySection] = []
        for section in sections where remaining > 0 {
            let ordered = section.rows.filter(\.isUrgent) + section.rows.filter { !$0.isUrgent }
            let rows = ordered.prefix(remaining).map(row)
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

    /// Ekran samochodu bez subskrypcji: sama informacja, bez paczek i bez odsyłania kierowcy do telefonu.
    public static var locked: CarPlayContent {
        CarPlayContent(title: L("Paczki"), sections: [], emptyTitle: ProPaywall.name,
                       emptySubtitle: L("Aplikacja na ekranie samochodu jest częścią subskrypcji Pro."))
    }

    static func row(_ row: ParcelRowModel) -> CarPlayRow {
        var parts = [row.carrier.displayName]
        if row.status == .readyForPickup, let point = row.pickupPointName?.nilIfBlank {
            parts.append(point)
        } else {
            parts.append(row.statusText)
        }
        if let time = row.timeText?.nilIfBlank, !parts.contains(time) {
            parts.append(time)
        }
        return CarPlayRow(id: row.id, carrier: row.carrier, title: row.title, detail: parts.joined(separator: " · "),
                          status: row.status, isUrgent: row.isUrgent)
    }

    /// Karta paczki. Kod odbioru pojawia się tylko, gdy użytkownik na to pozwolił i aplikacja nie jest zablokowana.
    public static func detail(_ model: ParcelDetailModel, showsCodes: Bool, isLocked: Bool) -> CarPlayDetail {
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
        fact("carrier", L("Przewoźnik"), model.carrier.displayName)
        fact("sender", model.direction == .outgoing ? L("Odbiorca") : L("Nadawca"),
             model.facts.first { $0.id == (model.direction == .outgoing ? "recipient" : "sender") }?.value)
        fact("number", L("Numer przesyłki"), model.facts.first { $0.id == "number" }.map { shortNumber($0.value) })

        let location = model.pickupPoint?.location.flatMap { $0.isValid ? $0 : nil }
        let name = model.pickupPoint?.name?.nilIfBlank ?? model.carrier.displayName
        return CarPlayDetail(
            id: model.id,
            title: model.title,
            facts: facts,
            destinationName: location == nil ? nil : name,
            destination: location,
            // Otwieranie wymaga odblokowanej aplikacji — tak jak w telefonie.
            canOpenRemotely: model.canOpenRemotely && !isLocked,
            openConfirmation: L("Otworzyć skrytkę w \(name)? Zrób to dopiero, gdy stoisz przy automacie."),
            openConfirmationShort: L("Otworzyć skrytkę w automacie \(name)?"))
    }

    /// Długie numery skracamy do końcówki — na ekranie auta i tak nikt ich nie przepisuje.
    static func shortNumber(_ number: String) -> String {
        number.count > 12 ? "…" + number.suffix(8) : number
    }
}

extension AppStore {
    /// Lista paczek dla CarPlay: wszystkie aktywne paczki odbierane, w sekcjach według statusu — niezależnie od
    /// filtrów, sortowania i grupowania ustawionych na liście w telefonie.
    public func carPlayContent(maxRows: Int = 24, maxSections: Int = 8) -> CarPlayContent {
        guard pro.allows(.carPlay) else { return CarPlayModel.locked }
        var input = listInput()
        input.searchText = ""
        var prefs = ListPreferences()
        prefs.grouping = .status
        prefs.scope = .active
        prefs.direction = .incoming
        input.prefs = prefs
        return CarPlayModel.content(sections: ListOrganizer.organize(input).sections, hasNumbers: !profiles.isEmpty,
                                    maxRows: maxRows, maxSections: maxSections)
    }

    public func carPlayDetail(for id: String, isLocked: Bool) -> CarPlayDetail? {
        guard pro.allows(.carPlay), let model = detail(for: id) else { return nil }
        return CarPlayModel.detail(model, showsCodes: device.carPlayShowsCodes, isLocked: isLocked)
    }
}
