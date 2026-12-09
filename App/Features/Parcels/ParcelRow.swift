import SwiftUI
import ParcelKit
import ParcelAppCore

/// Wiersz paczki: znak przewoźnika, nazwa ze znacznikiem numeru, a pod spodem status, termin i kod.
struct ParcelRow: View {
    let row: ParcelRowModel

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            CarrierIcon(carrier: row.carrier, size: 34)
                .overlay(alignment: .topTrailing) {
                    if row.isUnread {
                        unreadBadge
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                titleLine
                statusLine
            }
        }
        .padding(.horizontal, DS.margin)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .opacity(row.isHidden ? 0.5 : 1)
        .accessibilityElement(children: .combine)
    }

    /// Zakończone paczki schodzą na drugi plan.
    private var isFinished: Bool {
        row.timeKind == .finished
    }

    /// Status mówi to samo co termin („Gotowa do odbioru” obok „Odbierz dziś do 12:57”) — zostaje sam termin.
    private var timeSaysItAll: Bool {
        if isFinished { return true }
        switch row.status {
        case .readyForPickup, .created: return true
        default: return false
        }
    }

    /// Nieprzeczytana zmiana: znaczek na rogu znaku przewoźnika, żeby nie mylił się z kropką numeru.
    private var unreadBadge: some View {
        Circle()
            .fill(DS.accent)
            .frame(width: 8, height: 8)
            .padding(2)
            .background {
                Circle()
                    .fill(DS.bg)
            }
            .offset(x: 4, y: -4)
            .transition(.scale.combined(with: .opacity))
            .accessibilityLabel(Text("Nowa zmiana"))
    }

    private var titleLine: some View {
        HStack(alignment: .center, spacing: 7) {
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
        // Stała wysokość: wiersz z kodem i bez kodu ma ten sam rytm.
        .frame(minHeight: 22)
    }

    /// Status i termin; gdy brakuje miejsca, ustępuje status — termin jest ważniejszy.
    @ViewBuilder
    private var statusTexts: some View {
        if timeSaysItAll, let time = row.timeText {
            // „Doręczona wczoraj”, „Odbierz dziś do 12:57”, „Do nadania” — nazwa statusu byłaby powtórzeniem.
            Text(time)
                .foregroundStyle(row.isUrgent ? DS.red : (isFinished ? DS.text3 : DS.text2))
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
            // Kod nigdy nie jest ucinany — ustępuje tekst obok.
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(DS.fill)
            }
            .layoutPriority(2)
            .privacySensitive()
            .accessibilityLabel(Text("Kod \(code)"))
    }
}
