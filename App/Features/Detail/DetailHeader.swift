import SwiftUI
import ParcelKit
import ParcelAppCore

/// Nagłówek szczegółów: plakietka przewoźnika, nazwa, status, termin i pasek postępu
/// na animowanym gradiencie w barwach przewoźnika.
struct DetailHeader: View {
    let detail: ParcelDetailModel

    private var skin: CarrierSkin { detail.carrier.skin }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                CarrierBadge(carrier: detail.carrier, height: 32)
                Spacer(minLength: 8)
                ForEach(detail.tags) { tag in
                    AliasCapsule(tag: tag)
                }
            }
            Text(detail.title)
                .font(.title2.weight(.bold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            StatusPill(status: detail.status, text: detail.statusText, prominent: true)
            if let summary = detail.summary {
                Label(summary, systemImage: detail.isUrgent ? "hourglass" : "calendar")
                    .font(.headline)
                    .foregroundStyle(detail.isUrgent ? Color.orange : Color.primary)
                    .contentTransition(.numericText())
            }
            ProgressTrack(status: detail.status, tint: skin.accent, showsLabels: true)
                .padding(.top, 2)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            MeshHeaderBackground(skin: skin)
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(skin.primary.opacity(0.30), lineWidth: 1)
        }
    }
}

/// Tło nagłówka: siatka gradientu 3×3 w kolorach marki, powoli „oddychająca”.
struct MeshHeaderBackground: View {
    @Environment(\.motionEnabled) private var motionEnabled
    let skin: CarrierSkin

    var body: some View {
        ZStack {
            Theme.cardBackground
            if motionEnabled {
                TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { context in
                    mesh(time: context.date.timeIntervalSinceReferenceDate)
                }
            } else {
                mesh(time: 0)
            }
        }
    }

    private func mesh(time: Double) -> some View {
        let a: Float = Float(sin(time * 0.45)) * 0.14
        let b: Float = Float(cos(time * 0.33)) * 0.12
        let c: Float = Float(sin(time * 0.27 + 1.3)) * 0.16
        let points: [SIMD2<Float>] = [
            SIMD2<Float>(0, 0), SIMD2<Float>(0.5 + a, 0), SIMD2<Float>(1, 0),
            SIMD2<Float>(0, 0.5 + b), SIMD2<Float>(0.5 + c, 0.5 - a), SIMD2<Float>(1, 0.5 - b),
            SIMD2<Float>(0, 1), SIMD2<Float>(0.5 - a, 1), SIMD2<Float>(1, 1),
        ]
        let primary: Color = skin.primary
        let secondary: Color = skin.secondary
        let colors: [Color] = [
            primary.opacity(0.55), primary.opacity(0.30), secondary.opacity(0.22),
            primary.opacity(0.28), primary.opacity(0.06), secondary.opacity(0.10),
            secondary.opacity(0.14), primary.opacity(0.04), primary.opacity(0.24),
        ]
        return MeshGradient(width: 3, height: 3, points: points, colors: colors)
    }
}
