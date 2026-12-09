import SwiftUI
import UIKit
import WidgetKit
import ParcelKit
import ParcelAppCore

/// Kafelek przewoźnika: krótki kod na kolorze marki. Jedyny mocny akcent kolorystyczny w wierszu paczki.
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
        if let image = UIImage(named: carrier.skin.logoAsset) {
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
