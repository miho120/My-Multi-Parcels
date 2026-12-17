import Testing
import ParcelKit
@testable import ParcelAppCore

@MainActor
@Suite struct UPSTextTests {
    @Test func statusFromAnOlderShareCannotInjectControlCharacters() {
        let shared = SharedParcel(carrier: .ups, number: "DEMO", statusText: "Op&amp;#243;źnienie&#x202e;&#10;A",
                                  sharedAt: testNow)
        #expect(shared.makeParcel().statusText == "Opóźnienie  A")
    }

    @Test func fixesSavedUPSStatusBeforeShowingTheListAndHistoryOffline() throws {
        var old = makeParcel(.ups, "DEMO", .exception, raw: "X")
        old.statusText = "W drodze: Op&#243;źniona"
        old.destinationPlace = "Gda&nacute;sk"
        old.events = [TrackingEvent(title: "Op&amp;#243;źnienie", place: "Krak&oacute;w", status: .exception)]
        old.carrierTitle = "Mój opis: &amp;"
        let harness = Harness()
        try harness.files.write(AppStore.parcelsFile, AppJSON.encode([track(old, manual: true)]))
        let store = harness.makeStore()
        let row = try #require(store.snapshot.rows.first)
        #expect(row.statusText == "W drodze: Opóźniona")
        let saved = try #require(store.tracked(old.id))
        #expect(saved.parcel.destinationPlace == "Gdańsk")
        #expect(saved.parcel.carrierTitle == old.carrierTitle)
        let detail = DetailBuilder.make(tracked: saved, override: nil, profiles: [], settings: AppSettings(),
                                        canAutoTrack: true, now: testNow, calendar: testCalendar)
        #expect(detail.statusText == row.statusText && detail.status == .exception)
        #expect(detail.timeline.first?.title == "Opóźnienie")
        #expect(detail.timeline.first?.place == "Kraków")
    }
}
