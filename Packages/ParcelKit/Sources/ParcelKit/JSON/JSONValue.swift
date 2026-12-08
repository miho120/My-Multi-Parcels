import Foundation

/// Dynamiczna wartość JSON z tolerancyjnym dostępem.
///
/// API przewoźników są nieoficjalne i zmienne, więc zamiast sztywnych struktur `Codable`
/// czytamy pola z fallbackami: brakujące albo inaczej otypowane pole nie psuje całej odpowiedzi.
public enum JSONValue: Sendable, Equatable, Codable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    // MARK: Codable

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int64.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Nieobsługiwana wartość JSON")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    // MARK: Parsowanie i serializacja

    public static func parse(_ data: Data) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: data)
    }

    public static func parse(_ text: String) throws -> JSONValue {
        try parse(Data(text.utf8))
    }

    /// Serializacja z posortowanymi kluczami (deterministyczna — wygodna w testach).
    public func serialized() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)) ?? Data("null".utf8)
    }

    public var serializedString: String {
        String(decoding: serialized(), as: UTF8.self)
    }

    // MARK: Dostęp

    public subscript(key: String) -> JSONValue {
        if case .object(let dict) = self, let value = dict[key] { return value }
        return .null
    }

    public subscript(index: Int) -> JSONValue {
        if case .array(let items) = self, index >= 0, index < items.count { return items[index] }
        return .null
    }

    /// Ścieżka po kropkach, np. `"pickUpPoint.location.latitude"`.
    public func at(_ path: String) -> JSONValue {
        var current = self
        for part in path.split(separator: ".") {
            current = current[String(part)]
        }
        return current
    }

    /// Pierwsza nie-pusta wartość spośród podanych ścieżek.
    public func first(_ paths: String...) -> JSONValue {
        for path in paths {
            let value = at(path)
            if !value.isNull { return value }
        }
        return .null
    }

    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    /// Napis; liczby i wartości logiczne są zamieniane na tekst.
    public var string: String? {
        switch self {
        case .string(let value): return value
        case .int(let value): return String(value)
        case .double(let value):
            if value.rounded() == value, abs(value) < 1e15 { return String(Int64(value)) }
            return String(value)
        case .bool(let value): return value ? "true" : "false"
        default: return nil
        }
    }

    /// Napis niepusty po przycięciu białych znaków.
    public var text: String? {
        string?.nilIfBlank
    }

    public var int: Int? {
        switch self {
        case .int(let value): return Int(value)
        case .double(let value): return value.isFinite ? Int(value) : nil
        case .string(let value): return Int(value.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    public var double: Double? {
        switch self {
        case .double(let value): return value
        case .int(let value): return Double(value)
        case .string(let value): return Double(value.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
        default: return nil
        }
    }

    public var bool: Bool? {
        switch self {
        case .bool(let value): return value
        case .int(let value): return value != 0
        case .string(let value):
            switch value.lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default: return nil
            }
        default: return nil
        }
    }

    public var array: [JSONValue] {
        if case .array(let items) = self { return items }
        return []
    }

    public var object: [String: JSONValue]? {
        if case .object(let dict) = self { return dict }
        return nil
    }

    /// Data w jednym z tolerowanych formatów (ISO-8601, „yyyy-MM-dd HH:mm”, epoka unix…).
    public var date: Date? {
        switch self {
        case .string(let value): return TolerantDate.parse(value)
        case .int(let value): return TolerantDate.fromEpoch(Double(value))
        case .double(let value): return TolerantDate.fromEpoch(value)
        default: return nil
        }
    }

    /// Lista elementów: sama tablica albo tablica spod pierwszego pasującego klucza obiektu.
    public func list(under keys: [String]) -> [JSONValue] {
        if case .array(let items) = self { return items }
        for key in keys {
            if case .array(let items) = self[key] { return items }
        }
        return []
    }

    /// Szuka tablicy pod jednym z kluczy, schodząc w głąb zagnieżdżonych obiektów.
    public func deepList(under keys: [String], maxDepth: Int = 4) -> [JSONValue] {
        if case .array(let items) = self { return items }
        guard maxDepth > 0, case .object = self else { return [] }
        for key in keys {
            let child = self[key]
            if case .array(let items) = child { return items }
            if case .object = child {
                let nested = child.deepList(under: keys, maxDepth: maxDepth - 1)
                if !nested.isEmpty { return nested }
            }
        }
        return []
    }

    /// Nakłada pola `other` na ten obiekt (płytko); wartości `null` nie nadpisują.
    public func merging(_ other: JSONValue) -> JSONValue {
        guard case .object(var base) = self, case .object(let overlay) = other else {
            return other.isNull ? self : other
        }
        for (key, value) in overlay where !value.isNull {
            base[key] = value
        }
        return .object(base)
    }
}

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral,
    ExpressibleByNilLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByFloatLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int64) { self = .int(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(nilLiteral: ()) { self = .null }
    public init(floatLiteral value: Double) { self = .double(value) }
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { _, last in last }))
    }
}
