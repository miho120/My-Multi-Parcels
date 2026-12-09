import SwiftUI
import UIKit
import WidgetKit
import ParcelKit
import ParcelAppCore

/// Rezerwowy kafelek przewoźnika: krótki kod na kolorze marki — tam, gdzie nie ma zasobu ze znakiem
/// (np. „inny przewoźnik”). W widokach używaj `CarrierIcon`, który sam sięga po ten kafelek.
struct CarrierTile: View {
    let carrier: Carrier
    var size: CGFloat = 32

    var body: some View {
        let skin: CarrierSkin = carrier.skin
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        return mark(skin)
            .frame(width: size, height: size)
            .background {
                shape.fill(skin.primary)
            }
            .overlay {
                // Cienki obrys, żeby żółte i białe kafelki nie zlewały się z jasnym tłem.
                shape.strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(carrier.displayName))
    }

    @ViewBuilder
    private func mark(_ skin: CarrierSkin) -> some View {
        if skin.code.isEmpty {
            Image(systemName: "shippingbox.fill")
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundStyle(skin.codeInk)
        } else {
            Text(skin.code)
                .font(.system(size: size * (skin.code.count > 2 ? 0.34 : 0.40), weight: .heavy))
                .tracking(-0.3)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(skin.codeInk)
        }
    }
}

/// Znak przewoźnika: prawdziwe logo marki w kwadracie — wiersze paczek, szczegóły, widżet, zakładka „Numery”.
/// Jedyny mocny akcent kolorystyczny w wierszu paczki.
/// Zasoby `icon-<przewoźnik>` składa `tools/make_carrier_icons.py`; bez zasobu zostaje kafelek z kodem.
struct CarrierIcon: View {
    let carrier: Carrier
    var size: CGFloat = 32

    var body: some View {
        if let image = CarrierIcon.image(for: carrier) {
            let shape = RoundedRectangle(cornerRadius: size * CarrierIcon.cornerRatio, style: .continuous)
            Image(uiImage: image)
                .resizable()
                .interpolation(.high)
                .widgetAccentedRenderingMode(.fullColor)
                .frame(width: size, height: size)
                .clipShape(shape)
                .overlay {
                    // Cienki obrys, żeby białe i żółte znaki nie zlewały się z jasnym tłem.
                    shape.strokeBorder(Color.black.opacity(0.10), lineWidth: 0.5)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(carrier.displayName))
        } else {
            CarrierTile(carrier: carrier, size: size)
        }
    }

    private static let cornerRatio: CGFloat = 0.28

    static func image(for carrier: Carrier) -> UIImage? {
        guard BrandMarks.isEnabled else { return nil }
        return UIImage(named: "icon-" + carrier.rawValue)
    }

    /// Znak pomniejszony do pozycji menu. Menu systemowe rysuje obraz w jego własnym rozmiarze i nie przycina
    /// rogów, więc dostaje gotową miniaturę w pełnym kolorze.
    static func menuImage(for carrier: Carrier, side: CGFloat = 24) -> UIImage? {
        guard let image = image(for: carrier) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        let radius: CGFloat = side * cornerRatio
        let thumbnail: UIImage = UIGraphicsImageRenderer(size: rect.size).image { _ in
            UIBezierPath(roundedRect: rect, cornerRadius: radius).addClip()
            image.draw(in: rect)
            let outline = UIBezierPath(roundedRect: rect.insetBy(dx: 0.25, dy: 0.25), cornerRadius: radius)
            outline.lineWidth = 0.5
            UIColor.black.withAlphaComponent(0.12).setStroke()
            outline.stroke()
        }
        return thumbnail.withRenderingMode(.alwaysOriginal)
    }
}

/// Pełny logotyp przewoźnika (ekrany logowania i wyboru przewoźnika), z kafelkiem jako rezerwą.
struct CarrierBadge: View {
    let carrier: Carrier
    var height: CGFloat = 26

    var body: some View {
        badge
            .frame(height: height)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(carrier.displayName))
    }

    @ViewBuilder
    private var badge: some View {
        if BrandMarks.isEnabled, let image = UIImage(named: carrier.skin.logoAsset) {
            Image(uiImage: image)
                .resizable()
                .widgetAccentedRenderingMode(.fullColor)
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: height * 0.26, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: height * 0.26, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.10), lineWidth: 0.5)
                }
        } else {
            CarrierTile(carrier: carrier, size: height)
        }
    }
}
