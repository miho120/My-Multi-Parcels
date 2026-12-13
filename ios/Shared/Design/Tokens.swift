import SwiftUI
import UIKit

/// System wizualny aplikacji i widżetu.
///
/// Neutralna, prawie monochromatyczna baza: tło, dwie–trzy warstwy wypełnień, cienkie linie i cztery stopnie tekstu.
/// Kolor niesie znaczenie, a nie dekorację: status paczki (bursztyn = zrób coś, indygo = w drodze, zieleń = gotowe,
/// czerwień = problem), numer telefonu (kropka) i przewoźnik (kwadratowy znak marki — jedyny mocny akcent).
enum DS {
    // MARK: Powierzchnie

    /// Tło ekranu.
    static let bg: Color = dynamic(light: 0xFFFFFF, dark: 0x141415, highLight: 0xFFFFFF, highDark: 0x000000)
    /// Wyniesiona powierzchnia: karta kodu odbioru, grupa ustawień, arkusz.
    static let surface: Color = dynamic(light: 0xF6F6F7, dark: 0x1C1C1E, highLight: 0xF9F9FA, highDark: 0x101012)
    /// Wypełnienie kontrolek: przyciski, chipy właściwości, zaznaczona zakładka.
    static let fill: Color = dynamic(light: 0xEFEFF1, dark: 0x252527, highLight: 0xEFEFF1, highDark: 0x1D1D1F)
    /// Mocniejsze wypełnienie: stan wciśnięty, tor paska postępu.
    static let fillStrong: Color = dynamic(light: 0xE5E5E8, dark: 0x303033, highLight: 0xE5E5E8, highDark: 0x28282B)
    /// Linia włosowa między wierszami i wokół kart.
    static let line: Color = dynamic(light: 0xE5E5E8, dark: 0x414144, highLight: 0x86868B, highDark: 0x818187)
    /// Wyraźniejsza linia: obrys chipów i pól.
    static let lineStrong: Color = dynamic(light: 0xC7C7CA, dark: 0x545458, highLight: 0x66666B, highDark: 0xAFAFB5)

    // MARK: Tekst

    static let text: Color = dynamic(light: 0x1A1B1E, dark: 0xF3F3F4, highLight: 0x000000, highDark: 0xFFFFFF)
    static let text2: Color = dynamic(light: 0x43444C, dark: 0xCCCDD1, highLight: 0x1C1C20, highDark: 0xF5F5F6)
    static let text3: Color = dynamic(light: 0x53555D, dark: 0xBCBDC4, highLight: 0x303037, highDark: 0xE7E7EB)
    static let text4: Color = dynamic(light: 0x62646C, dark: 0xA7A9B0, highLight: 0x3E3E45, highDark: 0xDEDEE2)

    // MARK: Znaczenie

    /// Akcent interakcji i „w drodze”.
    static let accent: Color = dynamic(light: 0x414EBB, dark: 0x9FA9FF, highLight: 0x222A8C, highDark: 0xC4CAFF)
    /// Wypełnienie pod białym tekstem (przełączniki, wyróżnienia).
    static let accentFill: Color = dynamic(light: 0x535ED6, dark: 0x5E69D8, highLight: 0x303EA9, highDark: 0x454FB6)
    /// „Wymaga działania”: odbierz albo nadaj.
    static let amber: Color = dynamic(light: 0xE9AE1F, dark: 0xF0C04A, highLight: 0xF1B921, highDark: 0xFFD167)
    /// Bursztyn jako kolor tekstu i ikon (ciemniejszy na jasnym tle).
    static let amberText: Color = dynamic(light: 0x865A00, dark: 0xF0C04A, highLight: 0x5C3B00, highDark: 0xFFD76B)
    static let onAmber: Color = dynamic(light: 0x231A02, dark: 0x1B1606, highLight: 0x000000, highDark: 0x000000)
    static let green: Color = dynamic(light: 0x10743D, dark: 0x65D298, highLight: 0x02512A, highDark: 0x93F2B8)
    static let red: Color = dynamic(light: 0xB62636, dark: 0xFF8184, highLight: 0x860013, highDark: 0xFFB5B5)

    // MARK: Wymiary

    /// Margines treści od krawędzi ekranu.
    static let margin: CGFloat = 18
    /// Promień kart i grup.
    static let radius: CGFloat = 16
    /// Promień przycisków i pól.
    static let controlRadius: CGFloat = 12
    /// Promień chipów.
    static let chipRadius: CGFloat = 9
    static let hairline: CGFloat = 0.5

    private static func dynamic(light: UInt32, dark: UInt32, highLight: UInt32, highDark: UInt32) -> Color {
        let color = UIColor { traits in
            let increased = traits.accessibilityContrast == .high
            let darkUI = traits.userInterfaceStyle == .dark
            let rgb = darkUI ? (increased ? highDark : dark) : (increased ? highLight : light)
            return UIColor(rgb: rgb)
        }
        return Color(uiColor: color)
    }
}

/// Typografia: krój systemowy w rozmiarach Dynamic Type; hierarchię buduje grubość i kolor, nie wielkość.
enum DSFont {
    /// Tytuł ekranu szczegółów.
    static let title: Font = Font.title2.weight(.semibold)
    /// Nagłówek karty albo grupy.
    static let heading: Font = Font.headline
    /// Tytuł wiersza listy.
    static let rowTitle: Font = Font.callout
    static let rowTitleStrong: Font = Font.callout.weight(.semibold)
    static let body: Font = Font.subheadline
    static let bodyStrong: Font = Font.subheadline.weight(.semibold)
    /// Druga linia wiersza, opisy.
    static let secondary: Font = Font.footnote
    static let secondaryStrong: Font = Font.footnote.weight(.semibold)
    /// Etykiety sekcji i właściwości.
    static let label: Font = Font.footnote.weight(.medium)
    /// Drobne metadane: znaczniki numerów, czas zdarzenia.
    static let meta: Font = Font.caption.weight(.medium)
    /// Numery przesyłek i kody.
    static let mono: Font = Font.footnote.monospaced().weight(.medium)
    static let metaMono: Font = Font.caption.monospaced().weight(.medium)
}

extension UIColor {
    /// Kolor z liczby `0xRRGGBB`.
    convenience init(rgb: UInt32, alpha: CGFloat = 1) {
        let red = CGFloat((rgb >> 16) & 0xFF) / 255
        let green = CGFloat((rgb >> 8) & 0xFF) / 255
        let blue = CGFloat(rgb & 0xFF) / 255
        self.init(red: red, green: green, blue: blue, alpha: alpha)
    }
}

/// Zapis kodów do czytania na głos i przepisywania: sześć cyfr w dwóch trójkach.
enum CodeFormat {
    static func spaced(_ code: String) -> String {
        let trimmed: String = code.trimmingCharacters(in: .whitespaces)
        let digitsOnly: Bool = !trimmed.isEmpty && trimmed.allSatisfy { $0.isNumber }
        guard digitsOnly, trimmed.count == 6 else { return trimmed }
        return String(trimmed.prefix(3)) + " " + String(trimmed.suffix(3))
    }

    /// Numer przesyłki w czwórkach — długie numery (InPost ma 24 cyfry) dają się wtedy porównać wzrokiem.
    static func grouped(_ number: String) -> String {
        let trimmed: String = number.trimmingCharacters(in: .whitespaces)
        guard trimmed.count > 8, !trimmed.contains(" ") else { return trimmed }
        var parts: [String] = []
        var rest: Substring = Substring(trimmed)
        while !rest.isEmpty {
            parts.append(String(rest.prefix(4)))
            rest = rest.dropFirst(4)
        }
        return parts.joined(separator: " ")
    }
}
