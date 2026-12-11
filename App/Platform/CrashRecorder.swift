import Foundation

/// Zapis ostatniej awarii i kroków ekranu samochodu — do „Dziennika” w ustawieniach.
///
/// Zapis awarii, który zbiera Apple, nie zawiera komunikatu wyjątku, a właśnie on mówi, co poszło nie tak
/// (np. którego szablonu CarPlay nie przyjął). Dlatego tuż przed zamknięciem aplikacji przez nieobsłużony
/// wyjątek zapisujemy jego nazwę, komunikat i początek śladu stosu. Kroki ekranu samochodu pokazują, jak
/// daleko doszło ostatnie uruchomienie w CarPlay — także wtedy, gdy aplikację zamknął błąd bez wyjątku.
///
/// Pliki zostają na telefonie; do raportu trafiają dopiero, gdy użytkownik sam go skopiuje. Nie ma w nich
/// danych paczek, kont ani numerów telefonów.
enum CrashRecorder {
    private static var isInstalled: Bool = false
    private static var previousHandler: (@convention(c) (NSException) -> Void)?
    private static let maxFrames: Int = 24
    private static let maxTrailLines: Int = 40

    /// Wywoływane raz, na samym początku uruchomienia.
    static func install() {
        guard !isInstalled else { return }
        isInstalled = true
        previousHandler = NSGetUncaughtExceptionHandler()
        NSSetUncaughtExceptionHandler { exception in
            CrashRecorder.record(name: exception.name.rawValue, reason: exception.reason,
                                 frames: exception.callStackSymbols)
            CrashRecorder.previousHandler?(exception)
        }
    }

    // MARK: Ostatnia awaria

    static var lastCrash: String? {
        guard let url = crashURL, let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let trimmed: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func record(name: String, reason: String?, frames: [String]) {
        var lines: [String] = ["\(stamp(Date(), withDate: true)) · \(versionText)"]
        lines.append("\(name): \(String((reason ?? "—").prefix(600)))")
        let trail: [String] = carPlayTrail
        if !trail.isEmpty {
            lines.append("CarPlay: \(trail.last ?? "")")
        }
        for frame in frames.prefix(maxFrames) {
            lines.append(compact(frame))
        }
        write(lines, to: crashURL)
    }

    // MARK: Kroki ekranu samochodu

    static var carPlayTrail: [String] {
        guard let url = trailURL, let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map { String($0) }
    }

    /// Nowe uruchomienie na ekranie samochodu: poprzednie kroki znikają.
    static func beginCarPlayTrail() {
        write(["\(stamp(Date(), withDate: true)) · \(versionText)"], to: trailURL)
    }

    static func markCarPlay(_ step: String) {
        var lines: [String] = carPlayTrail
        lines.append("\(stamp(Date(), withDate: false)) \(step)")
        // Nagłówek z datą zostaje, najstarsze kroki ustępują nowym.
        if lines.count > maxTrailLines, let header = lines.first {
            lines = [header] + lines.suffix(maxTrailLines - 1)
        }
        write(lines, to: trailURL)
    }

    static func clear() {
        for url in [crashURL, trailURL] {
            if let url {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    // MARK: Pliki

    private static var directory: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let url: URL = base.appendingPathComponent("Diagnostics", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static var crashURL: URL? {
        directory?.appendingPathComponent("last-crash.txt")
    }

    private static var trailURL: URL? {
        directory?.appendingPathComponent("carplay-trail.txt")
    }

    private static func write(_ lines: [String], to url: URL?) {
        guard let url else { return }
        // Samochód uruchamia aplikację także przy zablokowanym telefonie — plik musi dać się wtedy zapisać.
        try? Data(lines.joined(separator: "\n").utf8)
            .write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private static var versionText: String {
        let info: [String: Any] = Bundle.main.infoDictionary ?? [:]
        let version: String = info["CFBundleShortVersionString"] as? String ?? "?"
        let build: String = info["CFBundleVersion"] as? String ?? "?"
        return "Multi Parcels \(version) (\(build))"
    }

    private static func stamp(_ date: Date, withDate: Bool) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = withDate ? "yyyy-MM-dd HH:mm:ss" : "HH:mm:ss.SSS"
        return formatter.string(from: date)
    }

    /// Linia śladu stosu bez kolumn adresów: numer, biblioteka i funkcja.
    private static func compact(_ frame: String) -> String {
        let parts: [Substring] = frame.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count > 3 else { return frame }
        return ([parts[0], parts[1]] + parts.dropFirst(3)).joined(separator: " ")
    }
}
