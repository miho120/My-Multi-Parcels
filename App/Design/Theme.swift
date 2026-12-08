import SwiftUI
import UIKit
import ParcelKit
import ParcelAppCore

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

/// Wspólne wymiary i kolory tła.
enum Theme {
    static let cardRadius: CGFloat = 22
    static let cardPadding: CGFloat = 14
    static let screenPadding: CGFloat = 16

    static var screenBackground: Color { Color(uiColor: .systemGroupedBackground) }
    static var cardBackground: Color { Color(uiColor: .secondarySystemGroupedBackground) }
    static var subtleFill: Color { Color(uiColor: .tertiarySystemFill) }
    /// Wypełnienie wyróżnionych przycisków — to samo w obu motywach, żeby biały tekst zawsze był czytelny.
    static let brandFill: Color = Color(hex: "#4F46E5")
}

// MARK: - Ruch i haptyka

private struct MotionEnabledKey: EnvironmentKey {
    static let defaultValue: Bool = true
}

private struct HapticsEnabledKey: EnvironmentKey {
    static let defaultValue: Bool = true
}

extension EnvironmentValues {
    /// `false`, gdy użytkownik ograniczył ruch (w systemie albo w ustawieniach aplikacji).
    var motionEnabled: Bool {
        get { self[MotionEnabledKey.self] }
        set { self[MotionEnabledKey.self] = newValue }
    }

    var hapticsEnabled: Bool {
        get { self[HapticsEnabledKey.self] }
        set { self[HapticsEnabledKey.self] = newValue }
    }
}

/// Wykonuje zmianę z animacją albo — przy ograniczonym ruchu — od razu.
func withMotion(_ enabled: Bool, _ animation: Animation = .snappy, _ change: () -> Void) {
    if enabled {
        withAnimation(animation) {
            change()
        }
    } else {
        change()
    }
}

private struct SelectionHaptics<Value: Equatable>: ViewModifier {
    @Environment(\.hapticsEnabled) private var hapticsEnabled
    let trigger: Value

    func body(content: Content) -> some View {
        content.sensoryFeedback(trigger: trigger) { _, _ in
            hapticsEnabled ? SensoryFeedback.selection : nil
        }
    }
}

private struct SuccessHaptics<Value: Equatable>: ViewModifier {
    @Environment(\.hapticsEnabled) private var hapticsEnabled
    let trigger: Value

    func body(content: Content) -> some View {
        content.sensoryFeedback(trigger: trigger) { _, _ in
            hapticsEnabled ? SensoryFeedback.success : nil
        }
    }
}

extension View {
    /// Delikatne „kliknięcie” przy zmianie wartości (jeśli haptyka jest włączona).
    func selectionHaptics<Value: Equatable>(trigger: Value) -> some View {
        modifier(SelectionHaptics(trigger: trigger))
    }

    func successHaptics<Value: Equatable>(trigger: Value) -> some View {
        modifier(SuccessHaptics(trigger: trigger))
    }

    /// Karta: zaokrąglone tło w kolorze grupy.
    func cardBackground(radius: CGFloat = Theme.cardRadius) -> some View {
        background {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Theme.cardBackground)
        }
    }
}

// MARK: - Liquid Glass

/// Chip na systemowym szkle: włączony jest wypełniony kolorem, wyłączony — przezroczysty.
/// Celowo korzysta ze stylów przycisków `.glass` / `.glassProminent`: własne `glassEffect` w przewijanym
/// pasku potrafiło w ogóle się nie narysować.
struct GlassChip<Content: View>: View {
    let isOn: Bool
    let tint: Color
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        if isOn {
            Button(action: action) {
                label
            }
            .buttonStyle(.glassProminent)
            .tint(tint)
        } else {
            Button(action: action) {
                label
            }
            .buttonStyle(.glass)
        }
    }

    private var label: some View {
        content()
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
    }
}
