import Foundation

extension JSONValue {
    /// Wyłącznie pola adresata ze szczegółów przesyłki. Numer telefonu nie identyfikuje osoby.
    func recipientName(_ paths: String...) -> String? {
        for path in paths {
            let person = at(path)
            if let name = person.namePart ?? person["name"].namePart ?? person["fullName"].namePart {
                return name
            }
            if let name = person.recipientNameParts { return name }
        }
        return nil
    }

    /// W adresie dostawy pole „name” może nazywać punkt odbioru, dlatego czytamy tylko imię i nazwisko.
    var recipientNameParts: String? {
        let first = self["firstName"].namePart ?? self["first_name"].namePart
        let last = self["lastName"].namePart ?? self["last_name"].namePart
        return [first, last].compactMap { $0 }.joined(separator: " ").nilIfBlank
    }

    private var namePart: String? {
        guard case .string(let value) = self, value.contains(where: \.isLetter),
              !value.contains("@"), !value.contains("://") else { return nil }
        let name = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !["null", "undefined", "n/a"].contains(name.lowercased()) else { return nil }
        return name
    }
}
