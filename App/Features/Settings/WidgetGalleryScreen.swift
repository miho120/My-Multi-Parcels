import SwiftUI
import ParcelKit
import ParcelAppCore

/// Ustawienia → Widżety: podgląd widżetów na bieżących danych i instrukcja dodania.
struct WidgetGalleryScreen: View {
    @Environment(AppStore.self) private var store

    /// Wymiary widżetów na iPhonie (w punktach); na większych ekranach system pokazuje je nieco większe.
    private static let smallSide: CGFloat = 158
    private static let mediumWidth: CGFloat = 338
    private static let largeHeight: CGFloat = 354

    private var content: WidgetContent {
        let current: WidgetContent = store.widgetContent()
        return current.rows.isEmpty ? WidgetContent.sample(now: current.date) : current
    }

    var body: some View {
        let content: WidgetContent = self.content
        return ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                intro
                HStack(alignment: .top, spacing: 14) {
                    preview(.small, content: content)
                    steps
                }
                preview(.medium, content: content)
                preview(.large, content: content)
                notes
            }
            .padding(Theme.screenPadding)
        }
        .background(Theme.screenBackground)
        .navigationTitle("Widżety")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var intro: some View {
        Text("Paczki do odbioru i w drodze na ekranie początkowym i ekranie blokady — bez otwierania aplikacji.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }

    private func preview(_ size: ParcelWidgetSize, content: WidgetContent) -> some View {
        let width: CGFloat = size == .small ? Self.smallSide : Self.mediumWidth
        let height: CGFloat = size == .large ? Self.largeHeight : Self.smallSide
        return VStack(alignment: .leading, spacing: 8) {
            ParcelWidgetView(content: content, size: size)
                .padding(16)
                .frame(width: width, height: height)
                .background {
                    WidgetBackdrop()
                }
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                }
                .shadow(color: Color.black.opacity(0.10), radius: 12, y: 5)
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Podgląd widżetu: \(size.title)"))
            VStack(alignment: .leading, spacing: 1) {
                Text(size.title)
                    .font(.subheadline.weight(.semibold))
                Text(size.caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Jak dodać")
                .font(.subheadline.weight(.semibold))
            step(1, "Przytrzymaj puste miejsce na ekranie początkowym.")
            step(2, "Stuknij „Edytuj”, potem „Dodaj widżet”.")
            step(3, "Wybierz Multi Parcels i rozmiar.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.white)
                .frame(width: 20, height: 20)
                .background {
                    Circle().fill(Theme.brandFill)
                }
            Text(text)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 10) {
            note("list.bullet.rectangle", "Widżet pokazuje to samo co lista „Aktywne”: bez paczek ukrytych i z wyłączonych numerów.")
            note("lock", "Kody odbioru nie trafiają do widżetu — stuknij paczkę, żeby zobaczyć kod w aplikacji.")
            note("arrow.clockwise", "Statusy odświeżają się razem z aplikacją; terminy („dziś”, „jutro”) widżet przelicza sam.")
            note("lock.iphone", "Na ekranie blokady: przytrzymaj ekran, „Dostosuj” i dodaj widżet Multi Parcels.")
        }
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }

    private func note(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
