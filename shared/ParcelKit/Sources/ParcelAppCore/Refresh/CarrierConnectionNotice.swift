import Foundation
import ParcelKit

/// Wspólna wersja oświadczenia w obu aplikacjach. Zwiększ ją przy zmianie zakresu oświadczenia.
public enum CarrierConnectionNotice {
    public static let version = 1

    public static func termsURL(for carrier: Carrier) -> URL? {
        let page: String
        switch carrier {
        case .inpost: page = "https://terms.inpost-group.com/terms"
        case .dpd: page = "https://www.dpd.com/pl/pl/regulaminy-dpd-pickup/"
        case .dhl: page = "https://www.dhl.com/pl-pl/ecommerce/dla-ciebie/obsluga/dokumenty.html"
        case .orlen: page = "https://www.orlenpaczka.pl/cenniki-i-regulaminy/"
        case .gls: page = "https://gls-group.com/PL/pl/poznaj-mygls/"
        case .pocztex: page = "https://www.pocztex.pl/jowisz/uploads/2023/01/Regulamin-korzystania-z-Aplikacji-Mobilnej-pod-nazwa-Pocztex-Mobile.pdf"
        case .allegro: page = "https://allegro.pl/regulamin"
        case .ups, .fedex, .other: return nil
        }
        return URL(string: page)
    }
}
