import Foundation
import ParcelKit

/// „Skórka” przewoźnika: kolory marki i zasoby graficzne karty paczki.
/// Kolory w postaci `#RRGGBB` — zamianą na `Color` zajmuje się warstwa SwiftUI.
public struct CarrierSkin: Sendable, Hashable {
    public var carrier: Carrier
    /// Główny kolor marki (tło znaku i nagłówka szczegółów).
    public var primaryHex: String
    /// Drugi kolor marki (akcenty i gradient).
    public var secondaryHex: String
    /// Kolor tekstu i ikon na tle głównym.
    public var onPrimaryHex: String
    /// Kolor akcentu czytelny na jasnym i ciemnym tle karty (pasek postępu, pigułki).
    public var accentHex: String
    /// Nazwa logotypu w katalogu zasobów.
    public var logoAsset: String
    /// Symbol SF używany, gdy logotypu brak.
    public var symbol: String
    /// Krótki znak tekstowy (awaryjny zamiennik logotypu).
    public var monogram: String

    public static func skin(for carrier: Carrier) -> CarrierSkin {
        switch carrier {
        case .inpost:
            return CarrierSkin(carrier: carrier, primaryHex: "#FFCB04", secondaryHex: "#424143", onPrimaryHex: "#1D1D1B",
                               accentHex: "#F5B800", logoAsset: "logo-inpost", symbol: "lock.square.stack", monogram: "InPost")
        case .dpd:
            return CarrierSkin(carrier: carrier, primaryHex: "#DC0032", secondaryHex: "#414042", onPrimaryHex: "#FFFFFF",
                               accentHex: "#DC0032", logoAsset: "logo-dpd", symbol: "shippingbox", monogram: "DPD")
        case .dhl:
            return CarrierSkin(carrier: carrier, primaryHex: "#FFCC00", secondaryHex: "#D40511", onPrimaryHex: "#D40511",
                               accentHex: "#D40511", logoAsset: "logo-dhl", symbol: "airplane", monogram: "DHL")
        case .orlen:
            return CarrierSkin(carrier: carrier, primaryHex: "#D81E04", secondaryHex: "#676D6F", onPrimaryHex: "#FFFFFF",
                               accentHex: "#D81E04", logoAsset: "logo-orlen", symbol: "fuelpump", monogram: "ORLEN")
        case .gls:
            return CarrierSkin(carrier: carrier, primaryHex: "#061AB1", secondaryHex: "#FFD101", onPrimaryHex: "#FFFFFF",
                               accentHex: "#2F54EB", logoAsset: "logo-gls", symbol: "arrow.triangle.turn.up.right.circle", monogram: "GLS")
        case .pocztex:
            return CarrierSkin(carrier: carrier, primaryHex: "#D52B1E", secondaryHex: "#FFD500", onPrimaryHex: "#FFFFFF",
                               accentHex: "#D52B1E", logoAsset: "logo-pocztex", symbol: "envelope", monogram: "Pocztex")
        case .ups:
            return CarrierSkin(carrier: carrier, primaryHex: "#351C15", secondaryHex: "#FFB500", onPrimaryHex: "#FFB500",
                               accentHex: "#B8860B", logoAsset: "logo-ups", symbol: "shield", monogram: "UPS")
        case .fedex:
            return CarrierSkin(carrier: carrier, primaryHex: "#4D148C", secondaryHex: "#FF6600", onPrimaryHex: "#FFFFFF",
                               accentHex: "#7B3FC4", logoAsset: "logo-fedex", symbol: "airplane.departure", monogram: "FedEx")
        case .allegro:
            return CarrierSkin(carrier: carrier, primaryHex: "#FF5A00", secondaryHex: "#222222", onPrimaryHex: "#FFFFFF",
                               accentHex: "#FF5A00", logoAsset: "logo-allegro", symbol: "bag", monogram: "allegro")
        case .other:
            return CarrierSkin(carrier: carrier, primaryHex: "#5E6B7A", secondaryHex: "#2C3440", onPrimaryHex: "#FFFFFF",
                               accentHex: "#5E6B7A", logoAsset: "logo-other", symbol: "shippingbox", monogram: L("Paczka"))
        }
    }
}

extension CarrierSkin {
    /// Krótki kod przewoźnika na kafelku (jak kody lotnisk): równy, zwarty i rozpoznawalny w gęstej liście.
    public var code: String {
        switch carrier {
        case .inpost: return "INP"
        case .dpd: return "DPD"
        case .dhl: return "DHL"
        case .orlen: return "ORL"
        case .gls: return "GLS"
        case .pocztex: return "PX"
        case .ups: return "UPS"
        case .fedex: return "FDX"
        case .allegro: return "ALG"
        case .other: return ""
        }
    }

    /// Kolor liter kodu na tle `primaryHex` — drugi kolor marki tam, gdzie marka ma dwa wyraziste.
    public var codeInkHex: String {
        switch carrier {
        case .gls, .fedex: return secondaryHex
        default: return onPrimaryHex
        }
    }
}

extension ParcelStatus {
    /// Symbol SF pokazywany przy statusie.
    public var symbol: String {
        switch self {
        case .created: return "tag"
        case .inTransit: return "truck.box"
        case .outForDelivery: return "figure.walk.motion"
        case .readyForPickup: return "tray.and.arrow.down.fill"
        case .delivered: return "checkmark.circle.fill"
        case .returned: return "arrow.uturn.backward.circle"
        case .cancelled: return "xmark.circle"
        case .exception: return "exclamationmark.triangle.fill"
        case .unknown: return "questionmark.circle"
        }
    }

    /// Kolor statusu (`#RRGGBB`), niezależny od przewoźnika.
    public var colorHex: String {
        switch self {
        case .created: return "#8E8E93"
        case .inTransit: return "#0A84FF"
        case .outForDelivery: return "#5E5CE6"
        case .readyForPickup: return "#FF9F0A"
        case .delivered: return "#30D158"
        case .returned: return "#AC8E68"
        case .cancelled: return "#8E8E93"
        case .exception: return "#FF453A"
        case .unknown: return "#8E8E93"
        }
    }

    /// Etykieta statusu po polsku.
    public var label: String {
        StatusNormalizer.label(for: self)
    }
}
