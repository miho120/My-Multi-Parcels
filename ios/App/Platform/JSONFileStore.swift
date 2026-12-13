import Foundation
import ParcelAppCore

/// Pliki stanu aplikacji w katalogu Application Support.
final class JSONFileStore: FileStore, @unchecked Sendable {
    private let directory: URL

    init() {
        let manager = FileManager.default
        let base = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? manager.temporaryDirectory
        directory = base.appendingPathComponent("MyMultiParcels", isDirectory: true)
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func read(_ name: String) -> Data? {
        try? Data(contentsOf: directory.appendingPathComponent(name))
    }

    func write(_ name: String, _ data: Data) throws {
        // Ochrona „do pierwszego odblokowania” pozwala czytać stan w zadaniach w tle przy zablokowanym ekranie.
        try data.write(to: directory.appendingPathComponent(name),
                       options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func remove(_ name: String) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
    }
}
