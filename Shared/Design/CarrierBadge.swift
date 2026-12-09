import SwiftUI
import UIKit
import WidgetKit
import ParcelKit
import ParcelAppCore

/// Plakietka przewoźnika: logotyp z katalogu zasobów albo — gdy go brak — nazwa na kolorze marki.
struct CarrierBadge: View {
    let carrier: Carrier
    var height: CGFloat = 26
    /// Stała szerokość kolumny: szersze logotypy są proporcjonalnie zmniejszane, węższe — dosunięte do lewej.
    var columnWidth: CGFloat?

    var body: some View {
        framed
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(carrier.displayName))
    }

    @ViewBuilder
    private var framed: some View {
        if let columnWidth {
            decorated.frame(width: columnWidth, height: height, alignment: .leading)
        } else {
            decorated.frame(height: height)
        }
    }

    private var decorated: some View {
        badge
            .clipShape(RoundedRectangle(cornerRadius: height * 0.3, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: height * 0.3, style: .continuous)
                    .strokeBorder(Color.black.opacity(0.10), lineWidth: 0.5)
            }
    }

    @ViewBuilder
    private var badge: some View {
        if let image = UIImage(named: carrier.skin.logoAsset) {
            // W widżecie z akcentem kolorystycznym (przyciemniony ekran początkowy) logotyp zostaje w swoich kolorach.
            Image(uiImage: image)
                .resizable()
                .widgetAccentedRenderingMode(.fullColor)
                .scaledToFit()
        } else {
            fallback
        }
    }

    private var fallback: some View {
        let skin: CarrierSkin = carrier.skin
        return HStack(spacing: height * 0.18) {
            Image(systemName: skin.symbol)
            Text(skin.monogram)
        }
        .font(.system(size: height * 0.46, weight: .bold, design: .rounded))
        .foregroundStyle(skin.onPrimary)
        .padding(.horizontal, height * 0.36)
        .frame(height: height)
        .background {
            LinearGradient(colors: [skin.primary, skin.secondary], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

/// Mały znak przewoźnika: kolorowe kółko z symbolem (nagłówki sekcji, wiersze ustawień).
struct CarrierDot: View {
    let carrier: Carrier
    var size: CGFloat = 26

    var body: some View {
        let skin: CarrierSkin = carrier.skin
        return Image(systemName: skin.symbol)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(skin.onPrimary)
            .frame(width: size, height: size)
            .background {
                Circle().fill(skin.primary.gradient)
            }
    }
}
