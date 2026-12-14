import Foundation
import Testing
@testable import ParcelKit

@Suite struct InPostChangesTests {
    private let provider = InPostProvider()
    private let path = "/v4/parcels/tracked"

    private func context(_ transport: FakeTransport) -> ProviderContext {
        makeContext(transport, secrets: AccountSecrets(accessToken: "test", expiresAt: .distantFuture))
    }

    @Test func onlyLastPageAdvancesCursorAndDeltaDoesNotStartAtPageOne() async throws {
        let http = FakeTransport()
        http.on("GET", path, body: #"{"parcels":[{"shipmentNumber":"A","status":"CONFIRMED"}],"more":true,"updatedUntil":"middle"}"#)
        http.on("GET", "updatedAfter=middle", body: #"""
        {"parcels":[{"shipmentNumber":"A","status":"READY_TO_PICKUP"},{"shipmentNumber":"B","status":"CONFIRMED"}],
         "more":false,"updatedUntil":"2026-12-01T09:00:00.123+01:00"}
        """#)
        http.on("GET", "updatedAfter=2026-12-01T09%3A00%3A00.123%2B01%3A00", body: #"""
        {"parcels":[{"shipmentNumber":"A","status":"DELIVERED"}],"more":false,"updatedUntil":"next"}
        """#)
        let account = context(http)
        let full = try await provider.fetchChanges(account, outgoing: false, updatedAfter: nil, endpoint: nil)
        #expect(full.isFull && full.endpoint == "incoming")
        #expect(full.parcels.map(\.status) == [.readyForPickup, .created])
        #expect(full.updatedUntil == "2026-12-01T09:00:00.123+01:00")
        let delta = try await provider.fetchChanges(account, outgoing: false, updatedAfter: full.updatedUntil, endpoint: full.endpoint)
        #expect(!delta.isFull && delta.updatedUntil == "next")
        #expect(delta.parcels.map(\.status) == [.delivered])
        #expect(http.requests.count == 3)
    }

    @Test func sentListChangesAddressWithoutReusingAnotherVersionsCursor() async throws {
        let http = FakeTransport()
        http.on("GET", "/v2/parcels/sent", status: 404)
        http.on("GET", "/v4/parcels/sent", body: #"{"parcels":[{"shipmentNumber":"S"}],"updatedUntil":"new"}"#)
        http.on("GET", "/v4/parcels/sent?updatedAfter=new", body: #"{"parcels":[],"more":false,"updatedUntil":"new"}"#)
        let account = context(http)
        let first = try await provider.fetchChanges(account, outgoing: true, updatedAfter: "old", endpoint: "0")
        #expect(first.isFull && first.endpoint == "1")
        #expect(first.parcels.first?.direction == .outgoing)
        let next = try await provider.fetchChanges(account, outgoing: true, updatedAfter: first.updatedUntil, endpoint: first.endpoint)
        #expect(next.parcels.isEmpty && !next.isFull)
        #expect(http.requests.map(\.url.path) == ["/v2/parcels/sent", "/v4/parcels/sent", "/v4/parcels/sent"])
        #expect(http.requests.map(\.url.query) == ["updatedAfter=old", nil, "updatedAfter=new"])
    }

    @Test func noCursorGuessFromDeviceClockOrFromAnotherDirection() async throws {
        let http = FakeTransport()
        http.on("GET", path, body: #"[{"shipmentNumber":"A"}]"#)
        let result = try await provider.fetchChanges(context(http), outgoing: false, updatedAfter: "sent", endpoint: "0")
        #expect(result.isFull && result.updatedUntil == nil)
        #expect(http.requests.first?.url.query == nil)
    }

    @Test func emptyDeltaKeepsKnownCursorWithoutMovingItForward() async throws {
        let http = FakeTransport()
        http.on("GET", path, body: #"{"parcels":[],"more":false}"#)
        let result = try await provider.fetchChanges(context(http), outgoing: false, updatedAfter: "known", endpoint: "incoming")
        #expect(!result.isFull && result.updatedUntil == "known")
        #expect(http.requests.map(\.url.query) == ["updatedAfter=known"])
    }

    @Test(arguments: [400, 410, 422])
    func expiredCursorTriggersOneFullFetch(code: Int) async throws {
        let http = FakeTransport()
        http.on("GET", path, body: #"{"parcels":[],"updatedUntil":"replacement","more":false}"#)
        http.on("GET", "updatedAfter=expired", status: code)
        let result = try await provider.fetchChanges(context(http), outgoing: false, updatedAfter: "expired", endpoint: "incoming")
        #expect(result.isFull && result.updatedUntil == "replacement")
        #expect(http.requests.map(\.url.query) == ["updatedAfter=expired", nil])
    }

    @Test(arguments: [401, 403, 429, 500])
    func otherErrorsDoNotTriggerFullDownload(code: Int) async {
        let http = FakeTransport()
        http.on("GET", path, status: code)
        await #expect(throws: (any Error).self) {
            try await provider.fetchChanges(context(http), outgoing: false, updatedAfter: "saved", endpoint: "incoming")
        }
        #expect(http.requests.count == 1)
    }

    @Test func rejectedContinuationNeverRestartsTheList() async {
        let http = FakeTransport()
        http.on("GET", path, body: #"{"parcels":[{"shipmentNumber":"A"}],"more":true,"updatedUntil":"second"}"#)
        http.on("GET", "updatedAfter=second", status: 400)
        await #expect(throws: (any Error).self) {
            try await provider.fetchChanges(context(http), outgoing: false, updatedAfter: "first", endpoint: "incoming")
        }
        #expect(http.requests.map(\.url.query) == ["updatedAfter=first", "updatedAfter=second"])
    }

    @Test(arguments: [
        #"{}"#, #"{"parcels":null}"#, #"{"parcels":[{"status":"DELIVERED"}]}"#,
        #"{"parcels":[],"more":true,"updatedUntil":"next"}"#,
        #"{"parcels":[{"shipmentNumber":"A"}],"more":true}"#,
        #"{"parcels":[{"shipmentNumber":"B"}],"more":true,"updatedUntil":"same"}"#,
        #"{"parcels":[],"more":"bad"}"#, #"{"parcels":[],"updatedUntil":true}"#
    ])
    func invalidPagesCannotAdvanceCursor(body: String) async {
        let http = FakeTransport()
        http.on("GET", path, body: body)
        await #expect(throws: HTTPError.invalidResponse) {
            try await provider.fetchChanges(context(http), outgoing: false, updatedAfter: "same", endpoint: "incoming")
        }
        #expect(http.requests.count == 1)
    }

    @Test func incompleteBaselineIsNotAnAuthoritativeList() async {
        let http = FakeTransport()
        http.add { request in
            let page = (FormEncoding.queryItems(of: request.url)["updatedAfter"].flatMap(Int.init) ?? 0) + 1
            let body = #"{"parcels":[{"shipmentNumber":"P\#(page)"}],"more":true,"updatedUntil":"\#(page)"}"#
            return HTTPResponse(status: 200, url: request.url, body: Data(body.utf8))
        }
        await #expect(throws: HTTPError.invalidResponse) {
            try await provider.fetchChanges(context(http), outgoing: false, updatedAfter: nil, endpoint: nil)
        }
        #expect(http.requests.count == InPostProvider.maxPages)
    }
}
