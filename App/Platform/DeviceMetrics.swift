import Foundation
import MetricKit
import Observation
import ParcelAppCore

/// MetricKit przekazuje pomiary na urządzeniu. Zachowujemy tylko daty i wartości liczbowe.
/// Raporty dostępne deweloperowi w App Store Connect i Xcode zbiera niezależnie sam system.
@MainActor
@Observable
final class DeviceMetrics: NSObject, MXMetricManagerSubscriber {
    static let shared = DeviceMetrics()
    private(set) var metrics = HealthMetrics()
    private var started = false
    private let cache = URL.cachesDirectory.appendingPathComponent("device-metrics.json")

    func start() {
        guard !started else { return }
        started = true
        if let data = try? Data(contentsOf: cache),
           let saved = try? JSONDecoder().decode(HealthMetrics.self, from: data) {
            metrics = saved
        }
        MXMetricManager.shared.add(self)
    }

    func clear() {
        metrics = HealthMetrics()
        try? FileManager.default.removeItem(at: cache)
    }

    // System może przekazać kilka zaległych raportów, także na kolejce w tle.
    nonisolated func didReceive(_ payloads: [MXMetricPayload]) {
        let samples = payloads.map {
            HealthMetrics.Performance(
                end: $0.timeStampEnd,
                foregroundSeconds: $0.applicationTimeMetrics?.cumulativeForegroundTime.converted(to: .seconds).value,
                peakMemoryMB: $0.memoryMetrics?.peakMemoryUsage.converted(to: .megabytes).value
            )
        }
        Task { @MainActor in
            for sample in samples { metrics.record(sample) }
            save()
        }
    }

    nonisolated func didReceive(_ payloads: [MXDiagnosticPayload]) {
        let samples = payloads.map {
            HealthMetrics.Diagnostics(end: $0.timeStampEnd, crashes: $0.crashDiagnostics?.count ?? 0,
                                      hangs: $0.hangDiagnostics?.count ?? 0)
        }
        Task { @MainActor in
            for sample in samples { metrics.record(sample) }
            save()
        }
    }

    private func save() {
        try? JSONEncoder().encode(metrics).write(to: cache, options: .atomic)
    }
}
