import SwiftUI

/// Układ zależny od miejsca, a nie od urządzenia. Te same reguły obsługują iPada, otwartego iPhone'a Duo,
/// dużego iPhone'a w poziomie i wąskie okno na iPadzie — dlatego nigdzie nie pytamy o rodzaj urządzenia
/// ani o orientację, tylko o klasę rozmiaru i szerokość kontenera.
enum DSLayout {
    /// Od tej szerokości kontenera lista i szczegóły stoją obok siebie.
    static let twoColumnMinWidth: CGFloat = 700
    /// Najszersza kolumna treści, którą wygodnie się czyta (formularze, karty, samouczek).
    static let readableWidth: CGFloat = 680
    /// Od tej szerokości szczegóły paczki układają karty w dwóch kolumnach.
    static let detailTwoColumnMinWidth: CGFloat = 760
    /// Najszersze przyciski na całą szerokość (ekran blokady, stopka samouczka).
    static let buttonWidth: CGFloat = 420
}

/// Wybiera układ jedno- albo dwukolumnowy dla zakładki.
///
/// Dwie kolumny pojawiają się, gdy system zgłasza szeroką klasę rozmiaru **i** kontener ma dość miejsca.
/// Sama klasa nie wystarcza: otwarty iPhone Duo obrócony „na wysoko” jest szeroki dla systemu,
/// ale dwie kolumny byłyby na nim węższe niż mały telefon.
struct AdaptiveColumns<Content: View>: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder let content: (_ isWide: Bool) -> Content

    var body: some View {
        GeometryReader { proxy in
            // Wąski pasek boczny na iPadzie zostawiał miejsce tylko na kilka dużych liter.
            content(!typeSize.isAccessibilitySize && horizontalSizeClass == .regular &&
                    proxy.size.width >= DSLayout.twoColumnMinWidth)
        }
    }
}

/// Trzyma przewijaną treść (listę, formularz) w czytelnej kolumnie na szerokich ekranach.
/// Margines rośnie razem z oknem, a paski przewijania zostają przy krawędzi.
private struct ReadableWidth: ViewModifier {
    let maxWidth: CGFloat
    @State private var width: CGFloat = 0

    /// `nil` zostawia marginesy systemowe — tak jest na telefonie i w wąskich oknach.
    private var margin: CGFloat? {
        let extra: CGFloat = (width - maxWidth) / 2
        return extra > 0 ? extra : nil
    }

    func body(content: Content) -> some View {
        content
            .contentMargins(.horizontal, margin, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { value in
                width = value
            }
    }
}

extension View {
    /// Ogranicza szerokość przewijanej treści tego widoku na szerokich ekranach.
    func dsReadableWidth(_ maxWidth: CGFloat = DSLayout.readableWidth) -> some View {
        modifier(ReadableWidth(maxWidth: maxWidth))
    }
}
