import SwiftUI
import UIKit
import ParcelKit
import ParcelAppCore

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
