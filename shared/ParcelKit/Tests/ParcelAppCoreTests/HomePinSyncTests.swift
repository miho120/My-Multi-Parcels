import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

/// Pinezka na mapie domu stoi na środku ekranu, a okrąg w wybranym miejscu — te testy pilnują, żeby się nie rozjechały.
@Suite struct HomePinSyncTests {
    let start = GeoPoint(latitude: 52.2180, longitude: 21.0150)
    let address = GeoPoint(latitude: 52.2297, longitude: 21.0118)
    /// Tolerancja przy kadrze dobranym do okręgu 300 m (1500 m wysokości mapy).
    let tolerance = HomePinSync.tolerance(visibleSpan: 1500)

    func shifted(_ point: GeoPoint, north meters: Double) -> GeoPoint {
        GeoPoint(latitude: point.latitude + meters / 111_320, longitude: point.longitude)
    }

    @Test func followsTheMapWhileNothingIsHeld() {
        var pin = HomePinSync(center: start)
        let panned = shifted(start, north: 400)
        pin.cameraMoved(underPin: panned, byUser: false, tolerance: tolerance, now: testNow)
        #expect(pin.center == panned && pin.held == nil)
        // Pomiar po zatrzymaniu mapy jest ostateczny.
        let stopped = shifted(start, north: 402)
        #expect(pin.cameraSettled(underPin: stopped, tolerance: tolerance) == nil)
        #expect(pin.center == stopped && pin.held == nil && !pin.arrived)
    }

    @Test func pickedAddressStaysWhileTheMapTravelsToIt() {
        var pin = HomePinSync(center: start)
        pin.place(at: address)
        #expect(pin.center == address && pin.held == address && !pin.arrived)
        // Mapa dopiero jedzie: pod pinezką są po kolei miejsca po drodze, ale wybór się nie zmienia.
        for meters in [900.0, 500, 120, 8] {
            pin.cameraMoved(underPin: shifted(address, north: -meters), byUser: false, tolerance: tolerance, now: testNow)
            #expect(pin.center == address)
        }
        #expect(pin.cameraSettled(underPin: shifted(address, north: 1), tolerance: tolerance) == nil)
        #expect(pin.arrived && pin.center == address && pin.corrections == 0)
    }

    /// Zgłoszony błąd: po wybraniu adresu mapa stanęła obok niego (schowała się klawiatura), więc okrąg był
    /// przy adresie, a pinezka gdzie indziej.
    @Test func mapThatStoppedBesideThePlaceIsMovedUnderThePin() {
        var pin = HomePinSync(center: start)
        pin.place(at: address)
        let beside = shifted(address, north: -160)
        pin.cameraMoved(underPin: beside, byUser: false, tolerance: tolerance, now: testNow)
        #expect(pin.cameraSettled(underPin: beside, tolerance: tolerance) == address)
        #expect(pin.center == address && pin.corrections == 1 && !pin.arrived)

        // Środek kamery nie jest środkiem ekranu mapy (różni je ten sam odstęp) — poprawka to uwzględnia.
        let camera = shifted(beside, north: 160)
        let corrected = HomePinSync.correctedCameraCenter(camera: camera, underPin: beside, target: address)
        #expect(corrected.distance(to: shifted(address, north: 160)) < 0.5)
        // Bez takiego odstępu poprawka ustawia kamerę po prostu na celu.
        #expect(HomePinSync.correctedCameraCenter(camera: beside, underPin: beside, target: address).distance(to: address) < 0.5)

        pin.cameraMoved(underPin: address, byUser: false, tolerance: tolerance, now: testNow)
        #expect(pin.cameraSettled(underPin: address, tolerance: tolerance) == nil)
        #expect(pin.arrived && pin.center == address)
    }

    @Test func givesUpAfterAFewCorrectionsAndKeepsPinAndCircleTogether() {
        var pin = HomePinSync(center: start)
        pin.place(at: address)
        let stuck = shifted(address, north: 300)
        for attempt in 1...HomePinSync.maxCorrections {
            #expect(pin.cameraSettled(underPin: stuck, tolerance: tolerance) == address)
            #expect(pin.corrections == attempt && pin.center == address)
        }
        // Mapy nie da się dosunąć: okrąg przechodzi pod pinezkę, zamiast pokazywać inne miejsce niż ona.
        #expect(pin.cameraSettled(underPin: stuck, tolerance: tolerance) == nil)
        #expect(pin.center == stuck && pin.held == nil)
    }

    @Test func userPanReleasesThePlace() {
        var pin = HomePinSync(center: start)
        pin.place(at: address)
        #expect(pin.cameraSettled(underPin: address, tolerance: tolerance) == nil)
        let panned = shifted(address, north: 60)
        pin.cameraMoved(underPin: panned, byUser: true, tolerance: tolerance, now: testNow)
        #expect(pin.center == panned && pin.held == nil)
        let further = shifted(address, north: 220)
        pin.cameraMoved(underPin: further, byUser: true, tolerance: tolerance, now: testNow)
        #expect(pin.center == further)
        #expect(pin.cameraSettled(underPin: further, tolerance: tolerance) == nil)
    }

    /// Chwyt mapy w trakcie dojazdu do adresu też jest ruchem użytkownika.
    @Test func grabbingTheMapMidFlightReleasesThePlace() {
        var pin = HomePinSync(center: start)
        pin.place(at: address)
        let grabbed = shifted(address, north: -700)
        pin.cameraMoved(underPin: grabbed, byUser: true, tolerance: tolerance, now: testNow)
        #expect(pin.center == grabbed && pin.held == nil)
    }

    /// Gdyby mapa nie zgłaszała, że kadr ustawił użytkownik, przesunięcie i tak musi przenieść pinezkę.
    @Test func panIsNoticedEvenWhenTheMapDoesNotReportIt() {
        var pin = HomePinSync(center: start)
        pin.place(at: address)
        // Przed dojazdem odległość od celu nic nie znaczy.
        pin.cameraMoved(underPin: shifted(address, north: 500), byUser: false, tolerance: tolerance, now: testNow)
        #expect(pin.held == address)
        #expect(pin.cameraSettled(underPin: address, tolerance: tolerance) == nil)
        // Drgnięcie w granicach tego, czego nie widać: wybór zostaje co do metra.
        pin.cameraMoved(underPin: shifted(address, north: tolerance * 1.5), byUser: false, tolerance: tolerance, now: testNow)
        #expect(pin.center == address && pin.held == address)
        let panned = shifted(address, north: tolerance * 4)
        pin.cameraMoved(underPin: panned, byUser: false, tolerance: tolerance, now: testNow)
        #expect(pin.center == panned && pin.held == nil)
    }

    @Test func resizingTheMapKeepsTheChosenPlace() {
        var pin = HomePinSync(center: start)
        // Użytkownik sam ustawił pinezkę przesunięciem mapy…
        let chosen = shifted(start, north: 250)
        pin.cameraMoved(underPin: chosen, byUser: true, tolerance: tolerance, now: testNow)
        #expect(pin.center == chosen && pin.held == nil)
        // …po czym mapa zmienia rozmiar (obrót telefonu) i kadr sam się przesuwa.
        pin.layoutChanged(now: testNow)
        #expect(pin.held == chosen)
        let drifted = shifted(chosen, north: -140)
        pin.cameraMoved(underPin: drifted, byUser: true, tolerance: tolerance, now: testNow.addingTimeInterval(0.3))
        #expect(pin.center == chosen)
        #expect(pin.cameraSettled(underPin: drifted, tolerance: tolerance) == chosen)
        #expect(pin.cameraSettled(underPin: chosen, tolerance: tolerance) == nil)
        #expect(pin.arrived && pin.center == chosen)
        // Kiedy mapa się uspokoi, palec użytkownika znowu przesuwa pinezkę.
        let later = testNow.addingTimeInterval(HomePinSync.layoutQuietTime + 0.5)
        let panned = shifted(chosen, north: 90)
        pin.cameraMoved(underPin: panned, byUser: true, tolerance: tolerance, now: later)
        #expect(pin.center == panned && pin.held == nil)
    }

    /// Wysunięcie i schowanie klawiatury: mapa pod listą podpowiedzi może się przesunąć, wybór — nie.
    @Test func keyboardDoesNotMoveTheChosenPlace() {
        var pin = HomePinSync(center: start)
        pin.place(at: address)
        #expect(pin.cameraSettled(underPin: address, tolerance: tolerance) == nil)
        #expect(pin.arrived)
        // Klawiatura się wysuwa, a kadr odjeżdża o pół jej wysokości. Bez tego zgłoszenia wyglądałoby to
        // jak przesunięcie mapy palcem.
        pin.layoutChanged(now: testNow)
        let drifted = shifted(address, north: -600)
        pin.cameraMoved(underPin: drifted, byUser: false, tolerance: tolerance, now: testNow.addingTimeInterval(0.2))
        #expect(pin.center == address && pin.held == address)
        #expect(pin.cameraSettled(underPin: drifted, tolerance: tolerance) == address)
        #expect(pin.center == address)
    }

    /// Adres wybrany z podpowiedzi: klawiatura chowa się w tej samej chwili, w której mapa rusza do adresu.
    @Test func hidingTheKeyboardKeepsTheFreshlyPickedAddress() {
        var pin = HomePinSync(center: start)
        pin.place(at: address)
        pin.layoutChanged(now: testNow)
        #expect(pin.held == address && pin.center == address)
        let beside = shifted(address, north: -600)
        pin.cameraMoved(underPin: beside, byUser: false, tolerance: tolerance, now: testNow.addingTimeInterval(0.4))
        #expect(pin.cameraSettled(underPin: beside, tolerance: tolerance) == address)
        #expect(pin.cameraSettled(underPin: address, tolerance: tolerance) == nil)
        #expect(pin.arrived && pin.center == address && pin.corrections == 1)
    }

    @Test func resizingResetsTheCorrectionBudget() {
        var pin = HomePinSync(center: start)
        pin.place(at: address)
        let beside = shifted(address, north: 200)
        #expect(pin.cameraSettled(underPin: beside, tolerance: tolerance) == address)
        #expect(pin.cameraSettled(underPin: beside, tolerance: tolerance) == address)
        pin.layoutChanged(now: testNow)
        #expect(pin.corrections == 0 && pin.held == address && pin.center == address)
    }

    @Test func toleranceFollowsTheZoom() {
        #expect(HomePinSync.tolerance(visibleSpan: 100) == 1.5)
        #expect(abs(HomePinSync.tolerance(visibleSpan: 700) - 2.8) < 0.001)
        #expect(abs(HomePinSync.tolerance(visibleSpan: HomePlacePicker.maxPlacementSpan) - 80) < 0.001)
        // Przy każdym kadrze, w którym wolno ustawić pinezkę, tolerancja jest ułamkiem najmniejszego promienia…
        #expect(HomePinSync.tolerance(visibleSpan: HomePlacePicker.span(forRadius: 100)) < 5)
        // …i mieści się w tym, co ekran uznaje za „to samo miejsce” przy kadrach dobranych do okręgu.
        for meters in AppSettings.homeRadiusOptions where meters <= 150 {
            #expect(HomePinSync.tolerance(visibleSpan: HomePlacePicker.span(forRadius: meters)) <= HomePlacePicker.moveTolerance)
        }
    }
}
