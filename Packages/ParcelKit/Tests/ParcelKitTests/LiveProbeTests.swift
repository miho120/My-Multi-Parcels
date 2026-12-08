import Foundation
import Testing
@testable import ParcelKit

@Suite struct LiveProbeTests {
    @Test func checkIdentifiersAreUnique() {
        let ids = LiveProbe.checks.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(!ids.isEmpty)
    }

    /// Sondy nie mogą dotykać endpointów, które wysyłają kod SMS albo rejestrują urządzenie.
    @Test func probesNeverCallSMSEndpoints() async {
        let transport = FakeTransport()
        _ = await LiveProbe.runAll(transport: transport)
        let forbidden = ["phone-verifications", "generate-code", "validate-code", "/customers", "/api/users"]
        for request in transport.requests {
            let address = request.url.absoluteString
            for part in forbidden {
                #expect(!address.contains(part), "sonda wywołała \(address)")
            }
        }
        #expect(!transport.requests.isEmpty)
    }

    @Test func unauthorizedAnswerMeansEndpointExists() async throws {
        let transport = FakeTransport()
        transport.on("GET", "/v4/parcels/tracked", status: 401, body: #"{"error":"unauthorized"}"#)
        let check = try #require(LiveProbe.checks.first { $0.id == "inpost.api" })
        let result = await check.run(transport: transport)
        #expect(result.isOK)
        #expect(result.detail.contains("401"))
        #expect(transport.requests.first?.headers["Authorization"] == nil)
    }

    @Test func missingEndpointIsReportedAsFailure() async throws {
        let transport = FakeTransport()
        let check = try #require(LiveProbe.checks.first { $0.id == "dpd.api" })
        let result = await check.run(transport: transport)
        #expect(!result.isOK)
        #expect(result.detail.contains("404"))
    }

    @Test func altchaChallengeIsSolved() async throws {
        let salt = "abc123?expires=1&"
        let challenge = SHA256.hexDigest(salt + "4242")
        let transport = FakeTransport()
        transport.on("GET", "auth/captcha/challenge",
                     body: #"{"algorithm":"SHA-256","challenge":"\#(challenge)","salt":"\#(salt)","maxnumber":10000,"signature":"sig"}"#)
        let check = try #require(LiveProbe.checks.first { $0.id == "dhl.captcha" })
        let result = await check.run(transport: transport)
        #expect(result.isOK)
        #expect(result.detail.contains("4242"))
    }

    @Test func onlyFilterLimitsCarriers() async {
        let transport = FakeTransport()
        let results = await LiveProbe.runAll(transport: transport, only: [.dhl])
        #expect(results.map(\.id) == ["dhl.captcha", "dhl.api"])
    }
}
