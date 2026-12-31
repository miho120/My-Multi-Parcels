import Foundation

/// A random, public login name per setup. Never use any part of the key as a label.
public struct BackupManagerEntry: Sendable {
    public let name: String

    public init() {
        name = "Multi Parcels Backup " + UUID().uuidString.suffix(12)
    }

    /// The iOS keyboard gives the user control over which password to insert.
    /// A successful save request alone cannot confirm that a provider kept it.
    public func matches(_ candidate: String, expected: String) -> Bool {
        expected.utf8.count == 64 &&
            expected.utf8.allSatisfy { (48...57).contains($0) || (65...70).contains($0) } &&
            candidate.utf8.elementsEqual(expected.utf8)
    }
}
