#if canImport(CryptoKit) && canImport(CommonCrypto)
import Foundation
import CryptoKit
import CommonCrypto
import Security

/// MPB1 is a JSON string, disjoint from the legacy configuration object.
/// Both adapters authenticate the version, mode and salt. Never accept KDF
/// parameters from a document. Run password derivation off the main actor.
public struct BackupCipher: Sendable {
    public enum Mode: UInt8, Sendable {
        case password = 1, recovery = 2
    }

    private static let prefix = "MPB1."
    public static let maxBytes = 6_000_000
    private let header: Data
    private let key: SymmetricKey
    public let mode: Mode

    private static func random(_ size: Int) throws -> Data {
        var bytes = Data(count: size)
        let result = bytes.withUnsafeMutableBytes { raw in
            SecRandomCopyBytes(kSecRandomDefault, size, raw.baseAddress!)
        }
        guard result == errSecSuccess else { throw StoreError.importFailed }
        return bytes
    }

    public static func recoveryKey() throws -> String {
        try random(32).map { String(format: "%02X", $0) }.joined()
    }

    public static func validPassword(_ input: String) -> Bool {
        let text = input.precomposedStringWithCanonicalMapping
        return text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count >= 15
            && text.utf8.count <= 512 && Set(text.unicodeScalars).count >= 5
    }

    public init(mode: Mode, input: String, salt: Data? = nil) throws {
        let salt = try salt ?? Self.random(16)
        guard salt.count == 16, input.utf8.count <= 1024 else { throw StoreError.importFailed }
        let text: String
        switch mode {
        case .password:
            guard Self.validPassword(input) else { throw StoreError.importFailed }
            text = input.precomposedStringWithCanonicalMapping
        case .recovery:
            text = input.filter { !$0.isWhitespace && $0 != "-" }.uppercased()
            guard text.utf8.count == 64, text.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) })
            else { throw StoreError.importFailed }
        }
        var derived = Data(count: 32)
        defer { derived.resetBytes(in: 0..<32) }
        let status = derived.withUnsafeMutableBytes { out in
            salt.withUnsafeBytes { bytes in
                text.withCString { chars in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), chars, text.utf8.count,
                        bytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000,
                        out.bindMemory(to: UInt8.self).baseAddress, 32)
                }
            }
        }
        guard status == kCCSuccess else { throw StoreError.importFailed }
        self.mode = mode
        header = Data([mode.rawValue]) + salt
        key = SymmetricKey(data: derived)
    }

    // Only the device-bound Keychain may store this representation.
    public var localKey: Data { key.withUnsafeBytes { header + Data($0) } }

    public init(localKey: Data) throws {
        guard localKey.count == 49, let mode = Mode(rawValue: localKey[0]) else { throw StoreError.importFailed }
        self.mode = mode
        header = localKey.prefix(17)
        key = SymmetricKey(data: localKey.suffix(32))
    }

    private var aad: Data { Data(Self.prefix.utf8) + header }

    public func seal(_ payload: Data) throws -> Data {
        guard !payload.isEmpty, payload.count <= 4_000_000,
              let box = try AES.GCM.seal(payload, using: key, authenticating: aad).combined
        else { throw StoreError.importFailed }
        let encoded = (header + box).base64EncodedString()
        return Data(("\"" + Self.prefix + encoded + "\"").utf8)
    }

    private static func unpack(_ file: Data) throws -> (Mode, Data) {
        let start = Data(("\"" + prefix).utf8)
        guard file.count <= maxBytes, file.starts(with: start), file.last == 34,
              let bytes = Data(base64Encoded: file.dropFirst(start.count).dropLast()),
              bytes.count > 45, bytes.count <= 4_000_045, let mode = Mode(rawValue: bytes[0])
        else { throw StoreError.importFailed }
        return (mode, bytes)
    }

    public static func mode(of file: Data) throws -> Mode { try unpack(file).0 }

    public func owns(_ file: Data) -> Bool {
        (try? Self.unpack(file).1.starts(with: header)) == true
    }

    public static func open(_ file: Data, input: String) throws -> Data {
        let (mode, bytes) = try unpack(file)
        let cipher = try Self(mode: mode, input: input, salt: Data(bytes[1..<17]))
        let box = try AES.GCM.SealedBox(combined: bytes.dropFirst(17))
        return try AES.GCM.open(box, using: cipher.key, authenticating: cipher.aad)
    }
}
#endif
