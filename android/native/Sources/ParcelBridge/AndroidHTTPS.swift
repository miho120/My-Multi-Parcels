import Foundation
import ParcelKit

/// FoundationNetworking uses libcurl, so Android's manifest cleartext setting alone
/// cannot protect a carrier request or a subsequent redirect. Each hop passes here.
struct AndroidHTTPS: HTTPTransport {
    let upstream: HTTPTransport

    init(upstream: HTTPTransport = URLSessionTransport()) {
        self.upstream = upstream
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let url = request.url
        guard url.scheme?.lowercased() == "https", url.host?.isEmpty == false,
              url.user == nil, url.password == nil else {
            throw HTTPError.invalidResponse
        }
        // Swift 6.4.3 reads Android's platform CA directories unless this process
        // variable overrides them. Reject overrides, including disabling verification.
        guard getenv("URLSessionCertificateAuthorityInfoFile") == nil else {
            throw HTTPError.invalidResponse
        }
        return try await upstream.send(request)
    }
}
