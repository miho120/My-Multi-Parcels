import Foundation

/// Nagłówki HTTP: uporządkowana multimapa, nazwy porównywane bez względu na wielkość liter.
///
/// `HTTPURLResponse.allHeaderFields` zwraca nazwy w różnej pisowni na iOS i na Linuksie,
/// więc nigdy nie indeksujemy go bezpośrednio — wszystko przechodzi przez ten typ.
public struct HTTPHeaders: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public var name: String
        public var value: String
    }

    public private(set) var entries: [Entry]

    public init() {
        entries = []
    }

    public init(_ pairs: [(String, String)]) {
        entries = pairs.map { Entry(name: $0.0, value: $0.1) }
    }

    public subscript(name: String) -> String? {
        get {
            let key = name.lowercased()
            return entries.first(where: { $0.name.lowercased() == key })?.value
        }
        set {
            let key = name.lowercased()
            entries.removeAll { $0.name.lowercased() == key }
            if let newValue {
                entries.append(Entry(name: name, value: newValue))
            }
        }
    }

    public func values(for name: String) -> [String] {
        let key = name.lowercased()
        return entries.filter { $0.name.lowercased() == key }.map(\.value)
    }

    public mutating func add(_ name: String, _ value: String) {
        entries.append(Entry(name: name, value: value))
    }

    /// Nakłada `other` na te nagłówki (wartości z `other` wygrywają).
    public func merging(_ other: HTTPHeaders) -> HTTPHeaders {
        var result = self
        for entry in other.entries {
            result[entry.name] = entry.value
        }
        return result
    }
}

extension HTTPHeaders: ExpressibleByDictionaryLiteral {
    public init(dictionaryLiteral elements: (String, String)...) {
        entries = elements.map { Entry(name: $0.0, value: $0.1) }
    }
}

public struct HTTPRequest: Sendable {
    public var method: String
    public var url: URL
    public var headers: HTTPHeaders
    public var body: Data?
    public var timeout: TimeInterval

    public init(method: String, url: URL, headers: HTTPHeaders = HTTPHeaders(), body: Data? = nil, timeout: TimeInterval = 30) {
        self.method = method.uppercased()
        self.url = url
        self.headers = headers
        self.body = body
        self.timeout = timeout
    }

    public static func get(_ url: URL, headers: HTTPHeaders = HTTPHeaders(), timeout: TimeInterval = 30) -> HTTPRequest {
        HTTPRequest(method: "GET", url: url, headers: headers, timeout: timeout)
    }

    /// Żądanie z ciałem JSON (`Content-Type: application/json`).
    public static func json(_ method: String, _ url: URL, body: JSONValue, headers: HTTPHeaders = HTTPHeaders(),
                            timeout: TimeInterval = 30) -> HTTPRequest {
        var all = headers
        if all["Content-Type"] == nil {
            all["Content-Type"] = "application/json"
        }
        return HTTPRequest(method: method, url: url, headers: all, body: body.serialized(), timeout: timeout)
    }

    /// Żądanie z formularzem `application/x-www-form-urlencoded`.
    public static func form(_ method: String = "POST", _ url: URL, fields: [(String, String)],
                            headers: HTTPHeaders = HTTPHeaders(), timeout: TimeInterval = 30) -> HTTPRequest {
        var all = headers
        if all["Content-Type"] == nil {
            all["Content-Type"] = "application/x-www-form-urlencoded"
        }
        return HTTPRequest(method: method, url: url, headers: all, body: Data(FormEncoding.encode(fields).utf8), timeout: timeout)
    }
}

public struct HTTPResponse: Sendable {
    public let status: Int
    public let url: URL
    public let headers: HTTPHeaders
    public let body: Data

    public init(status: Int, url: URL, headers: HTTPHeaders = HTTPHeaders(), body: Data = Data()) {
        self.status = status
        self.url = url
        self.headers = headers
        self.body = body
    }

    public var isSuccess: Bool { (200..<300).contains(status) }
    public var isRedirect: Bool { [301, 302, 303, 307, 308].contains(status) }

    public var text: String {
        String(decoding: body, as: UTF8.self)
    }

    public func json() throws -> JSONValue {
        do {
            return try JSONValue.parse(body)
        } catch {
            throw HTTPError.invalidBody(status: status, prefix: String(text.prefix(200)))
        }
    }

    /// JSON albo `.null`, gdy ciało nie jest poprawnym JSON-em.
    public var jsonOrNull: JSONValue {
        (try? JSONValue.parse(body)) ?? .null
    }

    /// Surowa wartość nagłówka `Location`.
    public var locationString: String? {
        headers["Location"]?.nilIfBlank
    }

    /// Cel przekierowania rozwiązany względem adresu żądania (także schematy niestandardowe).
    public var location: URL? {
        guard let raw = locationString else { return nil }
        if let absolute = URL(string: raw), absolute.scheme != nil { return absolute }
        return URL(string: raw, relativeTo: url)?.absoluteURL
    }

    /// Rzuca `HTTPError.status`, jeśli odpowiedź nie jest 2xx.
    @discardableResult
    public func requireSuccess() throws -> HTTPResponse {
        guard isSuccess else {
            throw HTTPError.status(status, prefix: String(text.prefix(300)))
        }
        return self
    }
}

public enum HTTPError: Error, Sendable, Equatable, CustomStringConvertible {
    case transport(String)
    case invalidResponse
    case status(Int, prefix: String)
    case invalidBody(status: Int, prefix: String)
    case tooManyRedirects

    public var description: String {
        switch self {
        case .transport(let message): return L("Błąd połączenia: \(message)")
        case .invalidResponse: return L("Nieprawidłowa odpowiedź serwera")
        case .status(let code, let prefix): return "HTTP \(code): \(prefix)"
        case .invalidBody(let status, let prefix): return L("Nieoczekiwana treść odpowiedzi (HTTP \(status)): \(prefix)")
        case .tooManyRedirects: return L("Zbyt wiele przekierowań")
        }
    }

    public var statusCode: Int? {
        switch self {
        case .status(let code, _), .invalidBody(let code, _): return code
        default: return nil
        }
    }
}

/// Kodowanie formularzy i parametrów zapytania zgodne z RFC 3986.
///
/// `URLComponents` zostawia `+` bez zakodowania, co psuje wartości base64 — stąd własny koder.
public enum FormEncoding {
    public static func escape(_ value: String) -> String {
        var result = ""
        result.reserveCapacity(value.utf8.count)
        for byte in value.utf8 {
            let isUnreserved = (byte >= 48 && byte <= 57) || (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)
                || byte == 45 || byte == 46 || byte == 95 || byte == 126
            if isUnreserved {
                result.unicodeScalars.append(UnicodeScalar(byte))
            } else {
                result += "%" + Hex.byte(byte, uppercase: true)
            }
        }
        return result
    }

    public static func encode(_ fields: [(String, String)]) -> String {
        fields.map { "\(escape($0.0))=\(escape($0.1))" }.joined(separator: "&")
    }

    /// Adres z dopisanymi parametrami zapytania.
    public static func url(_ base: String, query: [(String, String)]) -> URL? {
        guard !query.isEmpty else { return URL(string: base) }
        let separator = base.contains("?") ? "&" : "?"
        return URL(string: base + separator + encode(query))
    }

    /// Parametry zapytania z adresu (zdekodowane); działa też dla schematów niestandardowych.
    public static func queryItems(of url: URL) -> [String: String] {
        let absolute = url.absoluteString
        guard let questionMark = absolute.firstIndex(of: "?") else { return [:] }
        var query = String(absolute[absolute.index(after: questionMark)...])
        if let hash = query.firstIndex(of: "#") {
            query = String(query[..<hash])
        }
        var result: [String: String] = [:]
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = unescape(String(parts[0]))
            let value = parts.count > 1 ? unescape(String(parts[1])) : ""
            if result[name] == nil {
                result[name] = value
            }
        }
        return result
    }

    public static func unescape(_ value: String) -> String {
        value.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? value
    }
}
