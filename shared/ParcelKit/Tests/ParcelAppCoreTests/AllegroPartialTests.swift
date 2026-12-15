import Foundation
import Testing
import ParcelKit
@testable import ParcelAppCore

@MainActor
struct AllegroPartialTests {
    private actor Server: HTTPTransport {
        private var pages: [String: String] = [:]
        private var packages: String?
        private(set) var packageRequests: [HTTPRequest] = []
        private(set) var orderRequests: [HTTPRequest] = []

        func setPages(first: String, second: String, packages: String? = nil) {
            pages = ["QXLSESSID=first": first, "QXLSESSID=second": second]
            self.packages = packages
        }

        func send(_ request: HTTPRequest) async throws -> HTTPResponse {
            if request.url.path == "/users" {
                let valid = request.headers["Cookie"] != "QXLSESSID=guest"
                let body = #"{"accounts":{"allegro":{"login":"account"}}}"#
                return HTTPResponse(status: valid ? 200 : 401, url: request.url, body: Data(body.utf8))
            }
            if request.url.path == "/packages" {
                packageRequests.append(request)
                guard let packages else { throw HTTPError.invalidResponse }
                return HTTPResponse(status: 200, url: request.url, body: Data(packages.utf8))
            }
            guard let cookie = request.headers["Cookie"], let page = pages[cookie] else {
                throw HTTPError.invalidResponse
            }
            let path = "/myorder-api/myorders"
            orderRequests.append(request)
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

    @Test func businessSelectionIsLocalToOneVerifiedLoginAndAppliesToAllItsRequests() async throws {
        let server = Server()
        let (harness, store, a, b) = try makeAccounts(server)
        let engine = store.deps.engine
        let login = try engine.beginLogin(carrier: .allegro, profileID: a.profileID, login: a.login, existingAccountID: a.id)
        let guest = try await engine.completeCookieLogin(login, cookie: "guest", allegroBusiness: true)
        #expect(guest == nil)
        #expect(harness.secrets.secrets(for: a.id)?.isAllegroBusiness == false)
        let result = try await engine.completeCookieLogin(login, cookie: "first", allegroBusiness: true)
        #expect(result == "account")
        #expect(harness.secrets.secrets(for: a.id)?.isAllegroBusiness == true)
        #expect(harness.secrets.secrets(for: b.id)?.isAllegroBusiness == false)

        await server.setPages(first: #"{"orderGroups":[{"myorders":[{"id":"FIRM"}]}]}"#, second: #"{"orderGroups":[]}"#)
        let report = await store.refresh(reason: .manual)
        #expect(report.failures == 0)
        #expect(store.tracked("allegro:order-FIRM")?.parcel.manageURL?.host == "business.allegro.pl")
        let requests = await server.orderRequests
        let firm = requests.filter { $0.headers["Cookie"] == "QXLSESSID=first" }
        #expect(firm.count == 2)
        #expect(firm.allSatisfy { $0.headers["Referer"] == "https://business.allegro.pl/" })
        let personal = try #require(requests.first { $0.headers["Cookie"] == "QXLSESSID=second" })
        #expect(personal.headers["Referer"] == "https://allegro.pl/")
        #expect(personal.headers["Origin"] == nil)

        harness.clock.advance(180)
        await server.setPages(first: #"{"viewMode":"REGISTERED","total":1}"#, second: #"{"orderGroups":[]}"#,
                              packages: #"{"packages":[{"delivery":{"waybill":"AD123","carrierId":"ALLEGRO"}}]}"#)
        _ = await store.refresh(reason: .manual)
        let package = try #require(await server.packageRequests.first)
        #expect(package.headers["Origin"] == "https://business.allegro.pl")
        #expect(store.tracked("allegro:AD123")?.parcel.manageURL?.host == "business.allegro.pl")
        let again = try engine.beginLogin(carrier: .allegro, profileID: a.profileID, login: a.login, existingAccountID: a.id)
        _ = try await engine.completeCookieLogin(again, cookie: "first")
        #expect(harness.secrets.secrets(for: a.id)?.isAllegroBusiness == false)
    }

    private func makeAccounts(_ server: Server) throws -> (Harness, AppStore, CarrierAccount, CarrierAccount) {
        let harness = Harness()
        var deps = harness.deps
        deps.engine.transport = server
        deps.engine.providerFor = { _ in AllegroProvider() }
        let store = AppStore(deps: deps, hasPro: true)
        let a = try harness.addAccount(store, carrier: .allegro)
        let b = try harness.addAccount(store, carrier: .allegro, phone: "600100201", alias: "Firma")
        harness.secrets.save(AccountSecrets(cookies: ["QXLSESSID": "first"]), for: a.id)
        harness.secrets.save(AccountSecrets(cookies: ["QXLSESSID": "second"]), for: b.id)
        return (harness, store, a, b)
    }

    @Test func missingOrderListUsesMyPackagesOnlyForTheAffectedSession() async throws {
        let server = Server()
        let (harness, store, a, b) = try makeAccounts(server)
        await server.setPages(
            first: #"{"orderGroups":[{"myorders":[{"id":"A1"}]}]}"#,
            second: #"{"orderGroups":[{"myorders":[{"id":"B1"}]}]}"#)
        let baseline = await store.refresh(reason: .manual)
        #expect(baseline.failures == 0)
        #expect(store.tracked("allegro:order-A1")?.accountIDs == [a.id])
        #expect(store.tracked("allegro:order-B1")?.accountIDs == [b.id])
        #expect(await server.packageRequests.isEmpty)

        harness.clock.advance(180)
        await server.setPages(
            first: #"{"viewMode":"REGISTERED","total":1,"offset":0}"#,
            second: #"{"orderGroups":[{"myorders":[{"id":"B2"}]}]}"#,
            packages: #"{"packages":[{"delivery":{"carrierId":"DPD","waybill":"5555555555555","status":"IN_TRANSIT"}}]}"#)
        let refreshed = await store.refresh(reason: .manual)
        #expect(refreshed.accountsChecked == 2)
        #expect(refreshed.failures == 0)
        let requests = await server.packageRequests
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(request.method == "GET")
        #expect(request.url.absoluteString == "https://edge.allegro.pl/packages")
        #expect(request.headers["Cookie"] == "QXLSESSID=first")

        // „Moje przesyłki” uzupełniają A1. Pełna lista drugiego konta zastępuje B1 przez B2.
        #expect(store.tracked("allegro:order-A1")?.accountIDs == [a.id])
        let dpd = try #require(store.tracked("dpd:5555555555555"))
        #expect(dpd.accountIDs == [a.id])
        #expect(dpd.parcel.status == .inTransit)
        #expect(store.tracked("allegro:order-B1") == nil)
        #expect(store.tracked("allegro:order-B2")?.accountIDs == [b.id])
        #expect(store.parcels.count == 3)
        #expect(store.syncState(a.id).parcelCount == 2)
        #expect(store.syncState(b.id).parcelCount == 1)
    }

    @Test(arguments: [#"{"groupId":"missing-orders"}"#, #"{"myorders":[{}]}"#, #"{"myorders":[{"id":" "}]}"#])
    func partialPageProtectsOnlyTheAffectedAccount(_ malformedGroup: String) async throws {
        let server = Server()
        let (harness, store, a, b) = try makeAccounts(server)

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
