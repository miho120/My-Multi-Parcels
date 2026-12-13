import Foundation
import ParcelKit

/// Cel nawigacji: punkt, w którym czeka paczka.
public struct PickupDestination: Equatable, Sendable {
    public var location: GeoPoint?
    /// Nazwa punktu („WAW01A”) — podpis celu w aplikacjach, które go przyjmują.
    public var name: String?
    /// Adres do wyszukania; jedyna wskazówka, gdy przewoźnik nie podał współrzędnych.
    public var query: String?

    public init(location: GeoPoint?, name: String? = nil, query: String? = nil) {
        self.location = location
        self.name = name?.nilIfBlank
        self.query = query?.nilIfBlank
    }

    /// `nil`, gdy o punkcie nie wiadomo nic, z czym dałoby się wyznaczyć trasę.
    public init?(point: PickupPoint?) {
        guard let point else { return nil }
        let location: GeoPoint? = point.location.flatMap { $0.isValid ? $0 : nil }
        let query = [point.name, point.street, point.city].compactMap { $0?.nilIfBlank }.joined(separator: " ")
        guard location != nil || !query.isEmpty else { return nil }
        self.init(location: location, name: point.name, query: query)
    }
}

/// Aplikacja, w której można otworzyć trasę do punktu odbioru.
///
/// Adresy pochodzą z dokumentacji wydawców. Aplikacja, która potrzebuje współrzędnych, nie jest proponowana
/// dla punktu znanego tylko z adresu.
public enum NavigationApp: String, CaseIterable, Identifiable, Sendable {
    case appleMaps = "apple"
    case googleMaps = "google"
    case waze
    case sygic
    case tomTomGo = "tomtom"
    case citymapper
    case moovit

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .appleMaps: return L("Mapy Apple")
        case .googleMaps: return "Google Maps"
        case .waze: return "Waze"
        case .sygic: return "Sygic"
        case .tomTomGo: return "TomTom GO"
        case .citymapper: return "Citymapper"
        case .moovit: return "Moovit"
        }
    }

    /// Schemat adresu, po którym system odpowiada, czy aplikacja jest zainstalowana
    /// (każdy musi być wymieniony w `LSApplicationQueriesSchemes`).
    public var scheme: String {
        switch self {
        case .appleMaps: return "maps"
        case .googleMaps: return "comgooglemaps"
        case .waze: return "waze"
        case .sygic: return "com.sygic.aura"
        case .tomTomGo: return "tomtomgo"
        case .citymapper: return "citymapper"
        case .moovit: return "moovit"
        }
    }

    /// Adres otwierający trasę do celu albo `nil`, gdy ta aplikacja nie przyjmie tego, co wiemy o punkcie.
    public func url(to destination: PickupDestination) -> URL? {
        let coordinates: String? = destination.location.map { "\($0.latitude),\($0.longitude)" }
        switch self {
        case .appleMaps:
            if let coordinates {
                return Self.url("https://maps.apple.com/", [("daddr", coordinates), ("dirflg", "d")])
            }
            return destination.query.flatMap { Self.url("https://maps.apple.com/", [("q", $0)]) }
        case .googleMaps:
            guard let target = coordinates ?? destination.query else { return nil }
            return Self.url("comgooglemaps://", [("daddr", target), ("directionsmode", "driving")])
        case .waze:
            if let coordinates {
                return Self.url("waze://", [("ll", coordinates), ("navigate", "yes")])
            }
            return destination.query.flatMap { Self.url("waze://", [("q", $0), ("navigate", "yes")]) }
        case .sygic:
            // Sygic rozdziela pola kreską pionową i podaje długość geograficzną przed szerokością.
            if let location = destination.location {
                return URL(string: "com.sygic.aura://coordinate%7C\(location.longitude)%7C\(location.latitude)%7Cdrive")
            }
            guard let query = destination.query?.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
            return URL(string: "com.sygic.aura://search%7C\(query)%7Cdrive")
        case .tomTomGo:
            return coordinates.flatMap { Self.url("tomtomgo://x-callback-url/navigate", [("destination", $0)]) }
        case .citymapper:
            guard let coordinates else { return nil }
            var items = [("endcoord", coordinates)]
            if let name = destination.name { items.append(("endname", name)) }
            if let query = destination.query { items.append(("endaddress", query)) }
            return Self.url("citymapper://directions", items)
        case .moovit:
            guard let location = destination.location else { return nil }
            var items = [("dest_lat", "\(location.latitude)"), ("dest_lon", "\(location.longitude)")]
            if let name = destination.name { items.append(("dest_name", name)) }
            return Self.url("moovit://directions", items)
        }
    }

    /// Aplikacje z własnym ekranem w CarPlay — tylko takie mają sens jako cel „Prowadź do punktu” w samochodzie.
    public var worksInCarPlay: Bool {
        switch self {
        case .appleMaps, .googleMaps, .waze, .sygic, .tomTomGo: return true
        case .citymapper, .moovit: return false
        }
    }

    private static func url(_ base: String, _ items: [(String, String)]) -> URL? {
        var components = URLComponents(string: base)
        components?.queryItems = items.map { URLQueryItem(name: $0.0, value: $0.1) }
        return components?.url
    }
}

/// Co zrobić po naciśnięciu „Nawiguj”.
public enum NavigationChoice: Equatable, Sendable {
    /// Otwórz od razu tę aplikację.
    case open(NavigationApp, URL)
    /// Zapytaj, w której z aplikacji otworzyć trasę.
    case ask([NavigationApp])
    /// Nie ma czego otworzyć.
    case unavailable

    /// Wartość ustawienia „Aplikacja do nawigacji”, która oznacza „pytaj za każdym razem”.
    public static let askEveryTime = ""

    /// - Parameters:
    ///   - preferred: identyfikator aplikacji z ustawień albo `askEveryTime`.
    ///   - installed: aplikacje, które są na tym urządzeniu.
    public static func resolve(preferred: String, installed: [NavigationApp], destination: PickupDestination) -> NavigationChoice {
        let usable: [NavigationApp] = NavigationApp.allCases.filter { installed.contains($0) && $0.url(to: destination) != nil }
        if let app = NavigationApp(rawValue: preferred), usable.contains(app), let url = app.url(to: destination) {
            return .open(app, url)
        }
        if usable.count > 1 {
            return .ask(usable)
        }
        // Jedna aplikacja nie wymaga pytania. Gdy nie ma żadnej (Mapy Apple też można usunąć),
        // adres Map Apple otworzy się w przeglądarce.
        let only: NavigationApp = usable.first ?? .appleMaps
        guard let url = only.url(to: destination) else { return .unavailable }
        return .open(only, url)
    }

    /// Pozycje wyboru w ustawieniach: „pytaj za każdym razem”, zainstalowane aplikacje i — żeby wybór nie znikał
    /// z listy — aplikacja zapisana wcześniej, nawet jeśli tego urządzenia na niej nie ma.
    public static func settingOptions(preferred: String, installed: [NavigationApp]) -> [String] {
        let apps = NavigationApp.allCases.filter { installed.contains($0) || $0.rawValue == preferred }
        return [askEveryTime] + apps.map(\.rawValue)
    }

    public static func title(forSetting value: String) -> String {
        NavigationApp(rawValue: value)?.title ?? L("Pytaj za każdym razem")
    }

    /// Trasa otwierana z ekranu samochodu: aplikacja z ustawień, jeśli jest zainstalowana i działa w CarPlay,
    /// w pozostałych przypadkach Mapy Apple. W aucie nie pytamy kierowcy o wybór.
    public static func carPlayURL(preferred: String, installed: [NavigationApp], destination: PickupDestination) -> URL? {
        if let app = NavigationApp(rawValue: preferred), app != .appleMaps, app.worksInCarPlay, installed.contains(app),
           let url = app.url(to: destination) {
            return url
        }
        // Schemat `maps:` zamiast adresu https: system ma otworzyć Mapy na ekranie samochodu, nie przeglądarkę.
        guard let location = destination.location, location.isValid else { return nil }
        return URL(string: "maps://?daddr=\(location.latitude),\(location.longitude)&dirflg=d")
    }
}
