import Foundation

/// Zamienia nazwę miejsca z historii przesyłki („Sortownia Wola Bykowska”, „WER Warszawa”) na współrzędne.
///
/// Działa bez sieci, na wbudowanej tabeli polskich miejscowości — to wystarcza do poglądowej mapy trasy.
/// Dokładny adres punktu odbioru aplikacja geokoduje osobno przez MapKit.
public enum PlaceResolver {
    /// Miejsce rozpoznane w tekście.
    public struct Match: Sendable, Equatable {
        public var name: String
        public var location: GeoPoint

        public init(name: String, location: GeoPoint) {
            self.name = name
            self.location = location
        }
    }

    public static func resolve(_ text: String?) -> Match? {
        guard let text = text?.nilIfBlank else { return nil }
        let words = tokens(of: text)
        guard !words.isEmpty else { return nil }
        // Najdłuższa nazwa wygrywa („Nowa Wieś Wrocławska” przed „Wrocław”); przy remisie — ta bliżej końca,
        // bo opisy mają postać „Oddział / Sortownia <miejscowość>”.
        var best: (entry: Entry, length: Int, position: Int)?
        let maxLength = min(index.maxWords, words.count)
        for length in stride(from: maxLength, through: 1, by: -1) {
            for start in 0...(words.count - length) {
                let key = words[start..<(start + length)].joined(separator: " ")
                guard let entry = index.byName[key] else { continue }
                if let current = best, current.length > length || (current.length == length && current.position >= start) {
                    continue
                }
                best = (entry, length, start)
            }
            if best != nil { break }
        }
        guard let found = best else { return nil }
        return Match(name: found.entry.name, location: found.entry.location)
    }

    public static func location(of text: String?) -> GeoPoint? {
        resolve(text)?.location
    }

    /// Odległość po ortodromie w kilometrach.
    public static func distanceKm(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let radius = 6371.0
        let lat1 = a.latitude * .pi / 180
        let lat2 = b.latitude * .pi / 180
        let dLat = lat2 - lat1
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * radius * asin(min(1, h.squareRoot()))
    }

    // MARK: Indeks

    struct Entry: Sendable {
        var name: String
        var location: GeoPoint
    }

    struct Index: Sendable {
        var byName: [String: Entry]
        var maxWords: Int
    }

    static let index: Index = buildIndex()

    private static func buildIndex() -> Index {
        var byName: [String: Entry] = [:]
        var maxWords = 1
        for line in PlaceTable.raw.split(separator: "\n") {
            let parts = line.split(separator: "|")
            guard parts.count == 3, let lat = Double(parts[1]), let lon = Double(parts[2]) else { continue }
            let name = String(parts[0])
            let words = tokens(of: name)
            guard !words.isEmpty else { continue }
            let key = words.joined(separator: " ")
            // Tabela jest posortowana malejąco po liczbie mieszkańców — przy powtórzonej nazwie zostaje większa miejscowość.
            if byName[key] == nil {
                byName[key] = Entry(name: name, location: GeoPoint(latitude: lat, longitude: lon))
                maxWords = max(maxWords, words.count)
            }
        }
        return Index(byName: byName, maxWords: maxWords)
    }

    /// Słowa bez polskich znaków i interpunkcji, małymi literami.
    static func tokens(of text: String) -> [String] {
        var words: [String] = []
        var current = ""
        for char in StatusNormalizer.fold(text) {
            if char.isLetter {
                current.append(char)
            } else if !current.isEmpty {
                words.append(current)
                current = ""
            }
        }
        if !current.isEmpty {
            words.append(current)
        }
        return words
    }
}
