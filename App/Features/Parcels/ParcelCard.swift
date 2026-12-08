import SwiftUI
import ParcelKit
import ParcelAppCore

/// Karta paczki w „skórce” przewoźnika.
struct ParcelCard: View {
    let row: ParcelRowModel

    private var skin: CarrierSkin { row.carrier.skin }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            titleBlock
            if let code = row.pickupCode, row.status == .readyForPickup {
                PickupCodeStrip(code: code, pointName: row.pickupPointName, tint: skin.accent)
            }
            ProgressTrack(status: row.status, tint: skin.accent)
            footer
        }
        .padding(Theme.cardPadding)
        .background {
            CardSkinBackground(skin: skin)
        }
        .opacity(row.isHidden ? 0.55 : 1)
        .accessibilityElement(children: .combine)
    }

    private var header: some View {
        HStack(spacing: 8) {
            CarrierBadge(carrier: row.carrier, height: 26)
            if row.isManual {
                Image(systemName: "number")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text("Dodana ręcznie"))
            }
            if row.isHidden {
                Image(systemName: "eye.slash.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if row.isUnread {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 9, height: 9)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel(Text("Nowa zmiana"))
            }
            StatusPill(status: row.status, text: row.statusText)
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(row.title)
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(row.subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var footer: some View {
        HStack(alignment: .center, spacing: 6) {
            if let timeText = row.timeText {
                Label(timeText, systemImage: timeSymbol)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(row.isUrgent ? Color.orange : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 6)
            ForEach(row.tags) { tag in
                AliasCapsule(tag: tag, compact: true)
            }
        }
    }

    private var timeSymbol: String {
        switch row.timeKind {
        case .eta: return "calendar"
        case .estimated: return "calendar.badge.clock"
        case .deadline: return row.isUrgent ? "hourglass" : "clock"
        case .finished: return "checkmark.seal"
        case .info: return "info.circle"
        }
    }
}

/// Kod odbioru widoczny od razu na karcie paczki czekającej w automacie lub punkcie.
struct PickupCodeStrip: View {
    let code: String
    let pointName: String?
    let tint: Color

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "key.fill")
                .foregroundStyle(tint)
            Text(code)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .kerning(1.5)
                .foregroundStyle(.primary)
            Spacer(minLength: 6)
            if let pointName {
                Text(pointName)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tint.opacity(0.14))
        }
    }
}

/// Tło karty: kolor grupy z delikatną poświatą w barwach przewoźnika.
struct CardSkinBackground: View {
    let skin: CarrierSkin

    var body: some View {
        RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
            .fill(Theme.cardBackground)
            .overlay {
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [skin.primary.opacity(0.22), skin.primary.opacity(0.05), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .strokeBorder(skin.primary.opacity(0.28), lineWidth: 1)
            }
            .shadow(color: Color.black.opacity(0.06), radius: 8, y: 3)
    }
}
