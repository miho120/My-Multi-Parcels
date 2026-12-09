import SwiftUI
import ParcelKit
import ParcelAppCore

// Kolory wspólne dla aplikacji i widżetu.

extension Color {
    /// Kolor z zapisu `#RRGGBB`.
    init(hex: String) {
        let cleaned: String = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        let value: UInt64 = UInt64(cleaned, radix: 16) ?? 0x888888
        let red = Double((value >> 16) & 0xFF) / 255
        let green = Double((value >> 8) & 0xFF) / 255
        let blue = Double(value & 0xFF) / 255
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: 1)
    }

    /// Czytelny kolor tekstu na tle o podanym kolorze (ciemny na jasnych, biały na ciemnych).
    static func readable(onHex hex: String) -> Color {
        let cleaned: String = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        let value: UInt64 = UInt64(cleaned, radix: 16) ?? 0x888888
        let red = Double((value >> 16) & 0xFF) / 255
        let green = Double((value >> 8) & 0xFF) / 255
        let blue = Double(value & 0xFF) / 255
        let luminance = 0.299 * red + 0.587 * green + 0.114 * blue
        return luminance > 0.72 ? Color.black.opacity(0.85) : Color.white
    }
}

extension Carrier {
    var skin: CarrierSkin { CarrierSkin.skin(for: self) }
}

extension CarrierSkin {
    var primary: Color { Color(hex: primaryHex) }
    var secondary: Color { Color(hex: secondaryHex) }
    var onPrimary: Color { Color(hex: onPrimaryHex) }
    var accent: Color { Color(hex: accentHex) }
    /// Kolor liter kodu na kafelku przewoźnika.
    var codeInk: Color { Color(hex: codeInkHex) }
}

extension ParcelStatus {
    var color: Color { Color(hex: colorHex) }
}

extension ProfileTag {
    var color: Color { Color(hex: colorHex) }
}

extension PhoneProfile {
    var color: Color { Color(hex: colorHex) }
}
