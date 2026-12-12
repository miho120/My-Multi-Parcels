import Foundation
import Testing
@testable import ParcelAppCore

@Suite struct ReviewTests {
    @Test @MainActor func asksOnlyAfterUseAndDelivery() {
        let harness = Harness()
        let store = harness.makeStore()
        for hour in [0, 1, 24] {
            store.updateDevice { $0.recordParcelDay(testNow.addingTimeInterval(Double(hour * 3600)), calendar: testCalendar) }
        }
        #expect(!store.device.canAskForReview(delivered: true, alreadyRequested: false))
        let restarted = harness.makeStore()
        restarted.updateDevice { $0.recordParcelDay(testNow.addingTimeInterval(48 * 3600), calendar: testCalendar) }
        #expect(restarted.device.canAskForReview(delivered: true, alreadyRequested: false))
        #expect(!restarted.device.canAskForReview(delivered: false, alreadyRequested: false))
        #expect(!restarted.device.canAskForReview(delivered: true, alreadyRequested: true))
    }
}
