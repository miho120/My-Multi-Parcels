import Foundation
import Testing
@testable import ParcelKit

@Suite struct QualifiedPlaceTests {
    @Test func recognisesPlacesWrittenWithACountry() {
        let cologne = PlaceResolver.qualified("Koeln, Germany")
        #expect(cologne?.city == "Koeln")
        #expect(cologne?.query == "Koeln, Germany")
        #expect(cologne?.key == "koeln germany")
        #expect(cologne?.isInPoland == false)

        let louisville = PlaceResolver.qualified("Louisville,  KY , United States")
        #expect(louisville?.city == "Louisville, KY")
        #expect(louisville?.query == "Louisville, KY, United States")

        // Kod kraju albo stanu po przecinku, nazwy krajów także po polsku i niemiecku.
        #expect(PlaceResolver.qualified("MEMPHIS, TN")?.city == "MEMPHIS")
        #expect(PlaceResolver.qualified("Koeln, DE")?.isInPoland == false)
        #expect(PlaceResolver.qualified("Lipsk, Niemcy") != nil)
        #expect(PlaceResolver.qualified("Wien, Österreich") != nil)
        #expect(PlaceResolver.qualified("Praha, Czech Republic") != nil)
        #expect(PlaceResolver.qualified("East Midlands, UK") != nil)
    }

    @Test func recognisesPoland() {
        #expect(PlaceResolver.qualified("Strykow, Poland")?.isInPoland == true)
        #expect(PlaceResolver.qualified("Stryków, Polska")?.isInPoland == true)
        #expect(PlaceResolver.qualified("WARSZAWA, PL")?.isInPoland == true)
        #expect(PlaceResolver.qualified("Warschau, Polen")?.isInPoland == true)
    }

    @Test func leavesOtherTextsAlone() {
        // Bez kraju: skróty oddziałów i opisy nie są adresem dla geokodera.
        #expect(PlaceResolver.qualified("KRA") == nil)
        #expect(PlaceResolver.qualified("Sortownia Wola Bykowska") == nil)
        #expect(PlaceResolver.qualified("Germany") == nil)
        #expect(PlaceResolver.qualified("Oddział, Warszawa") == nil)
        #expect(PlaceResolver.qualified("UP Warszawa 1, ul. Polna") == nil)
        #expect(PlaceResolver.qualified(", Germany") == nil)
        #expect(PlaceResolver.qualified("12345, Germany") == nil)
        #expect(PlaceResolver.qualified(nil) == nil)
        #expect(PlaceResolver.qualified(String(repeating: "a", count: 90) + ", Germany") == nil)
    }

    @Test func placeFromSeparateFieldsCarriesTheCountryAbroad() {
        #expect(TrackerSupport.place(city: "Koeln", countryCode: "DE") == "Koeln, DE")
        #expect(TrackerSupport.place(city: "MEMPHIS", countryCode: "us") == "MEMPHIS, US")
        #expect(TrackerSupport.place(city: "Kraków", countryCode: "PL") == "Kraków")
        #expect(TrackerSupport.place(city: "Kraków", countryCode: nil) == "Kraków")
        #expect(TrackerSupport.place(city: "Kraków", countryCode: "POL") == "Kraków")
        #expect(TrackerSupport.place(city: " ", countryCode: "DE") == nil)
        #expect(TrackerSupport.place(city: nil, countryCode: "DE") == nil)
        #expect(PlaceResolver.qualified(TrackerSupport.place(city: "Koeln", countryCode: "DE")) != nil)
    }
}
