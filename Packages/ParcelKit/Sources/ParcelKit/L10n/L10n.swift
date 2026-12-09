import Foundation

/// Języki interfejsu. Polski jest językiem źródłowym: klucze tłumaczeń to polskie teksty.
public enum AppLanguage: String, CaseIterable, Codable, Sendable {
    case pl, en, uk, cs, sk, de, fr, es, it, pt, nl, sv, da, fi, el, hu, ro, bg, hr, sl, lt, lv, et

    /// Nazwa języka w nim samym — tak pokazujemy ją na liście wyboru.
    public var nativeName: String {
        switch self {
        case .pl: return "Polski"
        case .en: return "English"
        case .uk: return "Українська"
        case .cs: return "Čeština"
        case .sk: return "Slovenčina"
        case .de: return "Deutsch"
        case .fr: return "Français"
        case .es: return "Español"
        case .it: return "Italiano"
        case .pt: return "Português"
        case .nl: return "Nederlands"
        case .sv: return "Svenska"
        case .da: return "Dansk"
        case .fi: return "Suomi"
        case .el: return "Ελληνικά"
        case .hu: return "Magyar"
        case .ro: return "Română"
        case .bg: return "Български"
        case .hr: return "Hrvatski"
        case .sl: return "Slovenščina"
        case .lt: return "Lietuvių"
        case .lv: return "Latviešu"
        case .et: return "Eesti"
        }
    }

    /// Identyfikator ustawień regionalnych dla systemowych formatów (liczby, daty w widokach).
    public var localeIdentifier: String {
        switch self {
        case .pl: return "pl_PL"
        case .en: return "en_GB"
        case .uk: return "uk_UA"
        case .cs: return "cs_CZ"
        case .sk: return "sk_SK"
        case .de: return "de_DE"
        case .fr: return "fr_FR"
        case .es: return "es_ES"
        case .it: return "it_IT"
        case .pt: return "pt_PT"
        case .nl: return "nl_NL"
        case .sv: return "sv_SE"
        case .da: return "da_DK"
        case .fi: return "fi_FI"
        case .el: return "el_GR"
        case .hu: return "hu_HU"
        case .ro: return "ro_RO"
        case .bg: return "bg_BG"
        case .hr: return "hr_HR"
        case .sl: return "sl_SI"
        case .lt: return "lt_LT"
        case .lv: return "lv_LV"
        case .et: return "et_EE"
        }
    }

    /// Język dla listy preferencji systemu (`Locale.preferredLanguages`), np. `["de-AT", "en-GB"]`.
    /// Pierwszy obsługiwany wygrywa; gdy żaden nie pasuje — angielski.
    public static func best(for preferred: [String]) -> AppLanguage {
        for identifier in preferred {
            if let language = AppLanguage(identifier: identifier) {
                return language
            }
        }
        return .en
    }

    /// Rozpoznaje język z identyfikatora w stylu `de`, `de-AT`, `pt_BR`, `uk-UA`.
    public init?(identifier: String) {
        let code = identifier
            .split(whereSeparator: { $0 == "-" || $0 == "_" })
            .first
            .map { $0.lowercased() } ?? ""
        guard let language = AppLanguage(rawValue: code) else { return nil }
        self = language
    }
}

/// Stan tłumaczeń: bieżący język i tabele.
public enum L10n {
    /// Nadpisanie języka w bieżącym zadaniu — testy sprawdzają inne języki bez ruszania stanu globalnego.
    @TaskLocal public static var override: AppLanguage?

    private static let state = LanguageState()

    /// Język, w którym `L(…)` zwraca teksty.
    public static var language: AppLanguage {
        override ?? state.language
    }

    /// Ustawia język całego procesu (aplikacja robi to przy starcie i po zmianie ustawienia).
    public static func use(_ language: AppLanguage) {
        state.language = language
    }

    /// Tłumaczenie klucza na wskazany język; `nil`, gdy tabela go nie zawiera.
    public static func translation(of key: String, in language: AppLanguage) -> String? {
        state.table(for: language).strings[key]
    }

    /// Formy liczby mnogiej zapisane dla identyfikatora w danym języku.
    public static func pluralForms(of id: String, in language: AppLanguage) -> [PluralCategory: String]? {
        state.table(for: language).plurals[id]
    }

    /// Klucze zwykłych tekstów obecne w tabeli języka (do kontroli kompletności).
    public static func keys(in language: AppLanguage) -> Set<String> {
        Set(state.table(for: language).strings.keys)
    }

    /// Identyfikatory odmian obecne w tabeli języka.
    public static func pluralIDs(in language: AppLanguage) -> Set<String> {
        Set(state.table(for: language).plurals.keys)
    }

    static func template(_ key: String, language: AppLanguage) -> String {
        if let text = state.table(for: language).strings[key] { return text }
        if language != .pl, let text = state.table(for: .pl).strings[key] { return text }
        return key
    }

    static func pluralTemplate(_ id: String, count: Int, language: AppLanguage) -> String? {
        let forms = state.table(for: language).plurals[id] ?? state.table(for: .pl).plurals[id]
        guard let forms else { return nil }
        let rulesLanguage = state.table(for: language).plurals[id] != nil ? language : .pl
        let category = PluralCategory.of(count, in: rulesLanguage)
        return forms[category] ?? forms[.other] ?? forms[.many] ?? forms[.few] ?? forms[.one]
    }

    /// Podstawia argumenty: `%@` bierze kolejny, `%2$@` — wskazany numerem.
    public static func format(_ template: String, _ args: [String]) -> String {
        guard !args.isEmpty, template.contains("%") else { return template }
        var result = ""
        result.reserveCapacity(template.count + 16)
        var next = 0
        var index = template.startIndex
        while index < template.endIndex {
            let character = template[index]
            guard character == "%" else {
                result.append(character)
                index = template.index(after: index)
                continue
            }
            var cursor = template.index(after: index)
            var digits = ""
            while cursor < template.endIndex, template[cursor].isASCII, template[cursor].isNumber {
                digits.append(template[cursor])
                cursor = template.index(after: cursor)
            }
            if digits.isEmpty, cursor < template.endIndex, template[cursor] == "@" {
                if next < args.count { result += args[next] }
                next += 1
                index = template.index(after: cursor)
            } else if !digits.isEmpty, cursor < template.endIndex, template[cursor] == "$",
                      template.index(after: cursor) < template.endIndex,
                      template[template.index(after: cursor)] == "@" {
                if let position = Int(digits), position >= 1, position <= args.count {
                    result += args[position - 1]
                }
                index = template.index(cursor, offsetBy: 2)
            } else {
                result.append(character)
                index = template.index(after: index)
            }
        }
        return result
    }
}

/// Tekst do przetłumaczenia: literał z interpolacją. Wstawki stają się argumentami `%@`,
/// więc `L("Ukryte: \(count)")` szuka klucza `Ukryte: %@`.
public struct LKey: ExpressibleByStringInterpolation, Sendable {
    public let key: String
    public let args: [String]

    public init(stringLiteral value: String) {
        key = value
        args = []
    }

    public init(stringInterpolation: Interpolation) {
        key = stringInterpolation.key
        args = stringInterpolation.args
    }

    public struct Interpolation: StringInterpolationProtocol, Sendable {
        var key = ""
        var args: [String] = []

        public init(literalCapacity: Int, interpolationCount: Int) {
            key.reserveCapacity(literalCapacity + interpolationCount * 2)
            args.reserveCapacity(interpolationCount)
        }

        public mutating func appendLiteral(_ literal: String) {
            key += literal
        }

        public mutating func appendInterpolation(_ value: String) {
            key += "%@"
            args.append(value)
        }

        public mutating func appendInterpolation(_ value: Substring) {
            key += "%@"
            args.append(String(value))
        }

        public mutating func appendInterpolation(_ value: Int) {
            key += "%@"
            args.append(String(value))
        }

        public mutating func appendInterpolation<T: CustomStringConvertible>(_ value: T) {
            key += "%@"
            args.append(value.description)
        }
    }
}

/// Tekst interfejsu w bieżącym języku. Kluczem jest polski tekst źródłowy.
public func L(_ key: LKey) -> String {
    let language = L10n.language
    let template = L10n.template(key.key, language: language)
    return L10n.format(template, key.args)
}

/// Tekst z odmianą przez liczbę, np. `LN("parcels", 5)` → „5 paczek”, “5 parcels”.
/// Pierwszym argumentem wzorca jest liczba, kolejne to `extra`.
public func LN(_ id: String, _ count: Int, _ extra: String...) -> String {
    let language = L10n.language
    guard let template = L10n.pluralTemplate(id, count: count, language: language) else { return "\(count)" }
    return L10n.format(template, [String(count)] + extra)
}

/// Wzorzec wskazany identyfikatorem (formaty dat itp.), np. `Lf("date.short", "pt.", "12", "gru")`.
public func Lf(_ id: String, _ args: String...) -> String {
    L10n.format(L10n.template(id, language: L10n.language), args)
}

/// Oznacza polski tekst jako klucz tłumaczenia, ale go nie tłumaczy. Używamy tam, gdzie tekst trafia do
/// zapisanych danych (status paczki, tytuł zdarzenia): dane zostają po polsku, a `LT` tłumaczy je na ekranie.
public func LS(_ key: String) -> String {
    key
}

/// Tłumaczy tekst zapisany po polsku, jeśli tabela go zna; tekst spoza tabeli (np. opis od przewoźnika)
/// zwraca bez zmian.
public func LT(_ text: String) -> String {
    let language = L10n.language
    guard language != .pl else { return text }
    return L10n.translation(of: text, in: language) ?? text
}

/// Kategorie liczby mnogiej według CLDR (dla liczb całkowitych).
public enum PluralCategory: String, CaseIterable, Sendable {
    case zero, one, two, few, many, other

    /// Kategoria liczby w danym języku.
    public static func of(_ count: Int, in language: AppLanguage) -> PluralCategory {
        let n = abs(count)
        let mod10 = n % 10
        let mod100 = n % 100
        switch language {
        case .pl:
            if n == 1 { return .one }
            if (2...4).contains(mod10) && !(12...14).contains(mod100) { return .few }
            return .many
        case .uk:
            if mod10 == 1 && mod100 != 11 { return .one }
            if (2...4).contains(mod10) && !(12...14).contains(mod100) { return .few }
            return .many
        case .cs, .sk:
            if n == 1 { return .one }
            if (2...4).contains(n) { return .few }
            return .other
        case .hr:
            if mod10 == 1 && mod100 != 11 { return .one }
            if (2...4).contains(mod10) && !(12...14).contains(mod100) { return .few }
            return .other
        case .sl:
            if mod100 == 1 { return .one }
            if mod100 == 2 { return .two }
            if mod100 == 3 || mod100 == 4 { return .few }
            return .other
        case .lt:
            if mod10 == 1 && !(11...19).contains(mod100) { return .one }
            if (2...9).contains(mod10) && !(11...19).contains(mod100) { return .few }
            return .other
        case .lv:
            if mod10 == 0 || (11...19).contains(mod100) { return .zero }
            if mod10 == 1 && mod100 != 11 { return .one }
            return .other
        case .ro:
            if n == 1 { return .one }
            if n == 0 || (1...19).contains(mod100) { return .few }
            return .other
        case .fr:
            return n <= 1 ? .one : .other
        case .en, .de, .es, .it, .pt, .nl, .sv, .da, .fi, .el, .hu, .bg, .et:
            return n == 1 ? .one : .other
        }
    }

    /// Kategorie, które tabela języka musi zawierać dla każdej odmiany.
    public static func required(in language: AppLanguage) -> [PluralCategory] {
        switch language {
        case .pl, .uk: return [.one, .few, .many]
        case .cs, .sk, .hr, .lt, .ro: return [.one, .few, .other]
        case .sl: return [.one, .two, .few, .other]
        case .lv: return [.zero, .one, .other]
        case .en, .de, .fr, .es, .it, .pt, .nl, .sv, .da, .fi, .el, .hu, .bg, .et: return [.one, .other]
        }
    }
}

/// Tabela jednego języka po rozpakowaniu.
struct LanguageTable: Sendable {
    var strings: [String: String] = [:]
    var plurals: [String: [PluralCategory: String]] = [:]

    /// Format generowany przez `tools/l10n.py`: na przemian wiersz klucza i wiersz wartości.
    /// Klucz odmiany ma postać `#identyfikator#kategoria`. Znaki nowego wiersza są zapisane jako `\n`.
    init(packed: String) {
        let lines = packed.split(separator: "\n", omittingEmptySubsequences: false)
        var index = 0
        while index + 1 < lines.count {
            let key = LanguageTable.unescape(lines[index])
            let value = LanguageTable.unescape(lines[index + 1])
            index += 2
            if key.hasPrefix("#"), let separator = key.dropFirst().lastIndex(of: "#") {
                let id = String(key[key.index(after: key.startIndex)..<separator])
                let categoryName = String(key[key.index(after: separator)...])
                if let category = PluralCategory(rawValue: categoryName) {
                    plurals[id, default: [:]][category] = value
                    continue
                }
            }
            strings[key] = value
        }
    }

    static func unescape(_ line: Substring) -> String {
        guard line.contains("\\") else { return String(line) }
        var result = ""
        var escaped = false
        for character in line {
            if escaped {
                result.append(character == "n" ? "\n" : character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else {
                result.append(character)
            }
        }
        return result
    }
}

private final class LanguageState: @unchecked Sendable {
    private let lock = NSLock()
    private var current: AppLanguage = .pl
    private var tables: [AppLanguage: LanguageTable] = [:]

    var language: AppLanguage {
        get {
            lock.lock()
            defer { lock.unlock() }
            return current
        }
        set {
            lock.lock()
            current = newValue
            lock.unlock()
        }
    }

    func table(for language: AppLanguage) -> LanguageTable {
        lock.lock()
        defer { lock.unlock() }
        if let table = tables[language] { return table }
        let table = LanguageTable(packed: L10nTables.packed(for: language))
        tables[language] = table
        return table
    }
}
