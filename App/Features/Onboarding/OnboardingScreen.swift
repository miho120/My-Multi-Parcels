import SwiftUI
import UserNotifications
import ParcelKit
import ParcelAppCore

/// Samouczek przy pierwszym uruchomieniu. Nie jest pokazem slajdów: na każdym ekranie coś się robi —
/// prowadzi przykładową paczkę przez etapy, dodaje numer, loguje do przewoźnika, włącza powiadomienia i blokadę.
struct OnboardingScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(AppSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var flow: OnboardingFlow = OnboardingFlow()
    @State private var demoStage: Int = 0
    @State private var phone: String = ""
    @State private var alias: String = ""
    @State private var numberError: String?
    @State private var loginTarget: LoginTarget?
    @State private var showsLanguages: Bool = false
    @State private var notifications: UNAuthorizationStatus = .notDetermined
    @State private var isWorking: Bool = false
    @FocusState private var phoneFocused: Bool

    private var context: OnboardingFlow.Context {
        OnboardingFlow.Context(hasNumber: !store.profiles.isEmpty, lockAvailable: session.biometry.isAvailable)
    }

    private var motion: Bool {
        !(reduceMotion || store.settings.reduceMotion)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                stepContent
                    .padding(.horizontal, 24)
                    .padding(.top, 18)
                    .padding(.bottom, 24)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity)
                    .id(flow.step)
                    .transition(.opacity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            footer
        }
        .background {
            DS.bg.ignoresSafeArea()
        }
        .interactiveDismissDisabled()
        .sheet(item: $loginTarget) { target in
            LoginFlowSheet(target: target)
                .environment(store)
                .environment(router)
        }
        .sheet(isPresented: $showsLanguages) {
            OnboardingLanguageSheet()
                .environment(session)
        }
        .task {
            notifications = await AppEnvironment.shared.poster.authorizationStatus()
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
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(flow.isFirst ? 0 : 1)
            .disabled(flow.isFirst)
            .accessibilityLabel(Text(L("Wstecz")))

            HStack(spacing: 4) {
                ForEach(0..<flow.count(context), id: \.self) { index in
                    Capsule()
                        .fill(index <= flow.index(context) ? DS.text : DS.fillStrong)
                        .frame(height: 3)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(L("Krok \(flow.index(context) + 1) z \(flow.count(context))")))

            Button(L("Pomiń")) {
                session.finishOnboarding()
            }
            .font(DSFont.body)
            .foregroundStyle(DS.text3)
            .buttonStyle(.plain)
            .opacity(flow.isLast ? 0 : 1)
            .disabled(flow.isLast)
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
                Text(primaryTitle)
            }
            .buttonStyle(DSButtonStyle(kind: .primary, height: 50))
            .disabled(isWorking)
            if let secondaryTitle {
                Button(secondaryTitle) {
                    advance()
                }
                .font(DSFont.body)
                .foregroundStyle(DS.text3)
                .buttonStyle(.plain)
                .frame(height: 30)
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
        case .security: return store.device.appLockEnabled ? L("Dalej") : session.biometry.toggleTitle
        case .done: return L("Przejdź do paczek")
        }
    }

    /// „Później” pod głównym przyciskiem — tam, gdzie główny przycisk coś włącza albo dodaje.
    private var secondaryTitle: String? {
        switch flow.step {
        case .number: return phoneDigits.isEmpty && context.hasNumber ? nil : L("Później")
        case .notifications: return notifications == .notDetermined ? L("Nie teraz") : nil
        case .security: return store.device.appLockEnabled ? nil : L("Nie teraz")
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
        case .security:
            guard !store.device.appLockEnabled else {
                advance()
                return
            }
            isWorking = true
            Task {
                let enabled: Bool = await session.setLockEnabled(true)
                isWorking = false
                if enabled {
                    advance()
                }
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
        case .security: security
        case .done: done
        }
    }

    private func heading(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(Font.title.weight(.bold))
                .foregroundStyle(DS.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(text)
                .font(DSFont.rowTitle)
                .foregroundStyle(DS.text2)
                .fixedSize(horizontal: false, vertical: true)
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
                point("person.2", L("Kilka numerów naraz: prywatny, firmowy, rodziny"))
                point("bell", L("Powiadomienie o każdej zmianie statusu"))
                point("key", L("Loginy i kody zostają tylko na Twoim telefonie"))
            }
            Button {
                showsLanguages = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "globe")
                    Text(session.language.nativeName)
                    Image(systemName: "chevron.down")
                        .font(Font.caption2.weight(.semibold))
                        .foregroundStyle(DS.text3)
                }
                .font(DSFont.bodyStrong)
                .foregroundStyle(DS.text)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background {
                    RoundedRectangle(cornerRadius: DS.chipRadius, style: .continuous)
                        .fill(DS.fill)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(L("Język: \(session.language.nativeName)")))
        }
    }

    private func point(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: symbol)
                .font(DSFont.rowTitle)
                .foregroundStyle(DS.accent)
                .frame(width: 24)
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
                    StageTrack(status: stage.row.status)
                        .padding(.horizontal, 14)
                }
                .padding(.vertical, 12)
                .dsCard()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text(L("Przesuwa przykładową paczkę do następnego etapu")))

            HStack(alignment: .top, spacing: 12) {
                StatusRing(status: stage.row.status, size: 18)
                    .padding(.top, 1)
                Text(stage.caption)
                    .font(DSFont.rowTitle)
                    .foregroundStyle(DS.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .id(stage.id)
            .transition(.opacity)

            HStack(spacing: 6) {
                ForEach(stages) { item in
                    Circle()
                        .fill(item.id == stage.id ? DS.text : DS.fillStrong)
                        .frame(width: 6, height: 6)
                }
                Spacer()
                Label(L("Dotknij paczki"), systemImage: "hand.tap")
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text3)
                    .labelStyle(.titleAndIcon)
            }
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
                        HStack(spacing: 10) {
                            Circle()
                                .fill(profile.color)
                                .frame(width: 9, height: 9)
                            Text(profile.displayName)
                                .font(DSFont.rowTitleStrong)
                                .foregroundStyle(DS.text)
                            Text(PhoneNumber.formatted(profile.phone))
                                .font(DSFont.metaMono)
                                .foregroundStyle(DS.text3)
                            Spacer()
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(DS.green)
                        }
                    }
                }
                .padding(14)
                .dsCard()
            }
            VStack(alignment: .leading, spacing: 12) {
                TextField(L("Numer telefonu"), text: $phone)
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                    .focused($phoneFocused)
                    .font(Font.title3.monospacedDigit())
                    .padding(.horizontal, 14)
                    .frame(height: 52)
                    .dsCard(radius: DS.controlRadius)
                TextField(L("Nazwa, np. Prywatny, Firma"), text: $alias)
                    .font(DSFont.rowTitle)
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .dsCard(radius: DS.controlRadius)
                HStack(spacing: 8) {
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
                }
            }
            Text(L("Numer zostaje w aplikacji i — jeśli chcesz — w Twoim iCloud. Nikomu go nie wysyłamy."))
                .font(DSFont.secondary)
                .foregroundStyle(DS.text3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func addNumber() {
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
        let profile: PhoneProfile? = store.profiles.last
        let connected: Set<Carrier> = Set(store.accounts.filter { $0.profileID == profile?.id }.map { $0.carrier })
        return VStack(alignment: .leading, spacing: 22) {
            heading(L("Połącz przewoźników"),
                    L("Zaloguj się tak jak w aplikacji przewoźnika: kodem SMS albo hasłem. Paczki pojawią się same, bez wpisywania numerów przesyłek."))
            VStack(spacing: 0) {
                ForEach(Array(Carrier.accountCarriers.enumerated()), id: \.element) { index, carrier in
                    if index > 0 {
                        Hairline()
                            .padding(.leading, 60)
                    }
                    HStack(spacing: 12) {
                        CarrierIcon(carrier: carrier, size: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(carrier.displayName)
                                .font(DSFont.rowTitle)
                                .foregroundStyle(DS.text)
                            Text(carrier.loginHint)
                                .font(DSFont.secondary)
                                .foregroundStyle(DS.text3)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 8)
                        if connected.contains(carrier) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(Font.title3)
                                .foregroundStyle(DS.green)
                                .accessibilityLabel(Text(L("Połączono")))
                        } else if let profile {
                            Button(L("Połącz")) {
                                loginTarget = LoginTarget(carrier: carrier, profile: profile)
                            }
                            .buttonStyle(DSButtonStyle(kind: .secondary, expands: false, height: 32))
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
            .dsCard()
            Text(L("Hasła i kody trafiają prosto do przewoźnika. Aplikacja zapisuje tylko token sesji — w pęku kluczy tego telefonu. Paczki innych przewoźników dodasz po numerze przesyłki."))
                .font(DSFont.secondary)
                .foregroundStyle(DS.text3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var notificationStep: some View {
        VStack(alignment: .leading, spacing: 22) {
            heading(L("Bądź na bieżąco"),
                    L("Dostaniesz powiadomienie, gdy kurier wyjedzie, paczka trafi do automatu albo kończy się termin odbioru."))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    AppMark(size: 22)
                    Text("Multi Parcels")
                        .font(DSFont.secondaryStrong)
                        .foregroundStyle(DS.text2)
                    Spacer()
                    Text(L("teraz"))
                        .font(DSFont.secondary)
                        .foregroundStyle(DS.text3)
                }
                Text(L("Buty zimowe: gotowa do odbioru"))
                    .font(DSFont.rowTitleStrong)
                    .foregroundStyle(DS.text)
                Text(L("InPost · WAW123M · odbierz do jutra, 18:00"))
                    .font(DSFont.body)
                    .foregroundStyle(DS.text2)
            }
            .padding(14)
            .dsCard()
            .accessibilityElement(children: .combine)
            if notifications == .authorized || notifications == .provisional {
                Label(L("Powiadomienia są włączone"), systemImage: "checkmark.circle.fill")
                    .font(DSFont.rowTitle)
                    .foregroundStyle(DS.green)
            } else if notifications == .denied {
                Label(L("Powiadomienia są wyłączone w ustawieniach systemu."), systemImage: "bell.slash")
                    .font(DSFont.rowTitle)
                    .foregroundStyle(DS.amberText)
            }
            Text(L("O czym i dla których numerów powiadamiać, ustawisz później. Są też przypomnienia, gdy będziesz w pobliżu punktu odbioru albo wrócisz do domu."))
                .font(DSFont.secondary)
                .foregroundStyle(DS.text3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var security: some View {
        VStack(alignment: .leading, spacing: 22) {
            Image(systemName: session.biometry.symbol)
                .font(.system(size: 54, weight: .light))
                .foregroundStyle(store.device.appLockEnabled ? DS.green : DS.accent)
                .padding(.top, 12)
                .accessibilityHidden(true)
            heading(L("Zablokuj aplikację"),
                    L("Kod odbioru działa jak klucz do paczki. Z blokadą aplikację otworzysz tylko Ty: przez \(session.biometry.name)."))
            if store.device.appLockEnabled {
                Label(L("Blokada jest włączona"), systemImage: "checkmark.circle.fill")
                    .font(DSFont.rowTitle)
                    .foregroundStyle(DS.green)
            }
            Text(L("Blokadę i czas, po którym wraca, zmienisz w Ustawieniach."))
                .font(DSFont.secondary)
                .foregroundStyle(DS.text3)
                .fixedSize(horizontal: false, vertical: true)
        }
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
                        on: Phrases.numbers(store.profiles.count), off: L("Numer dodasz w zakładce Numery"))
                summary(isOn: accounts > 0,
                        on: Phrases.accounts(accounts), off: L("Przewoźników połączysz w zakładce Numery"))
                summary(isOn: notifications == .authorized || notifications == .provisional,
                        on: L("Powiadomienia są włączone"), off: L("Powiadomienia włączysz w Ustawieniach"))
                if session.biometry.isAvailable {
                    summary(isOn: store.device.appLockEnabled,
                            on: L("Blokada jest włączona"), off: L("Blokadę włączysz w Ustawieniach"))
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
                .frame(width: 22)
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
        case "onboarding-security": target = .security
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
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
