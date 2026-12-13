import Foundation

/// Rejestr dostawców: który przewoźnik potrafi sam pobierać paczki z konta.
public enum CarrierProviders {
    /// Dostawca dla przewoźnika albo `nil`, gdy paczki dodaje się tylko ręcznie po numerze.
    public static func provider(for carrier: Carrier) -> (any CarrierProvider)? {
        switch carrier {
        case .inpost: return InPostProvider()
        case .dpd: return DPDProvider()
        case .dhl: return DHLProvider()
        case .orlen: return OrlenProvider()
        case .gls: return GLSProvider()
        case .pocztex: return PocztexProvider()
        case .allegro: return AllegroProvider()
        case .ups, .fedex, .other: return nil
        }
    }
}
