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
    /// Nazwa i położenie punktu odbioru — do „Prowadź do punktu”.
    public var destinationName: String?
    public var destination: GeoPoint?
    /// Skrytkę da się otworzyć poleceniem z aplikacji (te same warunki co w telefonie: 100 m od automatu).
    public var canOpenRemotely: Bool
    /// Pytanie w oknie potwierdzenia otwarcia — z nazwą automatu.
    public var openConfirmation: String

    public var canNavigate: Bool { destination != nil }
}

/// Układa dane aplikacji pod szablony CarPlay. Czysta logika — warstwa CarPlay tylko tworzy z tego szablony.
public enum CarPlayModel {
    /// CarPlay pokazuje na karcie informacji najwyżej tyle wierszy.
    public static let maxFacts = 8

    public static var navigateTitle: String { L("Prowadź do punktu") }
    public static var openTitle: String { L("Otwórz skrytkę") }
    public static var refreshTitle: String { L("Odśwież") }

    /// Sekcje: najpierw to, po co warto podjechać, potem reszta. Paczki nadane przez użytkownika na końcu.
    public static func content(incoming: [ParcelRowModel], outgoing: [ParcelRowModel], hasNumbers: Bool,
                               maxSections: Int = 4, maxRows: Int = 24) -> CarPlayContent {
        var sections: [CarPlaySection] = []
        func add(_ id: String, _ title: String, _ rows: [ParcelRowModel]) {
            guard !rows.isEmpty else { return }
            sections.append(CarPlaySection(id: id, title: title, rows: rows.map(row)))
        }
        add("pickup", L("Do odbioru"), incoming.filter { $0.status == .readyForPickup })
        add("delivery", L("W doręczeniu"), incoming.filter { $0.status == .outForDelivery })
        add("transit", L("W drodze"), incoming.filter { $0.status != .readyForPickup && $0.status != .outForDelivery })
        add("sent", L("Wysłane"), outgoing)

        // Limity ekranu samochodu: najpierw liczba sekcji, potem łączna liczba wierszy (od góry).
        sections = Array(sections.prefix(max(1, maxSections)))
        var left = max(0, maxRows)
        sections = sections.compactMap { section in
            guard left > 0 else { return nil }
            var copy = section
            copy.rows = Array(section.rows.prefix(left))
            left -= copy.rows.count
            return copy
        }
        return CarPlayContent(
            title: L("Paczki"),
            sections: sections,
            emptyTitle: hasNumbers ? L("Nic nie jest w drodze") : L("Brak paczek"),
            emptySubtitle: hasNumbers ? L("Nowe paczki pojawią się tu same.") : L("Dodaj numer i przewoźników w aplikacji na iPhonie."))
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
                fact("code", model.codeLabel, L("Odblokuj aplikację na iPhonie"))
            } else if showsCodes {
                fact("code", model.codeLabel, code)
            } else {
                fact("code", model.codeLabel, L("Ukryty — pokaż w ustawieniach aplikacji"))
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
            openConfirmation: L("Otworzyć skrytkę w \(name)? Zrób to dopiero, gdy stoisz przy automacie."))
    }

    /// Długie numery skracamy do końcówki — na ekranie auta i tak nikt ich nie przepisuje.
    static func shortNumber(_ number: String) -> String {
        number.count > 12 ? "…" + number.suffix(8) : number
    }
}

extension AppStore {
    /// Lista paczek dla CarPlay: wszystkie aktywne, niezależnie od filtrów ustawionych na liście w telefonie.
    public func carPlayContent(maxSections: Int = 4, maxRows: Int = 24) -> CarPlayContent {
        var input = listInput()
        input.searchText = ""
        input.prefs = ListPreferences()
        let incoming = ListOrganizer.organize(input).rows
        input.prefs.direction = .outgoing
        let outgoing = ListOrganizer.organize(input).rows
        return CarPlayModel.content(incoming: incoming, outgoing: outgoing, hasNumbers: !profiles.isEmpty,
                                    maxSections: maxSections, maxRows: maxRows)
    }

    public func carPlayDetail(for id: String, isLocked: Bool) -> CarPlayDetail? {
        guard let model = detail(for: id) else { return nil }
        return CarPlayModel.detail(model, showsCodes: device.carPlayShowsCodes, isLocked: isLocked)
    }
}
