import Foundation
import ParcelKit
import Testing
@testable import ParcelBridge

private actor RedirectFixture: HTTPTransport {
    var hits = 0

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        hits += 1
        return HTTPResponse(status: 307, url: request.url, headers: ["Location": "http://example.invalid/insecure"])
    }
}

@Test func refusesCleartextAndUserInfoBeforeSending() async throws {
    let fixture = RedirectFixture()
    let transport = AndroidHTTPS(upstream: fixture)
    for address in ["http://example.invalid", "https://name:password@example.invalid", "file:///test"] {
        let url = try #require(URL(string: address))
        await #expect(throws: HTTPError.invalidResponse) { try await transport.send(.get(url)) }
    }
    #expect(await fixture.hits == 0)
}

@Test func refusesTLSRedirectDowngrade() async throws {
    let fixture = RedirectFixture()
    let session = HTTPSession(transport: AndroidHTTPS(upstream: fixture))
    let url = try #require(URL(string: "https://example.invalid"))
    await #expect(throws: HTTPError.invalidResponse) {
        try await session.send(.get(url), redirects: .follow(max: 3))
    }
    #expect(await fixture.hits == 1)
}

@Test func pickupTimesFollowWarsawDaylightSaving() throws {
    let calendar = TolerantDate.warsawCalendar
    let winter = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1)))
    let summer = try #require(calendar.date(from: DateComponents(year: 2027, month: 7, day: 1)))
    #expect(calendar.timeZone.secondsFromGMT(for: winter) == 3600)
    #expect(calendar.timeZone.secondsFromGMT(for: summer) == 7200)
}
