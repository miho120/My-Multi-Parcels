import SwiftUI
import ParcelKit
import ParcelAppCore

/// Wygląd statusu: kolor znaczenia i kształt znaku.
struct StatusLook {
    enum Glyph: Equatable {
        /// Przerywany pierścień: jeszcze nic się nie dzieje.
        case dashed
        /// Pierścień z wycinkiem koła — jaka część drogi za paczką.
        case pie(Double)
        /// Pełne koło z symbolem: stan, który coś znaczy dla użytkownika.
        case solid(String)
        /// Pierścień z symbolem: paczka zakończona bez doręczenia.
        case outline(String)
    }

    var color: Color
    var ink: Color
    var glyph: Glyph

    /// Znak dla statusu widzianego przez odbiorcę albo — dla paczek nadanych — przez nadawcę.
    static func make(_ status: ParcelStatus, direction: ParcelDirection = .incoming) -> StatusLook {
        let outgoing: Bool = direction == .outgoing
        switch status {
        case .created:
            // Nadawca ma tu coś do zrobienia (nadać paczkę); odbiorca tylko czeka.
            if outgoing {
                return StatusLook(color: DS.amber, ink: DS.onAmber, glyph: .solid("arrow.up"))
            }
            return StatusLook(color: DS.text4, ink: DS.text4, glyph: .dashed)
        case .inTransit:
            return StatusLook(color: DS.accent, ink: DS.accent, glyph: .pie(0.34))
        case .outForDelivery:
            return StatusLook(color: DS.accent, ink: DS.accent, glyph: .pie(0.67))
        case .readyForPickup:
            if outgoing {
                return StatusLook(color: DS.accent, ink: DS.accent, glyph: .pie(0.85))
            }
            return StatusLook(color: DS.amber, ink: DS.onAmber, glyph: .solid("arrow.down"))
        case .delivered:
            return StatusLook(color: DS.green, ink: DS.bg, glyph: .solid("checkmark"))
        case .exception:
            return StatusLook(color: DS.red, ink: DS.bg, glyph: .solid("exclamationmark"))
        case .returned:
            return StatusLook(color: DS.text3, ink: DS.text3, glyph: .outline("arrow.uturn.backward"))
        case .cancelled:
            return StatusLook(color: DS.text3, ink: DS.text3, glyph: .outline("xmark"))
        case .unknown:
            return StatusLook(color: DS.text4, ink: DS.text4, glyph: .dashed)
        }
    }

    /// Kolor tekstu statusu (bursztyn ma na jasnym tle ciemniejszy odcień).
    var textColor: Color {
        if case .solid(let symbol) = glyph, symbol == "arrow.down" || symbol == "arrow.up" {
            return DS.amberText
        }
        return color
    }
}

/// Znak statusu paczki: pierścień wypełniany jak wykres postępu.
struct StatusRing: View {
    let status: ParcelStatus
    var direction: ParcelDirection = .incoming
    var size: CGFloat = 15
    var isProblemResolved = false

    var body: some View {
        // Zarys odróżnia własne oznaczenie od potwierdzonego doręczenia.
        let look = isProblemResolved
            ? StatusLook(color: DS.accent, ink: DS.accent, glyph: .outline("checkmark"))
            : StatusLook.make(status, direction: direction)
        return ZStack {
            shape(look)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var lineWidth: CGFloat {
        max(1.3, size * 0.11)
    }

    @ViewBuilder
    private func shape(_ look: StatusLook) -> some View {
        switch look.glyph {
        case .dashed:
            Circle()
                .strokeBorder(look.color, style: StrokeStyle(lineWidth: lineWidth, dash: [size * 0.15, size * 0.16]))
        case .pie(let fraction):
            Circle()
                .strokeBorder(look.color, lineWidth: lineWidth)
            PieSlice(fraction: fraction)
                .fill(look.color)
                .padding(size * 0.22)
        case .solid(let symbol):
            Circle()
                .fill(look.color)
            Image(systemName: symbol)
                .font(.system(size: size * 0.52, weight: .heavy))
                .foregroundStyle(look.ink)
        case .outline(let symbol):
            Circle()
                .strokeBorder(look.color, lineWidth: lineWidth)
            Image(systemName: symbol)
                .font(.system(size: size * 0.46, weight: .heavy))
                .foregroundStyle(look.ink)
        }
    }
}

/// Wycinek koła od godziny dwunastej zgodnie z ruchem wskazówek zegara.
struct PieSlice: Shape {
    var fraction: Double

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius: CGFloat = min(rect.width, rect.height) / 2
        let clamped: Double = min(1, max(0, fraction))
        path.move(to: center)
        path.addArc(center: center, radius: radius, startAngle: Angle.degrees(-90),
                    endAngle: Angle.degrees(-90 + 360 * clamped), clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// Znak statusu z nazwą — druga linia wiersza, chip właściwości.
struct StatusLabel: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let status: ParcelStatus
    let text: String
    var direction: ParcelDirection = .incoming
    var ringSize: CGFloat = 15

    var body: some View {
        HStack(spacing: 6) {
            StatusRing(status: status, direction: direction, size: typeSize.isAccessibilitySize ? ringSize * 1.5 : ringSize)
            Text(text)
                .lineLimit(typeSize >= .xxLarge ? nil : 1)
        }
    }
}

/// Znacznik numeru telefonu: kolorowa kropka i alias.
struct ProfileTagLabel: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let name: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text(name)
                .lineLimit(typeSize >= .xxLarge ? nil : 1)
        }
        .font(DSFont.meta)
        .foregroundStyle(DS.text3)
    }
}
