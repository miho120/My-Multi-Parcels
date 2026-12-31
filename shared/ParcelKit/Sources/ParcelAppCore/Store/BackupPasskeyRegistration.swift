import Foundation

/// Short-lived state of the setup sheet. Contains only a public credential ID,
/// never the PRF output, the recovery code or a key for writing backups.
public enum BackupPasskeyRegistration: Equatable, Sendable {
    case verify(Data)
    case unconfirmed(Data)
    case unavailable

    public enum Failure: Error, Equatable { case noPRF }

    public init(id: Data, supportsPRF: Bool?) throws {
        guard (1...1023).contains(id.count) else { throw StoreError.importFailed }
        switch supportsPRF {
        case true: self = .verify(id)
        case false: self = .unavailable
        case nil: self = .unconfirmed(id)
        }
    }

    public var needsAlternative: Bool {
        if case .verify = self { return false }
        return true
    }

    public var verificationID: Data? {
        switch self {
        case .verify(let id), .unconfirmed(let id): return id
        case .unavailable: return nil
        }
    }

    public static func verifiedOutput(expected: Data, returned: Data, output: Data?) throws -> Data {
        guard expected == returned else { throw StoreError.importFailed }
        guard let output, output.count == 32 else { throw Failure.noPRF }
        return output
    }
}
