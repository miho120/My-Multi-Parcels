import SwiftUI
import ParcelKit
import ParcelAppCore

/// Wiersz paczki: znak przewoźnika, nazwa ze znacznikiem numeru, a pod spodem status i termin,
/// po prawej kod albo etykieta z terminem dostawy. Paczka czekająca w punkcie ma jeszcze pasek czasu na odbiór.
struct ParcelRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.motionEnabled) private var motionEnabled
    let row: ParcelRowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if row.startsCompartment, let count = row.compartmentCount {
                Label(Phrases.multiCompartment(count), systemImage: "square.stack.3d.up")
                    .font(DSFont.meta.weight(.semibold))
                    .foregroundStyle(DS.accent)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 3)
            }
            if typeSize >= .xxLarge {
                expandedRow
            } else {
                HStack(alignment: .center, spacing: 12) {
                    carrierIcon
                    VStack(alignment: .leading, spacing: 3) {
                        titleLine
                        recipientLine
                        if row.isPickupPending {
                            pendingStatus
                        } else {
                            statusLine
                            countdown
                        }
                    }
                }
            }
        }
        .padding(.horizontal, DS.margin)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if row.compartmentCount != nil {
                // Sąsiednie wiersze tworzą jedną kartę, ale zachowują własne gesty i cele VoiceOver.
                let top: CGFloat = row.startsCompartment ? 14 : 0
                let bottom: CGFloat = row.endsCompartment ? 14 : 0
                UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom,
                                       bottomTrailingRadius: bottom, topTrailingRadius: top)
                    .fill(DS.accent.opacity(0.07))
                    .padding(.horizontal, DS.margin / 2)
            }
        }
        .padding(.top, row.startsCompartment ? 4 : 0)
        .padding(.bottom, row.endsCompartment ? 4 : 0)
        .contentShape(Rectangle())
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(row.title))
        .accessibilityValue(Text(spokenDetails))
        .accessibilityInputLabels([Text(row.title), Text(row.carrier.displayName)])
    }

    // VoiceOver nie powinien odczytywać kodów odbioru ani telefonów nadawców przy przeglądaniu listy.
    private var spokenDetails: String {
        var parts = [row.carrier.displayName]
        if let count = row.compartmentCount { parts.append(Phrases.multiCompartment(count)) }
        if let recipientText { parts.append(recipientText) }
        if row.isUnread { parts.append(L("Nowa zmiana")) }
        if row.isHidden { parts.append(L("Ukryta")) }
        if row.isManual { parts.append(L("Dodana ręcznie")) }
        if row.isPickupPending {
            parts.append(row.statusText)
            return parts.joined(separator: ", ")
        }
        if !timeSaysItAll || row.timeText == nil { parts.append(row.status.label) }
        if let time = inlineTime { parts.append(time) }
        if let eta = row.etaLabel { parts.append(L("Dostawa: \(eta)")) }
        if row.pickupCode != nil {
            parts.append(row.direction == .outgoing ? L("Kod nadania") : L("Kod odbioru"))
        }
        return parts.joined(separator: ", ")
    }

    private var recipientText: String? {
        guard row.direction == .incoming, let name = row.recipient else { return nil }
        return L("Odbiorca") + " · " + name
    }

    @ViewBuilder private var recipientLine: some View {
        if let recipientText {
            Text(verbatim: recipientText)
                .font(DSFont.secondary)
                .foregroundStyle(DS.text2)
                .fixedSize(horizontal: false, vertical: true)
                .privacySensitive()
        }
    }

    private var carrierIcon: some View {
        CarrierIcon(carrier: row.carrier, size: 34)
            .overlay(alignment: .topTrailing) {
                if row.isUnread { unreadBadge }
            }
    }

    @ViewBuilder private var countdown: some View {
        if let countdown = row.countdown {
            PickupCountdownBar(countdown: countdown)
                .padding(.top, 2)
        }
    }

    private var pendingStatus: some View {
        Label(row.statusText, systemImage: "clock")
            .font(DSFont.secondary)
            .foregroundStyle(DS.text2)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Kod i czas wykorzystują całą szerokość nawet w wąskiej kolumnie iPada.
    private var expandedRow: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 12) {
                carrierIcon
                Text(row.title)
                    .font(row.isUnread ? DSFont.rowTitleStrong : DSFont.rowTitle)
                    .foregroundStyle(DS.text)
            }
            if row.isManual { Label(L("Dodana ręcznie"), systemImage: "number") }
            if row.isHidden { Label(L("Ukryta"), systemImage: "eye.slash") }
            recipientLine
            ForEach(row.tags) { tag in
                HStack(spacing: 6) {
                    Circle().fill(tag.color).frame(width: 8, height: 8)
                    Text(tag.name).privacySensitive()
                }
            }
            if row.isPickupPending {
                pendingStatus
            } else if !timeSaysItAll || row.timeText == nil {
                HStack(spacing: 6) {
                    if row.isUrgent && inlineTime == nil {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(DS.red)
                    } else {
                        StatusRing(status: row.status, direction: row.direction, size: 16)
                    }
                    Text(row.statusText)
                }
            }
            if let time = inlineTime {
                HStack(spacing: 6) {
                    if row.isUrgent { Image(systemName: "exclamationmark.triangle.fill") }
                    Text(time)
                }
                .foregroundStyle(row.isUrgent ? DS.red : DS.text)
            }
            if let code = row.pickupCode {
                CodePill(code: code)
            } else if let eta = row.etaLabel {
                Text(L("Dostawa: \(eta)"))
            }
            countdown
        }
        .font(DSFont.secondary)
        .foregroundStyle(DS.text2)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 6)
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

    /// Termin dostawy stoi w etykiecie po prawej — w linii statusu nie jest powtarzany.
    private var etaInLabel: Bool {
        row.pickupCode == nil && row.etaLabel != nil && (row.timeKind == .eta || row.timeKind == .estimated)
    }

    /// Termin pokazywany obok statusu.
    private var inlineTime: String? {
        etaInLabel ? nil : row.timeText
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
            .transition(motionEnabled ? AnyTransition.scale.combined(with: .opacity) : .identity)
            .accessibilityLabel(Text(L("Nowa zmiana")))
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
                    .accessibilityLabel(Text(L("Dodana ręcznie")))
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
            if differentiateWithoutColor && row.isUrgent {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(DS.red)
            } else {
                StatusRing(status: row.status, direction: row.direction, size: 15)
            }
            statusTexts
            Spacer(minLength: 6)
            if let code = row.pickupCode {
                CodePill(code: code)
            } else if let label = row.etaLabel {
                ETAPill(text: label, isEstimated: row.eta?.isEstimated ?? false)
            }
        }
        .font(DSFont.secondary)
        // Stała wysokość: wiersz z kodem, z etykietą terminu i bez nich ma ten sam rytm.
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
                // Kolor problemu niósł dotąd termin; gdy termin przeszedł do etykiety, przejmuje go status.
                .foregroundStyle(etaInLabel && row.isUrgent ? DS.red : DS.text2)
                .lineLimit(1)
            if let time = inlineTime {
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
    @Environment(\.dynamicTypeSize) private var typeSize
    let code: String

    var body: some View {
        Text(CodeFormat.spaced(code))
            .font(DSFont.mono)
            .foregroundStyle(DS.text)
            .lineLimit(typeSize >= .xxLarge ? nil : 1)
            .fixedSize(horizontal: typeSize < .xxLarge, vertical: true)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(DS.fill)
            }
            .layoutPriority(2)
            .privacySensitive()
            .accessibilityHidden(true)
    }
}

/// Termin dostawy w wierszu: wypełniona etykieta, gdy podał go przewoźnik; sam obrys, gdy to szacunek aplikacji.
struct ETAPill: View {
    let text: String
    let isEstimated: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            Image(systemName: "calendar")
                .imageScale(.small)
                .foregroundStyle(isEstimated ? DS.text3 : DS.text2)
            Text(text)
                .lineLimit(1)
        }
        .font(DSFont.meta)
        .foregroundStyle(isEstimated ? DS.text2 : DS.text)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background {
            if isEstimated {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(DS.lineStrong, lineWidth: 1)
            } else {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(DS.fill)
            }
        }
        // Termin ma pierwszeństwo przed opisem statusu; przy bardzo dużym tekście sam się skraca, zamiast wypychać wiersz.
        .layoutPriority(2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(L("Dostawa: \(text)")))
    }
}
