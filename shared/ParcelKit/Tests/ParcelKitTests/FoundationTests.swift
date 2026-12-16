import Foundation
import Testing
@testable import ParcelKit

@Suite struct CryptoTests {
    @Test func sha256KnownVectors() {
        #expect(SHA256.hexDigest("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(SHA256.hexDigest("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(SHA256.hexDigest("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")
            == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        #expect(SHA256.hexDigest(String(repeating: "a", count: 1000))
            == "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
    }

    @Test func hmacRFC4231() {
        let code = HMACSHA256.authenticationCode(key: Array("Jefe".utf8), message: Array("what do ya want for nothing?".utf8))
        #expect(Hex.encode(code) == "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")
        let longKey = [UInt8](repeating: 0xaa, count: 131)
        let code2 = HMACSHA256.authenticationCode(key: longKey, message: Array("Test Using Larger Than Block-Size Key - Hash Key First".utf8))
        #expect(Hex.encode(code2) == "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54")
    }

    @Test func pkceRFC7636Vector() {
        let pkce = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        #expect(pkce.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func base64URLRoundTrip() {
        let bytes: [UInt8] = [0xfb, 0xff, 0xfe, 0x00, 0x01]
        let encoded = Base64URL.encode(bytes)
        #expect(!encoded.contains("+") && !encoded.contains("/") && !encoded.contains("="))
        #expect(Base64URL.decode(encoded) == Data(bytes))
    }

    @Test func jwtClaims() {
        let token = makeJWT(["exp": 1_900_000_000, "phone": "600100200"])
        #expect(JWT.claims(token)["phone"].string == "600100200")
        #expect(JWT.expiry(token) == Date(timeIntervalSince1970: 1_900_000_000))
        #expect(JWT.expiry("garbage") == nil)
    }

    @Test func altchaSolvesChallenge() {
        let salt = "abc123?expires=99"
        let number = 4321
        let challenge = AltchaSolver.Challenge(
            algorithm: "SHA-256", challenge: SHA256.hexDigest("\(salt)\(number)"), salt: salt, signature: "sig", maxNumber: 10_000
        )
        #expect(AltchaSolver.solve(challenge) == number)
        let payload = AltchaSolver.payload(for: challenge, number: number)
        let decoded = try? JSONValue.parse(Data(base64Encoded: payload) ?? Data())
        #expect(decoded?["number"].int == number)
        #expect(decoded?["salt"].string == salt)
        #expect(decoded?["signature"].string == "sig")
        let unsolvable = AltchaSolver.Challenge(algorithm: "SHA-256", challenge: String(repeating: "0", count: 64), salt: "x", signature: "s", maxNumber: 50)
        #expect(AltchaSolver.solve(unsolvable) == nil)
    }

    @Test func randomHelpers() {
        let random = SystemRandomSource()
        #expect(random.hexID().count == 32)
        let uuid = random.uuidString()
        #expect(uuid.count == 36)
        #expect(Array(uuid)[14] == "4")
    }
}

@Suite struct DateTests {
    private func utc(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0, _ s: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
    }

    @Test func isoWithZone() {
        #expect(TolerantDate.parse("2026-12-08T10:15:30Z") == utc(2026, 12, 8, 10, 15, 30))
        let fractional = TolerantDate.parse("2026-12-08T10:15:30.123Z")
        #expect(abs((fractional?.timeIntervalSince(utc(2026, 12, 8, 10, 15, 30)) ?? 0) - 0.123) < 0.0005)
        #expect(TolerantDate.parse("2026-12-08T10:15:30+01:00") == utc(2026, 12, 8, 9, 15, 30))
        #expect(TolerantDate.parse("2026-12-08T10:15:30+0100") == utc(2026, 12, 8, 9, 15, 30))
        #expect(TolerantDate.parse("2026-07-08T10:15:30-02:30") == utc(2026, 7, 8, 12, 45, 30))
    }

    @Test func zonelessIsWarsawTime() {
        // Zima: UTC+1, lato: UTC+2.
        #expect(TolerantDate.parse("2026-12-08 10:15") == utc(2026, 12, 8, 9, 15))
        #expect(TolerantDate.parse("2026-07-08T10:15:00") == utc(2026, 7, 8, 8, 15))
        #expect(TolerantDate.parse("2026-12-08") == utc(2026, 12, 7, 23, 0))
    }

    @Test func polishFormats() {
        #expect(TolerantDate.parse("08-12-2026, 14:05") == utc(2026, 12, 8, 13, 5))
        #expect(TolerantDate.parse("8.12.2026 14:05") == utc(2026, 12, 8, 13, 5))
    }

    @Test func compactAndEpoch() {
        #expect(TolerantDate.parseCompact("20261208", time: "140500") == utc(2026, 12, 8, 13, 5))
        #expect(TolerantDate.parse("1800000000") == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(TolerantDate.parse("1800000000000") == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(JSONValue.int(1_800_000_000).date == Date(timeIntervalSince1970: 1_800_000_000))
    }

    @Test func rejectsGarbage() {
        #expect(TolerantDate.parse("") == nil)
        #expect(TolerantDate.parse("jutro") == nil)
        #expect(TolerantDate.parse("2026-13-40") == nil)
    }
}

@Suite struct JSONTests {
    @Test func parsesTypesDistinctly() throws {
        let json = try JSONValue.parse(#"{"a":true,"b":1,"c":1.5,"d":"x","e":null,"f":[1,"2"],"g":{"h":0}}"#)
        #expect(json["a"] == .bool(true))
        #expect(json["b"] == .int(1))
        #expect(json["c"] == .double(1.5))
        #expect(json["d"].string == "x")
        #expect(json["e"].isNull)
        #expect(json["f"].array.count == 2)
        #expect(json["f"][1].int == 2)
        #expect(json["g"]["h"].bool == false)
        #expect(json["missing"]["deeper"][3].isNull)
    }

    @Test func pathsAndFallbacks() throws {
        let json = try JSONValue.parse(#"{"delivery":{"point":{"name":"WAW01"}},"pin":" ","items":[{"x":1}]}"#)
        #expect(json.at("delivery.point.name").string == "WAW01")
        #expect(json.first("delivery_point.name", "delivery.point.name").string == "WAW01")
        #expect(json["pin"].text == nil)
        #expect(json.list(under: ["packages", "items"]).count == 1)
        let nested = try JSONValue.parse(#"{"data":{"data":[{"id":1},{"id":2}]}}"#)
        #expect(nested.deepList(under: ["data", "shipments", "items"]).count == 2)
    }

    @Test func serializesNullsAndSortsKeys() {
        let body: JSONValue = ["sent": nil, "alias": nil]
        #expect(body.serializedString == #"{"alias":null,"sent":null}"#)
    }

    @Test func mergeOverlaysNonNull() throws {
        let base = try JSONValue.parse(#"{"a":1,"b":2}"#)
        let overlay = try JSONValue.parse(#"{"b":null,"c":3}"#)
        let merged = base.merging(overlay)
        #expect(merged["a"].int == 1 && merged["b"].int == 2 && merged["c"].int == 3)
    }
}

@Suite struct HTTPTests {
    private final class Recorder: HTTPRecorder, @unchecked Sendable {
        private let lock = NSLock()
        private var entry: HTTPLogEntry?
        var last: HTTPLogEntry? { lock.withLock { entry } }
        func record(_ entry: HTTPLogEntry) { lock.withLock { self.entry = entry } }
    }

    @Test func formEncodingMatchesRFC3986() {
        #expect(FormEncoding.escape("a b+c/d=e&f~g-h_i.j") == "a%20b%2Bc%2Fd%3De%26f~g-h_i.j")
        #expect(FormEncoding.escape("zażółć") == "za%C5%BC%C3%B3%C5%82%C4%87")
        // Adres zwrotny GLS jest już zakodowany i ma zostać zakodowany ponownie.
        #expect(FormEncoding.escape("msauth://pl.gls.mygls/9H%2B2MXEWxpwphWNe%2Bd%2Fxmm9CpFw%3D")
            == "msauth%3A%2F%2Fpl.gls.mygls%2F9H%252B2MXEWxpwphWNe%252Bd%252Fxmm9CpFw%253D")
        #expect(FormEncoding.encode([("a", "1"), ("b", "x y")]) == "a=1&b=x%20y")
    }

    @Test func queryItemsOfCustomSchemeURL() throws {
        let url = try #require(URL(string: "pocztex://auth/redirect?state=abc&code=x%2By"))
        let items = FormEncoding.queryItems(of: url)
        #expect(items["code"] == "x+y")
        #expect(items["state"] == "abc")
    }

    @Test func headersAreCaseInsensitive() {
        var headers: HTTPHeaders = ["Content-Type": "application/json"]
        #expect(headers["content-type"] == "application/json")
        headers["CONTENT-TYPE"] = "text/plain"
        #expect(headers.entries.count == 1)
        headers.add("Set-Cookie", "a=1")
        headers.add("set-cookie", "b=2")
        #expect(headers.values(for: "SET-COOKIE") == ["a=1", "b=2"])
    }

    @Test func setCookieSplitSurvivesExpiresComma() {
        let folded = "a=1; Expires=Wed, 21 Oct 2026 07:28:00 GMT; Path=/, b=2; HttpOnly, c=3"
        #expect(SetCookieParser.split(folded) == ["a=1; Expires=Wed, 21 Oct 2026 07:28:00 GMT; Path=/", " b=2; HttpOnly", " c=3"]
            .map { $0.trimmingCharacters(in: .whitespaces) })
        let cookie = SetCookieParser.parse("sid=abc; Domain=.example.com; Path=/; Max-Age=0")
        #expect(cookie?.name == "sid" && cookie?.domain == "example.com" && cookie?.isExpired == true)
    }

    @Test func sessionCollectsCookiesAndFollowsRedirects() async throws {
        let transport = FakeTransport()
        transport.on("GET", "https://a.example/start", status: 302,
                     headers: ["Location": "/next", "Set-Cookie": "sid=1; Path=/"])
        transport.on("GET", "https://a.example/next", status: 302,
                     headers: ["Location": "myapp://done?code=42"])
        let session = HTTPSession(transport: transport, defaultHeaders: ["User-Agent": "Test"], usesCookies: true)
        let response = try await session.send(.get(URL(string: "https://a.example/start")!), redirects: .follow(max: 5))
        #expect(response.status == 302)
        #expect(response.location?.scheme == "myapp")
        #expect(FormEncoding.queryItems(of: response.location!)["code"] == "42")
        let second = transport.requests[1]
        #expect(second.headers["Cookie"] == "sid=1")
        #expect(second.headers["User-Agent"] == "Test")
    }

    @Test func sessionPostBecomesGetAndDropsAuthorizationOnHostChange() async throws {
        let transport = FakeTransport()
        transport.on("POST", "https://a.example/login", status: 303, headers: ["Location": "https://b.example/home"])
        transport.on("GET", "https://b.example/home", status: 200, body: "ok")
        let session = HTTPSession(transport: transport)
        let request = HTTPRequest.form("POST", URL(string: "https://a.example/login")!, fields: [("u", "x")],
                                       headers: ["Authorization": "Bearer t"])
        let response = try await session.send(request, redirects: .follow(max: 3))
        #expect(response.text == "ok")
        let followed = transport.requests[1]
        #expect(followed.method == "GET" && followed.body == nil)
        #expect(followed.headers["Authorization"] == nil)
    }

    @Test func redirectLimit() async {
        let transport = FakeTransport()
        transport.on("GET", "https://a.example/loop", status: 302, headers: ["Location": "https://a.example/loop"])
        let session = HTTPSession(transport: transport)
        await #expect(throws: HTTPError.tooManyRedirects) {
            _ = try await session.send(.get(URL(string: "https://a.example/loop")!), redirects: .follow(max: 3))
        }
    }

    @Test func redactorMasksSecrets() {
        #expect(Redactor.url(URL(string: "https://x.example/customers/600100200/abc?code=1&state=2")!)
            == "https://x.example/customers/•••200/abc?code=…&state=…")
        let masked = Redactor.text("token eyJhbGciOiJub25lIn0.eyJleHAiOjE5MDAwMDAwMDB9.sig pin 123456")
        #expect(!masked.contains("eyJ"))
        #expect(masked.contains("•••456"))
    }

    @Test func glsLogPreservesRoutesAndStatusWithoutResponseText() async throws {
        let transport = FakeTransport()
        let recorder = Recorder()
        let session = HTTPSession(transport: transport, recorder: recorder)
        let api = "https://mygls.gls-poland.com.pl/api/v1"
        let tracking = api + "/mygls-tracking/tracking/shipment"
        let cases = [
            ("POST", "https://login.gls-group.net/oauth2/v2.0/token?p=private", "/token?p=…"),
            ("POST", api + "/mygls-user/user/session", "/user/session"),
            ("GET", tracking + "/paged?archive=false", "/paged?archive=…"),
            ("GET", tracking + "/details/123eff00-4567-8822-720b-00aabbccddff?archive=false", "/details/‹id›?archive=…"),
            ("GET", tracking + "/details/short%2Fid", "/details/‹id›"),
        ]
        for (method, address, suffix) in cases {
            let url = try #require(URL(string: address))
            transport.on(method, address, status: 403, body: "<html>private</html>")
            let response = try await session.send(HTTPRequest(method: method, url: url))
            #expect(response.text == "<html>private</html>")
            let entry = try #require(recorder.last)
            #expect(entry.status == 403)
            #expect(entry.method == method)
            #expect(entry.url.hasSuffix(suffix))
            #expect(!entry.url.contains("private"))
            #expect(entry.note == nil)
        }
        let other = "https://other.example/details/short"
        transport.on("GET", other, status: 404, body: "not found")
        _ = try await session.send(.get(URL(string: other)!))
        #expect(recorder.last?.url == other)
        #expect(recorder.last?.note == "not found")
    }

    @Test func glsTransportErrorDoesNotExposeURLToEitherLog() async throws {
        struct Failure: HTTPTransport {
            func send(_ request: HTTPRequest) async throws -> HTTPResponse {
                throw HTTPError.transport(request.url.absoluteString)
            }
        }
        let recorder = Recorder()
        let session = HTTPSession(transport: Failure(), recorder: recorder)
        let url = try #require(URL(string: "https://mygls.gls-poland.com.pl/details/private-id?key=private"))
        await #expect(throws: HTTPError.transport("GLS")) {
            _ = try await session.send(.get(url))
        }
        let entry = try #require(recorder.last)
        #expect(entry.url == "https://mygls.gls-poland.com.pl/details/‹id›?key=…")
        #expect(entry.status == nil)
        #expect(entry.note == nil)
        let report = "GET 403 https://mygls.gls-poland.com.pl/details/private-id?key=…"
        #expect(Redactor.maskIdentifiers(report) == "GET 403 https://mygls.gls-poland.com.pl/details/‹id›?key=…")
    }

    @Test func deviceIDsAreRemovedBeforeMaskingNumbersAndOnReportExport() throws {
        let device = "aBcd0123456789012345ABCDEFfedcba"
        let url = try #require(URL(string: "https://x.example/customers/600100200/\(device)/shipments/123456789?key=private"))
        #expect(Redactor.url(url) == "https://x.example/customers/•••200/‹id›/shipments/•••789?key=…")
        #expect(Redactor.text("device=\(device) pin 123456") == "device=‹id› pin •••456")

        let report = "Build 1234567890\nGET 200 /customers/•••200/\(device)/shipments\nid=\(String(repeating: "a", count: 32))"
        let safe = Redactor.maskIdentifiers(report)
        #expect(safe == "Build 1234567890\nGET 200 /customers/•••200/‹id›/shipments\nid=‹id›")
        #expect(Redactor.maskIdentifiers(safe) == safe)
    }
}

@Suite struct ModelTests {
    @Test func phoneNormalization() {
        #expect(PhoneNumber.normalize("+48 600-100-200") == "600100200")
        #expect(PhoneNumber.normalize("0048600100200") == "600100200")
        #expect(PhoneNumber.normalize("600 100 200") == "600100200")
        #expect(PhoneNumber.isValid("48600100200"))
        #expect(!PhoneNumber.isValid("12345"))
        #expect(PhoneNumber.formatted("600100200") == "600 100 200")
        #expect(PhoneNumber.masked("600100200") == "••• ••• 200")
    }

    @Test func parcelIdentityAndFinalize() {
        var parcel = Parcel(carrier: .inpost, trackingNumber: "6000 1234-ab")
        #expect(parcel.id == "inpost:60001234AB")
        let older = Date(timeIntervalSince1970: 1_000)
        let newer = Date(timeIntervalSince1970: 2_000)
        parcel.status = .delivered
        parcel.events = [
            TrackingEvent(date: older, title: "Nadana", status: .inTransit),
            TrackingEvent(date: nil, title: "bez daty"),
            TrackingEvent(date: newer, title: "Doręczona", status: .delivered),
        ]
        parcel.pickupCode = "  "
        parcel.pickupPoint = PickupPoint()
        parcel.finalize()
        #expect(parcel.events.first?.title == "Doręczona")
        #expect(parcel.events.last?.title == "bez daty")
        #expect(parcel.statusChangedAt == newer)
        #expect(parcel.shippedAt == older)
        #expect(parcel.deliveredAt == newer)
        #expect(parcel.pickupCode == nil)
        #expect(parcel.pickupPoint == nil)
    }

    @Test func pickupPointAddressLine() {
        let point = PickupPoint(name: "WAW01M", street: "Polna 5", postalCode: "00-001", city: "Warszawa")
        #expect(point.addressLine == "Polna 5, 00-001 Warszawa")
        #expect(PickupPoint(city: "Kraków").addressLine == "Kraków")
    }

    @Test func trackingPageURLs() {
        for carrier in Carrier.allCases where carrier != .other {
            #expect(carrier.trackingPageURL(for: "ABC 123") != nil)
        }
        #expect(Carrier.other.trackingPageURL(for: "x") == nil)
    }
}

@Suite struct StatusTests {
    @Test func carrierTables() {
        #expect(StatusNormalizer.normalize("READY_TO_PICKUP", carrier: .inpost) == .readyForPickup)
        #expect(StatusNormalizer.normalize("ready_to_pickup", carrier: .inpost) == .readyForPickup)
        #expect(StatusNormalizer.normalize("OUT_FOR_DELIVERY", carrier: .inpost) == .outForDelivery)
        #expect(StatusNormalizer.normalize("UNDELIVERED_WRONG_ADDRESS", carrier: .inpost) == .exception)
        #expect(StatusNormalizer.normalize("READY_TO_SEND", carrier: .dpd) == .created)
        #expect(StatusNormalizer.normalize("HANDED_OVER_FOR_DELIVERY_SP", carrier: .dpd) == .outForDelivery)
        #expect(StatusNormalizer.normalize("TT_AWI", carrier: .dhl) == .readyForPickup)
        #expect(StatusNormalizer.normalize("RetrievedFromLocker", carrier: .dhl) == .delivered)
        #expect(StatusNormalizer.normalize("W doręczeniu", carrier: .pocztex) == .outForDelivery)
        #expect(StatusNormalizer.normalize("DELIVEREDPS", carrier: .gls) == .readyForPickup)
        #expect(StatusNormalizer.normalize("DEPOSITED", carrier: .orlen) == .readyForPickup)
        #expect(StatusNormalizer.normalize("AVAILABLE_FOR_PICKUP", carrier: .allegro) == .readyForPickup)
        #expect(StatusNormalizer.normalize(nil, carrier: .inpost) == .unknown)
        #expect(StatusNormalizer.normalize("", carrier: .inpost) == .unknown)
    }

    @Test func genericPolishRules() {
        #expect(StatusNormalizer.generic("Przesyłka doręczona") == .delivered)
        #expect(StatusNormalizer.generic("Wydanie przesyłki do doręczenia") == .outForDelivery)
        #expect(StatusNormalizer.generic("Przekazano do doręczenia") == .outForDelivery)
        #expect(StatusNormalizer.generic("Przesyłka odebrana przez Kuriera") == .inTransit)
        #expect(StatusNormalizer.generic("Odebrano w placówce") == .delivered)
        #expect(StatusNormalizer.generic("Awizo - przesyłka do odbioru w placówce") == .readyForPickup)
        #expect(StatusNormalizer.generic("Próba doręczenia nieudana") == .exception)
        #expect(StatusNormalizer.generic("Zwrot do nadawcy") == .returned)
        #expect(StatusNormalizer.generic("Nadanie") == .inTransit)
        #expect(StatusNormalizer.generic("Przyjęcie przesyłki w oddziale DPD") == .inTransit)
        #expect(StatusNormalizer.generic("Zarejestrowano dane przesyłki, przesyłka jeszcze nie nadana") == .created)
        #expect(StatusNormalizer.generic("Anulowano etykietę") == .cancelled)
    }

    @Test func genericEnglishRules() {
        #expect(StatusNormalizer.generic("Out for delivery") == .outForDelivery)
        #expect(StatusNormalizer.generic("Delivered to parcel locker") == .readyForPickup)
        #expect(StatusNormalizer.generic("Delivered") == .delivered)
        #expect(StatusNormalizer.generic("In transit") == .inTransit)
        #expect(StatusNormalizer.generic("Delivery exception") == .exception)
        #expect(StatusNormalizer.generic("Label created") == .created)
        #expect(StatusNormalizer.generic("pre-transit") == .created)
        #expect(StatusNormalizer.generic("xyz") == .unknown)
    }

    @Test func labelsExistForEveryStatusAndTablesLoad() {
        for status in ParcelStatus.allCases {
            #expect(!StatusNormalizer.label(for: status).isEmpty)
        }
        // Dotyka wszystkich słowników — zdublowany klucz w literale zakończyłby się błędem wykonania.
        #expect(StatusNormalizer.rawLabel("ready_to_pickup", carrier: .inpost)?.contains("Paczkomat") == true)
        #expect(StatusNormalizer.rawLabel("PICKED_UP", carrier: .dpd) == "Odebrana")
        #expect(StatusNormalizer.displayText(raw: "NIEZNANY", carrier: .gls, status: .inTransit) == "W drodze")
        #expect(StatusNormalizer.tables.count >= 8)
    }
}
