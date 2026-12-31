import Foundation

/// Zamiana surowych statusów przewoźników na wspólny `ParcelStatus` oraz polskie etykiety.
///
/// Tabele pochodzą z działających integracji Home Assistant (stirante/polish_shipment_tracking)
/// oraz z publicznego słownika statusów InPost. Status spoza tabeli trafia do reguł ogólnych
/// (dopasowanie fragmentów tekstu po polsku i angielsku).
public enum StatusNormalizer {
    public static func normalize(_ raw: String?, carrier: Carrier) -> ParcelStatus {
        guard let raw = raw?.nilIfBlank else { return .unknown }
        let key = raw.uppercased()
        if let mapped = tables[carrier]?[key] {
            return mapped
        }
        return generic(raw)
    }

    /// Etykieta znormalizowanego statusu w języku interfejsu.
    public static func label(for status: ParcelStatus) -> String {
        LT(sourceLabel(for: status))
    }

    /// Etykieta statusu po polsku — w tej postaci trafia do zapisanych paczek, a tłumaczona jest przy wyświetlaniu.
    public static func sourceLabel(for status: ParcelStatus) -> String {
        switch status {
        case .created: return LS("Utworzona")
        case .inTransit: return LS("W drodze")
        case .outForDelivery: return LS("W doręczeniu")
        case .readyForPickup: return LS("Gotowa do odbioru")
        case .delivered: return LS("Doręczona")
        case .returned: return LS("Zwrot do nadawcy")
        case .cancelled: return LS("Anulowana")
        case .exception: return LS("Problem z doręczeniem")
        case .unknown: return LS("Status nieznany")
        }
    }

    /// Polska etykieta surowego kodu statusu, jeśli jest znana.
    public static func rawLabel(_ raw: String?, carrier: Carrier) -> String? {
        guard let raw = raw?.nilIfBlank else { return nil }
        return rawLabels[carrier]?[raw.uppercased()]
    }

    /// Opis statusu po polsku (do zapisania w paczce): etykieta surowego kodu, a gdy jej brak — etykieta
    /// statusu znormalizowanego. Na ekranie pokazujemy go przez `LT(…)`.
    public static func displayText(raw: String?, carrier: Carrier, status: ParcelStatus) -> String {
        rawLabel(raw, carrier: carrier) ?? sourceLabel(for: status)
    }

    // MARK: Reguły ogólne

    /// Małe litery bez polskich znaków diakrytycznych.
    public static func fold(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for char in text.lowercased() {
            switch char {
            case "ą": result.append("a")
            case "ć": result.append("c")
            case "ę": result.append("e")
            case "ł": result.append("l")
            case "ń": result.append("n")
            case "ó": result.append("o")
            case "ś": result.append("s")
            case "ź", "ż": result.append("z")
            case "_", "-": result.append(" ")
            default: result.append(char)
            }
        }
        return result
    }

    public static func generic(_ raw: String) -> ParcelStatus {
        let text = fold(raw)
        func has(_ fragments: String...) -> Bool {
            fragments.contains { text.contains($0) }
        }

        // --- polski ---
        if missedDelivery(raw) || has("niedorecz", "nieudan", "odmow", "problem", "uszkodz", "zagin", "opozn", "brak mozliwosci") {
            return .exception
        }
        if has("zwrot", "odesl", "zwroc") { return .returned }
        if has("anul", "rezygn") { return .cancelled }
        if has("do dorecz", "w dorecz", "wydana kurier", "wydanie kurier") { return .outForDelivery }
        if has("awizo", "do odbioru", "na odbior", "gotowa do odb", "umieszczon", "czeka w ") { return .readyForPickup }
        if has("odebran", "odbior przez", "odebrano") {
            // „Odebrana przez kuriera / od nadawcy” to początek drogi, nie doręczenie.
            return has("kurier", "nadawc", "od klienta") ? .inTransit : .delivered
        }
        if has("dorecz", "dostarcz", "wydano odbiorcy", "wydana odbiorcy") { return .delivered }
        if has("utworzon", "zarejestrowan", "przygotow", "oczekuje na nadanie", "etykiet", "jeszcze nie nadan") {
            return .created
        }
        if has("nadan", "przyjet", "przyjec", "wyslan", "sortown", "w drodze", "w trasie", "w transporcie", "tranzy",
               "oddzial", "centrum logist", "wyjech", "przyjech", "przekazan", "wezel", "zaladun") {
            return .inTransit
        }

        // --- angielski ---
        if has("ready to send", "pre transit", "label", "info received") { return .created }
        if has("delivered to locker", "delivered to point", "delivered to parcel locker", "delivered to pickup point") {
            return .readyForPickup
        }
        if has("out for delivery", "handed over for delivery", "with delivery courier") { return .outForDelivery }
        if has("ready for collection", "ready to pick", "ready for pick", "ready") { return .readyForPickup }
        if has("picked up by courier", "picked up from sender", "collected from sender") { return .inTransit }
        if has("picked up", "collected") { return .delivered }
        if has("fail", "delay", "exception", "undeliver", "missing", "rejected", "refus", "damage", "lost") { return .exception }
        if has("delivered") { return .delivered }
        if has("return") { return .returned }
        if has("cancel") { return .cancelled }
        if has("pickup", "collection", "locker") { return .readyForPickup }
        if has("transit", "in transport", "departed", "arrived", "processed", "received", "adopted", "sorting", "on the way",
               "shipped", "dispatched") {
            return .inTransit
        }
        if has("created", "confirmed") { return .created }
        return .unknown
    }

    // MARK: Tabele przewoźników

    private static func table(_ groups: [(ParcelStatus, [String])]) -> [String: ParcelStatus] {
        var result: [String: ParcelStatus] = [:]
        for (status, codes) in groups {
            for code in codes {
                result[code.uppercased()] = status
            }
        }
        return result
    }

    static let tables: [Carrier: [String: ParcelStatus]] = [
        .inpost: table([
            (.created, ["CREATED", "CONFIRMED", "OFFER_SELECTED", "OFFERS_PREPARED"]),
            (.inTransit, [
                "DISPATCHED_BY_SENDER", "DISPATCHED_BY_SENDER_TO_POK", "TAKEN_BY_COURIER", "TAKEN_BY_COURIER_FROM_POK",
                "COLLECTED_FROM_SENDER", "ADOPTED_AT_SOURCE_BRANCH", "ADOPTED_AT_SORTING_CENTER", "SENT_FROM_SOURCE_BRANCH",
                "SENT_FROM_SORTING_CENTER", "ADOPTED_AT_TARGET_BRANCH", "READDRESSED", "REDIRECT_TO_BOX",
                "PERMANENTLY_REDIRECTED_TO_BOX_MACHINE", "PERMANENTLY_REDIRECTED_TO_CUSTOMER_SERVICE_POINT",
                "UNSTACK_FROM_BOX_MACHINE", "AVIZO", "COD_COMPLETED", "C2X_COMPLETED",
            ]),
            (.outForDelivery, [
                "OUT_FOR_DELIVERY", "OUT_FOR_DELIVERY_TO_ADDRESS", "UNSTACK_FROM_CUSTOMER_SERVICE_POINT",
                "PICKUP_REMINDER_SENT_ADDRESS",
            ]),
            (.readyForPickup, [
                "READY_TO_PICKUP", "READY_FOR_COLLECTION", "READY_TO_PICKUP_FROM_BRANCH", "READY_TO_PICKUP_FROM_POK",
                "READY_TO_PICKUP_FROM_POK_REGISTERED", "PICKUP_REMINDER_SENT", "STACK_IN_BOX_MACHINE",
                "STACK_IN_CUSTOMER_SERVICE_POINT", "AVIZO_COMPLETED", "COURIER_AVIZO_IN_CUSTOMER_SERVICE_POINT",
            ]),
            (.delivered, ["DELIVERED", "COLLECTED_BY_CUSTOMER"]),
            (.returned, [
                "RETURNED_TO_SENDER", "RETURN_PICKUP_CONFIRMATION_TO_SENDER", "NOT_COLLECTED", "PICKUP_TIME_EXPIRED",
                "STACK_PARCEL_PICKUP_TIME_EXPIRED", "STACK_PARCEL_IN_BOX_MACHINE_PICKUP_TIME_EXPIRED", "CLAIM_PROCESSED",
                "RETURNED", "TAKEN_BY_COURIER_FROM_CUSTOMER_SERVICE_POINT",
            ]),
            (.cancelled, ["CANCELED", "CANCELLED", "CANCELED_REDIRECT_TO_BOX", "TERMINATED", "DESTROYED", "DISCARDED"]),
            (.exception, [
                "DELAY_IN_DELIVERY", "DELIVERY_ATTEMPT_FAILED", "UNDELIVERED", "UNDELIVERED_COD_CASH_RECEIVER",
                "UNDELIVERED_INCOMPLETE_ADDRESS", "UNDELIVERED_LACK_OF_ACCESS_LETTERBOX", "UNDELIVERED_NO_MAILBOX",
                "UNDELIVERED_NOT_LIVE_ADDRESS", "UNDELIVERED_UNKNOWN_RECEIVER", "UNDELIVERED_WRONG_ADDRESS",
                "REJECTED_BY_RECEIVER", "MISSING", "OVERSIZED", "CLAIMED", "COD_REJECTED", "C2X_REJECTED", "AVIZO_REJECTED",
            ]),
            (.unknown, ["OTHER"]),
        ]),
        .dpd: table([
            (.created, ["READY_TO_SEND"]),
            (.inTransit, ["HANDED_OVER_TO_PUDO", "RECEIVED_FROM_SENDER", "SENT", "IN_TRANSPORT", "RECEIVED_IN_DEPOT",
                          "REDIRECTED", "RESCHEDULED"]),
            (.outForDelivery, ["HANDED_OVER_FOR_DELIVERY", "HANDED_OVER_FOR_DELIVERY_PUDO", "HANDED_OVER_FOR_DELIVERY_SP"]),
            (.readyForPickup, ["READY_TO_PICK_UP", "READY_TO_PICK_UP_PUDO", "READY_TO_PICK_UP_SP", "SELF_PICKUP", "HARD_RESERVED"]),
            (.delivered, ["DELIVERED", "PICKED_UP"]),
            (.returned, ["RETURNED_TO_SENDER", "EXPIRED_PICKUP"]),
            (.exception, ["UNSUCCESSFUL_DELIVERY"]),
        ]),
        .dhl: table([
            (.created, ["TT_EDWP", "NONE", "SHIPMENTINPREPARATION", "INPREPARATION", "WAITINGFORCOURIERPICKUP"]),
            (.inTransit, [
                "TT_MAG", "TT_MAG_INT", "TT_CS", "SP_DSP", "TT_PRZEKIERUJ", "ALLSTATUSES", "ONTHEROAD", "POSTED", "SENT",
                "POSTEDATPOINT", "PICKEDUPBYCOURIER", "ROUTE", "REDIRECTED", "REDIRECTEDTOPOINT",
            ]),
            (.outForDelivery, [
                "TT_DWP_PUNKT", "TT_DWP_INT", "TT_DWP", "TT_LK", "INDELIVERY", "DELIVERY", "FOR_DELIVERY", "DELIVERYTOPOINT",
                "DELIVERYTOLOCKER",
            ]),
            (.readyForPickup, [
                "TT_AWI", "READY", "DELIVEREDTOPOINT", "DELIVEREDTOLOCKER", "DELIVEREDTOPARCELLOCKER", "DELIVEREDTOPICKUPPOINT",
            ]),
            (.delivered, ["TT_OP", "TT_DOR", "RETRIEVEDFROMPOINT", "RETRIEVEDFROMLOCKER", "DELIVERED"]),
            (.returned, [
                "TT_ZWN", "TT_DOR_ZWN", "DELIVEREDTOSENDER", "RETURNTOSENDER", "ROUTETOSENDER", "PARCELRETURNSTOSENDER",
                "PARCELRETURNEDTOSENDER", "RETURN",
            ]),
            (.cancelled, ["SP_CN", "RESIGNED", "RESIGNATED"]),
            (.exception, [
                "TT_DELAY_KUR", "TT_DELAY_MAG", "TT_OWL", "TT_ZGN", "TT_LIK", "ERR", "ERROR", "DELIVERYDELAY", "DELIVERYPROBLEM",
                "UNSUCCESSFULATTEMPTATDELIVERY", "SECONDUNSUCCESSFULATTEMPTATDELIVERY", "REFUSAL", "LOST", "DISPOSED",
            ]),
        ]),
        .pocztex: table([
            (.created, ["PRZYGOTOWANA"]),
            (.inTransit, ["NADANA", "W TRANSPORCIE"]),
            (.outForDelivery, ["W DORĘCZENIU", "W DORECZENIU"]),
            (.readyForPickup, ["AWIZOWANA", "P_KWD", "P_PWP"]),
            (.delivered, ["ODEBRANA W PUNKCIE", "P_OWU", "DORĘCZONA", "DORECZONA", "P_D"]),
            (.inTransit, ["P_NAD", "P_WD", "P_PKO", "P_WZL", "P_WPUCPP"]),
        ]),
        .gls: table([
            (.created, ["PREADVICE", "PROCESSING"]),
            (.inTransit, ["INTRANSIT", "INWAREHOUSE", "INPICKUP", "MULTIPACK"]),
            (.outForDelivery, ["INDELIVERY"]),
            (.readyForPickup, ["READY_FOR_PICKUP", "DELIVEREDPS"]),
            (.delivered, ["DELIVERED"]),
            (.returned, ["RETURNED", "NOTPICKEDUP"]),
            (.cancelled, ["CANCELLED", "CANCELED"]),
            (.exception, ["NOTDELIVERED", "UNAVAILABLE"]),
        ]),
        .orlen: table([
            (.created, ["CREATED", "PRESHIPMENT", "WAITING"]),
            (.inTransit, ["SENT", "INTRANSIT", "INBOX", "SORTINGCENTER", "DELIVERYBRANCH", "COURIERCOLLECTED", "COURIERDEPOSIT"]),
            (.readyForPickup, ["DEPOSITED"]),
            (.delivered, ["CUSTOMERCOLLECTION_PUDO", "CUSTOMERREMOTEOPENINGCOLLECTION", "COLLECTED"]),
            (.returned, ["EXPIRED", "RETURNED"]),
            (.cancelled, ["CANCELLED"]),
            (.exception, ["PROBLEM", "FAILEDPARCELCOLLECTION"]),
        ]),
        .allegro: table([
            (.created, ["NEW", "IN_PREPARATION", "PROCESSING", "READY_FOR_PROCESSING", "READY_FOR_SHIPMENT"]),
            (.inTransit, ["SENT", "IN_TRANSIT"]),
            (.outForDelivery, ["IN_DELIVERY"]),
            (.readyForPickup, ["AVAILABLE_FOR_PICKUP"]),
            (.delivered, ["DELIVERED", "PICKED_UP", "COMPLETED"]),
            (.returned, ["RETURNED"]),
            (.cancelled, ["ORDER_CANCELLED", "CANCELLED"]),
        ]),
        .ups: table([
            // Typy statusu oficjalnego API UPS: M – etykieta, P – odebrana, I – w drodze, O – w doręczeniu,
            // D – doręczona, X – wyjątek, RS – zwrot, MV – anulowana.
            (.created, ["M", "MP"]),
            (.inTransit, ["P", "I", "DO", "DD", "W"]),
            (.outForDelivery, ["O"]),
            (.readyForPickup, ["DP"]),
            (.delivered, ["D"]),
            (.returned, ["RS"]),
            (.cancelled, ["MV"]),
            (.exception, ["X", "NA"]),
        ]),
        .fedex: table([
            // Kody `derivedCode` oficjalnego API FedEx.
            (.created, ["IN", "OC", "PU_PENDING"]),
            (.inTransit, ["PU", "IT", "AR", "DP", "AF", "PX", "PM", "FD", "CC", "CP", "DS", "TR"]),
            (.outForDelivery, ["OD"]),
            (.readyForPickup, ["HL", "HP"]),
            (.delivered, ["DL"]),
            (.returned, ["RS", "RP"]),
            (.cancelled, ["CA"]),
            (.exception, ["DE", "SE", "DY", "CD"]),
        ]),
    ]

    static let rawLabels: [Carrier: [String: String]] = [
        .inpost: [
            "CREATED": LS("Przesyłka utworzona"),
            "OFFERS_PREPARED": LS("Przygotowano oferty"),
            "OFFER_SELECTED": LS("Oferta wybrana"),
            "CONFIRMED": LS("Przygotowana przez Nadawcę"),
            "DISPATCHED_BY_SENDER": LS("Paczka nadana w automacie Paczkomat"),
            "COLLECTED_FROM_SENDER": LS("Odebrana od klienta"),
            "TAKEN_BY_COURIER": LS("Odebrana od Nadawcy"),
            "ADOPTED_AT_SOURCE_BRANCH": LS("Przyjęta w oddziale InPost"),
            "SENT_FROM_SOURCE_BRANCH": LS("W trasie"),
            "READY_TO_PICKUP_FROM_POK": LS("Czeka na odbiór w PaczkoPunkcie"),
            "READY_TO_PICKUP_FROM_POK_REGISTERED": LS("Czeka na odbiór w PaczkoPunkcie"),
            "OVERSIZED": LS("Przesyłka ponadgabarytowa"),
            "ADOPTED_AT_SORTING_CENTER": LS("Przyjęta w Sortowni"),
            "SENT_FROM_SORTING_CENTER": LS("Wysłana z Sortowni"),
            "ADOPTED_AT_TARGET_BRANCH": LS("Przyjęta w Oddziale Docelowym"),
            "OUT_FOR_DELIVERY": LS("Przekazano do doręczenia"),
            "READY_TO_PICKUP": LS("Umieszczona w automacie Paczkomat (odbiorczym)"),
            "PICKUP_REMINDER_SENT": LS("Przypomnienie o czekającej paczce"),
            "DELIVERED": LS("Dostarczona"),
            "PICKUP_TIME_EXPIRED": LS("Upłynął termin odbioru"),
            "AVIZO": LS("Powrót do oddziału"),
            "CLAIMED": LS("Zareklamowana w automacie Paczkomat"),
            "RETURNED_TO_SENDER": LS("Zwrot do nadawcy"),
            "CANCELED": LS("Anulowano etykietę"),
            "OTHER": LS("Inny status"),
            "DISPATCHED_BY_SENDER_TO_POK": LS("Nadana w PaczkoPunkcie"),
            "OUT_FOR_DELIVERY_TO_ADDRESS": LS("W doręczeniu"),
            "PICKUP_REMINDER_SENT_ADDRESS": LS("W doręczeniu"),
            "REJECTED_BY_RECEIVER": LS("Odmowa przyjęcia"),
            "UNDELIVERED_WRONG_ADDRESS": LS("Brak możliwości doręczenia"),
            "UNDELIVERED_INCOMPLETE_ADDRESS": LS("Brak możliwości doręczenia"),
            "UNDELIVERED_UNKNOWN_RECEIVER": LS("Brak możliwości doręczenia"),
            "UNDELIVERED_COD_CASH_RECEIVER": LS("Brak możliwości doręczenia"),
            "TAKEN_BY_COURIER_FROM_POK": LS("W drodze do oddziału nadawczego InPost"),
            "UNDELIVERED": LS("Przekazanie do magazynu przesyłek niedoręczalnych"),
            "RETURN_PICKUP_CONFIRMATION_TO_SENDER": LS("Przygotowano dokumenty zwrotne"),
            "READY_TO_PICKUP_FROM_BRANCH": LS("Paczka nieodebrana – czeka w Oddziale"),
            "DELAY_IN_DELIVERY": LS("Możliwe opóźnienie doręczenia"),
            "REDIRECT_TO_BOX": LS("Przekierowano do automatu Paczkomat"),
            "CANCELED_REDIRECT_TO_BOX": LS("Anulowano przekierowanie"),
            "READDRESSED": LS("Przekierowano na inny adres"),
            "UNDELIVERED_NO_MAILBOX": LS("Brak możliwości doręczenia"),
            "UNDELIVERED_NOT_LIVE_ADDRESS": LS("Brak możliwości doręczenia"),
            "UNDELIVERED_LACK_OF_ACCESS_LETTERBOX": LS("Brak możliwości doręczenia"),
            "MISSING": LS("Przesyłka zaginiona"),
            "STACK_IN_CUSTOMER_SERVICE_POINT": LS("Paczka magazynowana w PaczkoPunkcie"),
            "STACK_PARCEL_PICKUP_TIME_EXPIRED": LS("Upłynął termin odbioru paczki magazynowanej"),
            "UNSTACK_FROM_CUSTOMER_SERVICE_POINT": LS("W drodze do wybranego automatu Paczkomat"),
            "COURIER_AVIZO_IN_CUSTOMER_SERVICE_POINT": LS("Oczekuje na odbiór"),
            "TAKEN_BY_COURIER_FROM_CUSTOMER_SERVICE_POINT": LS("Zwrócona do nadawcy"),
            "STACK_IN_BOX_MACHINE": LS("Paczka magazynowana w tymczasowym automacie Paczkomat"),
            "UNSTACK_FROM_BOX_MACHINE": LS("Paczka w drodze do pierwotnie wybranego automatu Paczkomat"),
            "STACK_PARCEL_IN_BOX_MACHINE_PICKUP_TIME_EXPIRED": LS("Upłynął termin odbioru paczki magazynowanej"),
            "COLLECTED_BY_CUSTOMER": LS("Odebrana"),
            "READY_FOR_COLLECTION": LS("Gotowa do odbioru"),
            "AVIZO_COMPLETED": LS("Czeka na odbiór w oddziale"),
            "NOT_COLLECTED": LS("Nieodebrana"),
            "DELIVERY_ATTEMPT_FAILED": LS("Nieudana próba doręczenia"),
        ],
        .dpd: [
            "READY_TO_SEND": LS("Gotowa do wysłania"),
            "HANDED_OVER_TO_PUDO": LS("Nadana w punkcie"),
            "RECEIVED_FROM_SENDER": LS("Odebrana od nadawcy"),
            "SENT": LS("Nadana"),
            "IN_TRANSPORT": LS("W drodze"),
            "RECEIVED_IN_DEPOT": LS("Przyjęta w oddziale"),
            "REDIRECTED": LS("Przekierowana"),
            "RESCHEDULED": LS("Zmieniono termin doręczenia"),
            "HANDED_OVER_FOR_DELIVERY": LS("Wydana do doręczenia"),
            "HANDED_OVER_FOR_DELIVERY_PUDO": LS("W drodze do punktu odbioru"),
            "HANDED_OVER_FOR_DELIVERY_SP": LS("W drodze do automatu"),
            "READY_TO_PICK_UP": LS("Gotowa do odbioru"),
            "READY_TO_PICK_UP_PUDO": LS("Gotowa do odbioru w punkcie"),
            "READY_TO_PICK_UP_SP": LS("Gotowa do odbioru w automacie"),
            "SELF_PICKUP": LS("Odbiór własny w oddziale"),
            "HARD_RESERVED": LS("Czeka na odbiór"),
            "DELIVERED": LS("Doręczona"),
            "PICKED_UP": LS("Odebrana"),
            "RETURNED_TO_SENDER": LS("Zwrócona do nadawcy"),
            "EXPIRED_PICKUP": LS("Upłynął termin odbioru"),
            "UNSUCCESSFUL_DELIVERY": LS("Nieudana próba doręczenia"),
        ],
        .gls: [
            "PREADVICE": LS("Dane przesyłki zarejestrowane"),
            "PROCESSING": LS("W przygotowaniu"),
            "INTRANSIT": LS("W drodze"),
            "INWAREHOUSE": LS("W magazynie GLS"),
            "INPICKUP": LS("Odbiór od nadawcy"),
            "MULTIPACK": LS("Przesyłka wielopaczkowa"),
            "INDELIVERY": LS("W doręczeniu"),
            "READY_FOR_PICKUP": LS("Gotowa do odbioru"),
            "DELIVEREDPS": LS("Czeka w punkcie odbioru"),
            "DELIVERED": LS("Doręczona"),
            "RETURNED": LS("Zwrócona do nadawcy"),
            "NOTPICKEDUP": LS("Nieodebrana"),
            "CANCELLED": LS("Anulowana"),
            "CANCELED": LS("Anulowana"),
            "NOTDELIVERED": LS("Niedoręczona"),
            "UNAVAILABLE": LS("Brak informacji o przesyłce"),
        ],
        .orlen: [
            "CREATED": LS("Utworzona"),
            "PRESHIPMENT": LS("Przygotowana do nadania"),
            "WAITING": LS("Oczekuje na nadanie"),
            "SENT": LS("Nadana"),
            "INTRANSIT": LS("W drodze"),
            "INBOX": LS("W automacie nadawczym"),
            "SORTINGCENTER": LS("W sortowni"),
            "DELIVERYBRANCH": LS("W oddziale doręczającym"),
            "COURIERCOLLECTED": LS("Odebrana przez kuriera"),
            "COURIERDEPOSIT": LS("Kurier w drodze do punktu"),
            "DEPOSITED": LS("Gotowa do odbioru"),
            "CUSTOMERCOLLECTION_PUDO": LS("Odebrana w punkcie"),
            "CUSTOMERREMOTEOPENINGCOLLECTION": LS("Odebrana (zdalne otwarcie)"),
            "COLLECTED": LS("Odebrana"),
            "EXPIRED": LS("Upłynął termin odbioru"),
            "RETURNED": LS("Zwrócona do nadawcy"),
            "CANCELLED": LS("Anulowana"),
            "PROBLEM": LS("Problem z przesyłką"),
            "FAILEDPARCELCOLLECTION": LS("Nieudany odbiór"),
        ],
        .dhl: [
            "TT_EDWP": LS("Nadawca przygotowuje przesyłkę"),
            "TT_MAG": LS("W magazynie DHL"),
            "TT_MAG_INT": LS("W magazynie DHL"),
            "TT_CS": LS("W sortowni"),
            "TT_DWP": LS("W doręczeniu"),
            "TT_DWP_INT": LS("W doręczeniu"),
            "TT_DWP_PUNKT": LS("W drodze do punktu"),
            "TT_LK": LS("Przekazana kurierowi"),
            "TT_AWI": LS("Gotowa do odbioru"),
            "TT_OP": LS("Odebrana"),
            "TT_DOR": LS("Doręczona"),
            "TT_ZWN": LS("Zwrot do nadawcy"),
            "TT_DOR_ZWN": LS("Zwrócona do nadawcy"),
            "TT_DELAY_KUR": LS("Opóźnienie doręczenia"),
            "TT_DELAY_MAG": LS("Opóźnienie w magazynie"),
            "TT_PRZEKIERUJ": LS("Przekierowana"),
            "SP_CN": LS("Anulowana"),
        ],
    ]
}
