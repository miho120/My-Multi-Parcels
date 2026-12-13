import SwiftUI
import UIKit
import ParcelKit
import ParcelAppCore

// Kolory, typografia i wymiary są w `Shared/Design/Tokens.swift` (wspólne z widżetem).
// Tutaj: ruch, haptyka i klocki, z których składają się ekrany aplikacji.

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
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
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

    /// Tło ekranu w kolorze systemu wizualnego (pod listą albo przewijaną treścią).
    func dsScreenBackground() -> some View {
        background {
            DS.bg.ignoresSafeArea()
        }
    }

    /// Nie pokazuj przewijanych opisów przez przyciski pływającego paska kart.
    /// System wyznacza dolny odstęp, również po obrocie i przy zmianie okna iPada.
    func dsBottomBarBackground() -> some View {
        // Oddzielamy krawędź listy od paska. Samo przykrycie tekstu tłem zostawia
        // go w obszarze dostępnym dla czytnika, mimo że tekst nie jest widoczny.
        padding(.bottom, 1)
            .background(DS.bg, ignoresSafeAreaEdges: .bottom)
    }

    /// Systemowa stopka formularza dziedziczy półprzezroczysty kolor drugoplanowy.
    func dsFooterText() -> some View {
        font(DSFont.secondary)
            .foregroundStyle(DS.text2)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Wyniesiona powierzchnia z cienkim obrysem: karta kodu, grupa wierszy, podpowiedź.
    func dsCard(radius: CGFloat = DS.radius) -> some View {
        background {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(DS.surface)
        }
        .overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(DS.line, lineWidth: DS.hairline)
        }
    }

    /// Wiersz listy na tle ekranu: bez systemowych separatorów i wcięć — treść sama trzyma marginesy.
    /// `isSelected` zaznacza wiersz, którego szczegóły stoją obok w układzie dwukolumnowym.
    func dsListRow(isSelected: Bool = false) -> some View {
        self
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            .listRowSeparator(.hidden)
            .listRowBackground(DSListRowBackground(isSelected: isSelected))
    }

    /// Wiersz formularza na wyniesionej powierzchni (ustawienia, edytory). Działa także na całej sekcji.
    /// Wybrany wiersz (spis ustawień na szerokim ekranie) dostaje zaokrąglone wypełnienie wewnątrz karty.
    func dsFormRow(isSelected: Bool = false) -> some View {
        self
            .listRowBackground(DSFormRowBackground(isSelected: isSelected))
            .listRowSeparatorTint(DS.line)
    }

    /// Formularz w systemie wizualnym: tło ekranu, spokojne etykiety wierszy, przełączniki w kolorze akcentu.
    func dsForm() -> some View {
        self
            .scrollContentBackground(.hidden)
            .dsScreenBackground()
            .dsBottomBarBackground()
            .labelStyle(DSRowLabelStyle())
            .tint(DS.accentFill)
    }
}

/// Tło wiersza listy; wybrany wiersz dostaje zaokrąglone wypełnienie, odsunięte od krawędzi kolumny.
private struct DSListRowBackground: View {
    let isSelected: Bool

    var body: some View {
        DS.bg
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                        .fill(DS.fill)
                        .overlay(alignment: .leading) { SelectionMark() }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 1)
                }
            }
    }
}

/// Tło wiersza formularza; wybrany wiersz dostaje zaokrąglone wypełnienie odsunięte od krawędzi karty.
private struct DSFormRowBackground: View {
    let isSelected: Bool

    var body: some View {
        DS.surface
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                        .fill(DS.fillStrong)
                        .overlay(alignment: .leading) { SelectionMark() }
                        .padding(4)
                }
            }
    }
}

/// Położenie znacznika odróżnia zaznaczony wiersz także w skali szarości.
private struct SelectionMark: View {
    var body: some View {
        Capsule().fill(DS.text).frame(width: 3)
            .padding(.vertical, 9)
            .accessibilityHidden(true)
    }
}

// MARK: - Klocki

/// Etykieta sekcji: mały, spokojny napis z opcjonalnym licznikiem.
struct DSSectionLabel: View {
    @Environment(\.motionEnabled) private var motionEnabled
    let title: String
    var count: Int?

    var body: some View {
        HStack(spacing: 7) {
            Text(title)
                .foregroundStyle(DS.text2)
            if let count {
                Text("\(count)")
                    .monospacedDigit()
                    .foregroundStyle(DS.text2)
                    .contentTransition(motionEnabled ? .numericText() : .identity)
            }
        }
        .font(DSFont.label)
        .textCase(nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Przycisk systemu wizualnego: główny (odwrócony kontrast) albo zwykły (wypełnienie kontrolki).
struct DSButtonStyle: ButtonStyle {
    enum Kind {
        case primary
        case secondary
        case destructive
    }

    var kind: Kind = .secondary
    /// Rozciąga przycisk na całą dostępną szerokość.
    var expands: Bool = true
    var height: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        DSButtonBody(configuration: configuration, kind: kind, expands: expands, height: height)
    }
}

/// Wygląd przycisku jako osobny widok — tylko widok może odczytać ze środowiska, czy przycisk jest aktywny.
private struct DSButtonBody: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.motionEnabled) private var motionEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    let configuration: ButtonStyleConfiguration
    let kind: DSButtonStyle.Kind
    let expands: Bool
    let height: CGFloat

    var body: some View {
        configuration.label
            .font(DSFont.bodyStrong)
            .lineLimit(nil)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minWidth: 44, maxWidth: expands ? CGFloat.infinity : nil, minHeight: max(44, height))
            .background {
                RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                    .fill(kind == .primary ? DS.text : DS.fill)
            }
            .overlay {
                if contrast == .increased {
                    RoundedRectangle(cornerRadius: DS.controlRadius).strokeBorder(DS.lineStrong, lineWidth: 1.5)
                }
            }
            .contentShape(Rectangle())
            .opacity(opacity)
            .animation(motionEnabled ? .snappy(duration: 0.15) : nil, value: configuration.isPressed)
    }

    private var opacity: Double {
        if !isEnabled { return 0.38 }
        return configuration.isPressed ? 0.72 : 1
    }

    private var ink: Color {
        switch kind {
        case .primary: return DS.bg
        case .secondary: return DS.text
        case .destructive: return DS.red
        }
    }
}

/// Wiersz listy jako przycisk: podświetlenie całego wiersza przy dotknięciu.
struct RowButtonStyle: ButtonStyle {
    @Environment(\.motionEnabled) private var motionEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                configuration.isPressed ? DS.surface : Color.clear
            }
            .animation(motionEnabled ? .snappy(duration: 0.15) : nil, value: configuration.isPressed)
    }
}

/// Chip właściwości: mała etykieta na wypełnieniu kontrolki (status, numer, sposób dostawy).
struct PropertyChip<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 6) {
            content()
        }
        .font(DSFont.label)
        .foregroundStyle(DS.text)
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .frame(minHeight: 30)
        .background {
            RoundedRectangle(cornerRadius: DS.chipRadius, style: .continuous)
                .fill(DS.fill)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Chip filtra: zaznaczony ma odwrócony kontrast, niezaznaczony — tylko obrys.
struct FilterChip<Content: View>: View {
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    let isOn: Bool
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isOn && differentiate {
                    Image(systemName: "checkmark").accessibilityHidden(true)
                }
                content()
            }
            .font(DSFont.label)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(isOn ? DS.bg : DS.text2)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(minWidth: 44, minHeight: 30)
            .background {
                RoundedRectangle(cornerRadius: DS.chipRadius, style: .continuous)
                    .fill(isOn ? DS.text : Color.clear)
            }
            .overlay {
                RoundedRectangle(cornerRadius: DS.chipRadius, style: .continuous)
                    .strokeBorder(isOn ? Color.clear : DS.lineStrong, lineWidth: DS.hairline)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }
}

/// Zakładki tekstowe: zaznaczona dostaje wypełnienie, pozostałe są samym napisem.
struct TextTab: View {
    @Environment(\.motionEnabled) private var motionEnabled
    let title: String
    let count: Int
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .foregroundStyle(isOn ? DS.text : DS.text3)
                if count > 0 {
                    Text("\(count)")
                        .monospacedDigit()
                        .foregroundStyle(isOn ? DS.text3 : DS.text4)
                        .contentTransition(motionEnabled ? .numericText() : .identity)
                }
            }
            .font(DSFont.bodyStrong)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(minHeight: 34)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isOn ? DS.fill : Color.clear)
            }
            .overlay(alignment: .bottom) {
                if isOn {
                    Capsule().fill(DS.text).frame(width: 18, height: 2)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }
}

/// Etykieta wiersza ustawień: spokojna ikona i tekst w kolorze treści (zamiast systemowego koloru akcentu).
struct DSRowLabelStyle: LabelStyle {
    enum Tone {
        case normal
        case warning
        case destructive
    }

    var tone: Tone = .normal

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.icon
                .font(DSFont.body)
                .foregroundStyle(iconColor)
                .frame(minWidth: 22)
                .accessibilityHidden(true)
            configuration.title
                .foregroundStyle(titleColor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var iconColor: Color {
        switch tone {
        case .normal: return DS.text3
        case .warning: return DS.amberText
        case .destructive: return DS.red
        }
    }

    private var titleColor: Color {
        switch tone {
        case .normal: return DS.text
        case .warning: return DS.text
        case .destructive: return DS.red
        }
    }
}

/// Cienka linia oddzielająca wiersze.
struct Hairline: View {
    var body: some View {
        Rectangle()
            .fill(DS.line)
            .frame(height: DS.hairline)
    }
}

/// Układ zawijany: elementy stoją w wierszu, a gdy brakuje miejsca — przechodzą do następnego (chipy właściwości).
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let maxWidth: CGFloat = proposal.width ?? CGFloat.greatestFiniteMagnitude
        let frames: [CGRect] = arrange(maxWidth: maxWidth, subviews: subviews)
        var width: CGFloat = 0
        var height: CGFloat = 0
        for frame in frames {
            width = max(width, frame.maxX)
            height = max(height, frame.maxY)
        }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let frames: [CGRect] = arrange(maxWidth: bounds.width, subviews: subviews)
        for (index, subview) in subviews.enumerated() {
            let frame: CGRect = frames[index]
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }

    private func arrange(maxWidth: CGFloat, subviews: Subviews) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size: CGSize = subview.sizeThatFits(ProposedViewSize.unspecified)
            let width: CGFloat = min(size.width, maxWidth)
            if x > 0, x + width > maxWidth {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            let height = size.width > maxWidth
                ? subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height : size.height
            frames.append(CGRect(x: x, y: y, width: width, height: height))
            x += width + spacing
            rowHeight = max(rowHeight, height)
        }
        return frames
    }
}
