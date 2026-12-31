import Foundation
import ParcelKit

/// Punkt trasy paczki na mapie.
public struct RouteStop: Hashable, Sendable, Identifiable {
    public enum Role: String, Sendable {
        case origin
        case waypoint
        case current
        case destination
    }

    public var id: String
    public var name: String
    public var location: GeoPoint
    public var role: Role
}

/// Poglądowa trasa: skąd → gdzie teraz → dokąd. Budowana z nazw miejsc w historii przesyłki.
public struct ParcelRoute: Hashable, Sendable {
    /// Punkty w kolejności podróży (ostatni to cel, jeśli jest znany).
    public var stops: [RouteStop]
    /// Odcinek już pokonany.
    public var travelled: [GeoPoint]
    /// Odcinek do celu (rysowany linią przerywaną).
    public var remaining: [GeoPoint]
    /// Postęp 0…1 liczony odległością.
    public var progress: Double

    public var current: RouteStop? { stops.last { $0.role == .current } }
    public var destination: RouteStop? { stops.last { $0.role == .destination } }
    public var allPoints: [GeoPoint] { stops.map(\.location) }
}

public enum RouteBuilder {
    /// - Parameter places: miejsca spoza wbudowanej tabeli, rozpoznane wcześniej przez geokoder.
    public static func route(for parcel: Parcel, places: PlaceBook = PlaceBook()) -> ParcelRoute? {
        // Miejsca z historii, od najstarszego; kolejne powtórzenia tej samej miejscowości scalamy.
        var visited: [PlaceResolver.Match] = []
        func visit(_ match: PlaceResolver.Match?) {
            guard let match, visited.last?.name != match.name else { return }
            if let last = visited.last, PlaceResolver.distanceKm(last.location, match.location) < 1 { return }
            visited.append(match)
        }
        visit(locate(parcel.originPlace, places: places))
        for event in parcel.events.reversed() {
            visit(locate(event.place, places: places))
        }

        var destination: PlaceResolver.Match?
        if let point = parcel.pickupPoint, let location = point.location, location.isValid {
            destination = PlaceResolver.Match(name: point.name?.nilIfBlank ?? point.city?.nilIfBlank ?? L("Punkt odbioru"), location: location)
        } else if let match = locate(parcel.pickupPoint?.city, places: places) {
            destination = match
        } else if let match = locate(parcel.destinationPlace, places: places) {
            destination = match
        }

        let arrived = parcel.status == .delivered || parcel.status == .readyForPickup
        // Gdy znaczniki się pokrywają, zachowujemy ostatni skan. Usunięcie go
        // przed doręczeniem lub dotarciem do punktu cofa ciężarówkę o przystanek.
        if let target = destination, let last = visited.last,
           last.name == target.name || PlaceResolver.distanceKm(last.location, target.location) < 3 {
            if arrived {
                visited.removeLast()
            } else {
                if visited.count == 1 { return single(last, role: .current) }
                destination = nil
            }
        }

        var stops: [RouteStop] = []
        for (index, match) in visited.enumerated() {
            let isLast = index == visited.count - 1
            let role: RouteStop.Role = index == 0 ? .origin : (isLast && !arrived ? .current : .waypoint)
            stops.append(RouteStop(id: "v\(index)", name: match.name, location: match.location, role: role))
        }
        if !arrived, let lastIndex = stops.indices.last {
            stops[lastIndex].role = .current
        }
        if let target = destination {
            stops.append(RouteStop(id: "dest", name: target.name, location: target.location, role: .destination))
        }
        guard !stops.isEmpty else { return nil }

        let visitedPoints = visited.map(\.location)
        var travelled = visitedPoints
        var remaining: [GeoPoint] = []
        if let target = destination {
            if arrived {
                travelled.append(target.location)
            } else if let last = visitedPoints.last {
                remaining = [last, target.location]
            }
        }
        let done = length(travelled)
        let left = length(remaining)
        let progress: Double
        if arrived {
            progress = 1
        } else if done + left > 0 {
            progress = min(0.95, done / (done + left))
        } else {
            progress = 0
        }
        return ParcelRoute(stops: stops, travelled: travelled.count > 1 ? travelled : [], remaining: remaining, progress: progress)
    }

    /// Położenie miejsca z historii: polskie miejscowości z wbudowanej tabeli, miejsca zapisane z krajem
    /// („Koeln, Germany”) — z pamięci geokodera. Zagranicznej nazwy nie szukamy w polskiej tabeli,
    /// bo trafiłaby na imienniczkę.
    static func locate(_ text: String?, places: PlaceBook) -> PlaceResolver.Match? {
        guard let place = PlaceResolver.qualified(text) else { return PlaceResolver.resolve(text) }
        if place.isInPoland, let match = PlaceResolver.resolve(place.city) {
            return match
        }
        return places.match(place)
    }

    /// Miejsca z historii paczki, które warto sprawdzić w geokoderze: zapisane z krajem, nieznane tabeli
    /// i jeszcze niesprawdzone (albo sprawdzone bez skutku dawno temu).
    public static func placesToLocate(for parcel: Parcel, places: PlaceBook, now: Date, limit: Int = 12) -> [PlaceResolver.QualifiedPlace] {
        var texts: [String?] = [parcel.originPlace]
        texts += parcel.events.reversed().map(\.place)
        let hasPoint = parcel.pickupPoint?.location?.isValid ?? false
        if !hasPoint {
            texts += [parcel.pickupPoint?.city, parcel.destinationPlace]
        }
        var seen: Set<String> = []
        var pending: [PlaceResolver.QualifiedPlace] = []
        for text in texts {
            guard let place = PlaceResolver.qualified(text), seen.insert(place.key).inserted else { continue }
            if place.isInPoland, PlaceResolver.resolve(place.city) != nil { continue }
            if places.needsLookup(place, now: now) {
                pending.append(place)
            }
        }
        return Array(pending.prefix(limit))
    }

    private static func single(_ match: PlaceResolver.Match, role: RouteStop.Role) -> ParcelRoute {
        ParcelRoute(stops: [RouteStop(id: "dest", name: match.name, location: match.location, role: role)], travelled: [],
                    remaining: [], progress: 0.9)
    }

    static func length(_ points: [GeoPoint]) -> Double {
        guard points.count > 1 else { return 0 }
        var total = 0.0
        for index in 1..<points.count {
            total += PlaceResolver.distanceKm(points[index - 1], points[index])
        }
        return total
    }
}

/// Wiersz „etykieta – wartość” na ekranie szczegółów.
public struct DetailFact: Hashable, Sendable, Identifiable {
    public var id: String
    public var label: String
    public var value: String
    public var symbol: String
    /// Wartość, którą warto dać skopiować (numer przesyłki, telefon kuriera).
    public var isCopyable: Bool
}

/// Zdarzenie na osi czasu.
public struct HistoryEntry: Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var detail: String?
    public var place: String?
    /// „dziś”, „wczoraj”, „pt., 5 gru”.
    public var dayText: String?
    public var timeText: String?
    public var status: ParcelStatus?
    public var isLatest: Bool
}

/// Wszystko, co pokazuje ekran szczegółów paczki.
public struct ParcelDetailModel: Sendable, Equatable {
    public var id: String
    public var carrier: Carrier
    public var direction: ParcelDirection
    public var title: String
    public var hasCustomName: Bool
    public var status: ParcelStatus
    public var statusText: String
    public var stage: Int
    /// Jedno zdanie pod statusem: termin, miejsce odbioru albo data doręczenia.
    public var summary: String?
    /// Podpis terminu dostawy („Planowana dostawa”, „Szacowana dostawa”); `nil`, gdy przewoźnik i wyliczenie milczą.
    public var summaryCaption: String?
    /// Sam termin („jutro 10:00–14:00”) albo — bez terminu — to, co wiersz listy pokazuje obok statusu.
    public var summaryValue: String?
    public var isUrgent: Bool
    public var tags: [ProfileTag]
    public var pickupCode: String?
    public var compartmentCount: Int? = nil
    public var qrPayload: String?
    public var barcodePayload: String?
    /// „Kod odbioru” albo — dla paczki, którą użytkownik ma dopiero nadać — „Kod nadania”.
    public var codeLabel: String
    public var pickupPoint: PickupPoint?
    public var deadlineText: String?
    public var estimatedPickupText: String?
    /// Czas na odbiór do narysowania paskiem pod terminem; puste, gdy paczka nie czeka na użytkownika.
    public var countdown: PickupCountdown?
    public var facts: [DetailFact]
    public var timeline: [HistoryEntry]
    public var route: ParcelRoute?
    public var trackingURL: URL?
    public var isHidden: Bool
    public var isManual: Bool
    /// Paczka ręczna, której statusu aplikacja nie potrafi pobrać sama.
    public var needsCarrierSite: Bool
    public var notifications: NotificationMode
    public var notificationsEffective: Bool
    /// Skrytkę z tą paczką da się otworzyć poleceniem z aplikacji (InPost, DHL BOX) — ekran pokazuje wtedy przycisk.
    public var canOpenRemotely: Bool = false
    /// Dla tego automatu ORLEN Paczki można przejść do aplikacji przewoźnika.
    public var orlenLocker: Bool = false
    public var hasImportedPickupQR: Bool = false
    public var canImportPocztexSMS: Bool = false
    public var hasImportedPocztexSMS: Bool = false
    public var isPickupPending: Bool = false
    public var canMarkPickedUp: Bool = false
    public var canResolveProblem: Bool = false
    public var isProblemResolved: Bool = false
}

public enum DetailBuilder {
    public static func make(tracked: TrackedParcel, override: ParcelOverride?, profiles: [PhoneProfile], settings: AppSettings,
                            canAutoTrack: Bool, now: Date, calendar: Calendar = .current,
                            sharedOrigin: SharedOrigin? = nil, places: PlaceBook = PlaceBook()) -> ParcelDetailModel {
        let parcel = tracked.displayParcel
        let formatter = DayFormatter(calendar: calendar)
        let input = ListInput(parcels: [], settings: settings, now: now, calendar: calendar)
        let hidden = override?.isHidden ?? false
        let item = ListOrganizer.makeItem(tracked, override: override, profiles: profiles, hidden: hidden, input: input,
                                          formatter: formatter, sharedOrigin: sharedOrigin)
        let row = item.row

        let outgoing = parcel.isOutgoing
        let point = row.isPickupPending ? nil : parcel.pickupPoint
        var deadlineText: String?
        if !row.isPickupPending, parcel.status == .readyForPickup, let deadline = parcel.pickupDeadline {
            deadlineText = parcel.pickupDay.map { DayFormatter(calendar: TolerantDate.warsawCalendar).fullDate($0) }
                ?? "\(formatter.relativeDayAndTime(deadline, now: now)) (\(formatter.remaining(until: deadline, now: now)))"
        }

        var summary = row.timeText
        var summaryCaption: String?
        var summaryValue = row.timeText
        if parcel.status == .readyForPickup, let name = point?.name?.nilIfBlank {
            summary = [name, row.timeText].compactMap { $0 }.joined(separator: " · ")
        } else if let eta = row.eta {
            let prefix = eta.isEstimated ? L("Szacowana dostawa") : L("Planowana dostawa")
            let text = formatter.etaText(ETAEstimate(from: eta.from, to: eta.to, source: .carrier, hasTime: eta.hasTime),
                                         now: now, fullDateWhenDistant: true)
            summary = "\(prefix): \(text)"
            summaryCaption = prefix
            summaryValue = text
        }

        var facts: [DetailFact] = []
        func fact(_ id: String, _ label: String, _ value: String?, _ symbol: String, copyable: Bool = false) {
            guard let value = value?.nilIfBlank else { return }
            facts.append(DetailFact(id: id, label: label, value: value, symbol: symbol, isCopyable: copyable))
        }
        fact("recipient", L("Odbiorca"), row.recipient, "person.crop.circle")
        fact("sender", L("Nadawca"), parcel.sender, "person.crop.circle")
        fact("direction", L("Kierunek"), outgoing ? L("Nadana przez Ciebie") : nil, "arrow.up.right")
        fact("number", parcel.isOrderPlaceholder ? L("Numer zamówienia") : L("Numer przesyłki"), parcel.trackingNumber, "number",
             copyable: true)
        fact("carrier", L("Przewoźnik"), parcel.carrier.displayName, "truck.box")
        if override?.customName?.nilIfBlank != nil {
            fact("carrierTitle", L("Nazwa u przewoźnika"), parcel.carrierTitle, "tag")
        }
        fact("method", L("Sposób doręczenia"), parcel.deliveryMethod.map(methodLabel), "arrow.triangle.branch")
        fact("size", L("Rozmiar"), parcel.sizeLabel, "shippingbox")
        fact("cod", L("Pobranie"), parcel.codAmount, "banknote")
        fact("shipped", L("Nadano"), parcel.shippedAt.map { formatter.relativeDayAndTime($0, now: now) }, "paperplane")
        fact("delivered", L("Doręczono"), parcel.deliveredAt.map { formatter.relativeDayAndTime($0, now: now) }, "checkmark.circle")
        fact("courier", L("Kurier"), parcel.courierName, "person")
        if let number = tracked.courierDetailNumber(at: now) {
            fact("courierPhone", L("Telefon kuriera"), PhoneNumber.formatted(number), "phone", copyable: true)
        }
        fact("origin", L("Miejsce nadania"), parcel.originPlace, "mappin.and.ellipse")
        if parcel.pickupPoint == nil {
            fact("destination", L("Miejsce przeznaczenia"), parcel.destinationPlace, "mappin")
        }
        // Etykieta mówi, co jest w wartości: numer telefonu tylko wtedy, gdy paczka jest do jakiegoś przypisana.
        let sourceLabel: String
        let sourceText: String
        if !profiles.isEmpty {
            sourceLabel = L("Numer telefonu")
            sourceText = profiles.map { "\($0.displayName) (\(PhoneNumber.formatted($0.phone)))" }.joined(separator: ", ")
        } else if let sharedOrigin {
            sourceLabel = L("Udostępniona przez")
            let day = formatter.relativeDay(sharedOrigin.sharedAt, now: now)
            sourceText = sharedOrigin.phone.map { "\(PhoneNumber.formatted($0)) · \(day)" } ?? day
        } else if tracked.isManual && tracked.accountIDs.isEmpty {
            sourceLabel = L("Źródło")
            sourceText = L("Dodana ręcznie")
        } else {
            sourceLabel = L("Źródło")
            sourceText = L("Konto przewoźnika")
        }
        fact("source", sourceLabel, sourceText, "phone.badge.checkmark")
        fact("updated", L("Ostatnie sprawdzenie"), formatter.ago(tracked.lastSeenAt, now: now), "arrow.clockwise")

        var timeline: [HistoryEntry] = []
        for (index, event) in parcel.events.enumerated() {
            timeline.append(HistoryEntry(
                id: "\(index)-\(event.code ?? "")-\(Int(event.date?.timeIntervalSince1970 ?? 0))",
                title: LT(event.title),
                detail: event.detail?.nilIfBlank.map(LT),
                place: event.place?.nilIfBlank,
                dayText: event.date.map { formatter.relativeDay($0, now: now) },
                timeText: event.date.map(formatter.time),
                status: event.status,
                isLatest: index == 0
            ))
        }

        // Paczka nadawana ma kod tylko do chwili nadania; kod odbioru odbiorcy nie jest dla nadawcy.
        let carrierStatus = tracked.parcel.status
        let showCode = outgoing ? carrierStatus == .created
                                : !row.isPickupPending && (carrierStatus == .readyForPickup || carrierStatus == .outForDelivery)
        let imported = tracked.canUseOrlenApp && parcel.qrCode?.nilIfBlank == nil ? tracked.importedPickupQR : nil
        return ParcelDetailModel(
            id: tracked.id,
            carrier: parcel.carrier,
            direction: parcel.direction,
            title: row.title,
            hasCustomName: row.hasCustomName,
            status: row.status,
            statusText: row.statusText,
            stage: row.stage,
            summary: summary,
            summaryCaption: summaryCaption,
            summaryValue: summaryValue,
            isUrgent: row.isUrgent,
            tags: row.tags,
            pickupCode: showCode ? parcel.pickupCode?.nilIfBlank : nil,
            compartmentCount: row.compartmentCount,
            qrPayload: showCode ? (imported ?? parcel.qrCode?.nilIfBlank) : nil,
            barcodePayload: showCode ? parcel.pickupBarcode : nil,
            codeLabel: outgoing ? L("Kod nadania") : L("Kod odbioru"),
            pickupPoint: point,
            deadlineText: deadlineText,
            estimatedPickupText: item.estimatedPickupText,
            countdown: row.countdown,
            facts: facts,
            timeline: timeline,
            route: settings.showMap ? RouteBuilder.route(for: parcel, places: places) : nil,
            trackingURL: parcel.manageURL ?? parcel.carrier.trackingPageURL(for: parcel.trackingNumber),
            isHidden: hidden,
            isManual: tracked.isManual && tracked.accountIDs.isEmpty,
            needsCarrierSite: tracked.isManual && tracked.accountIDs.isEmpty && !canAutoTrack,
            notifications: override?.notifications ?? .inherit,
            notificationsEffective: NotificationPolicy.isEnabled(override: override, profiles: profiles, settings: settings),
            orlenLocker: tracked.canUseOrlenApp,
            hasImportedPickupQR: imported != nil,
            canImportPocztexSMS: tracked.canImportPocztexSMS,
            hasImportedPocztexSMS: tracked.isWaitingForPickup && tracked.importedPocztexPickup != nil,
            isPickupPending: row.isPickupPending,
            canMarkPickedUp: row.canMarkPickedUp,
            canResolveProblem: row.canResolveProblem,
            isProblemResolved: row.isProblemResolved
        )
    }

    static func methodLabel(_ method: DeliveryMethod) -> String {
        switch method {
        case .locker: return L("Automat paczkowy")
        case .pickupPoint: return L("Punkt odbioru")
        case .door: return L("Kurier pod drzwi")
        }
    }
}

extension AppStore {
    /// Model ekranu szczegółów paczki.
    public func detail(for id: String) -> ParcelDetailModel? {
        guard let record = tracked(id).map(snapshot.withCompartment) else { return nil }
        let manual = manualParcel(id)
        var model = DetailBuilder.make(tracked: record, override: overrides[id], profiles: profiles(for: record),
                                       settings: settings, canAutoTrack: manual.map(canAutoTrack) ?? true, now: deps.now(),
                                       calendar: deps.calendar, sharedOrigin: resolver.sharedOrigin(for: record),
                                       places: placeBook)
        model.canOpenRemotely = canOpenRemotely(id)
        return model
    }

    /// Miejsca z historii tej paczki, których położenia aplikacja jeszcze nie zna — do sprawdzenia w geokoderze,
    /// żeby mapa pokazała także zagraniczną część trasy. Puste, gdy mapa jest wyłączona.
    public func placesToLocate(for id: String) -> [PlaceResolver.QualifiedPlace] {
        guard settings.showMap, !isDemo, let record = tracked(id) else { return [] }
        return RouteBuilder.placesToLocate(for: record.parcel, places: placeBook, now: deps.now())
    }
}
