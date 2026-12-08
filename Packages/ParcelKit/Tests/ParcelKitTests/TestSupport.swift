import Foundation
@testable import ParcelKit

/// Atrapa transportu HTTP: odpowiada zaprogramowanymi odpowiedziami i zapamiętuje żądania.
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    typealias Handler = @Sendable (HTTPRequest) -> HTTPResponse?

    private let lock = NSLock()
    private var handlers: [Handler] = []
    private var recorded: [HTTPRequest] = []

    var requests: [HTTPRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    /// Rejestruje odpowiedź dla żądań o danej metodzie, których adres zawiera `urlPart`.
    func on(_ method: String, _ urlPart: String, status: Int = 200, body: String = "", headers: HTTPHeaders = HTTPHeaders()) {
        add { request in
            guard request.method == method.uppercased(), request.url.absoluteString.contains(urlPart) else { return nil }
            return HTTPResponse(status: status, url: request.url, headers: headers, body: Data(body.utf8))
        }
    }

    /// Rejestruje dowolną logikę odpowiedzi (zwróć `nil`, żeby sprawdzić kolejne handlery).
    func add(_ handler: @escaping Handler) {
        lock.lock()
        handlers.append(handler)
        lock.unlock()
    }

    /// Zapisuje żądanie i zwraca aktualne handlery (blokada poza kontekstem asynchronicznym).
    private func record(_ request: HTTPRequest) -> [Handler] {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(request)
        return handlers
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let current = record(request)
        for handler in current.reversed() {
            if let response = handler(request) {
                return response
            }
        }
        return HTTPResponse(status: 404, url: request.url, body: Data("no stub for \(request.method) \(request.url.absoluteString)".utf8))
    }

    func requests(containing urlPart: String) -> [HTTPRequest] {
        requests.filter { $0.url.absoluteString.contains(urlPart) }
    }
}

/// Deterministyczne źródło „losowości”: kolejne bajty 0, 1, 2…
struct SequenceRandom: RandomSource {
    func bytes(_ count: Int) -> [UInt8] {
        (0..<count).map { UInt8(truncatingIfNeeded: $0) }
    }
}

/// Kontekst dostawcy na atrapie transportu.
func makeContext(_ transport: FakeTransport, login: String = "600100200", secrets: AccountSecrets = AccountSecrets(),
                 usesCookies: Bool = false, now: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> ProviderContext {
    ProviderContext(
        http: HTTPSession(transport: transport, usesCookies: usesCookies),
        secrets: SecretsBox(secrets),
        login: login,
        random: SequenceRandom(),
        now: { now }
    )
}

/// JWT z podanymi claimami (podpis fikcyjny) — do testów odczytu `exp` / `phone`.
func makeJWT(_ claims: JSONValue) -> String {
    let header = Base64URL.encode(Array(#"{"alg":"none"}"#.utf8))
    let payload = Base64URL.encode(Array(claims.serialized()))
    return "\(header).\(payload).sig"
}

extension HTTPRequest {
    var bodyText: String {
        String(decoding: body ?? Data(), as: UTF8.self)
    }

    var bodyJSON: JSONValue {
        (try? JSONValue.parse(body ?? Data())) ?? .null
    }

    /// Pola formularza `application/x-www-form-urlencoded`.
    var formFields: [String: String] {
        var result: [String: String] = [:]
        for pair in bodyText.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            result[FormEncoding.unescape(String(parts[0]))] = parts.count > 1 ? FormEncoding.unescape(String(parts[1])) : ""
        }
        return result
    }
}
