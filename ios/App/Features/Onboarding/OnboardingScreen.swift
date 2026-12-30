import SwiftUI
import Accessibility
import UIKit
import UserNotifications
import ParcelKit
import ParcelAppCore

/// Samouczek przy pierwszym uruchomieniu. Nie jest pokazem slajdów: na każdym ekranie coś się robi —
/// prowadzi przykładową paczkę przez etapy, dodaje numer, loguje do przewoźnika, włącza powiadomienia
/// i przypomnienia o miejscu. Blokady aplikacji tu nie ma — włącza się ją w ustawieniach.
struct OnboardingScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(AppSession.self) private var session
    @Environment(LocationService.self) private var location
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    @State private var flow: OnboardingFlow = OnboardingFlow()
    @State private var demoStage: Int = 0
    @State private var phone: String = ""
    @State private var alias: String = ""
    @State private var numberError: String?
    @State private var paywall: ProFeature?
    @State private var loginTarget: LoginTarget?
    @State private var showsLanguages: Bool = false
    @State private var notifications: UNAuthorizationStatus = .notDetermined
    @State private var isWorking: Bool = false
    /// Mapa pierwszego miejsca otwiera się po decyzji o lokalizacji, również po odmowie.
    @State private var showsHome: Bool = false
    @State private var pendingPlaceAccess: Bool = false
    @State private var pendingPlaceMap: Bool = false
    @FocusState private var phoneFocused: Bool
    @AccessibilityFocusState private var focusedStep: OnboardingFlow.Step?
    @AccessibilityFocusState private var errorFocused: Bool

    private var largeText: Bool { typeSize.isAccessibilitySize }

    private func adaptiveRow<Content: View>(spacing: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        let layout = largeText ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: spacing))
        return layout { content() }
    }

    // Duże przyciski i klawiatura nie mogą zasłonić całej treści kroku.
    private var scrollActions: Bool { largeText || heightClass == .compact }

    private var context: OnboardingFlow.Context {
        OnboardingFlow.Context(hasNumber: !store.profiles.isEmpty, placesAvailable: location.access != .restricted)
    }

    private var placesOn: Bool {
        store.settings.nearPickupReminderEnabled || store.settings.homeReminderEnabled
    }

    private var notificationsAllowed: Bool {
        notifications == .authorized || notifications == .provisional
    }

    /// Przypomnienia są włączone i mają komplet zgód — tylko wtedy podsumowanie mówi, że działają.
    /// W trybie demonstracyjnym nikt o zgody nie pyta, więc liczy się samo ustawienie.
    private var placesReady: Bool {
        guard store.settings.nearPickupReminderEnabled ||
                (store.settings.homeReminderEnabled && store.homePlace != nil) else { return false }
        if store.isDemo { return true }
        return location.canMonitorPlaces && notificationsAllowed
    }

    private var motion: Bool {
        !(reduceMotion || store.settings.reduceMotion)
    }

    var body: some View {
        VStack(spacing: 0) {
            if !scrollActions { header }
            ScrollView {
                if scrollActions { header }
                stepContent
                    .padding(.horizontal, 24)
                    .padding(.top, 18)
                    .padding(.bottom, 24)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity)
                if scrollActions { footer }
            }
            .id(flow.step)
            .transition(motion ? .opacity : .identity)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            if !scrollActions { footer }
        }
        .background {
            DS.bg.ignoresSafeArea()
            BackupRestoreOffer(ready: paywall == nil && loginTarget == nil && !showsLanguages && !showsHome)
        }
        .interactiveDismissDisabled()
        .sheet(item: $paywall) { feature in
            ProPaywall(feature: feature)
        }
        .sheet(item: $loginTarget) { target in
            LoginFlowSheet(target: target)
                .environment(store)
                .environment(router)
        }
        .sheet(isPresented: $showsLanguages) {
            OnboardingLanguageSheet()
                .environment(session)
        }
        .sheet(isPresented: $showsHome, onDismiss: {
            // Anulowanie mapy bez zapisu nie zostawia włączonego pustego przypomnienia.
            if store.homePlace == nil {
                store.updateSettings { settings in
                    settings.homeReminderEnabled = false
                }
            }
        }, content: {
            NavigationStack {
                HomePlaceScreen(onSaved: {
                    showsHome = false
                })
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("Zamknij")) {
                            showsHome = false
                        }
                    }
                }
            }
            .environment(store)
            .environment(router)
            .environment(location)
        })
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            notifications = await AppEnvironment.shared.poster.authorizationStatus()
            continuePlaceSetup()
        }
        .onChange(of: location.access) {
            continuePlaceSetup()
        }
        .onChange(of: flow.step) {
            if flow.step != .places {
                pendingPlaceAccess = false
                pendingPlaceMap = false
            }
        }
        .onChange(of: router.demoPresentation, initial: true) { _, name in
            applyDemo(name)
        }
        .selectionHaptics(trigger: demoStage)
    }

    // MARK: Góra i dół

    private var header: some View {
        HStack(spacing: 12) {
            Button {
                go { flow.back(context) }
            } label: {
                Image(systemName: "chevron.left")
                    .font(DSFont.bodyStrong)
                    .foregroundStyle(DS.text2)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(flow.isFirst ? 0 : 1)
            .disabled(flow.isFirst)
            .accessibilityHidden(flow.isFirst)
            .accessibilityLabel(Text(L("Wstecz")))

            HStack(spacing: 4) {
                ForEach(0..<flow.count(context), id: \.self) { index in
                    Capsule()
                        .fill(index <= flow.index(context) ? DS.text : DS.fillStrong)
                        .frame(height: differentiate && index == flow.index(context) ? 7 : 3)
                }
            }
            .frame(minHeight: 44)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityRespondsToUserInteraction(false)
            .accessibilityLabel(Text(L("Krok \(flow.index(context) + 1) z \(flow.count(context))")))

            Button {
                session.finishOnboarding()
            } label: {
                Text(L("Pomiń")).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .font(DSFont.body)
            .foregroundStyle(DS.text2)
            .layoutPriority(1)
            .buttonStyle(.plain)
            .opacity(flow.isLast ? 0 : 1)
            .disabled(flow.isLast)
            .accessibilityHidden(flow.isLast)
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 6)
        // Na iPadzie i otwartym iPhonie Duo pasek postępu trzyma szerokość treści, a nie całego ekranu.
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }

    private var footer: some View {
        VStack(spacing: 10) {
            Button {
                primaryAction()
            } label: {
                adaptiveRow(spacing: 8) {
                    Text(primaryTitle)
                    if flow.step == .number && !phoneDigits.isEmpty && !store.canAddProfile {
                        ProBadge()
                    }
                }
            }
            .buttonStyle(DSButtonStyle(kind: .primary, height: 50))
            .disabled(isWorking)
            if let secondaryTitle {
                Button {
                    advance()
                } label: {
                    Text(secondaryTitle).frame(minHeight: 44).contentShape(Rectangle())
                }
                .font(DSFont.body)
                .foregroundStyle(DS.text2)
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .frame(maxWidth: DSLayout.buttonWidth + 48)
        .frame(maxWidth: .infinity)
    }

    private var primaryTitle: String {
        switch flow.step {
        case .welcome: return L("Zaczynamy")
        case .tryIt: return L("Dalej")
        case .number: return phoneDigits.isEmpty && context.hasNumber ? L("Dalej") : L("Dodaj numer")
        case .carriers: return L("Dalej")
        case .notifications: return notifications == .notDetermined ? L("Włącz powiadomienia") : L("Dalej")
        case .places: return placesOn ? L("Dalej") : L("Włącz przypomnienia")
        case .done: return L("Przejdź do paczek")
        }
    }

    /// „Później” pod głównym przyciskiem — tam, gdzie główny przycisk coś włącza albo dodaje.
    private var secondaryTitle: String? {
        switch flow.step {
        case .number: return phoneDigits.isEmpty && context.hasNumber ? nil : L("Później")
        case .notifications: return notifications == .notDetermined ? L("Nie teraz") : nil
        case .places: return placesOn ? nil : L("Nie teraz")
        default: return nil
        }
    }

    private func primaryAction() {
        switch flow.step {
        case .number:
            if phoneDigits.isEmpty, context.hasNumber {
                advance()
            } else {
                addNumber()
            }
        case .notifications:
            guard notifications == .notDetermined, !store.isDemo else {
                advance()
                return
            }
            isWorking = true
            Task {
                _ = await AppEnvironment.shared.poster.requestAuthorization()
                notifications = await AppEnvironment.shared.poster.authorizationStatus()
                isWorking = false
                advance()
            }
        case .places:
            // Pierwsze dotknięcie włącza przypomnienie przy punkcie odbioru i zostawia na ekranie: tu można
            // jeszcze dodać własne miejsce. Dopiero drugie („Dalej”) idzie dalej.
            if placesOn {
                advance()
            } else {
                enablePlaceReminder(\.nearPickupReminderEnabled, needsHome: false)
            }
        case .done:
            session.finishOnboarding()
        default:
            advance()
        }
    }

    private func advance() {
        go {
            if !flow.advance(context) {
                session.finishOnboarding()
            }
        }
    }

    private func go(_ change: () -> Void) {
        phoneFocused = false
        withMotion(motion, .snappy(duration: 0.3)) {
            change()
        }
    }

    // MARK: Ekrany

    @ViewBuilder
    private var stepContent: some View {
        switch flow.step {
        case .welcome: welcome
        case .tryIt: tryIt
        case .number: number
        case .carriers: carriers
        case .notifications: notificationStep
        case .places: placesStep
        case .done: done
        }
    }

    private func heading(_ title: String, _ text: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(Font.title.weight(.bold))
                .foregroundStyle(DS.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($focusedStep, equals: flow.step)
                .task(id: flow.step) {
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    focusedStep = flow.step
                }
            if let text {
                Text(text)
                    .font(DSFont.rowTitle)
                    .foregroundStyle(DS.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 26) {
            AppMark(size: 76)
                .padding(.top, 12)
            heading(L("Wszystkie paczki w jednym miejscu"),
                    L("Multi Parcels zbiera paczki z kilku numerów telefonu i od wielu przewoźników na jednej liście — z kodami odbioru, terminami i powiadomieniami."))
            VStack(alignment: .leading, spacing: 16) {
                if store.hasPro {
                    point("person.2", L("Kilka numerów naraz: prywatny, firmowy, rodziny"))
                } else {
                    Button { paywall = .numbers } label: {
                        adaptiveRow(spacing: 8) {
                            point("person.2", L("Kilka numerów naraz: prywatny, firmowy, rodziny"))
                            ProBadge()
                        }
                        .multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain)
                }
                point("bell", L("Powiadomienie o każdej zmianie statusu"))
                if !store.isDemo { BackupControls(onboarding: true) }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { regionControls }
                VStack(alignment: .leading, spacing: 10) { regionControls }
            }
        }
    }

    @ViewBuilder
    private var regionControls: some View {
        Button {
            showsLanguages = true
        } label: {
            selectionLabel(session.language.nativeName, symbol: "globe")
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(L("Język: \(session.language.nativeName)")))
        .accessibilityInputLabels([Text(session.language.nativeName), Text(L("Język"))])

        Menu {
            CountryPicker().pickerStyle(.inline)
        } label: {
            selectionLabel(store.device.country.label)
        }
        .accessibilityLabel(Text(L("Kraj")))
        .accessibilityValue(Text(store.device.country.name))
        .accessibilityInputLabels([Text(L("Kraj")), Text(store.device.country.name)])
    }

    private func selectionLabel(_ title: String, symbol: String? = nil) -> some View {
        HStack(spacing: 8) {
            if let symbol, !largeText { Image(systemName: symbol) }
            Text(title)
            Image(systemName: "chevron.down")
                .font(Font.caption2.weight(.semibold))
                .foregroundStyle(DS.text3)
        }
        .font(DSFont.bodyStrong)
        .foregroundStyle(DS.text)
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background {
            RoundedRectangle(cornerRadius: DS.chipRadius, style: .continuous)
                .fill(DS.fill)
        }
    }

    private func point(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            if !largeText {
                Image(systemName: symbol)
                    .font(DSFont.rowTitle)
                    .foregroundStyle(DS.accent)
                    .frame(width: 24)
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(DSFont.rowTitle)
                .foregroundStyle(DS.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var tryIt: some View {
        let stages: [OnboardingDemoStage] = OnboardingDemo.stages(now: Date())
        let stage: OnboardingDemoStage = stages[min(demoStage, stages.count - 1)]
        return VStack(alignment: .leading, spacing: 22) {
            heading(L("Zobacz, jak to działa"), L("To przykładowa paczka. Dotknij jej, żeby przesunąć ją do następnego etapu."))
            Button {
                withMotion(motion, .snappy(duration: 0.35)) {
                    demoStage = (demoStage + 1) % stages.count
                }
            } label: {
                VStack(alignment: .leading, spacing: 14) {
                    ParcelRow(row: stage.row)
                        .padding(.horizontal, -DS.margin + 14)
                    StageTrack(status: stage.row.status, showsLabels: typeSize < .xxLarge)
                        .padding(.horizontal, 14)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 12)
                .dsCard()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityInputLabels([Text(stage.row.title), Text(L("Dotknij paczki"))])
            .accessibilityValue(Text(stage.row.status.label + " · " + L("Krok \(demoStage + 1) z \(stages.count)")))
            .onChange(of: demoStage) {
                AccessibilityNotification.Announcement(stage.caption).post()
            }
            .accessibilityHint(Text(L("Przesuwa przykładową paczkę do następnego etapu")))

            HStack(alignment: .top, spacing: 12) {
                StatusRing(status: stage.row.status, size: 18)
                    .padding(.top, 1)
                    .accessibilityHidden(true)
                Text(stage.caption)
                    .font(DSFont.rowTitle)
                    .foregroundStyle(DS.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .id(stage.id)
            .transition(motion ? .opacity : .identity)

            HStack(spacing: 6) {
                ForEach(stages) { item in
                    Circle()
                        .fill(item.id == stage.id ? DS.text : DS.fillStrong)
                        .frame(width: item.id == stage.id ? 9 : 6, height: item.id == stage.id ? 9 : 6)
                }
                Spacer()
                Label(L("Dotknij paczki"), systemImage: "hand.tap")
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text3)
                    .labelStyle(.titleAndIcon)
            }
            .accessibilityHidden(true)
        }
    }

    private var phoneDigits: String {
        phone.filter { $0.isNumber }
    }

    private var number: some View {
        VStack(alignment: .leading, spacing: 22) {
            heading(L("Dodaj swój numer telefonu"),
                    L("Tym numerem logujesz się do przewoźników. Potem możesz dodać kolejne — każdy dostaje własną nazwę i kolor."))
            if !store.profiles.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(store.profiles) { profile in
                        adaptiveRow(spacing: 10) {
                            if !largeText {
                                Circle()
                                    .fill(profile.color)
                                    .frame(width: 9, height: 9)
                                    .accessibilityHidden(true)
                            }
                            Text(profile.displayName)
                                .font(DSFont.rowTitleStrong)
                                .foregroundStyle(DS.text)
                            if profile.displayName != PhoneNumber.formatted(profile.phone) {
                                Text(PhoneNumber.formatted(profile.phone))
                                    .font(DSFont.metaMono)
                                    .foregroundStyle(DS.text2)
                                    .speechSpellsOutCharacters(true)
                            }
                            if !largeText { Spacer() }
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(DS.green)
                                .accessibilityHidden(true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(14)
                .dsCard()
            }
            VStack(alignment: .leading, spacing: 12) {
                if largeText {
                    Text(L("Numer telefonu")).font(DSFont.body).accessibilityHidden(true)
                }
                TextField(largeText ? "" : L("Numer telefonu"), text: $phone)
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                    .focused($phoneFocused)
                    .font(Font.title3.monospacedDigit())
                    .padding(.horizontal, 14)
                    .frame(minHeight: 52)
                    .accessibilityLabel(Text(L("Numer telefonu")))
                    .dsCard(radius: DS.controlRadius)
                if largeText {
                    Text(L("Nazwa, np. Prywatny, Firma")).font(DSFont.body).accessibilityHidden(true)
                }
                TextField(largeText ? "" : L("Nazwa, np. Prywatny, Firma"), text: $alias)
                    .font(DSFont.rowTitle)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 46)
                    .accessibilityLabel(Text(L("Nazwa")))
                    .dsCard(radius: DS.controlRadius)
                adaptiveRow(spacing: 8) {
                    ForEach([L("Prywatny"), L("Firma"), L("Rodzina")], id: \.self) { suggestion in
                        FilterChip(isOn: alias == suggestion) {
                            alias = suggestion
                        } content: {
                            Text(suggestion)
                        }
                    }
                }
                if let numberError {
                    Label(numberError, systemImage: "exclamationmark.circle")
                        .font(DSFont.secondary)
                        .foregroundStyle(DS.red)
                        .accessibilityLabel(Text(L("Błąd: \(numberError)")))
                        .accessibilityFocused($errorFocused)
                        .task(id: numberError) { errorFocused = true }
                }
            }
            Text(L("Numer zostaje w aplikacji i — jeśli chcesz — w Twoim iCloud. Nikomu go nie wysyłamy."))
                .font(DSFont.secondary)
                .foregroundStyle(DS.text3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func addNumber() {
        guard store.canAddProfile else {
            paywall = .numbers
            return
        }
        do {
            let name: String = alias.trimmingCharacters(in: .whitespaces)
            _ = try store.addProfile(phone: phone, alias: name.isEmpty ? L("Prywatny") : name)
            phone = ""
            alias = ""
            numberError = nil
            advance()
        } catch let failure as StoreError {
            numberError = failure.description
        } catch {
            numberError = L("Numer telefonu powinien mieć 9 cyfr")
        }
    }

    private var carriers: some View {
        let profile: PhoneProfile? = store.hasPro ? store.profiles.last : store.profiles.first
        let connected = store.accounts.filter { $0.profileID == profile?.id }
        return VStack(alignment: .leading, spacing: 22) {
            heading(L("Połącz przewoźników"))
            CarrierConnectionSteps()
            VStack(spacing: 0) {
                ForEach(Array(Carrier.accountCarriers.enumerated()), id: \.element) { index, carrier in
                    let account = connected.first { $0.carrier == carrier }
                    let checking = account.map { store.refreshProgress?.activeAccountIDs.contains($0.id) == true } ?? false
                    if index > 0 {
                        Hairline()
                            .padding(.leading, 60)
                    }
                    adaptiveRow(spacing: 12) {
                        if !largeText {
                            CarrierIcon(carrier: carrier, size: 34).accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(carrier.displayName)
                                .font(DSFont.rowTitle)
                                .foregroundStyle(DS.text)
                            Text(checking ? L("Sprawdzam paczki…") : carrier.loginHint)
                                .font(DSFont.secondary)
                                .foregroundStyle(checking ? DS.accent : DS.text2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                        if !largeText { Spacer(minLength: 8) }
                        if account != nil {
                            Image(systemName: "checkmark.circle.fill")
                                .font(Font.title3)
                                .foregroundStyle(DS.green)
                                .accessibilityLabel(Text(L("Połączono")))
                                .accessibilityValue(Text(carrier.displayName))
                        } else if let profile {
                            if store.canAddIntegration(to: profile.id) {
                                Button(L("Połącz")) {
                                    loginTarget = LoginTarget(carrier: carrier, profile: profile)
                                }
                                .buttonStyle(DSButtonStyle(kind: .secondary, expands: false, height: 32))
                                .accessibilityLabel(Text(L("Połącz") + " · " + carrier.displayName))
                            } else {
                                Button { paywall = .integrations } label: {
                                    ProBadge().frame(minWidth: 44, minHeight: 44)
                                }
                                .accessibilityLabel(Text("Pro · " + L("Połącz") + " · " + carrier.displayName))
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
            .dsCard()
            Text(L("Hasła i kody trafiają prosto do przewoźnika. Paczki innych przewoźników dodasz po numerze przesyłki."))
                .font(DSFont.secondary)
                .foregroundStyle(DS.text3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var notificationStep: some View {
        VStack(alignment: .leading, spacing: 22) {
            heading(L("Bądź na bieżąco"),
                    L("Dostaniesz powiadomienie, gdy kurier wyjedzie, paczka trafi do automatu albo kończy się termin odbioru."))
            notificationPreview(title: L("Buty zimowe: gotowa do odbioru"),
                                text: L("InPost · WAW123M · odbierz do jutra, 18:00"))
            if notifications == .authorized || notifications == .provisional {
                Label(L("Powiadomienia są włączone"), systemImage: "checkmark.circle.fill")
                    .font(DSFont.rowTitle)
                    .foregroundStyle(DS.green)
            } else if notifications == .denied {
                Label(L("Powiadomienia są wyłączone w ustawieniach systemu."), systemImage: "bell.slash")
                    .font(DSFont.rowTitle)
                    .foregroundStyle(DS.amberText)
            }
            Text(L("O czym i dla których numerów powiadamiać, ustawisz później."))
                .font(DSFont.secondary)
                .foregroundStyle(DS.text3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Podgląd powiadomienia: nagłówek z nazwą aplikacji, tytuł i treść.
    private func notificationPreview(title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            adaptiveRow(spacing: 8) {
                AppMark(size: 22)
                Text("Multi Parcels")
                    .font(DSFont.secondaryStrong)
                    .foregroundStyle(DS.text2)
                if !largeText { Spacer() }
                Text(L("teraz"))
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text3)
            }
            Text(title)
                .font(DSFont.rowTitleStrong)
                .foregroundStyle(DS.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(text)
                .font(DSFont.body)
                .foregroundStyle(DS.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
        .accessibilityElement(children: .combine)
    }

    // MARK: Przypomnienia o miejscu

    private var placesStep: some View {
        VStack(alignment: .leading, spacing: 22) {
            heading(L("Odbierz paczkę po drodze"),
                    L("Dostaniesz przypomnienie w pobliżu punktu odbioru lub wybranego miejsca. Zapisane adresy zostają na tym urządzeniu."))
            VStack(spacing: 0) {
                placeToggle("mappin.and.ellipse", L("W pobliżu punktu odbioru"),
                            isOn: placeBinding(\.nearPickupReminderEnabled, needsHome: false))
                Hairline()
                    .padding(.leading, 50)
                placeToggle("mappin.circle", L("Gdy dotrę na miejsce"),
                            isOn: placeBinding(\.homeReminderEnabled, needsHome: true))
                if store.settings.homeReminderEnabled {
                    Hairline()
                        .padding(.leading, 50)
                    homeRow
                }
            }
            .dsCard()
            placeWarnings
            // Podgląd składa ten sam kod, który zakłada prawdziwe przypomnienia.
            if let reminder = OnboardingDemo.placeReminder(now: Date()) {
                notificationPreview(title: reminder.title, text: reminder.body)
            }
        }
    }

    private func placeToggle(_ symbol: String, _ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 12) {
                if !largeText {
                    Image(systemName: symbol)
                        .font(DSFont.rowTitle)
                        .foregroundStyle(DS.accent)
                        .frame(width: 24)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(DSFont.rowTitle)
                    .foregroundStyle(DS.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(DS.accentFill)
        .disabled(isWorking)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    /// Pierwsze zapisane miejsce z promieniem. Kolejne można dodać w Ustawieniach.
    private var homeRow: some View {
        Button {
            pendingPlaceMap = false
            showsHome = true
        } label: {
            adaptiveRow(spacing: 12) {
                Text(store.homePlace?.displayName ?? L("Zapisane miejsce"))
                    .font(DSFont.rowTitle)
                    .foregroundStyle(DS.text)
                    .padding(.leading, largeText ? 0 : 36)
                    .lineLimit(largeText ? nil : 2)
                    .layoutPriority(1)
                if !largeText { Spacer(minLength: 8) }
                Text(homeText)
                    .font(DSFont.body)
                    .foregroundStyle(store.homePlace == nil ? DS.amberText : DS.text2)
                    .fixedSize(horizontal: false, vertical: true)
                if !largeText {
                    Image(systemName: "chevron.right")
                        .font(Font.caption.weight(.semibold))
                        .foregroundStyle(DS.text4)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isWorking)
    }

    private var homeText: String {
        guard let home = store.homePlace else { return L("Nie ustawiono") }
        return Phrases.distance(Double(home.radius))
    }

    /// Co stoi na przeszkodzie włączonym przypomnieniom: brak zgody na lokalizację albo na powiadomienia.
    @ViewBuilder
    private var placeWarnings: some View {
        if placesOn, !store.isDemo {
            if location.access == .denied {
                systemSettingsWarning(L("Lokalizacja jest wyłączona dla aplikacji — otwórz Ustawienia"), symbol: "location.slash")
            } else if location.access == .allowed, !location.isPrecise {
                systemSettingsWarning(L("Włączona jest tylko przybliżona lokalizacja, a przypomnienia wymagają dokładnej — otwórz Ustawienia"),
                                      symbol: "scope")
            } else if location.access == .undetermined, notificationsAllowed, !isWorking {
                Button {
                    location.requestAccessIfNeeded()
                } label: {
                    Label(L("Zezwól na dostęp do lokalizacji"), systemImage: "location")
                }
            } else if location.canRequestAlways, notificationsAllowed {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("iOS pilnuje okolicy nawet po zamknięciu aplikacji. Wystarczy dostęp do dokładnej lokalizacji podczas używania aplikacji. Opcjonalnie możesz wybrać „Zawsze”."))
                        .font(DSFont.secondary)
                        .foregroundStyle(DS.text2)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        _ = location.requestAlwaysAccess()
                    } label: {
                        Label(L("Zezwalaj zawsze"), systemImage: "location.fill")
                    }
                    .buttonStyle(DSButtonStyle(kind: .secondary, height: 44))
                }
            } else if location.canMonitorPlaces {
                LabeledContent(L("Dostęp do lokalizacji")) {
                    Text(location.isAlways ? L("Zawsze") : L("Podczas używania aplikacji"))
                }
                .font(DSFont.secondary)
            }
            if notifications == .denied {
                systemSettingsWarning(L("Powiadomienia są wyłączone w ustawieniach systemu."), symbol: "bell.slash")
            }
        }
    }

    private func systemSettingsWarning(_ text: String, symbol: String) -> some View {
        Button {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                openURL(url)
            }
        } label: {
            Label(text, systemImage: symbol)
                .font(DSFont.rowTitle)
                .foregroundStyle(DS.amberText)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.plain)
    }

    private func placeBinding(_ keyPath: WritableKeyPath<AppSettings, Bool>, needsHome: Bool) -> Binding<Bool> {
        Binding(
            get: { store.settings[keyPath: keyPath] },
            set: { isOn in
                if isOn {
                    enablePlaceReminder(keyPath, needsHome: needsHome)
                } else {
                    store.updateSettings { settings in
                        settings[keyPath: keyPath] = false
                    }
                }
            }
        )
    }

    /// Pytania o powiadomienia i lokalizację pokazujemy kolejno, dopiero po włączeniu przypomnienia.
    private func enablePlaceReminder(_ keyPath: WritableKeyPath<AppSettings, Bool>, needsHome: Bool) {
        store.updateSettings { settings in
            settings[keyPath: keyPath] = true
        }
        // Tryb demonstracyjny niczego nie zakłada, więc o nic nie pyta.
        guard !store.isDemo else {
            if needsHome, store.homePlace == nil {
                showsHome = true
            }
            return
        }
        isWorking = true
        Task {
            if notifications == .notDetermined {
                _ = await AppEnvironment.shared.poster.requestAuthorization()
                notifications = await AppEnvironment.shared.poster.authorizationStatus()
            }
            isWorking = false
            guard flow.step == .places, store.settings[keyPath: keyPath] else { return }
            pendingPlaceAccess = notificationsAllowed
            pendingPlaceMap = needsHome && store.homePlace == nil
            continuePlaceSetup()
        }
    }

    /// Dialog zgody może na chwilę dezaktywować scenę. Wznawiamy pracę po jej powrocie
    /// lub po odpowiedzi Core Location, bez odpytywania w pętli i bez czekania na „Zawsze”.
    private func continuePlaceSetup() {
        guard flow.step == .places, scenePhase == .active, placesOn else { return }
        if pendingPlaceAccess {
            pendingPlaceAccess = false
            if location.access == .undetermined {
                location.requestAccessIfNeeded()
                return
            }
        }
        guard pendingPlaceMap, store.settings.homeReminderEnabled, store.homePlace == nil,
              !notificationsAllowed || location.access != .undetermined else { return }
        pendingPlaceMap = false
        showsHome = true
    }

    private var done: some View {
        let accounts: Int = store.accounts.count
        return VStack(alignment: .leading, spacing: 22) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 54, weight: .regular))
                .foregroundStyle(DS.green)
                .padding(.top, 12)
                .accessibilityHidden(true)
            heading(L("Gotowe"), L("Resztę ustawisz, kiedy zechcesz. Oto, co już masz:"))
            VStack(alignment: .leading, spacing: 14) {
                summary(isOn: !store.profiles.isEmpty,
                        on: Phrases.numbers(store.profiles.count), off: L("Numer dodasz w zakładce Konta"))
                summary(isOn: accounts > 0,
                        on: Phrases.accounts(accounts), off: L("Przewoźników połączysz w zakładce Konta"))
                summary(isOn: notificationsAllowed,
                        on: L("Powiadomienia są włączone"), off: L("Powiadomienia włączysz w Ustawieniach"))
                if context.placesAvailable {
                    summary(isOn: placesReady,
                            on: L("Przypomnienia o miejscu są włączone"), off: L("Przypomnienia o miejscu włączysz w Ustawieniach"))
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCard()
            VStack(alignment: .leading, spacing: 14) {
                point("square.and.arrow.up", L("Paczkę możesz komuś udostępnić — z kodem odbioru albo bez"))
                point("square.grid.2x2", L("Widżet pokaże paczki na ekranie początkowym i w CarPlay"))
            }
        }
    }

    private func summary(isOn: Bool, on: String, off: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isOn ? DS.green : DS.text4)
                .frame(minWidth: 22)
                .accessibilityHidden(true)
            Text(isOn ? on : off)
                .font(DSFont.rowTitle)
                .foregroundStyle(isOn ? DS.text : DS.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Tryb demo

    /// Zrzuty ekranu: `onboarding`, `onboarding-try`, `onboarding-number`… otwierają wskazany ekran samouczka.
    private func applyDemo(_ name: String?) {
        guard store.isDemo, let name, name.hasPrefix("onboarding") else { return }
        let target: OnboardingFlow.Step
        switch name {
        case "onboarding-try": target = .tryIt
        case "onboarding-number": target = .number
        case "onboarding-carriers": target = .carriers
        case "onboarding-notifications": target = .notifications
        case "onboarding-places", "onboarding-places-off": target = .places
        case "onboarding-done": target = .done
        default: target = .welcome
        }
        var fresh = OnboardingFlow()
        var guardCount: Int = 0
        while fresh.step != target, guardCount < 10 {
            fresh.advance(context)
            guardCount += 1
        }
        flow = fresh
        demoStage = target == .tryIt ? 2 : 0
    }
}

/// Wybór języka z pierwszego ekranu samouczka.
struct OnboardingLanguageSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                row(nil)
                ForEach(LanguageChoice.ordered, id: \.self) { language in
                    row(language)
                }
            }
            .navigationTitle(L("Język"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Gotowe")) {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        // Lista języków przebudowuje się w nowym języku od razu po wyborze.
        .id(session.language)
    }

    private func row(_ language: AppLanguage?) -> some View {
        Button {
            session.setLanguage(language)
        } label: {
            HStack {
                Text(language?.nativeName ?? L("Systemowy"))
                    .foregroundStyle(DS.text)
                Spacer()
                if session.languageChoice == language {
                    Image(systemName: "checkmark")
                        .foregroundStyle(DS.accent)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(session.languageChoice == language ? .isSelected : [])
    }
}
