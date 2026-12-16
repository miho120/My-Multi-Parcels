import Foundation

/// Rejestr klientów śledzenia po numerze — dla paczek dodanych ręcznie.
///
/// Klienci bez klucza (`NumberTrackersKeyless.swift`) działają od razu. UPS, DHL i FedEx są śledzone przez
/// publiczne strony przewoźników (`NumberTrackersWeb.swift`), a klienci oficjalnych API (`NumberTrackersKeyed.swift`)
/// z własnymi, darmowymi danymi użytkownika z `APIKeys` są dla nich zapasem.
public enum NumberTrackers {
    /// Wybiera klienta dla przewoźnika. `nil` oznacza brak drogi śledzenia po numerze (GLS, Allegro, „Inny”) —
    /// aplikacja pokazuje wtedy tylko link do strony przewoźnika.
    ///
    /// `browser` to przeglądarka aplikacji. Z nią UPS, DHL i FedEx dostają łańcuch źródeł: najpierw drogi bez klucza
    /// (strona przewoźnika), na końcu oficjalne API z kluczem użytkownika. Bez niej zostają same drogi HTTP:
    /// dla DHL i UPS klient z kluczem jest zwracany także wtedy, gdy klucza nie ma — `isAvailable(keys:)` mówi,
    /// czy da się go użyć, a `track` rzuca `CarrierError.unsupported` z wyjaśnieniem dla użytkownika.
    public static func tracker(for carrier: Carrier, number: String, keys: APIKeys,
                               browser: (any WebPageCapture)? = nil) -> (any NumberTracker)? {
        switch carrier {
        case .inpost: return InPostNumberTracker()
        case .dpd: return DPDNumberTracker()
        case .pocztex: return PocztaPolskaNumberTracker()
        case .orlen: return OrlenNumberTracker()
        case .dhl:
            guard let browser else { return DHLUnifiedNumberTracker() }
            return FallbackNumberTracker(carrier: .dhl, trackers: [DHLWebNumberTracker(browser: browser), DHLUnifiedNumberTracker()])
        case .ups:
            guard let browser else { return UPSNumberTracker() }
            return FallbackNumberTracker(carrier: .ups, trackers: [UPSWebNumberTracker(browser: browser), UPSNumberTracker()])
        case .fedex:
            // Bez przeglądarki: z własnymi danymi dewelopera oficjalne API (także przesyłki międzynarodowe),
            // bez nich krajowy endpoint bez klucza.
            guard let browser else { return keys.hasFedEx ? FedExNumberTracker() : FedExPolandNumberTracker() }
            // Krajowy endpoint jest zwykłym zapytaniem HTTP, więc działa także w tle — dlatego idzie pierwszy.
            return FallbackNumberTracker(carrier: .fedex, trackers: [
                FedExPolandNumberTracker(), FedExWebNumberTracker(browser: browser), FedExNumberTracker(),
            ])
        case .gls, .allegro, .other: return nil
        }
    }
}

/// Wspólne drobiazgi klientów śledzenia po numerze.
enum TrackerSupport {
    /// Kraje obu końców trasy. Nie wnioskujemy o nich z pośrednich sortowni.
    static func international(from: String?, to: String?) -> Bool? {
        guard let origin = from?.nilIfBlank, let destination = to?.nilIfBlank else { return nil }
        return origin.uppercased() != destination.uppercased()
    }

    /// Endpointy bez klucza to zaplecza stron www przewoźników — przedstawiamy się jak przeglądarka.
    static let browserUserAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"

    /// Miejsce zdarzenia z osobnych pól API: sama miejscowość w Polsce, z kodem kraju za granicą („Koeln, DE”).
    /// Po kodzie kraju mapa trasy rozpoznaje miejsca, których nie ma we wbudowanej tabeli polskich miejscowości.
    static func place(city: String?, countryCode: String?) -> String? {
        guard let city = city?.nilIfBlank else { return nil }
        guard let code = countryCode?.nilIfBlank?.uppercased(), code.count == 2, code != "PL" else { return city }
        return "\(city), \(code)"
    }

    static func url(_ string: String) throws -> URL {
        guard let url = URL(string: string) else {
            throw CarrierError.unexpectedResponse(L("nie udało się zbudować adresu zapytania"))
        }
        return url
    }

    /// 429 → `CarrierError.rateLimited`, inne kody spoza 2xx → `HTTPError.status`.
    static func requireSuccess(_ response: HTTPResponse) throws {
        if response.status == 429 {
            throw CarrierError.rateLimited
        }
        try response.requireSuccess()
    }

    /// Historia uporządkowana od najnowszego zdarzenia; zdarzenia bez daty na końcu.
    ///
    /// Sortowanie jest stabilne, a przy tej samej dacie nowsze jest to zdarzenie, które przewoźnik uznał za nowsze:
    /// listy podane chronologicznie (Poczta Polska) są najpierw odwracane.
    static func newestFirst(_ events: [TrackingEvent]) -> [TrackingEvent] {
        let dates = events.compactMap(\.date)
        var ordered = events
        if let first = dates.first, let last = dates.last, first < last {
            ordered.reverse()
        }
        return ordered.enumerated().sorted { lhs, rhs in
            switch (lhs.element.date, rhs.element.date) {
            case let (l?, r?): return l != r ? l > r : lhs.offset < rhs.offset
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    /// Zdarzenie wyznaczające bieżący status (historia: najnowsze pierwsze): najnowsze z rozpoznanym statusem,
    /// a gdy żadnego nie rozpoznano — po prostu najnowsze.
    ///
    /// Zdarzenia czysto informacyjne („Powiadomienie SMS”) nie mają statusu i nie mogą cofnąć paczki do „nieznany”.
    static func currentEvent(of events: [TrackingEvent]) -> TrackingEvent? {
        events.first { ($0.status ?? .unknown) != .unknown } ?? events.first
    }

    /// Wpisuje historię do paczki (najnowsze pierwsze) i — jeśli przewoźnik nie podał ich osobno —
    /// wyprowadza z niej status oraz jego opis.
    static func applyHistory(_ events: [TrackingEvent], to parcel: inout Parcel) {
        parcel.events = newestFirst(events)
        guard let current = currentEvent(of: parcel.events) else { return }
        if parcel.status == .unknown {
            parcel.status = current.status ?? .unknown
        }
        if parcel.statusText?.nilIfBlank == nil {
            parcel.statusText = current.title.nilIfBlank
        }
    }

    /// Status wyłącznie z tabeli przewoźnika — bez reguł ogólnych (te stosujemy do opisu, nie do kodu).
    static func tableStatus(_ raw: String?, carrier: Carrier) -> ParcelStatus? {
        guard let raw = raw?.nilIfBlank else { return nil }
        return StatusNormalizer.tables[carrier]?[raw.uppercased()]
    }

    /// Status z opisu słownego; `nil`, gdy reguły ogólne niczego nie rozpoznały.
    static func describedStatus(_ description: String?) -> ParcelStatus? {
        guard let description = description?.nilIfBlank else { return nil }
        return known(StatusNormalizer.generic(description))
    }

    /// Zdarzenie bez rozpoznanego statusu nie niesie statusu wcale: `.unknown` → `nil`.
    static func known(_ status: ParcelStatus) -> ParcelStatus? {
        status == .unknown ? nil : status
    }

    /// „30-552 Kraków” → kod pocztowy i miejscowość.
    static func splitPostalLine(_ line: String?) -> (postalCode: String?, city: String?) {
        guard let line = line?.nilIfBlank else { return (nil, nil) }
        let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true).map(String.init)
        guard let first = parts.first, isPostalCode(first) else { return (nil, line) }
        return (first, parts.count > 1 ? parts[1].nilIfBlank : nil)
    }

    private static func isPostalCode(_ text: String) -> Bool {
        let chars = Array(text)
        guard chars.count == 6, chars[2] == "-" else { return false }
        return chars.enumerated().allSatisfy { index, char in index == 2 || (char.isASCII && char.isNumber) }
    }
}
