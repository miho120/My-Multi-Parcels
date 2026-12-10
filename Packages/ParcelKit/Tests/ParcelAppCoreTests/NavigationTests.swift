import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

@Suite struct NavigationAppTests {
    let locker = PickupDestination(point: PickupPoint(name: "WAW01A", street: "Polna 5", city: "Warszawa",
                                                          location: GeoPoint(latitude: 52.2297, longitude: 21.0122)))!
    let addressOnly = PickupDestination(point: PickupPoint(name: "Żabka", street: "Żurawia 12", city: "Łódź"))!

    @Test func destinationNeedsCoordinatesOrAddress() {
        #expect(PickupDestination(point: nil) == nil)
        #expect(PickupDestination(point: PickupPoint(hint: "Przy wejściu")) == nil)
        // Współrzędne 0,0 to brak danych, nie punkt na oceanie.
        let zero = PickupDestination(point: PickupPoint(name: "KRA01M", location: GeoPoint(latitude: 0, longitude: 0)))
        #expect(zero?.location == nil)
        #expect(zero?.query == "KRA01M")
        #expect(locker.query == "WAW01A Polna 5 Warszawa")
    }

    @Test func linksWithCoordinates() {
        func link(_ app: NavigationApp) -> String? { app.url(to: locker)?.absoluteString }
        #expect(link(.appleMaps) == "https://maps.apple.com/?daddr=52.2297,21.0122&dirflg=d")
        #expect(link(.googleMaps) == "comgooglemaps://?daddr=52.2297,21.0122&directionsmode=driving")
        #expect(link(.waze) == "waze://?ll=52.2297,21.0122&navigate=yes")
        // Sygic: długość przed szerokością, pola rozdzielone zakodowaną kreską pionową.
        #expect(link(.sygic) == "com.sygic.aura://coordinate%7C21.0122%7C52.2297%7Cdrive")
        #expect(link(.tomTomGo) == "tomtomgo://x-callback-url/navigate?destination=52.2297,21.0122")
        #expect(link(.citymapper) == "citymapper://directions?endcoord=52.2297,21.0122&endname=WAW01A&endaddress=WAW01A%20Polna%205%20Warszawa")
        #expect(link(.moovit) == "moovit://directions?dest_lat=52.2297&dest_lon=21.0122&dest_name=WAW01A")
    }

    @Test func linksWithAddressOnly() {
        func link(_ app: NavigationApp) -> String? { app.url(to: addressOnly)?.absoluteString }
        #expect(link(.appleMaps) == "https://maps.apple.com/?q=%C5%BBabka%20%C5%BBurawia%2012%20%C5%81%C3%B3d%C5%BA")
        #expect(link(.googleMaps)?.hasPrefix("comgooglemaps://?daddr=%C5%BBabka%20") == true)
        #expect(link(.waze)?.hasSuffix("&navigate=yes") == true)
        #expect(link(.waze)?.hasPrefix("waze://?q=%C5%BBabka") == true)
        #expect(link(.sygic) == "com.sygic.aura://search%7C%C5%BBabka%20%C5%BBurawia%2012%20%C5%81%C3%B3d%C5%BA%7Cdrive")
        // Te aplikacje potrzebują współrzędnych — bez nich nie są proponowane.
        #expect(link(.tomTomGo) == nil)
        #expect(link(.citymapper) == nil)
        #expect(link(.moovit) == nil)
    }

    @Test func everyAppHasItsOwnSchemeAndName() {
        #expect(Set(NavigationApp.allCases.map(\.scheme)).count == NavigationApp.allCases.count)
        #expect(Set(NavigationApp.allCases.map(\.title)).count == NavigationApp.allCases.count)
        for app in NavigationApp.allCases {
            #expect(URL(string: "\(app.scheme)://") != nil)
        }
    }

    @Test func asksOnlyWhenThereIsAChoice() {
        let ask = NavigationChoice.askEveryTime
        // Jedna aplikacja: bez pytania.
        #expect(NavigationChoice.resolve(preferred: ask, installed: [.appleMaps], destination: locker)
            == .open(.appleMaps, NavigationApp.appleMaps.url(to: locker)!))
        // Kilka: pytanie, w stałej kolejności.
        #expect(NavigationChoice.resolve(preferred: ask, installed: [.waze, .googleMaps, .appleMaps], destination: locker)
            == .ask([.appleMaps, .googleMaps, .waze]))
        // Wybrana w ustawieniach i zainstalowana: od razu ona.
        #expect(NavigationChoice.resolve(preferred: "waze", installed: [.appleMaps, .googleMaps, .waze], destination: locker)
            == .open(.waze, NavigationApp.waze.url(to: locker)!))
        // Wybrana, ale odinstalowana: wracamy do pytania.
        #expect(NavigationChoice.resolve(preferred: "waze", installed: [.appleMaps, .googleMaps], destination: locker)
            == .ask([.appleMaps, .googleMaps]))
        // Nieznana wartość z nowszej wersji aplikacji zachowuje się jak „pytaj”.
        #expect(NavigationChoice.resolve(preferred: "kosmos", installed: [.googleMaps], destination: locker)
            == .open(.googleMaps, NavigationApp.googleMaps.url(to: locker)!))
    }

    @Test func skipsAppsThatCannotTakeTheDestination() {
        // Punkt znany tylko z adresu: Moovit i Citymapper odpadają, więc zostaje jedna aplikacja.
        #expect(NavigationChoice.resolve(preferred: "moovit", installed: [.googleMaps, .moovit, .citymapper], destination: addressOnly)
            == .open(.googleMaps, NavigationApp.googleMaps.url(to: addressOnly)!))
        // Żadnej aplikacji (Mapy Apple też można usunąć): adres Map Apple otworzy przeglądarka.
        #expect(NavigationChoice.resolve(preferred: NavigationChoice.askEveryTime, installed: [], destination: locker)
            == .open(.appleMaps, NavigationApp.appleMaps.url(to: locker)!))
    }

    @Test func settingListsInstalledAppsAndKeepsTheSavedOne() {
        #expect(NavigationChoice.settingOptions(preferred: "", installed: [.googleMaps, .appleMaps]) == ["", "apple", "google"])
        #expect(NavigationChoice.settingOptions(preferred: "waze", installed: [.appleMaps]) == ["", "apple", "waze"])
        #expect(NavigationChoice.title(forSetting: "") == "Pytaj za każdym razem")
        #expect(NavigationChoice.title(forSetting: "apple") == "Mapy Apple")
        #expect(NavigationChoice.title(forSetting: "google") == "Google Maps")
    }

    @Test func carPlayUsesTheChosenAppOnlyWhenItRunsInTheCar() throws {
        let locker = PickupDestination(location: GeoPoint(latitude: 52.2297, longitude: 21.0122), name: "WAW123M")
        let maps = try #require(URL(string: "maps://?daddr=52.2297,21.0122&dirflg=d"))
        // Bez ustawienia („pytaj”) i z Mapami Apple: Mapy Apple, schematem, który otwiera je na ekranie samochodu.
        #expect(NavigationChoice.carPlayURL(preferred: "", installed: [.appleMaps, .googleMaps, .waze], destination: locker) == maps)
        #expect(NavigationChoice.carPlayURL(preferred: "apple", installed: [.appleMaps], destination: locker) == maps)
        // Wybrana aplikacja, która ma ekran w CarPlay i jest na urządzeniu.
        #expect(NavigationChoice.carPlayURL(preferred: "waze", installed: [.appleMaps, .waze], destination: locker)
            == NavigationApp.waze.url(to: locker))
        #expect(NavigationChoice.carPlayURL(preferred: "google", installed: [.googleMaps], destination: locker)
            == NavigationApp.googleMaps.url(to: locker))
        // Wybrana, ale odinstalowana albo bez ekranu w CarPlay: Mapy Apple.
        #expect(NavigationChoice.carPlayURL(preferred: "waze", installed: [.appleMaps], destination: locker) == maps)
        #expect(NavigationChoice.carPlayURL(preferred: "citymapper", installed: [.citymapper], destination: locker) == maps)
        #expect(NavigationApp.allCases.filter(\.worksInCarPlay) == [.appleMaps, .googleMaps, .waze, .sygic, .tomTomGo])
        // Bez współrzędnych nie ma dokąd prowadzić.
        let addressOnly = PickupDestination(location: nil, name: "Kiosk", query: "Rynek 1 Warszawa")
        #expect(NavigationChoice.carPlayURL(preferred: "", installed: [.appleMaps], destination: addressOnly) == nil)
        #expect(NavigationChoice.carPlayURL(preferred: "", installed: [.appleMaps],
                                           destination: PickupDestination(location: GeoPoint(latitude: 0, longitude: 0))) == nil)
    }

    @Test func settingIsStoredAndDefaultsToAsking() throws {
        #expect(AppSettings().navigationApp == NavigationChoice.askEveryTime)
        var settings = AppSettings()
        settings.navigationApp = NavigationApp.googleMaps.rawValue
        let decoded = try AppJSON.decode(AppSettings.self, from: AppJSON.encode(settings))
        #expect(decoded.navigationApp == "google")
        let older = try AppJSON.decode(AppSettings.self, from: Data(#"{"theme":"dark"}"#.utf8))
        #expect(older.navigationApp == "")
    }
}
