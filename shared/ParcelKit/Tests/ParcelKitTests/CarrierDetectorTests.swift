import Foundation
import Testing
@testable import ParcelKit

@Suite struct CarrierDetectorTests {
    @Test func scannedLabelsKeepTheTrackingNumberAndLeadingZeros() {
        #expect(CarrierDetector.scannedNumber("  1z 999-aa1‒0123 4567 84") == "1Z999AA10123456784")
        #expect(CarrierDetector.scannedNumber("0000 1234 5678 9u") == "0000123456789U")
        #expect(CarrierDetector.scannedNumber("520000017153010012345678") == "520000017153010012345678")
        #expect(CarrierDetector.scannedNumber("zz-1234") == "ZZ1234")
        #expect(CarrierDetector.scannedNumber(String(repeating: "1", count: 40)) != nil)
    }

    @Test func scannerRejectsLinksControlCharactersAndInvalidLengths() {
        for input in ["", "12345", "ABCDEF", "０１２３４５", "ß123456", "123\n456", "123\u{001D}456",
                      "https://example.com/123456", "mymultiparcels://share/123456",
                      String(repeating: "9", count: 41), String(repeating: "-", count: 155) + "123456"] {
            #expect(CarrierDetector.scannedNumber(input) == nil)
        }
    }

    @Test func cleanTrimsRemovesSeparatorsAndUppercases() {
        #expect(CarrierDetector.clean("  1z 999-aa1 0123 4567 84\n") == "1Z999AA10123456784")
        #expect(CarrierDetector.clean("rr 123 456 789 pl") == "RR123456789PL")
        #expect(CarrierDetector.clean("6200\u{00A0}0000\t1111–2222") == "6200000011112222")
        #expect(CarrierDetector.clean("   ") == "")
        #expect(CarrierDetector.clean("ABC123") == "ABC123")
    }

    @Test func inpostIs24Digits() {
        #expect(CarrierDetector.candidates(for: "520000017153010012345678") == [.inpost])
        #expect(CarrierDetector.candidates(for: "5200 0001 7153 0100 1234 5678") == [.inpost])
        // 23 i 25 cyfr to już nie InPost.
        #expect(CarrierDetector.candidates(for: "52000001715301001234567") == [])
        #expect(CarrierDetector.candidates(for: "5200000171530100123456789") == [])
    }

    @Test func upsIs1ZPlus16Alphanumerics() {
        #expect(CarrierDetector.candidates(for: "1Z999AA10123456784") == [.ups])
        #expect(CarrierDetector.candidates(for: "1z999aa10123456784") == [.ups])
        #expect(CarrierDetector.candidates(for: "1Z999AA1012345678") == [])
        #expect(CarrierDetector.candidates(for: "2Z999AA10123456784") == [])
    }

    @Test func dpdIs13DigitsPlusCheckCharacter() {
        #expect(CarrierDetector.candidates(for: "0000123456789U") == [.dpd])
        #expect(CarrierDetector.candidates(for: "00001234567895") == [.dpd])
        #expect(CarrierDetector.candidates(for: "0000 1234 5678 9u") == [.dpd])
        // Litera gdzie indziej niż na końcu nie pasuje.
        #expect(CarrierDetector.candidates(for: "000012345678U9") == [])
    }

    @Test func glsAndDHLShareElevenDigits() {
        #expect(CarrierDetector.candidates(for: "12345678901") == [.gls, .dhl])
    }

    @Test func dhlNumericFormats() {
        #expect(CarrierDetector.candidates(for: "1234567890") == [.dhl])
        #expect(CarrierDetector.candidates(for: "123456789012") == [.dhl, .fedex])
    }

    @Test func dhlPrefixes() {
        #expect(CarrierDetector.candidates(for: "JJD000390007340094950") == [.dhl])
        #expect(CarrierDetector.candidates(for: "jjd 0003 9000 7340 0949 50") == [.dhl])
        #expect(CarrierDetector.candidates(for: "JVGL0624123608002051") == [.dhl])
        // Sam prefiks to jeszcze nie numer.
        #expect(CarrierDetector.candidates(for: "JJD") == [])
        #expect(CarrierDetector.candidates(for: "JVGL") == [])
    }

    @Test func fedexDigitLengths() {
        #expect(CarrierDetector.candidates(for: "123456789012345") == [.fedex])
        #expect(CarrierDetector.candidates(for: "12345678901234567890") == [.fedex])
        #expect(CarrierDetector.candidates(for: "1234567890123456789012") == [.fedex])
    }

    @Test func twentyDigitsStartingWith00PreferPoczta() {
        #expect(CarrierDetector.candidates(for: "00159007738000000019") == [.pocztex, .fedex])
        #expect(CarrierDetector.candidates(for: "00 1 5900773 800000001 9") == [.pocztex, .fedex])
    }

    @Test func pocztaUPUAndPocztexFormats() {
        #expect(CarrierDetector.candidates(for: "RR123456789PL") == [.pocztex])
        #expect(CarrierDetector.candidates(for: "ee 123 456 789 pl") == [.pocztex])
        #expect(CarrierDetector.candidates(for: "PX1234567890") == [.pocztex])
        // Numer UPU z innego kraju i zbyt krótki Pocztex nie pasują.
        #expect(CarrierDetector.candidates(for: "RR123456789DE") == [])
        #expect(CarrierDetector.candidates(for: "PX123456789") == [])
        #expect(CarrierDetector.candidates(for: "R1123456789PL") == [])
    }

    @Test func allegroOneFormat() {
        #expect(CarrierDetector.candidates(for: "A0ABC12345") == [.allegro])
        #expect(CarrierDetector.candidates(for: "a0-1234-5678") == [.allegro])
        #expect(CarrierDetector.candidates(for: "A1ABC12345") == [])
    }

    @Test func unknownShapesGiveNoCandidates() {
        #expect(CarrierDetector.candidates(for: "") == [])
        #expect(CarrierDetector.candidates(for: "   ") == [])
        #expect(CarrierDetector.candidates(for: "HELLO") == [])
        #expect(CarrierDetector.candidates(for: "123456789") == [])
        #expect(CarrierDetector.candidates(for: "1234567890123") == [])
        #expect(CarrierDetector.candidates(for: "１２３４５６７８９０") == [])
        #expect(CarrierDetector.candidates(for: "12345!67890") == [])
    }

    @Test func candidatesAreAlwaysTrackableOrLinkable() {
        // Każdy kandydat to prawdziwy przewoźnik z listy — nigdy „Inny”.
        let samples = ["520000017153010012345678", "1Z999AA10123456784", "0000123456789U", "12345678901", "1234567890",
                       "123456789012", "00159007738000000019", "RR123456789PL", "PX1234567890", "JJD000390007340094950", "A0ABC12345"]
        for sample in samples {
            let candidates = CarrierDetector.candidates(for: sample)
            #expect(!candidates.isEmpty, "brak kandydatów dla \(sample)")
            #expect(!candidates.contains(.other))
            #expect(Set(candidates).count == candidates.count)
        }
    }
}
