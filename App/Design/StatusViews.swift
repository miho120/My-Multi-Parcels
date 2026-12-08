import SwiftUI
import ParcelKit
import ParcelAppCore

/// Ikona statusu z efektem symbolu: puls w drodze, „oddech” przy paczce czekającej na odbiór.
struct StatusIcon: View {
    @Environment(\.motionEnabled) private var motionEnabled
    let status: ParcelStatus

    private var isMoving: Bool {
        status == .inTransit || status == .outForDelivery
    }

    var body: some View {
        Image(systemName: status.symbol)
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.pulse, options: .repeating, isActive: motionEnabled && isMoving)
            .symbolEffect(.breathe, options: .repeating, isActive: motionEnabled && status == .readyForPickup)
    }
}

/// Pigułka statusu w kolorze statusu.
struct StatusPill: View {
    let status: ParcelStatus
    let text: String
    var prominent: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            StatusIcon(status: status)
            Text(text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .font(prominent ? Font.subheadline.weight(.semibold) : Font.caption.weight(.semibold))
        .foregroundStyle(prominent ? Color.white : status.color)
        .padding(.horizontal, prominent ? 12 : 9)
        .padding(.vertical, prominent ? 7 : 5)
        .background {
            Capsule().fill(prominent ? status.color : status.color.opacity(0.16))
        }
    }
}

/// Kolorowa etykieta aliasu numeru telefonu.
struct AliasCapsule: View {
    let tag: ProfileTag
    var compact: Bool = false

    var body: some View {
        Text(tag.name)
            .lineLimit(1)
            .font(compact ? Font.caption2.weight(.bold) : Font.caption.weight(.bold))
            .foregroundStyle(Color.readable(onHex: tag.colorHex))
            .padding(.horizontal, compact ? 7 : 9)
            .padding(.vertical, compact ? 3 : 4)
            .background {
                Capsule().fill(tag.color.gradient)
            }
    }
}

/// Czterostopniowy pasek postępu paczki ze znacznikiem przesuwającym się po trasie.
struct ProgressTrack: View {
    @Environment(\.motionEnabled) private var motionEnabled
    let status: ParcelStatus
    let tint: Color
    var showsLabels: Bool = false

    @State private var shown: CGFloat = 0

    static let labels: [String] = ["Nadana", "W drodze", "W doręczeniu", "Odebrana"]

    /// Dokąd sięga wypełnienie (0…1): do kropki etapu, a dla paczek w ruchu — w połowie drogi do następnej.
    private var fraction: CGFloat {
        switch status {
        case .created, .unknown: return 0
        case .inTransit: return 0.5
        case .exception, .returned, .cancelled: return 1.0 / 3.0
        case .outForDelivery: return 2.5 / 3.0
        case .readyForPickup: return 2.0 / 3.0
        case .delivered: return 1
        }
    }

    private var barColor: Color {
        status.isProblem ? status.color : tint
    }

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { proxy in
                track(width: proxy.size.width, height: proxy.size.height)
            }
            .frame(height: 22)
            if showsLabels {
                labels
            }
        }
        .onAppear {
            withMotion(motionEnabled, .spring(duration: 0.9, bounce: 0.25).delay(0.15)) {
                shown = fraction
            }
        }
        .onChange(of: fraction) { _, value in
            withMotion(motionEnabled, .spring(duration: 0.7, bounce: 0.2)) {
                shown = value
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Postęp: \(status.label)"))
    }

    private func track(width: CGFloat, height: CGFloat) -> some View {
        let inset: CGFloat = 11
        let usable: CGFloat = max(1, width - inset * 2)
        let tip: CGFloat = inset + usable * shown
        return ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.primary.opacity(0.10))
                .frame(height: 4)
                .padding(.horizontal, inset - 2)
            Capsule()
                .fill(barColor.gradient)
                .frame(width: max(4, tip - inset + 2), height: 4)
                .padding(.leading, inset - 2)
            ForEach(0..<4, id: \.self) { index in
                Circle()
                    .fill(CGFloat(index) / 3.0 <= shown + 0.01 ? barColor : Color.primary.opacity(0.18))
                    .frame(width: 8, height: 8)
                    .position(x: inset + usable * CGFloat(index) / 3.0, y: height / 2)
            }
            marker
                .position(x: tip, y: height / 2)
        }
    }

    private var marker: some View {
        Image(systemName: status.symbol)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(Color.white)
            .frame(width: 22, height: 22)
            .background {
                Circle().fill(barColor.gradient)
            }
            .overlay {
                Circle().strokeBorder(Theme.cardBackground, lineWidth: 2)
            }
            .shadow(color: barColor.opacity(0.35), radius: 4, y: 2)
    }

    private var labels: some View {
        HStack(spacing: 0) {
            ForEach(0..<4, id: \.self) { index in
                Text(Self.labels[index])
                    .font(.caption2)
                    .foregroundStyle(index <= status.stage ? Color.primary : Color.secondary)
                    .frame(maxWidth: .infinity, alignment: alignment(index))
            }
        }
    }

    private func alignment(_ index: Int) -> Alignment {
        if index == 0 { return .leading }
        if index == 3 { return .trailing }
        return .center
    }
}

/// Błyszcząca „zaślepka” na czas ładowania.
struct ShimmerBar: View {
    @Environment(\.motionEnabled) private var motionEnabled
    var height: CGFloat = 12
    @State private var phase: CGFloat = -1

    var body: some View {
        RoundedRectangle(cornerRadius: height / 2, style: .continuous)
            .fill(Theme.subtleFill)
            .frame(height: height)
            .overlay {
                GeometryReader { proxy in
                    LinearGradient(colors: [Color.clear, Color.white.opacity(0.45), Color.clear],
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
