import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Źródło losowości — wstrzykiwane, żeby testy były deterministyczne.
public protocol RandomSource: Sendable {
    func bytes(_ count: Int) -> [UInt8]
}

public struct SystemRandomSource: RandomSource {
    public init() {}

    public func bytes(_ count: Int) -> [UInt8] {
        var generator = SystemRandomNumberGenerator()
        return (0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) }
    }
}

extension RandomSource {
    /// 32 znaki szesnastkowe (jak `uuid4().hex` w Pythonie).
    public func hexID() -> String {
        Hex.encode(bytes(16))
    }

    /// UUID v4 z myślnikami, małymi literami.
    public func uuidString() -> String {
        var raw = bytes(16)
        raw[6] = (raw[6] & 0x0f) | 0x40
        raw[8] = (raw[8] & 0x3f) | 0x80
        let hex = Hex.encode(raw)
        let chars = Array(hex)
        return [chars[0..<8], chars[8..<12], chars[12..<16], chars[16..<20], chars[20..<32]]
            .map { String($0) }
            .joined(separator: "-")
    }

    public func urlSafeToken(byteCount: Int) -> String {
        Base64URL.encode(bytes(byteCount))
    }
}

/// Parametry PKCE (RFC 7636, metoda S256).
public struct PKCE: Sendable, Equatable, Codable {
    public let verifier: String
    public let challenge: String

    public init(verifier: String) {
        self.verifier = verifier
        self.challenge = Base64URL.encode(SHA256.hash(verifier.utf8))
    }

    public init(random: RandomSource, byteCount: Int = 48) {
        self.init(verifier: Base64URL.encode(random.bytes(byteCount)))
    }
}

/// Odczyt claimów JWT bez weryfikacji podpisu (potrzebne tylko `exp` i `phone`).
public enum JWT {
    public static func claims(_ token: String) -> JSONValue {
        let parts = token.split(separator: ".")
        guard parts.count >= 2, let data = Base64URL.decode(String(parts[1])) else { return .null }
        return (try? JSONValue.parse(data)) ?? .null
    }

    public static func expiry(_ token: String) -> Date? {
        guard let exp = claims(token)["exp"].double, exp > 0 else { return nil }
        return Date(timeIntervalSince1970: exp)
    }
}

/// Proof-of-work Altcha wymagany przez logowanie DHL.
public enum AltchaSolver {
    public struct Challenge: Sendable, Equatable {
        public var algorithm: String
        public var challenge: String
        public var salt: String
        public var signature: String
        public var maxNumber: Int

        public init(algorithm: String, challenge: String, salt: String, signature: String, maxNumber: Int) {
            self.algorithm = algorithm
            self.challenge = challenge
            self.salt = salt
            self.signature = signature
            self.maxNumber = maxNumber
        }

        public init?(json: JSONValue) {
            guard let challenge = json["challenge"].text, let salt = json["salt"].string,
                  let signature = json["signature"].string else { return nil }
            self.algorithm = json["algorithm"].text ?? "SHA-256"
            self.challenge = challenge
            self.salt = salt
            self.signature = signature
            self.maxNumber = json.first("maxnumber", "maxNumber").int ?? 1_000_000
        }
    }

    /// Szuka `n`, dla którego `sha256(salt + n)` równa się wyzwaniu.
    public static func solve(_ challenge: Challenge) -> Int? {
        guard challenge.algorithm.uppercased() == "SHA-256", challenge.maxNumber >= 0 else { return nil }
        let target = challenge.challenge.lowercased()
        let saltBytes = Array(challenge.salt.utf8)
        for number in 0...challenge.maxNumber {
            if number % 4096 == 0, Task.isCancelled { return nil }
            if digestHex(saltBytes + Array(String(number).utf8)) == target {
                return number
            }
        }
        return nil
    }

    /// Ładunek `captcha-payload`: base64 z JSON-a z rozwiązaniem.
    public static func payload(for challenge: Challenge, number: Int) -> String {
        let json: JSONValue = [
            "algorithm": .string(challenge.algorithm),
            "challenge": .string(challenge.challenge),
            "number": .int(Int64(number)),
            "salt": .string(challenge.salt),
            "signature": .string(challenge.signature),
        ]
        return json.serialized().base64EncodedString()
    }

    /// Na platformach Apple pętla używa CryptoKit (szybciej); wynik jest identyczny z czystym Swiftem.
    static func digestHex(_ bytes: [UInt8]) -> String {
        #if canImport(CryptoKit)
        return Hex.encode(CryptoKit.SHA256.hash(data: bytes))
        #else
        return Hex.encode(SHA256.hash(bytes))
        #endif
    }
}
