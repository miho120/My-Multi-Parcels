import Foundation
import ParcelKit

/// Ostatnie raporty systemu. Różne okna czasowe, więc nie sumujemy ich ze sobą
/// ani z poprzednimi dostawami (MetricKit może ponowić wysyłkę).
public struct HealthMetrics: Codable, Sendable {
    public struct Performance: Codable, Sendable {
        public let end: Date
        public let foregroundSeconds: Double?
        public let peakMemoryMB: Double?

        public init(end: Date, foregroundSeconds: Double?, peakMemoryMB: Double?) {
            self.end = end
            self.foregroundSeconds = foregroundSeconds
            self.peakMemoryMB = peakMemoryMB
        }
    }

    public struct Diagnostics: Codable, Sendable {
        public let end: Date
        public let crashes: Int
        public let hangs: Int

        public init(end: Date, crashes: Int, hangs: Int) {
            self.end = end
            self.crashes = crashes
            self.hangs = hangs
        }
    }

    public private(set) var performance: Performance?
    public private(set) var diagnostics: Diagnostics?

    public init() {}

    public mutating func record(_ sample: Performance) {
        guard sample.foregroundSeconds != nil || sample.peakMemoryMB != nil,
              sample.end >= (performance?.end ?? .distantPast) else { return }
        performance = sample
    }

    public mutating func record(_ sample: Diagnostics) {
        // Raport może dotyczyć wyłącznie innego zdarzenia, np. zbyt wielu zapisów na dysk.
        guard sample.crashes + sample.hangs > 0,
              sample.end >= (diagnostics?.end ?? .distantPast) else { return }
        diagnostics = sample
    }
}

/// Bieżący bufor HTTP, bez zapisu adresów, tekstów odpowiedzi i nazw kont w statystykach.
public struct HTTPMetrics: Sendable {
    public let requests: Int
    public let errors: Int
    public let p95Milliseconds: Int?

    public init(entries: [HTTPLogEntry]) {
        requests = entries.count
        // Przekierowania są częścią logowania. Błędem jest brak odpowiedzi, 4xx lub 5xx.
        errors = entries.filter { $0.status.map { $0 >= 400 } ?? true }.count
        let durations = entries.map(\.durationMs).filter { $0 >= 0 }.sorted()
        let rank = (95 * durations.count + 99) / 100
        p95Milliseconds = rank == 0 ? nil : durations[rank - 1]
    }
}
