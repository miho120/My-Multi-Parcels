import Foundation

/// Zgadywanie przewoźnika po kształcie numeru przesyłki — do ręcznego dodawania paczek.
///
/// To heurystyki, nie pewność: formaty numerów się pokrywają (np. 12 cyfr to zarówno DHL, jak i FedEx),
/// więc wynik jest listą kandydatów od najbardziej prawdopodobnego, a przy niejednoznaczności wybiera użytkownik.
public enum CarrierDetector {
    /// Numer w postaci kanonicznej: bez białych znaków i myślników, wielkimi literami.
    public static func clean(_ input: String) -> String {
        var result = ""
        result.reserveCapacity(input.count)
        for char in input where !char.isWhitespace && !Self.dashes.contains(char) {
            result.append(char)
        }
        return result.uppercased()
    }

    /// Kod z etykiety jest tylko propozycją numeru do sprawdzenia w formularzu.
    /// Nigdy nie traktuj zawartości kodu jako adresu URL, wiadomości ani udostępnionej paczki.
    public static func scannedNumber(_ payload: String) -> String? {
        guard payload.unicodeScalars.count <= 160 else { return nil }
        var result = ""
        for character in payload {
            if character == " " || "-‐‑‒–—−".contains(character) { continue }
            guard character.isASCII, character.isLetter || character.isNumber else { return nil }
            result.append(character)
        }
        guard (6...40).contains(result.count), result.contains(where: isDigit) else { return nil }
        return result.uppercased()
    }

    /// Przewoźnicy pasujący do numeru, od najbardziej prawdopodobnego. Pusta lista — numer nie przypomina żadnego formatu.
    public static func candidates(for input: String) -> [Carrier] {
        let chars = Array(clean(input))
        let count = chars.count
        guard count > 0 else { return [] }

        func digits(_ range: Range<Int>) -> Bool {
            range.lowerBound >= 0 && range.upperBound <= count && chars[range].allSatisfy(isDigit)
        }
        func alphanumeric(_ range: Range<Int>) -> Bool {
            range.lowerBound >= 0 && range.upperBound <= count && chars[range].allSatisfy { isDigit($0) || isLetter($0) }
        }
        func letters(_ range: Range<Int>) -> Bool {
            range.lowerBound >= 0 && range.upperBound <= count && chars[range].allSatisfy(isLetter)
        }
        func hasPrefix(_ prefix: String) -> Bool {
            let expected = Array(prefix)
            return count >= expected.count && Array(chars[0..<expected.count]) == expected
        }

        // --- formaty z literami ---
        // UPS: 1Z + 16 znaków alfanumerycznych.
        if count == 18, hasPrefix("1Z"), alphanumeric(2..<18) { return [.ups] }
        // DHL: numery JJD… (eCommerce / Parcel) i JVGL… (Global Mail).
        if hasPrefix("JJD"), count > 3, alphanumeric(3..<count) { return [.dhl] }
        if hasPrefix("JVGL"), count > 4, alphanumeric(4..<count) { return [.dhl] }
        // Poczta Polska: standard UPU — 2 litery, 9 cyfr, „PL”.
        if count == 13, letters(0..<2), digits(2..<11), chars[11] == "P", chars[12] == "L" { return [.pocztex] }
        // Pocztex: PX + 10 cyfr.
        if count == 12, hasPrefix("PX"), digits(2..<12) { return [.pocztex] }
        // Allegro One: A0 + 8 znaków alfanumerycznych.
        if count == 10, hasPrefix("A0"), alphanumeric(2..<10) { return [.allegro] }

        // --- same cyfry ---
        if digits(0..<count) {
            switch count {
            case 24: return [.inpost]
            case 14: return [.dpd]
            case 11: return [.gls, .dhl]
            case 10: return [.dhl]
            case 12: return [.dhl, .fedex]
            case 15, 22: return [.fedex]
            // 20 cyfr zaczynających się od „00” to kod SSCC używany przez Pocztę Polską.
            case 20: return hasPrefix("00") ? [.pocztex, .fedex] : [.fedex]
            default: return []
            }
        }

        // DPD: 13 cyfr i znak kontrolny (cyfra albo litera).
        if count == 14, digits(0..<13), alphanumeric(13..<14) { return [.dpd] }
        return []
    }

    private static let dashes: Set<Character> = ["-", "‐", "‑", "–", "—"]

    private static func isDigit(_ char: Character) -> Bool {
        char.isASCII && char.isNumber
    }

    private static func isLetter(_ char: Character) -> Bool {
        char.isASCII && char.isLetter
    }
}
