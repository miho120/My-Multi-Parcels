/// Nadanie w punkcie, odbiór przez kuriera i późniejszy skan w sortowni
/// mogą mieć ten sam status `inTransit`, ale różne znaczenie dla daty wysyłki.
enum DispatchScan: Equatable, Sendable {
    case deposited
    case collected
    case moving

    static func classify(_ event: TrackingEvent, carrier: Carrier) -> DispatchScan? {
        let code = event.code?.nilIfBlank?.uppercased() ?? ""
        switch event.status ?? StatusNormalizer.tables[carrier]?[code] ?? .unknown {
        case .inTransit, .unknown: break
        default: return nil
        }

        // Kody są lokalne dla przewoźnika. Np. ORLEN DEPOSITED to już
        // oczekiwanie na adresata, a UPS DP to wyjazd z placówki.
        switch (carrier, code) {
        case (.inpost, "DISPATCHED_BY_SENDER"), (.inpost, "DISPATCHED_BY_SENDER_TO_POK"),
             (.dpd, "HANDED_OVER_TO_PUDO"), (.dhl, "POSTEDATPOINT"), (.orlen, "INBOX"), (.orlen, "200"), (.pocztex, "P_NAD"):
            return .deposited
        case (.inpost, "TAKEN_BY_COURIER"), (.inpost, "TAKEN_BY_COURIER_FROM_POK"),
             (.inpost, "COLLECTED_FROM_SENDER"), (.dpd, "RECEIVED_FROM_SENDER"),
             (.dhl, "PICKEDUPBYCOURIER"), (.orlen, "COURIERCOLLECTED"), (.gls, "INPICKUP"),
             (.ups, "OR"), (.ups, "PU"), (.ups, "P"), (.fedex, "PU"):
            return .collected
        case (.inpost, "ADOPTED_AT_SOURCE_BRANCH"), (.inpost, "ADOPTED_AT_SORTING_CENTER"),
             (.inpost, "SENT_FROM_SOURCE_BRANCH"), (.inpost, "SENT_FROM_SORTING_CENTER"),
             (.inpost, "ADOPTED_AT_TARGET_BRANCH"), (.dpd, "RECEIVED_IN_DEPOT"),
             (.dhl, "TT_MAG"), (.dhl, "TT_MAG_INT"), (.dhl, "TT_CS"), (.dhl, "ONTHEROAD"),
             (.orlen, "SORTINGCENTER"), (.orlen, "220"), (.orlen, "DELIVERYBRANCH"),
             (.gls, "INWAREHOUSE"), (.pocztex, "P_WZL"), (.ups, "AR"), (.ups, "DP"),
             (.ups, "EP"), (.ups, "IP"), (.fedex, "AR"), (.fedex, "DP"), (.fedex, "ODD"):
            return .moving
        default: break
        }

        // DPD ze strony ma tylko opis. GLS podaje niekiedy właściwy skan
        // dopiero w opisie pod ogólnym tytułem „Paczka w drodze”.
        if let scan = described(event.title) { return scan }
        if carrier == .gls, let detail = event.detail { return described(detail) }
        return nil
    }

    private static func described(_ text: String) -> DispatchScan? {
        // Nie szukamy fraz w środku zdania („jeszcze nie nadana w punkcie”).
        var title = StatusNormalizer.fold(String(text.prefix(100)))[...]
        for prefix in ["twoja ", "przesylka ", "paczka ", "zostala "] where title.hasPrefix(prefix) {
            title = title.dropFirst(prefix.count)
        }
        if title.hasPrefix("nadana w automacie") || title.hasPrefix("nadana w paczkomacie")
            || title.hasPrefix("nadana w punkcie") || title.hasPrefix("nadana w paczkopunkcie")
            || title.hasPrefix("w automacie nadawczym") {
            return .deposited
        }
        if title.hasPrefix("odebrana przez kuriera") || title.hasPrefix("odebrano przez kuriera")
            || title.hasPrefix("odebrana od nadawcy") || title.hasPrefix("odebrano od nadawcy")
            || title.hasPrefix("odebrana od klienta") || title.hasPrefix("picked up by courier")
            || title.hasPrefix("collected from sender") || title.hasPrefix("picked up from sender") {
            return .collected
        }
        if title.hasPrefix("przyjeta w oddziale") || title.hasPrefix("przyjecie przesylki w oddziale")
            || title.hasPrefix("przyjeta w terminalu nadawczym") || title.hasPrefix("przyjeta w sortowni")
            || title.hasPrefix("opuscila sortownie") || title.hasPrefix("w sortowni")
            || title.hasPrefix("dotarla do placowki fedex") || title.hasPrefix("opuscila placowke fedex") {
            return .moving
        }
        return nil
    }
}
