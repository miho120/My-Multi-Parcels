import Foundation
import Testing
import ParcelKit
@testable import ParcelAppCore

@Suite struct HealthMetricsTests {
    @Test func reportsAreIndependentAndRepeatedDeliveryDoesNotInflateCounts() throws {
        let earlier = testNow.addingTimeInterval(-3600)
        var metrics = HealthMetrics()
        let crash = HealthMetrics.Diagnostics(end: earlier, crashes: 1, hangs: 2)
        metrics.record(crash)
        metrics.record(crash)
        metrics.record(.init(end: testNow, foregroundSeconds: 42, peakMemoryMB: 89))
        metrics.record(.init(end: earlier, foregroundSeconds: 15, peakMemoryMB: 25))
        metrics.record(.init(end: testNow, crashes: 0, hangs: 0))
        metrics.record(.init(end: testNow, foregroundSeconds: nil, peakMemoryMB: nil))
        let encoded = try JSONEncoder().encode(metrics)
        let saved = try JSONDecoder().decode(HealthMetrics.self, from: encoded)
        #expect(saved.performance?.foregroundSeconds == 42)
        #expect(saved.performance?.peakMemoryMB == 89)
        #expect(saved.diagnostics?.end == earlier)
        #expect(saved.diagnostics?.crashes == 1)
        #expect(saved.diagnostics?.hangs == 2)
    }

    @Test func httpSummaryUsesNearestRankAndCountsTransportAndServerFailures() {
        let entries = (1...20).reversed().map { ms -> HTTPLogEntry in
            let status: Int? = [nil, 302, 401, 503, 200][ms % 5]
            return HTTPLogEntry(date: testNow, method: "GET", url: "https://example.com",
                                status: status, durationMs: ms, note: nil)
        }
        let http = HTTPMetrics(entries: entries)
        #expect(http.requests == 20)
        #expect(http.errors == 12)
        #expect(http.p95Milliseconds == 19)
        #expect(HTTPMetrics(entries: []).p95Milliseconds == nil)
        var invalid = entries[0]
        invalid.durationMs = -1
        #expect(HTTPMetrics(entries: [invalid]).p95Milliseconds == nil)
    }
}
