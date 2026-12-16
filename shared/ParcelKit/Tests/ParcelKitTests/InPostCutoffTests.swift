import Testing
@testable import ParcelKit

@Suite struct InPostCutoffTests {
    @Test func pointPostingHourByZone() {
        #expect(InPostCutoff.hour(postalCode: "92-410") == 16)
        #expect(InPostCutoff.hour(postalCode: "01-024") == 15)
        #expect(InPostCutoff.hour(postalCode: "58-207") == 14)
        #expect(InPostCutoff.hour(postalCode: "57-211") == 13)
        #expect(InPostCutoff.hour(postalCode: " 01024\n") == 15)
    }

    @Test func canonicalPostingCode() {
        #expect(InPostCutoff.normalizedPostalCode(" 01024 ") == "01-024")
        #expect(InPostCutoff.normalizedPostalCode("97-100") == "97-100")
        #expect(InPostCutoff.normalizedPostalCode("1-0024") == nil)
    }

    @Test func noHourForMissingOrUnlistedCodes() {
        #expect(InPostCutoff.hour(postalCode: nil) == nil)
        for code in ["", "97-100", "1-024", "1-0024", "01--024", "01A24", "+1024", "010240", "01-024 Polska"] {
            #expect(InPostCutoff.hour(postalCode: code) == nil)
        }
    }
}
