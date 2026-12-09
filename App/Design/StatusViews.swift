import SwiftUI
import ParcelKit
import ParcelAppCore

/// Czteroetapowy pasek postępu: cztery cienkie odcinki, bieżący wyróżniony.
struct StageTrack: View {
    @Environment(\.motionEnabled) private var motionEnabled
    let status: ParcelStatus
    var direction: ParcelDirection = .incoming
    var showsLabels: Bool = true

    @State private var revealed: Bool = false

    private var labels: [String] {
        // Paczka czekająca w punkcie nie jest już „w doręczeniu”.
        let waiting: Bool = status == .readyForPickup
        if direction == .outgoing {
            return [L("Nadana"), L("W drodze"), waiting ? L("Czeka na odbiór") : L("W doręczeniu"), L("U odbiorcy")]
        }
        return [L("Nadana"), L("W drodze"), waiting ? L("Do odbioru") : L("W doręczeniu"), L("Odebrana")]
    }

    /// Etap, na którym paczka jest teraz (0…3); `-1`, gdy jeszcze nie ruszyła.
    private var current: Int {
        switch status {
        case .created, .unknown: return -1
        case .inTransit, .exception, .returned, .cancelled: return 1
        case .outForDelivery, .readyForPickup: return 2
        case .delivered: return 3
        }
    }

    private var tint: Color {
        status.isProblem ? DS.red : DS.text
    }

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            ForEach(0..<4, id: \.self) { index in
                segment(index)
            }
        }
        .onAppear {
            withMotion(motionEnabled, .snappy(duration: 0.6).delay(0.1)) {
                revealed = true
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(L("Postęp: \(status.label)")))
    }

    private func segment(_ index: Int) -> some View {
        let reached: Bool = revealed && index <= current
        let isCurrent: Bool = index == current
        return VStack(alignment: .leading, spacing: 7) {
            Capsule()
                .fill(reached ? (isCurrent ? tint : DS.text3) : DS.fillStrong)
                .frame(height: 3)
            if showsLabels {
                Text(labels[index])
                    .font(isCurrent ? Font.caption2.weight(.semibold) : Font.caption2.weight(.medium))
                    .foregroundStyle(isCurrent ? DS.text : (index < current ? DS.text3 : DS.text4))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Błyszcząca „zaślepka” na czas ładowania.
struct ShimmerBar: View {
    @Environment(\.motionEnabled) private var motionEnabled
    var height: CGFloat = 12
    @State private var phase: CGFloat = -1

    var body: some View {
        RoundedRectangle(cornerRadius: height / 2, style: .continuous)
            .fill(DS.fill)
            .frame(height: height)
            .overlay {
                GeometryReader { proxy in
                    LinearGradient(colors: [Color.clear, DS.text.opacity(0.12), Color.clear],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: proxy.size.width * 0.5)
                        .offset(x: proxy.size.width * phase)
                }
                .clipShape(RoundedRectangle(cornerRadius: height / 2, style: .continuous))
            }
            .onAppear {
                guard motionEnabled else { return }
                withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) {
                    phase = 1.2
                }
            }
    }
}
