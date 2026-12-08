import Foundation

/// Przewoźnik obsługiwany przez aplikację.
public enum Carrier: String, Codable, CaseIterable, Sendable, Hashable {
    case inpost
    case dpd
    case dhl
    case orlen
    case gls
    case pocztex
    case ups
    case fedex
    case allegro
    case other

    /// Nazwa pokazywana użytkownikowi.
    public var displayName: String {
        switch self {
        case .inpost: return "InPost"
        case .dpd: return "DPD"
        case .dhl: return "DHL"
        case .orlen: return "ORLEN Paczka"
        case .gls: return "GLS"
        case .pocztex: return "Pocztex"
        case .ups: return "UPS"
        case .fedex: return "FedEx"
        case .allegro: return "Allegro"
        case .other: return "Inny"
        }
    }

    /// Sposób logowania do konta przewoźnika.
    public var loginMethod: LoginMethod {
        switch self {
        case .inpost, .gls, .pocztex: return .web
        case .dpd, .dhl, .orlen: return .sms
        case .ups, .fedex, .allegro, .other: return .none
        }
    }

    /// Przewoźnicy, dla których aplikacja potrafi sama pobierać paczki z konta.
    public static var accountCarriers: [Carrier] {
        allCases.filter { $0.loginMethod != .none }
    }

    /// Przewoźnicy do wyboru przy ręcznym dodawaniu paczki.
    public static var manualCarriers: [Carrier] {
        [.inpost, .dpd, .dhl, .orlen, .gls, .pocztex, .ups, .fedex, .other]
    }

    /// Czym użytkownik loguje się u tego przewoźnika (do podpowiedzi w formularzu).
    public var loginHint: String {
        switch self {
        case .inpost: return "Numer telefonu i kod SMS na stronie InPost"
        case .dpd, .dhl, .orlen: return "Numer telefonu i kod SMS"
        case .gls: return "Numer telefonu i hasło konta myGLS"
        case .pocztex: return "E-mail i hasło konta z aplikacji Pocztex"
        case .ups, .fedex, .allegro, .other: return "Tylko ręczne dodawanie po numerze"
        }
    }

    /// Adres strony śledzenia u przewoźnika dla danego numeru.
    public func trackingPageURL(for number: String) -> URL? {
        let n = FormEncoding.escape(number)
        let string: String
        switch self {
        case .inpost: string = "https://inpost.pl/sledzenie-przesylek?number=\(n)"
        case .dpd: string = "https://tracktrace.dpd.com.pl/parcelDetails?typ=1&p1=\(n)"
        case .dhl: string = "https://www.dhl.com/pl-pl/home/tracking.html?tracking-id=\(n)"
        case .orlen: string = "https://www.orlenpaczka.pl/sledz-paczke/?numer=\(n)"
        case .gls: string = "https://gls-group.com/PL/pl/sledzenie-paczek?match=\(n)"
        case .pocztex: string = "https://emonitoring.poczta-polska.pl/?numer=\(n)"
        case .ups: string = "https://www.ups.com/track?loc=pl_PL&tracknum=\(n)"
        case .fedex: string = "https://www.fedex.com/fedextrack/?trknbr=\(n)"
        case .allegro: string = "https://allegro.pl/kampania/one/kurier/sledzenie-paczki?numer=\(n)"
        case .other: return nil
        }
        return URL(string: string)
    }
}

public enum LoginMethod: String, Codable, Sendable {
    /// Logowanie na stronie przewoźnika we wbudowanej przeglądarce.
    case web
    /// Natywny formularz: numer telefonu + kod SMS.
    case sms
    /// Brak logowania kontem — tylko ręczne śledzenie po numerze.
    case none
}
