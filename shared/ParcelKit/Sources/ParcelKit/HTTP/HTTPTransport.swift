import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Pojedynczy skok HTTP: bez ciasteczek i bez podążania za przekierowaniami.
///
/// Ciasteczka i przekierowania obsługuje `HTTPSession` — dzięki temu zachowanie jest identyczne
/// na iOS i na Linuksie, a przekierowania na schematy niestandardowe (`pocztex://`, `msauth://`)
/// da się odczytać z nagłówka `Location`.
public protocol HTTPTransport: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

public final class URLSessionTransport: HTTPTransport, @unchecked Sendable {
    private let session: URLSession
    private let delegate = NoRedirectDelegate()

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForResource = 90
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method
        urlRequest.httpBody = request.body
        urlRequest.timeoutInterval = request.timeout
        urlRequest.httpShouldHandleCookies = false
        urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
        var seen = Set<String>()
        for entry in request.headers.entries {
            let key = entry.name.lowercased()
            if seen.contains(key) {
                urlRequest.addValue(entry.value, forHTTPHeaderField: entry.name)
            } else {
                urlRequest.setValue(entry.value, forHTTPHeaderField: entry.name)
                seen.insert(key)
            }
        }
        let prepared = urlRequest
        let box = TaskBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<HTTPResponse, Error>) in
                let task = session.dataTask(with: prepared) { data, response, error in
                    if let error {
                        continuation.resume(throwing: HTTPError.transport(error.localizedDescription))
                        return
                    }
                    guard let http = response as? HTTPURLResponse else {
                        continuation.resume(throwing: HTTPError.invalidResponse)
                        return
                    }
                    continuation.resume(returning: HTTPResponse(
                        status: http.statusCode,
                        url: http.url ?? prepared.url ?? request.url,
                        headers: URLSessionTransport.headers(from: http),
                        body: data ?? Data()
                    ))
                }
                box.set(task)
                task.resume()
            }
        } onCancel: {
            box.cancel()
        }
    }

    /// Buduje `HTTPHeaders` z `allHeaderFields`, rozdzielając sklejone `Set-Cookie`.
    static func headers(from response: HTTPURLResponse) -> HTTPHeaders {
        var result = HTTPHeaders()
        for (rawName, rawValue) in response.allHeaderFields {
            let name = String(describing: rawName)
            let value = String(describing: rawValue)
            if name.lowercased() == "set-cookie" {
                for cookie in SetCookieParser.split(value) {
                    result.add("Set-Cookie", cookie)
                }
            } else {
                result.add(name, value)
            }
        }
        return result
    }
}

/// Blokuje automatyczne przekierowania: URLSession zwraca wtedy odpowiedź 3xx.
private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private final class TaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionTask?
    private var cancelled = false

    func set(_ task: URLSessionTask) {
        lock.lock()
        self.task = task
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel {
            task.cancel()
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let current = task
        lock.unlock()
        current?.cancel()
    }
}

/// Parsowanie nagłówków `Set-Cookie`.
public enum SetCookieParser {
    public struct Cookie: Sendable, Equatable {
        public var name: String
        public var value: String
        public var domain: String?
        public var path: String?
        /// `Max-Age <= 0` albo pusty value — ciasteczko do usunięcia.
        public var isExpired: Bool
    }

    /// Rozdziela kilka ciasteczek sklejonych w jeden nagłówek przecinkami.
    ///
    /// Przecinek jest granicą tylko wtedy, gdy po nim następuje `nazwa=` (bez spacji w nazwie) —
    /// dzięki temu przecinek w `Expires=Wed, 21 Oct 2026 …` nie rozcina ciasteczka.
    public static func split(_ header: String) -> [String] {
        let chars = Array(header)
        var parts: [String] = []
        var start = 0
        var index = 0
        while index < chars.count {
            if chars[index] == ",", isBoundary(chars, after: index) {
                parts.append(String(chars[start..<index]))
                start = index + 1
            }
            index += 1
        }
        parts.append(String(chars[start...]))
        return parts.compactMap(\.nilIfBlank)
    }

    private static func isBoundary(_ chars: [Character], after comma: Int) -> Bool {
        var index = comma + 1
        while index < chars.count, chars[index] == " " { index += 1 }
        let tokenStart = index
        while index < chars.count {
            let char = chars[index]
            if char == "=" { return index > tokenStart }
            if char == ";" || char == "," || char == " " { return false }
            index += 1
        }
        return false
    }

    public static func parse(_ header: String) -> Cookie? {
        let segments = header.split(separator: ";", omittingEmptySubsequences: true).map(String.init)
        guard let first = segments.first, let equals = first.firstIndex(of: "=") else { return nil }
        let name = String(first[..<equals]).trimmingCharacters(in: .whitespaces)
        var value = String(first[first.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
        if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
            value = String(value.dropFirst().dropLast())
        }
        guard !name.isEmpty else { return nil }
        var cookie = Cookie(name: name, value: value, domain: nil, path: nil, isExpired: false)
        for segment in segments.dropFirst() {
            let parts = segment.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let key = parts.first?.lowercased() else { continue }
            let attribute = parts.count > 1 ? parts[1] : ""
            switch key {
            case "domain":
                let cleaned = attribute.hasPrefix(".") ? String(attribute.dropFirst()) : attribute
                cookie.domain = cleaned.lowercased().nilIfBlank
            case "path":
                cookie.path = attribute.nilIfBlank
            case "max-age":
                if let age = Int(attribute), age <= 0 { cookie.isExpired = true }
            default:
                break
            }
        }
        return cookie
    }
}
