import Foundation

/// Słoik ciasteczek jednej sesji (jednego konta).
public struct CookieJar: Sendable, Equatable {
    public struct Stored: Sendable, Equatable {
        public var name: String
        public var value: String
        /// Host, dla którego ciasteczko obowiązuje (także jego subdomeny).
        public var domain: String
    }

    public private(set) var cookies: [Stored] = []

    public init() {}

    public mutating func store(setCookieHeaders: [String], from url: URL) {
        guard let host = url.host?.lowercased() else { return }
        for header in setCookieHeaders {
            guard let cookie = SetCookieParser.parse(header) else { continue }
            let domain = cookie.domain ?? host
            cookies.removeAll { $0.name == cookie.name && $0.domain == domain }
            if !cookie.isExpired, !cookie.value.isEmpty {
                cookies.append(Stored(name: cookie.name, value: cookie.value, domain: domain))
            }
        }
    }

    public mutating func set(name: String, value: String, domain: String) {
        let key = domain.lowercased()
        cookies.removeAll { $0.name == name && $0.domain == key }
        cookies.append(Stored(name: name, value: value, domain: key))
    }

    public func value(named name: String) -> String? {
        cookies.last(where: { $0.name == name })?.value
    }

    /// Wartość nagłówka `Cookie` dla danego adresu albo `nil`, gdy nic nie pasuje.
    public func header(for url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        let matching = cookies.filter { host == $0.domain || host.hasSuffix("." + $0.domain) }
        guard !matching.isEmpty else { return nil }
        return matching.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    /// Płaska mapa nazwa → wartość (do zapisu w Keychain).
    public var flat: [String: String] {
        Dictionary(cookies.map { ($0.name, $0.value) }, uniquingKeysWith: { _, last in last })
    }

    public mutating func removeAll() {
        cookies.removeAll()
    }
}

public enum RedirectPolicy: Sendable, Equatable {
    /// Nie podążaj — zwróć odpowiedź 3xx.
    case none
    /// Podążaj za przekierowaniami http/https; zatrzymaj się na schemacie niestandardowym.
    case follow(max: Int)
}

/// Wpis dziennika HTTP — podstawa ekranu diagnostyki.
public struct HTTPLogEntry: Sendable, Codable, Equatable {
    public var date: Date
    public var method: String
    public var url: String
    public var status: Int?
    public var durationMs: Int
    public var note: String?

    public init(date: Date, method: String, url: String, status: Int?, durationMs: Int, note: String?) {
        self.date = date
        self.method = method
        self.url = url
        self.status = status
        self.durationMs = durationMs
        self.note = note
    }
}

public protocol HTTPRecorder: Sendable {
    func record(_ entry: HTTPLogEntry)
}

/// Sesja HTTP jednego konta: nagłówki domyślne, własny słoik ciasteczek i własna obsługa przekierowań.
public actor HTTPSession {
    private let transport: HTTPTransport
    private let recorder: HTTPRecorder?
    private let clock: @Sendable () -> Date
    public private(set) var cookies = CookieJar()
    public var defaultHeaders: HTTPHeaders
    /// Czy sesja zbiera i odsyła ciasteczka (większość API tokenowych ich nie potrzebuje).
    public var usesCookies: Bool

    public init(transport: HTTPTransport, defaultHeaders: HTTPHeaders = HTTPHeaders(), usesCookies: Bool = false,
                recorder: HTTPRecorder? = nil, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.transport = transport
        self.defaultHeaders = defaultHeaders
        self.usesCookies = usesCookies
        self.recorder = recorder
        self.clock = clock
    }

    public func setCookie(name: String, value: String, domain: String) {
        cookies.set(name: name, value: value, domain: domain)
    }

    public func restoreCookies(_ flat: [String: String], domain: String) {
        for (name, value) in flat {
            cookies.set(name: name, value: value, domain: domain)
        }
    }

    public func clearCookies() {
        cookies.removeAll()
    }

    public func send(_ request: HTTPRequest, redirects: RedirectPolicy = .none) async throws -> HTTPResponse {
        var current = request
        var hops = 0
        let limit: Int
        switch redirects {
        case .none: limit = 0
        case .follow(let max): limit = max
        }
        while true {
            let response = try await sendOnce(current)
            guard limit > 0, response.isRedirect, let target = response.location else {
                return response
            }
            let scheme = target.scheme?.lowercased() ?? ""
            guard scheme == "http" || scheme == "https" else {
                // Schemat niestandardowy — to jest wynik logowania, nie kolejny skok.
                return response
            }
            hops += 1
            if hops > limit {
                throw HTTPError.tooManyRedirects
            }
            var next = current
            next.url = target
            if response.status == 301 || response.status == 302 || response.status == 303 {
                if current.method != "GET" && current.method != "HEAD" {
                    next.method = "GET"
                    next.body = nil
                    next.headers["Content-Type"] = nil
                }
            }
            if target.host?.lowercased() != current.url.host?.lowercased() {
                next.headers["Authorization"] = nil
            }
            current = next
        }
    }

    private func sendOnce(_ request: HTTPRequest) async throws -> HTTPResponse {
        var prepared = request
        prepared.headers = defaultHeaders.merging(request.headers)
        if usesCookies, prepared.headers["Cookie"] == nil, let cookieHeader = cookies.header(for: request.url) {
            prepared.headers["Cookie"] = cookieHeader
        }
        let started = clock()
        // Brama myGLS i logowanie mogą zwracać treść z danymi konta. Wystarczy etap i kod HTTP.
        let isGLS = Redactor.isGLS(prepared.url)
        do {
            let response = try await transport.send(prepared)
            if usesCookies {
                cookies.store(setCookieHeaders: response.headers.values(for: "Set-Cookie"), from: request.url)
            }
            recorder?.record(HTTPLogEntry(
                date: started,
                method: prepared.method,
                url: Redactor.url(prepared.url),
                status: response.status,
                durationMs: Int(clock().timeIntervalSince(started) * 1000),
                note: response.isSuccess || isGLS ? nil : Redactor.text(String(response.text.prefix(300)))
            ))
            return response
        } catch {
            recorder?.record(HTTPLogEntry(
                date: started,
                method: prepared.method,
                url: Redactor.url(prepared.url),
                status: nil,
                durationMs: Int(clock().timeIntervalSince(started) * 1000),
                note: isGLS ? nil : Redactor.text(String(describing: error))
            ))
            // Opis z URLSession bywa pełnym adresem żądania i trafia też do dziennika synchronizacji.
            if isGLS, case HTTPError.transport = error {
                throw HTTPError.transport("GLS")
            }
            throw error
        }
    }
}

/// Usuwa dane wrażliwe z tekstów trafiających do dziennika diagnostycznego.
public enum Redactor {
    fileprivate static func isGLS(_ url: URL) -> Bool {
        switch url.host?.lowercased() {
        case "login.gls-group.net", "mygls.gls-poland.com.pl": return true
        default: return false
        }
    }

    /// Adres bez wartości parametrów zapytania, identyfikatorów urządzeń i długich ciągów cyfr.
    public static func url(_ url: URL) -> String {
        let absolute = url.absoluteString
        let base: String
        if let questionMark = absolute.firstIndex(of: "?") {
            let query = absolute[absolute.index(after: questionMark)...]
            let names = query.split(separator: "&").map { pair -> String in
                String(pair.split(separator: "=", maxSplits: 1).first ?? "")
            }
            base = String(absolute[..<questionMark]) + "?" + names.map { "\($0)=…" }.joined(separator: "&")
        } else {
            base = absolute
        }
        return maskDigitRuns(maskIdentifiers(base), minLength: 9)
    }

    /// Maskuje tokeny, kody i długie ciągi cyfr w dowolnym tekście.
    public static func text(_ text: String) -> String {
        maskDigitRuns(maskIdentifiers(maskJWTs(text)), minLength: 6)
    }

    /// ORLEN umieszcza w ścieżce identyfikator urządzenia, a GLS identyfikator przesyłki.
    /// Ukrywamy je przed częściowym maskowaniem cyfr, również w raportach ze starszych wersji.
    public static func maskIdentifiers(_ text: String) -> String {
        var result = text
        if text.range(of: "/details/", options: .caseInsensitive) != nil {
            result = text.replacingOccurrences(
                of: "(?i)(://mygls\\.gls-poland\\.com\\.pl/(?:[^/?#\\s]+/)*details/)[^?#\\s]+",
                with: "$1‹id›", options: .regularExpression)
        }
        return result.replacingOccurrences(of: #"[0-9A-Fa-f]{32,}"#, with: "‹id›", options: .regularExpression)
    }

    static func maskDigitRuns(_ text: String, minLength: Int) -> String {
        var output = ""
        var run = ""
        func flush() {
            if run.count >= minLength {
                output += "•••" + run.suffix(3)
            } else {
                output += run
            }
            run = ""
        }
        for char in text {
            if char.isASCII, char.isNumber {
                run.append(char)
            } else {
                flush()
                output.append(char)
            }
        }
        flush()
        return output
    }

    static func maskJWTs(_ text: String) -> String {
        // Ciągi w kształcie JWT: „eyJ…” aż do pierwszego znaku spoza alfabetu base64url i kropek.
        var output = ""
        var index = text.startIndex
        while index < text.endIndex {
            if text[index...].hasPrefix("eyJ") {
                var end = index
                while end < text.endIndex, text[end].isASCII, text[end].isLetter || text[end].isNumber || "-_.".contains(text[end]) {
                    end = text.index(after: end)
                }
                if text.distance(from: index, to: end) > 20 {
                    output += "‹token›"
                    index = end
                    continue
                }
            }
            output.append(text[index])
            index = text.index(after: index)
        }
        return output
    }
}
