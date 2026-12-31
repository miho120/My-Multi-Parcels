import SwiftUI
import UIKit
import ParcelKit
import ParcelAppCore

/// Krótka akcja przy statusie lub w stopce karty. Zachowuje wygodny obszar dotyku
/// również przy małej czcionce, a dłuższe tłumaczenia mogą zająć kilka wierszy.
struct InlineParcelMarkStyle: ButtonStyle {
    var grouped = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(grouped ? DSFont.body : DSFont.secondaryStrong)
            .foregroundStyle(DS.accent)
            .lineLimit(nil)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 44, maxWidth: grouped ? .infinity : nil, minHeight: grouped ? 48 : 44, alignment: .leading)
            .padding(.horizontal, grouped ? 16 : 0)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Szczegóły paczki: identyfikator i właściwości, kod albo termin, postęp, trasa, historia, dane i akcje.
struct ParcelDetailScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(AppSession.self) private var session
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @Environment(\.motionEnabled) private var motionEnabled

    @Environment(\.dynamicTypeSize) private var typeSize
    let parcelID: String

    @State private var showsRename: Bool = false
    @State private var showsRemoveConfirmation: Bool = false
    @State private var shareTarget: ShareTarget?
    @State private var markChangeCount = 0
    @State private var courierPrompt: CourierPrompt?
    @State private var celebration: Int = 0
    /// Szerokość ekranu szczegółów: od niej zależy, czy karty stoją w jednej, czy w dwóch kolumnach.
    @State private var availableWidth: CGFloat = 0

    /// Dwie kolumny kart, gdy szczegóły mają dość miejsca (iPad w poziomie, otwarty iPhone Duo bez listy).
    private var usesTwoColumns: Bool {
        !typeSize.isAccessibilitySize && availableWidth >= DSLayout.detailTwoColumnMinWidth
    }

    var body: some View {
        content
            .navigationBarTitleDisplayMode(.inline)
            .dsScreenBackground()
            .onAppear {
                handleAppear()
            }
            .task(id: canHandleCourierRequest) {
                guard canHandleCourierRequest else { return }
                // Kilka okien iPada współdzieli jedno żądanie.
                router.courierRequest = nil
                guard !store.isDemo, let number = courierNumber else {
                    session.notice = L("Numer kuriera jest już niedostępny.")
                    return
                }
                courierPrompt = CourierPrompt(number: number)
            }
            .alert(courierPrompt?.copyOnly == true ? L("Telefon kuriera") : L("Zadzwonić do kuriera?"),
                   isPresented: Binding(get: { courierPrompt != nil }, set: { if !$0 { courierPrompt = nil } }),
                   presenting: courierPrompt) { prompt in
                if !prompt.copyOnly {
                    Button(L("Zadzwoń do kuriera")) { contactCourier(prompt.number, via: .phone) }
                }
                Button(L("Kopiuj")) {
                    if validateCourier(prompt.number) { AppClipboard.copy(prompt.number) }
                }
                Button(L("Anuluj"), role: .cancel) {}
            } message: { prompt in
                Text(verbatim: PhoneNumber.formatted(prompt.number)).speechSpellsOutCharacters()
            }
    }

    @ViewBuilder
    private var content: some View {
        if let detail = store.detail(for: parcelID) {
            loaded(detail)
        } else {
            ContentUnavailableView(L("Paczka niedostępna"), systemImage: "shippingbox",
                                   description: Text(L("Ta paczka została usunięta z listy.")))
        }
    }

    private func loaded(_ detail: ParcelDetailModel) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                sections(detail)
                    .padding(.horizontal, DS.margin)
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                    // Karty mogą być węższe na iPadzie. Szerokość obszaru przewijania
                    // wyznacza jednak okno, nawet gdy pojedynczy wiersz chce więcej miejsca.
                    .frame(minWidth: 0, maxWidth: usesTwoColumns ? 1040 : DSLayout.readableWidth)
                    .containerRelativeFrame(.horizontal)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            #if DEBUG && targetEnvironment(simulator)
            .modifier(DetailScrollProbe())
            #endif
            .onGeometryChange(for: CGFloat.self) { geometry in
                geometry.size.width
            } action: { value in
                availableWidth = value
            }
            .task(id: router.demoAnchor) {
                await scrollToDemoAnchor(proxy)
            }
        }
        // Mapa: miejscowości spoza Polski sprawdzamy w tle; po każdym nowym zdarzeniu w historii jeszcze raz.
        .task(id: "\(detail.id)#\(detail.timeline.count)") {
            await locateRoutePlaces(detail.id)
        }
        .refreshable {
            await refresh(detail)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                detailMenu(detail)
            }
        }
        .sheet(isPresented: $showsRename) {
            RenameSheet(parcelID: detail.id, currentName: detail.hasCustomName ? detail.title : "", suggestion: detail.title)
        }
        .sheet(item: $shareTarget) { target in
            ShareParcelSheet(parcelID: target.id)
                .environment(store)
                .environment(router)
        }
        .onChange(of: router.demoPresentation, initial: true) { _, name in
            if store.isDemo, !detail.isPickupPending, name == "share" || name == "share-qr" {
                shareTarget = ShareTarget(id: detail.id)
            }
        }
        .confirmationDialog(L("Usunąć paczkę z listy?"), isPresented: $showsRemoveConfirmation, titleVisibility: .visible) {
            Button(L("Usuń paczkę"), role: .destructive) {
                store.removeManualParcel(detail.id)
                // Usunięcie z trasy zamyka szczegóły w obu układach: w wąskim stos wraca do listy,
                // w szerokim prawa kolumna pokazuje podpowiedź.
                router.parcelPath.removeAll { $0.id == detail.id }
            }
            Button(L("Anuluj"), role: .cancel) {}
        }
        .successHaptics(trigger: celebration)
        .selectionHaptics(trigger: markChangeCount)
    }

    /// Uzupełnia trasę o miejsca, których nie zna wbudowana tabela. Wynik trafia do pamięci na urządzeniu,
    /// a ekran odświeża się sam.
    private func locateRoutePlaces(_ id: String) async {
        let pending: [PlaceResolver.QualifiedPlace] = store.placesToLocate(for: id)
        guard !pending.isEmpty else { return }
        let found: [AppStore.LocatedPlace] = await PlaceLocator.locate(pending)
        store.recordLocatedPlaces(found)
    }

    // MARK: Układ kart

    /// Jedna kolumna na telefonie; na szerokim ekranie to, co trzeba zrobić (kod, punkt, akcje), stoi z lewej,
    /// a przebieg paczki (mapa, historia, dane) z prawej.
    @ViewBuilder
    private func sections(_ detail: ParcelDetailModel) -> some View {
        if usesTwoColumns {
            VStack(alignment: .leading, spacing: 24) {
                header(detail)
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 24) {
                        primarySections(detail)
                        actionsCard(detail)
                            .id("actions")
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: 24) {
                        secondarySections(detail)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 24) {
                header(detail)
                primarySections(detail)
                secondarySections(detail)
                actionsCard(detail)
                    .id("actions")
            }
        }
    }

    private func header(_ detail: ParcelDetailModel) -> some View {
        DetailHeader(detail: detail, markChangeCount: $markChangeCount)
            .overlay {
                if motionEnabled {
                    ConfettiBurst(trigger: celebration)
                }
            }
    }

    /// Stan paczki i to, czego potrzeba do odbioru albo nadania.
    @ViewBuilder
    private func primarySections(_ detail: ParcelDetailModel) -> some View {
        if detail.isPickupPending {
            VStack(alignment: .leading, spacing: 12) {
                Text(L("Czekamy na potwierdzenie odbioru od przewoźnika. Możesz cofnąć oznaczenie."))
                    .font(DSFont.body)
                    .foregroundStyle(DS.text)
                    .fixedSize(horizontal: false, vertical: true)
                ParcelMarkButton(parcelID: detail.id, mark: .pickup(pending: true), changeCount: $markChangeCount)
                    .buttonStyle(InlineParcelMarkStyle())
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCard()
        } else {
            if detail.needsCarrierSite {
                carrierSiteNote(detail)
            }
            if let caption = detail.summaryCaption, let value = detail.summaryValue {
                VStack(alignment: .leading, spacing: 0) {
                    DeliverySummary(caption: caption, value: value, routeText: routeText(detail))
                        .padding(16)
                    if let number = courierNumber {
                        Divider().padding(.horizontal, 16)
                        courierAction(number)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .dsCard()
            } else if let number = courierNumber {
                courierAction(number)
            }
            if hasPickupCard(detail) {
                PickupCard(detail: detail, markChangeCount: $markChangeCount)
                    .id("pickup")
            }
            StageTrack(status: detail.status, direction: detail.direction)
        }
    }

    private func courierAction(_ number: String) -> some View {
        let title = Text(L("Zadzwoń do kuriera")).font(DSFont.secondaryStrong)
        let digits = Text(verbatim: PhoneNumber.formatted(number))
            .font(DSFont.secondary.monospacedDigit())
            .foregroundStyle(DS.text2)
            .parcelIdentifier(number)
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            Button {
                contactCourier(number, via: .phone)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "phone").accessibilityHidden(true)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 0) {
                            title.fixedSize()
                            Spacer(minLength: 12)
                            digits.fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            title
                            digits
                        }
                    }
                }
                .padding(.vertical, 8)
            }
            .buttonStyle(InlineParcelMarkStyle(grouped: true))
            .accessibilityIdentifier("callCourier")
            Button {
                contactCourier(number, via: .sms)
            } label: {
                Label {
                    Text(verbatim: "SMS")
                } icon: {
                    Image(systemName: "message")
                }
                .padding(.vertical, 8)
            }
            .buttonStyle(InlineParcelMarkStyle())
            .padding(.horizontal, 16)
            .accessibilityLabel(Text(L("Napisz SMS do kuriera")))
            .accessibilityIdentifier("smsCourier")
            .layoutPriority(1)
        }
        .disabled(store.isDemo)
    }

    private func hasPickupCard(_ detail: ParcelDetailModel) -> Bool {
        detail.pickupCode != nil || detail.qrPayload != nil || detail.barcodePayload != nil
            || detail.pickupPoint != nil || detail.orlenLocker
            || detail.deadlineText != nil || detail.estimatedPickupText != nil
            || detail.canImportPocztexSMS || detail.hasImportedPocztexSMS
    }

    private struct CourierPrompt {
        let number: String
        var copyOnly = false
    }

    private var courierNumber: String? {
        store.tracked(parcelID)?.courierDialNumber(at: Date())
    }

    private var canHandleCourierRequest: Bool {
        router.courierRequest == parcelID && phase == .active && !session.lock.isCovered &&
            !session.isAuthenticating && !session.showsOnboarding && session.updates.presentingScene == nil &&
            session.incomingShare == nil && session.notice == nil && !router.showsAddParcel &&
            !showsRename && !showsRemoveConfirmation && shareTarget == nil && courierPrompt == nil
    }

    private var canUseCourierContact: Bool {
        !store.isDemo && phase == .active && !session.lock.isCovered && !session.isAuthenticating &&
            router.tab == .parcels && router.parcelPath.last?.id == parcelID
    }

    /// W trakcie wyświetlania pytania przewoźnik mógł zmienić numer albo potwierdzić doręczenie.
    private func validateCourier(_ number: String, copyingFact: Bool = false) -> Bool {
        guard canUseCourierContact else { return false }
        let current = copyingFact
            ? store.tracked(parcelID)?.courierDetailNumber(at: Date()).map(PhoneNumber.formatted)
            : courierNumber
        guard current == number else {
            session.notice = L("Numer kuriera jest już niedostępny.")
            return false
        }
        return true
    }

    /// Do aplikacji systemowej przekazujemy tylko sprawdzony numer. Treść wpisuje użytkownik.
    private func contactCourier(_ number: String, via channel: CourierChannel) {
        guard canUseCourierContact else { return }
        guard let url = store.tracked(parcelID)?.courierURL(via: channel, expectedNumber: number, at: Date()) else {
            session.notice = L("Numer kuriera jest już niedostępny.")
            return
        }
        openURL(url) { opened in
            if !opened, validateCourier(number) {
                courierPrompt = CourierPrompt(number: number, copyOnly: true)
            }
        }
    }

    /// Przebieg paczki: trasa, historia i dane.
    @ViewBuilder
    private func secondarySections(_ detail: ParcelDetailModel) -> some View {
        if let route = detail.route, store.settings.showMap {
            ParcelMapCard(route: route)
                .id("map")
        }
        if !detail.timeline.isEmpty {
            EventTimeline(entries: detail.timeline)
                .id("timeline")
        }
        if !detail.facts.isEmpty {
            FactsList(facts: detail.facts) { fact in
                fact.id != "courierPhone" || validateCourier(fact.value, copyingFact: true)
            }
            .id("facts")
        }
    }

    /// Miejscowości na trasie paczki, od nadania do celu.
    private func routeText(_ detail: ParcelDetailModel) -> String? {
        guard let route = detail.route, route.stops.count >= 2 else { return nil }
        return route.stops.map { $0.name }.joined(separator: " → ")
    }

    /// Tryb demo: przewija do wskazanej sekcji, żeby zrzut ekranu pokazał także dolną część ekranu.
    private func scrollToDemoAnchor(_ proxy: ScrollViewProxy) async {
        guard store.isDemo, let anchor = router.demoAnchor else { return }
        try? await Task.sleep(for: .milliseconds(600))
        if Task.isCancelled { return }
        proxy.scrollTo(anchor, anchor: .top)
    }

    private func handleAppear() {
        let tracked: TrackedParcel? = store.tracked(parcelID)
        let wasUnread: Bool = tracked?.isUnread ?? false
        let delivered: Bool = tracked?.parcel.status == .delivered
        store.markSeen(parcelID)
        if delivered && wasUnread && motionEnabled {
            celebration += 1
        }
    }

    private func refresh(_ detail: ParcelDetailModel) async {
        if detail.isManual {
            _ = await store.refreshManualParcel(detail.id)
        } else {
            _ = await store.refresh(reason: .manual)
        }
    }

    // MARK: Fragmenty

    private func carrierSiteNote(_ detail: ParcelDetailModel) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "info.circle")
                    .foregroundStyle(DS.text3)
                Text(L("Bez automatycznego śledzenia"))
                    .foregroundStyle(DS.text)
            }
            .font(DSFont.bodyStrong)
            Text(L("Dla tej paczki nie ma dostępnego źródła statusu. Sprawdzisz ją na stronie przewoźnika."))
                .font(DSFont.secondary)
                .foregroundStyle(DS.text2)
                .fixedSize(horizontal: false, vertical: true)
            if let url = detail.trackingURL {
                Link(destination: url) {
                    Label(L("Otwórz stronę przewoźnika"), systemImage: "arrow.up.right")
                }
                .buttonStyle(DSButtonStyle(kind: .secondary, expands: false, height: 36))
                .padding(.top, 2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    private func actionsCard(_ detail: ParcelDetailModel) -> some View {
        VStack(spacing: 0) {
            // Przesyłka kurierska do domu zwykle nie ma karty z punktem i kodem.
            if detail.canMarkPickedUp && !hasPickupCard(detail) {
                ParcelMarkButton(parcelID: detail.id, mark: .pickup(pending: false), changeCount: $markChangeCount)
                    .labelStyle(DSRowLabelStyle())
                    .buttonStyle(InlineParcelMarkStyle(grouped: true))
                    .accessibilityIdentifier("markParcelCollected")
                ActionDivider()
            }
            if !detail.isPickupPending {
                ActionRow(title: L("Udostępnij paczkę"), symbol: "square.and.arrow.up") {
                    shareTarget = ShareTarget(id: detail.id)
                }
                ActionDivider()
            }
            ActionRow(title: L("Zmień nazwę"), symbol: "pencil") {
                showsRename = true
            }
            ActionDivider()
            notificationRow(detail)
            ActionDivider()
            ActionRow(title: detail.isHidden ? L("Pokaż na liście") : L("Ukryj paczkę"), symbol: detail.isHidden ? "eye" : "eye.slash") {
                withMotion(motionEnabled) {
                    store.setHidden(detail.id, !detail.isHidden)
                }
            }
            if let url = detail.trackingURL {
                ActionDivider()
                Link(destination: url) {
                    ActionRowLabel(title: L("Śledzenie na stronie przewoźnika"), symbol: "safari", trailingSymbol: "arrow.up.right")
                }
                .buttonStyle(.plain)
            }
            if detail.isManual && !store.profiles.isEmpty {
                ActionDivider()
                profileRow(detail)
            }
            if detail.isManual {
                ActionDivider()
                ActionRow(title: L("Usuń paczkę"), symbol: "trash", isDestructive: true) {
                    showsRemoveConfirmation = true
                }
            }
        }
        .dsCard()
    }

    /// Długi alias profilu albo tłumaczenie może nie zmieścić się obok etykiety
    /// również przy zwykłym rozmiarze pisma.
    private func optionRow<Control: View>(_ title: String, symbol: String,
                                          @ViewBuilder control: () -> Control) -> some View {
        let label = Label(title, systemImage: symbol)
            .labelStyle(DSRowLabelStyle())
            .font(DSFont.body)
            .accessibilityHidden(true)
        let menu = control()
            .labelsHidden()
            .pickerStyle(.menu)
            .tint(DS.text2)
            .accessibilityLabel(Text(title))
        return ViewThatFits(in: .horizontal) {
            if typeSize < .xxLarge {
                HStack(spacing: 0) {
                    label
                    Spacer(minLength: 12)
                    menu
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                label
                menu.fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 10)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .frame(minHeight: 48)
    }

    private func notificationRow(_ detail: ParcelDetailModel) -> some View {
        let title = L("Powiadomienia")
        return optionRow(title, symbol: detail.notificationsEffective ? "bell" : "bell.slash") {
            Picker(title, selection: notificationBinding(detail)) {
                Text(L("Jak dla numeru")).tag(NotificationMode.inherit)
                Text(L("Włączone")).tag(NotificationMode.on)
                Text(L("Wyłączone")).tag(NotificationMode.off)
            }
        }
    }

    /// Paczkę dodaną ręcznie można przypisać do jednego z numerów (etykieta i powiadomienia tego numeru).
    private func profileRow(_ detail: ParcelDetailModel) -> some View {
        let title = L("Numer telefonu")
        return optionRow(title, symbol: "phone") {
            Picker(title, selection: profileBinding(detail)) {
                Text(L("Bez przypisania")).tag("")
                ForEach(store.profiles) { profile in
                    Text(profile.displayName).tag(profile.id)
                }
            }
        }
    }

    private func profileBinding(_ detail: ParcelDetailModel) -> Binding<String> {
        Binding(
            get: { store.manualParcel(detail.id)?.profileID ?? "" },
            set: { value in
                store.assignManualParcel(detail.id, toProfile: value.isEmpty ? nil : value)
            }
        )
    }

    private func notificationBinding(_ detail: ParcelDetailModel) -> Binding<NotificationMode> {
        Binding(
            get: { detail.notifications },
            set: { value in
                store.setParcelNotifications(detail.id, value)
            }
        )
    }

    private func detailMenu(_ detail: ParcelDetailModel) -> some View {
        Menu {
            if detail.canMarkPickedUp || detail.isPickupPending {
                ParcelMarkButton(parcelID: detail.id, mark: .pickup(pending: detail.isPickupPending), changeCount: $markChangeCount)
            }
            if detail.canResolveProblem || detail.isProblemResolved {
                ParcelMarkButton(parcelID: detail.id, mark: .problem(resolved: detail.isProblemResolved), changeCount: $markChangeCount)
            }
            if !detail.isPickupPending {
                Button {
                    shareTarget = ShareTarget(id: detail.id)
                } label: {
                    Label(L("Udostępnij paczkę"), systemImage: "square.and.arrow.up")
                }
            }
            Button {
                showsRename = true
            } label: {
                Label(L("Zmień nazwę"), systemImage: "pencil")
            }
            Button {
                withMotion(motionEnabled) {
                    store.setHidden(detail.id, !detail.isHidden)
                }
            } label: {
                Label(detail.isHidden ? L("Pokaż na liście") : L("Ukryj paczkę"), systemImage: detail.isHidden ? "eye" : "eye.slash")
            }
            if let number = store.tracked(detail.id)?.parcel.trackingNumber {
                ShareLink(item: number) {
                    Label(L("Wyślij sam numer przesyłki"), systemImage: "number")
                }
            }
            if let url = detail.trackingURL {
                Link(destination: url) {
                    Label(L("Strona przewoźnika"), systemImage: "safari")
                }
            }
        } label: {
            Label(L("Więcej"), systemImage: "ellipsis")
        }
    }
}

/// Linia między wierszami akcji, wcięta do tekstu.
struct ActionDivider: View {
    var body: some View {
        Hairline()
            .padding(.leading, 50)
    }
}

/// Wiersz akcji w grupie.
struct ActionRow: View {
    let title: String
    let symbol: String
    var isDestructive: Bool = false
    let action: () -> Void

    var body: some View {
        Button(role: isDestructive ? .destructive : nil, action: action) {
            ActionRowLabel(title: title, symbol: symbol, isDestructive: isDestructive)
        }
        .buttonStyle(.plain)
    }
}

struct ActionRowLabel: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String
    let symbol: String
    var isDestructive: Bool = false
    var trailingSymbol: String = "chevron.right"

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(DSFont.body)
                .foregroundStyle(isDestructive ? DS.red : DS.text3)
                .frame(width: typeSize.isAccessibilitySize ? nil : 22)
                .accessibilityHidden(true)
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
                .font(DSFont.body)
                .foregroundStyle(isDestructive ? DS.red : DS.text)
            Spacer()
            if !isDestructive {
                Image(systemName: trailingSymbol)
                    .font(Font.caption.weight(.semibold))
                    .foregroundStyle(DS.text4)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, typeSize.isAccessibilitySize ? 10 : 0)
        .padding(.horizontal, 16)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}

/// Dane przesyłki: nadawca, numer, rozmiar… Etykieta po lewej, wartość po prawej; dotknięcie kopiuje wartość.
struct FactsList: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.motionEnabled) private var motionEnabled
    let facts: [DetailFact]
    let canCopy: (DetailFact) -> Bool
    @State private var copiedID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DSSectionLabel(title: L("Szczegóły"))
                .padding(.bottom, 6)
            ForEach(Array(facts.enumerated()), id: \.element.id) { index, fact in
                if index > 0 {
                    Hairline()
                }
                factRow(fact)
            }
        }
        .selectionHaptics(trigger: copiedID)
    }

    @ViewBuilder
    private func factRow(_ fact: DetailFact) -> some View {
        if fact.isCopyable {
            Button {
                copy(fact)
            } label: {
                factLabel(fact)
            }
            .buttonStyle(.plain)
            .accessibilityInputLabels([Text(fact.label), Text(copyTitle(fact))])
        } else {
            factLabel(fact)
        }
    }

    private func copyTitle(_ fact: DetailFact) -> String {
        if fact.id == "number", fact.label == L("Numer przesyłki") { return L("Kopiuj numer przesyłki") }
        return L("Kopiuj") + " " + fact.label
    }

    private func factLabel(_ fact: DetailFact) -> some View {
        let stacked = typeSize >= .xxLarge
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return layout {
            Text(fact.label)
                .font(DSFont.body)
                .foregroundStyle(DS.text3)
                .accessibilityLabel(Text(fact.isCopyable ? copyTitle(fact) : fact.label))
            if !stacked { Spacer(minLength: 12) }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                if fact.isCopyable {
                    Text(fact.id == "number" ? CodeFormat.grouped(fact.value) : fact.value)
                        .font(DSFont.mono)
                        .parcelIdentifier(fact.value)
                    Image(systemName: copiedID == fact.id ? "checkmark" : "doc.on.doc")
                        .font(DSFont.meta)
                        .foregroundStyle(copiedID == fact.id ? DS.green : DS.text4)
                        .contentTransition(motionEnabled ? .symbolEffect(.replace) : .identity)
                        .accessibilityHidden(true)
                } else {
                    Text(fact.value)
                        .font(Font.subheadline.weight(.medium))
                        .privacySensitive(fact.id == "recipient")
                }
            }
            .foregroundStyle(DS.text)
            .multilineTextAlignment(stacked ? .leading : .trailing)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func copy(_ fact: DetailFact) {
        guard fact.isCopyable, canCopy(fact) else { return }
        AppClipboard.copy(fact.value)
        copiedID = fact.id
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if copiedID == fact.id {
                copiedID = nil
            }
        }
    }
}

/// Krótka animacja „konfetti” po doręczeniu paczki.
struct ConfettiBurst: View {
    let trigger: Int
    @State private var progress: CGFloat = 0
    @State private var isVisible: Bool = false

    /// Barwy znaczeń z systemu wizualnego zamiast tęczy.
    private static let colors: [Color] = [DS.green, DS.amber, DS.accent, DS.text]

    var body: some View {
        ZStack {
            if isVisible {
                ForEach(0..<22, id: \.self) { index in
                    piece(index)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: trigger) { _, _ in
            fire()
        }
    }

    private func piece(_ index: Int) -> some View {
        let angle: Double = Double(index) / 22.0 * 2.0 * Double.pi
        let distance: CGFloat = CGFloat(70 + (index * 37) % 90)
        let color: Color = Self.colors[index % Self.colors.count]
        return RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(color)
            .frame(width: 7, height: 12)
            .rotationEffect(.degrees(Double(index * 47) + Double(progress) * 260))
            .offset(x: CGFloat(cos(angle)) * distance * progress,
                    y: CGFloat(sin(angle)) * distance * progress + 60 * progress * progress)
            .opacity(Double(1 - progress))
    }

    private func fire() {
        progress = 0
        isVisible = true
        withAnimation(.easeOut(duration: 1.4)) {
            progress = 1
        }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            isVisible = false
        }
    }
}
