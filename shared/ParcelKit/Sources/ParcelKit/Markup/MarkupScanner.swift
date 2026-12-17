import Foundation

/// Pojedynczy element strumienia znaczników HTML/XML.
enum MarkupToken: Equatable, Sendable {
    /// Znacznik otwierający; nazwy znacznika i atrybutów małymi literami, razem z prefiksem przestrzeni nazw.
    case open(name: String, attributes: [String: String], selfClosing: Bool)
    case close(name: String)
    /// Tekst z już zdekodowanymi encjami.
    case text(String)
}

/// Mały, ręcznie pisany skaner znaczników — wspólny dla strony śledzenia DPD (HTML) i odpowiedzi SOAP Poczty Polskiej.
///
/// Celowo bez wyrażeń regularnych i bez `XMLParser`: ten drugi zachowuje się inaczej na Linuksie,
/// a prawdziwy HTML i tak nie jest poprawnym XML-em (niedomknięte `<br>`, atrybuty bez cudzysłowów).
/// Skaner niczego nie waliduje — wyciąga znaczniki i tekst, a resztę pomija.
enum MarkupScanner {
    /// Dzieli źródło na znaczniki i tekst. Zawartość elementów z `rawTextElements` (np. `script`, `style`) jest pomijana.
    static func tokens(_ source: String, rawTextElements: Set<String> = []) -> [MarkupToken] {
        var reader = Reader(scalars: Array(source.unicodeScalars))
        let count = reader.scalars.count
        var tokens: [MarkupToken] = []
        var textStart = 0

        func flushText(upTo end: Int) {
            guard end > textStart else { return }
            tokens.append(.text(MarkupEntities.decode(reader.string(textStart..<end))))
        }

        while !reader.isAtEnd {
            guard reader.peek() == "<" else {
                reader.index += 1
                continue
            }
            let tagStart = reader.index
            if reader.starts(with: "<!--") {
                flushText(upTo: tagStart)
                reader.index = reader.find("-->", from: tagStart + 4).map { $0 + 3 } ?? count
                textStart = reader.index
            } else if reader.starts(with: "<![CDATA[") {
                flushText(upTo: tagStart)
                let contentStart = tagStart + 9
                let close = reader.find("]]>", from: contentStart) ?? count
                if close > contentStart {
                    tokens.append(.text(reader.string(contentStart..<close)))
                }
                reader.index = min(close + 3, count)
                textStart = reader.index
            } else if reader.starts(with: "<!") || reader.starts(with: "<?") {
                // DOCTYPE albo instrukcja przetwarzania (`<?xml … ?>`).
                flushText(upTo: tagStart)
                reader.index = reader.find(">", from: tagStart + 2).map { $0 + 1 } ?? count
                textStart = reader.index
            } else if reader.peek(1) == "/", let first = reader.peek(2), Reader.isNameStart(first) {
                flushText(upTo: tagStart)
                reader.index = tagStart + 2
                let name = reader.readName().lowercased()
                reader.index = reader.find(">", from: reader.index).map { $0 + 1 } ?? count
                tokens.append(.close(name: name))
                textStart = reader.index
            } else if let first = reader.peek(1), Reader.isNameStart(first) {
                flushText(upTo: tagStart)
                reader.index = tagStart + 1
                let name = reader.readName().lowercased()
                let (attributes, selfClosing) = reader.readAttributes()
                tokens.append(.open(name: name, attributes: attributes, selfClosing: selfClosing))
                if !selfClosing, rawTextElements.contains(name) {
                    reader.index = reader.find("</" + name, from: reader.index, caseInsensitive: true) ?? count
                }
                textStart = reader.index
            } else {
                // Samotny znak „<” — zwykły tekst.
                reader.index += 1
            }
        }
        flushText(upTo: count)
        return tokens
    }

    /// Nazwa bez prefiksu przestrzeni nazw: `ax21:czas` → `czas`.
    static func localName(_ name: String) -> String {
        guard let colon = name.firstIndex(of: ":") else { return name }
        return String(name[name.index(after: colon)...])
    }

    /// Zamienia każdy ciąg białych znaków (także twarde spacje) na jedną spację i przycina końce.
    static func collapseWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Wiersze (`tr`) tabel o podanej klasie CSS jako listy tekstów komórek `td`.
    ///
    /// Zwraca `nil`, gdy na stronie nie ma takiej tabeli. Wiersze nagłówka (`thead`, komórki `th`) są pomijane,
    /// a `tbody` nie jest wymagane — przeglądarki dopisują je same, źródło strony nie musi go zawierać.
    static func tableRows(in html: String, tableClass: String) -> [[String]]? {
        var found = false
        var depth = 0
        var inHead = false
        var row: [String]?
        var cell: String?
        var rows: [[String]] = []

        func closeCell() {
            if let text = cell {
                row?.append(collapseWhitespace(text))
            }
            cell = nil
        }
        func closeRow() {
            closeCell()
            if let finished = row, !finished.isEmpty {
                rows.append(finished)
            }
            row = nil
        }

        for token in tokens(html, rawTextElements: ["script", "style"]) {
            switch token {
            case .open(let name, let attributes, let selfClosing):
                if depth == 0 {
                    let classes = (attributes["class"] ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
                    if name == "table", !selfClosing, classes.contains(tableClass) {
                        depth = 1
                        found = true
                        inHead = false
                    }
                    continue
                }
                if name == "table" {
                    if !selfClosing { depth += 1 }
                    continue
                }
                guard depth == 1 else {
                    // Tabela zagnieżdżona w komórce — jej tekst trafia do komórki, wiersze nas nie interesują.
                    if Self.blockElements.contains(name) { cell?.append(" ") }
                    continue
                }
                switch name {
                case "thead":
                    inHead = true
                case "tbody", "tfoot":
                    inHead = false
                case "tr":
                    closeRow()
                    row = inHead ? nil : []
                case "td":
                    closeCell()
                    if row != nil { cell = "" }
                    if selfClosing { closeCell() }
                case "th":
                    closeCell()
                default:
                    if Self.blockElements.contains(name) { cell?.append(" ") }
                }
            case .close(let name):
                guard depth > 0 else { continue }
                if name == "table" {
                    depth -= 1
                    if depth == 0 { closeRow() }
                    continue
                }
                guard depth == 1 else { continue }
                switch name {
                case "thead": inHead = false
                case "tr": closeRow()
                case "td": closeCell()
                default:
                    if Self.blockElements.contains(name) { cell?.append(" ") }
                }
            case .text(let text):
                if depth > 0 { cell?.append(text) }
            }
        }
        closeRow()
        return found ? rows : nil
    }

    /// Znaczniki, które w tekście komórki rozdzielają słowa.
    private static let blockElements: Set<String> = ["br", "p", "div", "li", "ul", "ol", "tr", "td", "th"]

    private struct Reader {
        let scalars: [Unicode.Scalar]
        var index = 0

        var isAtEnd: Bool { index >= scalars.count }

        func peek(_ offset: Int = 0) -> Unicode.Scalar? {
            let position = index + offset
            return position < scalars.count ? scalars[position] : nil
        }

        func string(_ range: Range<Int>) -> String {
            var view = String.UnicodeScalarView()
            view.append(contentsOf: scalars[range])
            return String(view)
        }

        func matches(_ literal: [Unicode.Scalar], at position: Int, caseInsensitive: Bool) -> Bool {
            guard position + literal.count <= scalars.count else { return false }
            for (offset, expected) in literal.enumerated() {
                let actual = scalars[position + offset]
                if actual == expected { continue }
                if caseInsensitive, Reader.lowercased(actual) == Reader.lowercased(expected) { continue }
                return false
            }
            return true
        }

        func starts(with literal: String) -> Bool {
            matches(Array(literal.unicodeScalars), at: index, caseInsensitive: false)
        }

        func find(_ literal: String, from start: Int, caseInsensitive: Bool = false) -> Int? {
            let needle = Array(literal.unicodeScalars)
            guard !needle.isEmpty, start <= scalars.count - needle.count else { return nil }
            var position = max(start, 0)
            while position <= scalars.count - needle.count {
                if matches(needle, at: position, caseInsensitive: caseInsensitive) { return position }
                position += 1
            }
            return nil
        }

        mutating func skipWhitespace() {
            while let scalar = peek(), Reader.isWhitespace(scalar) {
                index += 1
            }
        }

        /// Nazwa znacznika: do białego znaku, `/`, `>` albo `=`.
        mutating func readName() -> String {
            let start = index
            while let scalar = peek(), !Reader.isWhitespace(scalar), scalar != "/", scalar != ">", scalar != "=" {
                index += 1
            }
            return string(start..<index)
        }

        /// Czyta atrybuty aż do końca znacznika (włącznie z `>`).
        mutating func readAttributes() -> (attributes: [String: String], selfClosing: Bool) {
            var attributes: [String: String] = [:]
            var selfClosing = false
            while !isAtEnd {
                skipWhitespace()
                guard let scalar = peek() else { break }
                if scalar == ">" {
                    index += 1
                    break
                }
                if scalar == "/" {
                    index += 1
                    if peek() == ">" {
                        selfClosing = true
                        index += 1
                        break
                    }
                    continue
                }
                let name = readName().lowercased()
                if name.isEmpty {
                    // Zabłąkany znak (np. samotne „=”) — pomijamy, żeby nie utknąć.
                    index += 1
                    continue
                }
                skipWhitespace()
                var value = ""
                if peek() == "=" {
                    index += 1
                    skipWhitespace()
                    if let quote = peek(), quote == "\"" || quote == "'" {
                        index += 1
                        let start = index
                        while let current = peek(), current != quote {
                            index += 1
                        }
                        value = string(start..<index)
                        if !isAtEnd { index += 1 }
                    } else {
                        let start = index
                        while let current = peek(), !Reader.isWhitespace(current), current != ">" {
                            index += 1
                        }
                        value = string(start..<index)
                    }
                }
                if attributes[name] == nil {
                    attributes[name] = MarkupEntities.decode(value)
                }
            }
            return (attributes, selfClosing)
        }

        static func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
            scalar == " " || scalar == "\n" || scalar == "\t" || scalar == "\r" || scalar.value == 0x0C
        }

        static func isNameStart(_ scalar: Unicode.Scalar) -> Bool {
            (scalar.value >= 65 && scalar.value <= 90) || (scalar.value >= 97 && scalar.value <= 122)
                || scalar == "_" || scalar.value > 127
        }

        static func lowercased(_ scalar: Unicode.Scalar) -> UInt32 {
            (scalar.value >= 65 && scalar.value <= 90) ? scalar.value + 32 : scalar.value
        }
    }
}

/// Dekodowanie encji HTML/XML: podstawowe, numeryczne oraz nazwane dla polskich liter.
enum MarkupEntities {
    /// Uwzględnij też podwójnie zapisane encje, np. „Op&amp;#243;źniona”.
    /// Najwyżej dwie warstwy, tylko w polach tekstowych. Nie interpretujemy HTML.
    static func decodeLabel(_ value: String) -> String {
        let once = decode(value)
        guard once != value else { return value }
        let decoded = decode(once)
        // Encje z udostępnionej paczki nie mogą przemycić np. zmiany kierunku tekstu.
        return decoded.components(separatedBy: .controlCharacters.union(.newlines)).joined(separator: " ")
    }

    static let named: [String: String] = [
        "nbsp": "\u{00A0}", "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
        "oacute": "ó", "Oacute": "Ó",
        "aogon": "ą", "Aogon": "Ą", "cacute": "ć", "Cacute": "Ć", "eogon": "ę", "Eogon": "Ę",
        "lstrok": "ł", "Lstrok": "Ł", "nacute": "ń", "Nacute": "Ń", "sacute": "ś", "Sacute": "Ś",
        "zacute": "ź", "Zacute": "Ź", "zdot": "ż", "Zdot": "Ż",
        "ndash": "–", "mdash": "—", "hellip": "…", "bdquo": "„", "rdquo": "”", "ldquo": "“",
        "laquo": "«", "raquo": "»", "deg": "°", "copy": "©", "reg": "®",
    ]

    static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let scalars = Array(text.unicodeScalars)
        var output = String.UnicodeScalarView()
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if scalar == "&" {
                // Encja kończy się średnikiem najdalej kilkanaście znaków dalej; inaczej to zwykły „&”.
                var end = index + 1
                while end < scalars.count, end - index <= 12, scalars[end] != ";", scalars[end] != "&", scalars[end] != " " {
                    end += 1
                }
                if end < scalars.count, scalars[end] == ";", end > index + 1 {
                    var body = String.UnicodeScalarView()
                    body.append(contentsOf: scalars[(index + 1)..<end])
                    if let replacement = resolve(String(body)) {
                        output.append(contentsOf: replacement.unicodeScalars)
                        index = end + 1
                        continue
                    }
                }
            }
            output.append(scalar)
            index += 1
        }
        return String(output)
    }

    /// Treść encji bez `&` i `;` → znak; `nil` dla nieznanej nazwy (encja zostaje w tekście bez zmian).
    static func resolve(_ body: String) -> String? {
        guard body.hasPrefix("#") else { return named[body] }
        let digits = body.dropFirst()
        let value: UInt32?
        if digits.hasPrefix("x") || digits.hasPrefix("X") {
            value = UInt32(digits.dropFirst(), radix: 16)
        } else {
            value = UInt32(digits, radix: 10)
        }
        guard let value, value != 0, let scalar = Unicode.Scalar(value) else { return nil }
        return String(Character(scalar))
    }
}

/// Element XML w postaci drzewa — nazwy bez prefiksów przestrzeni nazw, małymi literami.
///
/// Odpowiedzi SOAP Poczty Polskiej przychodzą z prefiksami zależnymi od wersji serwera (`ax21:`, `ns:`, `ns1:`),
/// więc szukamy elementów wyłącznie po nazwie lokalnej.
struct MarkupNode: Equatable, Sendable {
    var name: String
    /// Atrybuty z pełnymi nazwami (z prefiksem), małymi literami.
    var attributes: [String: String]
    var children: [MarkupNode] = []
    var text: String = ""

    /// Buduje drzewo; wynik to sztuczny korzeń o pustej nazwie, którego dziećmi są elementy najwyższego poziomu.
    static func parse(_ source: String) -> MarkupNode {
        var stack: [MarkupNode] = [MarkupNode(name: "", attributes: [:])]

        func closeTop() {
            guard stack.count > 1 else { return }
            let node = stack.removeLast()
            stack[stack.count - 1].children.append(node)
        }

        for token in MarkupScanner.tokens(source) {
            switch token {
            case .open(let name, let attributes, let selfClosing):
                stack.append(MarkupNode(name: MarkupScanner.localName(name), attributes: attributes))
                if selfClosing { closeTop() }
            case .close(let name):
                let local = MarkupScanner.localName(name)
                // Zamknięcie bez pary pomijamy; zamknięcie przodka domyka też niedomknięte dzieci.
                guard let position = stack.lastIndex(where: { $0.name == local }), position > 0 else { continue }
                while stack.count > position {
                    closeTop()
                }
            case .text(let text):
                stack[stack.count - 1].text += text
            }
        }
        while stack.count > 1 {
            closeTop()
        }
        return stack[0]
    }

    /// Pierwsze bezpośrednie dziecko o danej nazwie lokalnej (bez względu na wielkość liter).
    func child(_ name: String) -> MarkupNode? {
        let key = name.lowercased()
        return children.first { $0.name == key }
    }

    func children(named name: String) -> [MarkupNode] {
        let key = name.lowercased()
        return children.filter { $0.name == key }
    }

    /// Pierwszy potomek o danej nazwie (przeszukiwanie w głąb, w kolejności dokumentu).
    func descendant(_ name: String) -> MarkupNode? {
        let key = name.lowercased()
        for node in children {
            if node.name == key { return node }
            if let nested = node.descendant(key) { return nested }
        }
        return nil
    }

    /// Element oznaczony `xsi:nil="true"`.
    var isNil: Bool {
        attributes.contains { MarkupScanner.localName($0.key) == "nil" && ($0.value == "true" || $0.value == "1") }
    }

    /// Niepusty tekst elementu.
    var value: String? {
        text.nilIfBlank
    }

    /// Niepusty tekst elementu pod ścieżką po kropkach, np. `"jednostka.nazwa"`.
    func value(at path: String) -> String? {
        var current = self
        for part in path.split(separator: ".") {
            guard let next = current.child(String(part)) else { return nil }
            current = next
        }
        return current.value
    }
}
