import Foundation
import Testing
import ParcelKit
@testable import ParcelAppCore

@MainActor
struct AllegroPartialTests {
    private actor Server: HTTPTransport {
        private var pages: [String: String] = [:]

        func setPages(first: String, second: String) {
            pages = ["QXLSESSID=first": first, "QXLSESSID=second": second]
        }

        func send(_ request: HTTPRequest) async throws -> HTTPResponse {
            guard let cookie = request.headers["Cookie"], let page = pages[cookie] else {
                throw HTTPError.invalidResponse
            }
            let path = "/myorder-api/myorders"
            let body: String
            if request.url.path == path {
                body = page
            } else if request.url.path.hasPrefix(path + "/") {
                body = #"{"myorders":[]}"#
            } else {
                throw HTTPError.invalidResponse
            }
            return HTTPResponse(status: 200, url: request.url, body: Data(body.utf8))
        }
    }

    @Test(arguments: [#"{"groupId":"missing-orders"}"#, #"{"myorders":[{}]}"#, #"{"myorders":[{"id":" "}]}"#])
    func partialPageProtectsOnlyTheAffectedAccount(_ malformedGroup: String) async throws {
        let harness = Harness()
        let server = Server()
        var deps = harness.deps
        deps.engine.transport = server
        deps.engine.providerFor = { _ in AllegroProvider() }
        let store = AppStore(deps: deps, hasPro: true)
        let a = try harness.addAccount(store, carrier: .allegro)
        let b = try harness.addAccount(store, carrier: .allegro, phone: "600100201", alias: "Firma")
        harness.secrets.save(AccountSecrets(cookies: ["QXLSESSID": "first"]), for: a.id)
        harness.secrets.save(AccountSecrets(cookies: ["QXLSESSID": "second"]), for: b.id)

        await server.setPages(
            first: #"{"orderGroups":[{"myorders":[{"id":"A1","delivery":{"status":"NEW"}},{"id":"A2"}]}]}"#,
            second: #"{"orderGroups":[{"myorders":[{"id":"B1"}]}]}"#)
        let baseline = await store.refresh(reason: .manual)
        #expect(baseline.failures == 0)
        #expect(store.tracked("allegro:order-A1")?.parcel.rawStatus == "NEW")
        #expect(store.tracked("allegro:order-A2")?.accountIDs == [a.id])
        #expect(store.tracked("allegro:order-B1")?.accountIDs == [b.id])

        // A2 mogło trafić do uszkodzonej grupy. Kompletna odpowiedź drugiego konta potwierdza zniknięcie B1.
        harness.clock.advance(180)
        let secondPage = #"{"orderGroups":[{"myorders":[{"id":"B2"}]}]}"#
        await server.setPages(first: """
            {"orderGroups":[
              {"myorders":[{"id":"A1","delivery":{"status":"SENT"}}]},
              \(malformedGroup),
              {"myorders":[{"id":"A3"}]}
            ]}
            """, second: secondPage)
        let mixed = await store.refresh(reason: .manual)
        #expect(mixed.accountsChecked == 2)
        #expect(mixed.failures == 0)
        #expect(store.syncState(a.id).lastError == nil)
        #expect(store.tracked("allegro:order-A1")?.parcel.rawStatus == "SENT")
        #expect(store.tracked("allegro:order-A2")?.accountIDs == [a.id])
        #expect(store.tracked("allegro:order-A3")?.accountIDs == [a.id])
        #expect(store.tracked("allegro:order-B1") == nil)
        #expect(store.tracked("allegro:order-B2")?.accountIDs == [b.id])
        #expect(store.parcels.count == 4)

        harness.clock.advance(180)
        await server.setPages(first: #"{"orderGroups":[]}"#, second: secondPage)
        let complete = await store.refresh(reason: .manual)
        #expect(complete.accountsChecked == 2)
        #expect(complete.failures == 0)
        #expect(store.parcels.map(\.id) == ["allegro:order-B2"])
    }
}
