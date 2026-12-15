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
        case .small: return L("Mały")
        case .medium: return L("Średni")
        case .large: return L("Duży")
        }
    }

    var caption: String {
        switch self {
        case .small: return L("Najważniejsza paczka")
        case .medium: return L("Podsumowanie i najbliższe paczki")
        case .large: return L("Cała lista aktywnych")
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

/// Tło widżetu: to samo neutralne tło co w aplikacji.
struct WidgetBackdrop: View {
    var body: some View {
        DS.bg
    }
}

// MARK: - Mały

/// Liczba paczek, które wymagają uwagi, i pierwsza z nich.
struct SmallParcelWidget: View {
    let content: WidgetContent

    var body: some View {
        if let row = content.first {
            layout(row)
        }
    }

    /// Co liczy duża cyfra: paczki do odbioru, a gdy ich nie ma — paczki w drodze.
    private var countsPickups: Bool {
        content.toPickupCount > 0
    }

    private func layout(_ row: WidgetRow) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                StatusRing(status: countsPickups ? ParcelStatus.readyForPickup : ParcelStatus.inTransit, size: 15)
                Text(countsPickups ? L("Do odbioru") : L("W drodze"))
                    .font(DSFont.secondaryStrong)
                    .foregroundStyle(DS.text2)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            Text("\(max(content.primaryCount, 1))")
                .font(.system(size: 46, weight: .bold))
                .tracking(-1.5)
                .foregroundStyle(DS.text)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
                .padding(.top, 2)
                .widgetAccentable()
            Spacer(minLength: 4)
            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title)
                        .font(DSFont.secondaryStrong)
                        .foregroundStyle(DS.text)
                        .lineLimit(1)
                        .privacySensitive()
                    Text(row.detailText)
                        .font(DSFont.meta)
                        .foregroundStyle(row.isUrgent ? DS.red : DS.text2)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
                CarrierIcon(carrier: row.carrier, size: 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

/// Nagłówek listy: „Paczki” i podsumowanie „2 do odbioru · 3 w drodze”.
struct WidgetSummaryBar: View {
    let content: WidgetContent
    let more: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(L("Paczki"))
                .font(DSFont.bodyStrong)
                .foregroundStyle(DS.text)
                .widgetAccentable()
            Spacer(minLength: 4)
            Text(more > 0 ? "\(content.summary) · +\(more)" : content.summary)
                .font(DSFont.meta)
                .foregroundStyle(DS.text3)
        }
        .lineLimit(1)
    }
}

/// Wiersz listy: znak przewoźnika, nazwa, znak statusu z terminem i kropka numeru.
struct WidgetParcelRow: View {
    let row: WidgetRow

    var body: some View {
        HStack(spacing: 9) {
            CarrierIcon(carrier: row.carrier, size: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(DSFont.secondaryStrong)
                    .foregroundStyle(DS.text)
                    .lineLimit(1)
                    .privacySensitive()
                detail
            }
            Spacer(minLength: 4)
            if let tag = row.tag {
                WidgetTagLabel(tag: tag)
            }
        }
    }

    private var detail: some View {
        HStack(spacing: 4) {
            StatusRing(status: row.status, size: 11, isProblemResolved: row.isProblemResolved)
            Text(row.detailText)
                .foregroundStyle(row.isUrgent ? DS.red : DS.text2)
        }
        .font(DSFont.meta)
        .lineLimit(1)
    }
}

/// Etykieta numeru telefonu: kolorowa kropka i alias.
struct WidgetTagLabel: View {
    let tag: ProfileTag

    var body: some View {
        ProfileTagLabel(name: tag.name, color: tag.color)
    }
}

/// Widżet bez paczek: co zrobić, żeby się pojawiły.
struct WidgetEmptyView: View {
    let content: WidgetContent
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            StatusRing(status: ParcelStatus.created, size: compact ? 18 : 20)
            Spacer(minLength: 0)
            Text(content.summary)
                .font(DSFont.bodyStrong)
                .foregroundStyle(DS.text)
            Text(content.emptyHint)
                .font(DSFont.meta)
                .foregroundStyle(DS.text3)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
