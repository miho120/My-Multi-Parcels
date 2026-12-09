import SwiftUI
import ParcelKit
import ParcelAppCore

/// Wiersz paczki: kafelek przewoźnika, nazwa ze znacznikiem numeru, a pod spodem status, termin i kod.
struct ParcelRow: View {
    let row: ParcelRowModel

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            CarrierTile(carrier: row.carrier, size: 34)
            VStack(alignment: .leading, spacing: 5) {
                titleLine
                statusLine
            }
        }
        .padding(.horizontal, DS.margin)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .opacity(row.isHidden ? 0.5 : 1)
        .accessibilityElement(children: .combine)
    }

    /// Zakończone paczki schodzą na drugi plan.
    private var isFinished: Bool {
        row.timeKind == .finished
    }

    private var titleLine: some View {
        HStack(alignment: .center, spacing: 7) {
            if row.isUnread {
                Circle()
                    .fill(DS.accent)
                    .frame(width: 7, height: 7)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel(Text("Nowa zmiana"))
            }
            Text(row.title)
                .font(row.isUnread ? DSFont.rowTitleStrong : DSFont.rowTitle)
                .foregroundStyle(isFinished ? DS.text2 : DS.text)
                .lineLimit(1)
            if row.isManual {
                Image(systemName: "number")
                    .font(DSFont.meta)
                    .foregroundStyle(DS.text4)
                    .accessibilityLabel(Text("Dodana ręcznie"))
            }
            if row.isHidden {
                Image(systemName: "eye.slash")
                    .font(DSFont.meta)
                    .foregroundStyle(DS.text4)
            }
            Spacer(minLength: 8)
            ForEach(row.tags) { tag in
                ProfileTagLabel(name: tag.name, color: tag.color)
            }
        }
    }

    private var statusLine: some View {
        HStack(alignment: .center, spacing: 6) {
            StatusRing(status: row.status, direction: row.direction, size: 15)
            statusTexts
            Spacer(minLength: 6)
            if let code = row.pickupCode {
                CodePill(code: code)
            }
        }
        .font(DSFont.secondary)
    }

    /// Status i termin; gdy brakuje miejsca, ustępuje status — termin jest ważniejszy.
    @ViewBuilder
    private var statusTexts: some View {
        if isFinished, let time = row.timeText {
            // „Doręczona wczoraj” mówi już wszystko — nazwa statusu byłaby powtórzeniem.
            Text(time)
                .foregroundStyle(DS.text3)
                .lineLimit(1)
        } else {
            Text(row.statusText)
                .foregroundStyle(DS.text2)
                .lineLimit(1)
            if let time = row.timeText {
                Text("·")
                    .foregroundStyle(DS.text4)
                Text(time)
                    .foregroundStyle(row.isUrgent ? DS.red : DS.text3)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
        }
    }
}

/// Kod odbioru albo nadania pokazany wprost w wierszu.
struct CodePill: View {
    let code: String

    var body: some View {
        Text(CodeFormat.spaced(code))
            .font(DSFont.mono)
            .foregroundStyle(DS.text)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(DS.fill)
            }
            .privacySensitive()
            .accessibilityLabel(Text("Kod \(code)"))
    }
}
