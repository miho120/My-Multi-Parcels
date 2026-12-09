import SwiftUI
import WidgetKit
import ParcelKit
import ParcelAppCore

/// Rozmiar widżetu na ekranie początkowym. Własny typ, żeby te same widoki dało się pokazać
/// w podglądzie w aplikacji (Ustawienia → Widżety).
enum ParcelWidgetSize: String, CaseIterable, Identifiable {
    case small
    case medium
    case large

    var id: String { rawValue }

    var title: String {
        switch self {
        case .small: return "Mały"
        case .medium: return "Średni"
        case .large: return "Duży"
        }
    }

    var caption: String {
        switch self {
        case .small: return "Najważniejsza paczka"
        case .medium: return "Podsumowanie i najbliższe paczki"
        case .large: return "Cała lista aktywnych"
        }
    }
}

/// Treść widżetu ekranu początkowego w wybranym rozmiarze (bez tła — dodaje je widżet albo podgląd).
struct ParcelWidgetView: View {
    let content: WidgetContent
    let size: ParcelWidgetSize

    var body: some View {
        if content.rows.isEmpty {
            WidgetEmptyView(content: content, compact: size == .small)
        } else {
            switch size {
            case .small: SmallParcelWidget(content: content)
            case .medium: ParcelListWidget(content: content, counts: [3, 2, 1], spacing: 5)
            case .large: ParcelListWidget(content: content, counts: [8, 7, 6, 5, 4], spacing: 8)
            }
        }
    }
}

/// Tło widżetu: delikatny gradient w kolorach systemowych kart.
struct WidgetBackdrop: View {
    var body: some View {
        LinearGradient(
            colors: [Color(uiColor: .secondarySystemGroupedBackground), Color(uiColor: .systemGroupedBackground)],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

// MARK: - Mały

/// Jedna paczka — ta, która pierwsza wymaga uwagi.
struct SmallParcelWidget: View {
    let content: WidgetContent

    var body: some View {
        if let row = content.first {
            layout(row)
        }
    }

    private func layout(_ row: WidgetRow) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                CarrierBadge(carrier: row.carrier, height: 22, columnWidth: 56)
                Spacer(minLength: 0)
                Image(systemName: row.status.symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(row.status.color)
            }
            Spacer(minLength: 6)
            Text(row.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .privacySensitive()
            Text(row.detailText)
                .font(.caption.weight(.medium))
                .foregroundStyle(row.isUrgent ? row.status.color : Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.top, 2)
            Spacer(minLength: 6)
            WidgetStageBar(stage: row.stage, tint: row.status.isProblem ? row.status.color : row.carrier.skin.accent)
            footer(row)
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func footer(_ row: WidgetRow) -> some View {
        let more: Int = content.rows.count - 1
        return HStack(spacing: 4) {
            if let tag = row.tag {
                WidgetTagLabel(tag: tag)
            }
            Spacer(minLength: 0)
            if more > 0 {
                Text("+\(more)")
                    .fontWeight(.semibold)
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

// MARK: - Średni i duży

/// Podsumowanie i lista paczek; liczba wierszy dopasowuje się do wysokości widżetu.
struct ParcelListWidget: View {
    let content: WidgetContent
    /// Kolejne próby: tyle wierszy, ile się zmieści.
    let counts: [Int]
    let spacing: CGFloat

    var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach(counts, id: \.self) { count in
                list(count)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func list(_ count: Int) -> some View {
        let shown: [WidgetRow] = Array(content.rows.prefix(count))
        let more: Int = content.rows.count - shown.count
        return VStack(alignment: .leading, spacing: spacing) {
            WidgetSummaryBar(content: content, more: more)
            ForEach(shown) { row in
                Link(destination: WidgetLink.parcel(row.id)) {
                    WidgetParcelRow(row: row)
                }
            }
        }
    }
}

/// Pigułki „2 do odbioru” i „3 w drodze”.
struct WidgetSummaryBar: View {
    let content: WidgetContent
    let more: Int

    var body: some View {
        HStack(spacing: 6) {
            if content.toPickupCount > 0 {
                pill("\(content.toPickupCount) do odbioru", status: .readyForPickup)
            }
            if content.onTheWayCount > 0 {
                pill("\(content.onTheWayCount) w drodze", status: .inTransit)
            }
            if content.toPickupCount == 0, content.onTheWayCount == 0 {
                Text(content.summary)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if more > 0 {
                Text("+\(more)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
    }

    private func pill(_ text: String, status: ParcelStatus) -> some View {
        HStack(spacing: 3) {
            Image(systemName: status.symbol)
            Text(text)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(status.color)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background {
            Capsule().fill(status.color.opacity(0.16))
        }
    }
}

/// Wiersz listy: plakietka przewoźnika, nazwa, etykieta numeru i termin.
struct WidgetParcelRow: View {
    let row: WidgetRow

    var body: some View {
        HStack(spacing: 10) {
            CarrierBadge(carrier: row.carrier, height: 22, columnWidth: 52)
            VStack(alignment: .leading, spacing: 0) {
                Text(row.title)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .privacySensitive()
                detail
            }
            Spacer(minLength: 4)
            Image(systemName: row.status.symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(row.status.color)
        }
        // Wiersz jest odnośnikiem — bez tego tekst przejąłby kolor akcentu.
        .foregroundStyle(Color.primary)
    }

    private var detail: some View {
        HStack(spacing: 4) {
            if let tag = row.tag {
                WidgetTagLabel(tag: tag)
                Text("·")
            }
            Text(row.detailText)
                .foregroundStyle(row.isUrgent ? row.status.color : Color.secondary)
        }
        .font(.caption2)
        .foregroundStyle(Color.secondary)
        .lineLimit(1)
    }
}

/// Etykieta numeru telefonu: kolorowa kropka i alias.
struct WidgetTagLabel: View {
    let tag: ProfileTag

    var body: some View {
        HStack(spacing: 3) {
            Circle()
                .fill(tag.color)
                .frame(width: 7, height: 7)
            Text(tag.name)
                .fontWeight(.medium)
        }
    }
}

/// Czterostopniowy pasek postępu (nadana → w drodze → w doręczeniu → odebrana).
struct WidgetStageBar: View {
    let stage: Int
    let tint: Color

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<4, id: \.self) { index in
                Capsule()
                    .fill(index <= stage ? tint : Color.primary.opacity(0.12))
                    .frame(height: 4)
            }
        }
    }
}

/// Widżet bez paczek: co zrobić, żeby się pojawiły.
struct WidgetEmptyView: View {
    let content: WidgetContent
    let compact: Bool

    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: "shippingbox")
                .font(compact ? Font.title3 : Font.title2)
                .foregroundStyle(.secondary)
            Text(content.summary)
                .font(.footnote.weight(.semibold))
            Text(content.emptyHint)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Ekran blokady

/// Prostokąt na ekranie blokady: podsumowanie i najważniejsza paczka.
struct LockRectangularWidget: View {
    let content: WidgetContent

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Image(systemName: content.rows.isEmpty ? "shippingbox" : content.primarySymbol)
                Text(content.summary)
            }
            .font(.headline)
            .widgetAccentable()
            if let row = content.first {
                Text(row.title)
                    .privacySensitive()
                Text(row.detailText)
                    .foregroundStyle(.secondary)
            } else {
                Text(content.emptyHint)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Kółko na ekranie blokady: liczba paczek do odbioru albo w drodze.
struct LockCircularWidget: View {
    let content: WidgetContent

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: content.rows.isEmpty ? "shippingbox" : content.primarySymbol)
                    .font(.caption.weight(.semibold))
                Text("\(content.primaryCount)")
                    .font(.title2.weight(.bold))
                    .minimumScaleFactor(0.6)
            }
            .widgetAccentable()
        }
    }
}

/// Jedna linia nad zegarem.
struct LockInlineWidget: View {
    let content: WidgetContent

    var body: some View {
        Label(content.summary, systemImage: "shippingbox.fill")
    }
}
