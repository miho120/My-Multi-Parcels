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
            .padding(.horizontal, DS.margin)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .dsScreenBackground()
        .navigationTitle(L("Widżety"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var intro: some View {
        Text(L("Paczki do odbioru i w drodze na ekranie początkowym i ekranie blokady — bez otwierania aplikacji."))
            .font(DSFont.body)
            .foregroundStyle(DS.text2)
            .fixedSize(horizontal: false, vertical: true)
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
                        .strokeBorder(DS.lineStrong, lineWidth: DS.hairline)
                }
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(L("Podgląd widżetu: \(size.title)")))
            VStack(alignment: .leading, spacing: 1) {
                Text(size.title)
                    .font(DSFont.bodyStrong)
                    .foregroundStyle(DS.text)
                Text(size.caption)
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text3)
            }
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 10) {
            DSSectionLabel(title: L("Jak dodać"))
            step(1, L("Przytrzymaj puste miejsce na ekranie początkowym."))
            step(2, L("Stuknij „Edytuj”, potem „Dodaj widżet”."))
            step(3, L("Wybierz Multi Parcels i rozmiar."))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(number)")
                .font(DSFont.metaMono)
                .foregroundStyle(DS.text3)
                .frame(width: 14, alignment: .leading)
            Text(text)
                .font(DSFont.secondary)
                .foregroundStyle(DS.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 10) {
            note("list.bullet.rectangle", L("Widżet pokazuje to samo co lista „Aktywne”: bez paczek ukrytych i z wyłączonych numerów."))
            note("lock", L("Kody odbioru nie trafiają do widżetu — stuknij paczkę, żeby zobaczyć kod w aplikacji."))
            note("arrow.clockwise", L("Statusy odświeżają się razem z aplikacją; terminy („dziś”, „jutro”) widżet przelicza sam."))
            note("lock.iphone", L("Na ekranie blokady: przytrzymaj ekran, „Dostosuj” i dodaj widżet Multi Parcels."))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    private func note(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .font(DSFont.secondary)
                .foregroundStyle(DS.text3)
                .frame(width: 22)
            Text(text)
                .font(DSFont.secondary)
                .foregroundStyle(DS.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
