import SwiftUI
import ParcelKit
import ParcelAppCore

// Link otwieramy dopiero po dotknięciu. Nie przekazujemy numeru ani danych sesji.
private struct CarrierSetupLink: View {
    let carrier: Carrier

    private var page: URL? {
        switch carrier {
        case .inpost: return URL(string: "https://inpost.pl/aplikacja-mobilna")
        case .dpd: return URL(string: "https://www.dpd.com/pl/pl/moje-dpd/dpd-mobile/")
        case .dhl: return URL(string: "https://mojdhl.pl/")
        case .orlen: return URL(string: "https://www.orlenpaczka.pl/aplikacja/")
        case .gls: return URL(string: "https://gls-group.com/PL/pl/blog/aplikacja-myGLS/")
        case .pocztex: return URL(string: "https://aplikacja.pocztex.pl/")
        case .allegro: return URL(string: "https://allegro.pl/rejestracja")
        case .ups, .fedex, .other: return nil
        }
    }

    var body: some View {
        if let page {
            Link(destination: page) {
                Label(carrier.isMarketplace ? carrier.displayName : L("Otwórz stronę przewoźnika"),
                      systemImage: "arrow.up.right")
            }
            .buttonStyle(DSButtonStyle(kind: .secondary))
            .accessibilityValue(Text(verbatim: page.host() ?? ""))
        }
    }
}

private var registrationTip: String {
    L("Nie masz konta? Załóż je w aplikacji lub na stronie przewoźnika. Przy pierwszym logowaniu może być potrzebne potwierdzenie numeru.")
}

private var registrationWithoutPhone: String {
    L("Nie masz konta? Zarejestruj się w aplikacji lub na stronie, a potem wróć tutaj i się zaloguj.")
}

private extension Carrier {
    var usesLoginWithoutPhone: Bool { self == .pocztex || isMarketplace }
}

private var retryTip: String {
    L("Sprawdź, czy konto jest aktywne i ma przypisany ten sam numer. Potem spróbuj ponownie.")
}

private extension Error {
    var loginMessage: String {
        // Strona błędu lub JSON z serwera nie są instrukcją dla użytkownika.
        if let http = self as? HTTPError, http.statusCode != nil {
            return L("Nieprawidłowa odpowiedź serwera")
        }
        return userMessage
    }
}

/// Wspólna instrukcja dla onboardingu, zakładki Konta i wybranego przewoźnika.
struct CarrierConnectionSteps: View {
    var loginHint: String?
    var carrier: Carrier?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            step(1, loginHint ?? L("Wybierz przewoźnika dla tego numeru."))
            if carrier?.usesLoginWithoutPhone == true {
                step(2, registrationWithoutPhone)
            } else {
                step(2, registrationTip)
                step(3, loginHint == nil
                     ? L("Zaloguj się tak jak w aplikacji przewoźnika: kodem SMS albo hasłem. Paczki pojawią się same, bez wpisywania numerów przesyłek.")
                     : L("Wróć tutaj i zaloguj się kodem SMS lub hasłem. Paczki pojawią się automatycznie."))
            }
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(String(number))
                .font(DSFont.secondaryStrong)
                .foregroundStyle(DS.text)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(DS.text.opacity(0.08), in: Capsule())
            Text(text)
                .font(DSFont.secondary)
                .foregroundStyle(DS.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

struct CarrierConnectionHelp: View {
    @Environment(\.dismiss) private var dismiss
    var carrier: Carrier?
    var hint: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    CarrierConnectionSteps(loginHint: hint, carrier: carrier)
                    if let carrier {
                        CarrierSetupLink(carrier: carrier)
                    }
                }
                .padding(DS.margin)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .dsScreenBackground()
            .navigationTitle(L("Jak połączyć konto?"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Gotowe")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Zmiana dostawcy, numeru lub konta zawsze rozpoczyna osobną próbę połączenia.
struct LoginFlowSheet: View {
    let target: LoginTarget

    var body: some View {
        CarrierAccountLogin(target: target)
            .id([target.id, target.profile.phone, target.existingAccountID ?? ""])
    }
}

private struct CarrierAccountLogin: View {
    @Environment(\.dismiss) private var dismiss
    @State private var confirmedNoticeVersion: Int?
    let target: LoginTarget

    private var needsConfirmation: Bool {
        target.existingAccountID == nil && target.carrier.loginMethod != .none && confirmedNoticeVersion == nil
    }

    var body: some View {
        NavigationStack {
            Group {
                if needsConfirmation {
                    CarrierConnectionConfirmation(target: target) {
                        confirmedNoticeVersion = CarrierConnectionNotice.version
                    }
                } else {
                    content
                }
            }
            .navigationTitle(needsConfirmation ? L("Warunki korzystania") : target.carrier.displayName)
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled()
    }

    @ViewBuilder
    private var content: some View {
        switch target.carrier.loginMethod {
        case .sms:
            SMSLoginView(target: target, confirmedNoticeVersion: confirmedNoticeVersion)
        case .web:
            WebLoginView(target: target, confirmedNoticeVersion: confirmedNoticeVersion)
        case .none:
            ContentUnavailableView(L("Brak logowania"), systemImage: "person.slash",
                                   description: Text(L("Paczki tego przewoźnika dodasz ręcznie po numerze przesyłki.")))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("Zamknij")) { dismiss() }
                    }
                }
        }
    }
}

/// Otwieranie regulaminu i zaznaczenie przełącznika nie rozpoczynają logowania.
private struct CarrierConnectionConfirmation: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var acknowledged = false
    @State private var couldNotOpen = false
    @AccessibilityFocusState private var errorFocused: Bool
    let target: LoginTarget
    let proceed: () -> Void

    var body: some View {
        let terms = CarrierConnectionNotice.termsURL(for: target.carrier)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        CarrierIcon(carrier: target.carrier, size: 44)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(target.carrier.displayName)
                                .font(DSFont.title)
                                .foregroundStyle(DS.text)
                            Text(target.profile.displayName)
                                .font(DSFont.secondary)
                                .foregroundStyle(DS.text2)
                                .privacySensitive()
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    Text(L("Multi Parcels będzie pobierać dane przesyłek z tego konta. W każdej chwili możesz odłączyć konto w zakładce Konta."))
                        .font(DSFont.body)
                        .foregroundStyle(DS.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L("Multi Parcels działa niezależnie od dostawcy. Sprawdź, czy regulamin pozwala na automatyczne pobieranie danych."))
                        .font(DSFont.secondary)
                        .foregroundStyle(DS.text2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let terms {
                        Button {
                            openURL(terms) { opened in couldNotOpen = !opened }
                        } label: {
                            Label(L("Regulamin dostawcy"), systemImage: "arrow.up.right.square")
                        }
                        .buttonStyle(DSButtonStyle(kind: .secondary))
                        .accessibilityAddTraits(.isLink)
                        .accessibilityValue(Text(verbatim: terms.host() ?? ""))
                    }
                    if couldNotOpen || terms == nil {
                        Label(L("Nie można otworzyć strony."), systemImage: "exclamationmark.triangle")
                            .font(DSFont.body)
                            .foregroundStyle(DS.red)
                            .accessibilityFocused($errorFocused)
                            .onAppear { errorFocused = true }
                    }
                }
                .padding(16)
                .dsCard()

                Toggle(isOn: $acknowledged) {
                    Text(L("Potwierdzam, że znam regulamin dostawcy i mam prawo korzystać z tego konta. Chcę połączyć je z Multi Parcels."))
                        .font(DSFont.body)
                        .foregroundStyle(DS.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .tint(DS.accentFill)
                .disabled(terms == nil)
                .accessibilityIdentifier("carrierNoticeAcknowledgement")

                Button(L("Przejdź do logowania")) {
                    guard acknowledged, terms != nil else { return }
                    proceed()
                }
                .buttonStyle(DSButtonStyle(kind: .primary))
                .disabled(!acknowledged || terms == nil)
                .accessibilityIdentifier("carrierNoticeContinue")
            }
            .padding(DS.margin)
            .frame(maxWidth: DSLayout.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .dsScreenBackground()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L("Anuluj")) { dismiss() }
            }
        }
    }
}

/// Logowanie numerem telefonu i kodem SMS (DPD, DHL, ORLEN Paczka).
private struct SMSLoginView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.motionEnabled) private var motionEnabled
    @Environment(\.dynamicTypeSize) private var typeSize

    let target: LoginTarget
    let confirmedNoticeVersion: Int?

    @State private var pending: PendingLogin?
    @State private var code: String = ""
    @State private var isWorking: Bool = false
    @State private var errorText: String?
    @State private var resendAllowedAt: Date = Date.distantPast
    @State private var didSucceed: Bool = false
    @FocusState private var codeFocused: Bool
    private enum Field: Hashable { case code, failure }
    @AccessibilityFocusState private var readerFocus: Field?

    private var codeWasSent: Bool { pending != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if codeWasSent {
                    codeBlock
                } else {
                    Text(registrationTip)
                        .font(DSFont.secondary)
                        .foregroundStyle(DS.text2)
                        .fixedSize(horizontal: false, vertical: true)
                    sendBlock
                }
                if let errorText {
                    Label(errorText, systemImage: "exclamationmark.triangle")
                        .font(DSFont.body)
                        .foregroundStyle(DS.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(Text(L("Błąd: \(errorText)")))
                        .accessibilityFocused($readerFocus, equals: .failure)
                        .task(id: errorText) { readerFocus = .failure }
                    if !codeWasSent && target.carrier != .dhl {
                        Text(retryTip)
                            .font(DSFont.secondary)
                            .foregroundStyle(DS.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !codeWasSent || errorText != nil {
                    CarrierSetupLink(carrier: target.carrier)
                }
                Text(L("Logujesz się tak samo jak w aplikacji przewoźnika: kod przychodzi SMS-em na ten numer. Kod i tokeny zostają wyłącznie w pęku kluczy tego telefonu."))
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, DS.margin)
            .padding(.top, 16)
            .padding(.bottom, 28)
        }
        .scrollDismissesKeyboard(.interactively)
        .dsScreenBackground()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L("Anuluj")) {
                    dismiss()
                }
            }
        }
        .successHaptics(trigger: didSucceed)
    }

    private var header: some View {
        let profile = target.profile
        let number = PhoneNumber.formatted(profile.phone)
        return HStack(spacing: 14) {
            if !typeSize.isAccessibilitySize {
                CarrierIcon(carrier: target.carrier, size: 46)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                if profile.displayName != number {
                    if typeSize.isAccessibilitySize {
                        Text(profile.displayName)
                            .font(DSFont.body)
                            .foregroundStyle(DS.text2)
                    } else {
                        ProfileTagLabel(name: profile.displayName, color: profile.color)
                    }
                }
                Text(number)
                    .font(.title2.weight(.semibold).monospaced())
                    .foregroundStyle(DS.text)
                    .privacySensitive()
                    .speechSpellsOutCharacters(true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
    }

    private var sendBlock: some View {
        Button {
            Task {
                await sendCode()
            }
        } label: {
            if isWorking {
                ProgressView()
                    .tint(DS.bg)
            } else {
                Label(L("Wyślij kod SMS"), systemImage: "message")
            }
        }
        .buttonStyle(DSButtonStyle(kind: .primary))
        .accessibilityLabel(Text(L("Wyślij kod SMS")))
        .disabled(isWorking)
    }

    private var codeBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            DSSectionLabel(title: L("Kod weryfikacyjny"))
            TextField(typeSize.isAccessibilitySize ? "" : L("Kod z SMS-a"), text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .font(.title.weight(.semibold).monospaced())
                .multilineTextAlignment(.center)
                .focused($codeFocused)
                .frame(minHeight: 58)
                .dsCard(radius: DS.controlRadius)
                .accessibilityLabel(Text(L("Kod z SMS-a")))
                .accessibilityFocused($readerFocus, equals: .code)
                .onAppear {
                    codeFocused = true
                    readerFocus = .code
                }
            Button {
                Task {
                    await confirm()
                }
            } label: {
                if isWorking {
                    ProgressView()
                        .tint(DS.bg)
                } else {
                    Text(L("Zaloguj"))
                }
            }
            .buttonStyle(DSButtonStyle(kind: .primary))
            .accessibilityLabel(Text(L("Zaloguj")))
            .disabled(isWorking || code.trimmingCharacters(in: .whitespaces).count < 4)
            TimelineView(.periodic(from: Date(), by: 1)) { context in
                resendButton(now: context.date)
            }
        }
    }

    private func resendButton(now: Date) -> some View {
        let remaining: Int = Int(resendAllowedAt.timeIntervalSince(now).rounded(.up))
        return Button {
            Task {
                await sendCode()
            }
        } label: {
            Text(remaining > 0 ? L("Wyślij ponownie za \(remaining) s") : L("Wyślij kod ponownie"))
                .monospacedDigit()
        }
        .buttonStyle(DSButtonStyle(kind: .secondary))
        .accessibilityInputLabels([Text(L("Wyślij kod ponownie"))])
        .disabled(isWorking || remaining > 0)
    }

    private func sendCode() async {
        isWorking = true
        errorText = nil
        defer { isWorking = false }
        do {
            let engine: RefreshEngine = store.deps.engine
            let login: PendingLogin = try pending ?? engine.beginLogin(
                carrier: target.carrier,
                profileID: target.profile.id,
                login: target.profile.phone,
                existingAccountID: target.existingAccountID,
                confirmedNoticeVersion: confirmedNoticeVersion
            )
            try await engine.requestCode(login)
            withMotion(motionEnabled) {
                pending = login
            }
            // Grzeczność wobec przewoźnika (i limitów SMS): kolejny kod najwcześniej za minutę.
            resendAllowedAt = Date().addingTimeInterval(60)
            codeFocused = true
            readerFocus = .code
        } catch {
            errorText = error.loginMessage
        }
    }

    private func confirm() async {
        guard let pending else { return }
        isWorking = true
        errorText = nil
        defer { isWorking = false }
        do {
            let engine: RefreshEngine = store.deps.engine
            try await engine.confirmCode(code.trimmingCharacters(in: .whitespaces), pending)
            let account: CarrierAccount = try store.completeLogin(pending)
            AppEnvironment.shared.askForNotificationsIfNeeded()
            didSucceed = true
            let appStore = store
            Task {
                _ = await appStore.refreshAccount(account.id)
            }
            dismiss()
        } catch {
            errorText = error.loginMessage
        }
    }
}

/// Logowanie na stronie przewoźnika we wbudowanej przeglądarce (InPost, GLS, Pocztex) albo serwisu zakupowego (Allegro).
private struct WebLoginView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let target: LoginTarget
    let confirmedNoticeVersion: Int?

    @State private var pending: PendingLogin?
    @State private var allegroBusiness: Bool?
    @State private var attempt: Int = 0
    @State private var isLoadingPage: Bool = true
    @State private var isFinishing: Bool = false
    @State private var errorText: String?
    @State private var showsHelp = false
    /// Sprawdzanie ciasteczka sesji w toku (logowanie sesją strony).
    @State private var sessionCheck: Task<Void, Never>?
    @State private var lastSessionCheck: Date = Date.distantPast
    @AccessibilityFocusState private var errorFocused: Bool

    private var needsAllegroChoice: Bool {
        target.carrier == .allegro && allegroBusiness == nil
    }

    var body: some View {
        VStack(spacing: 0) {
            if needsAllegroChoice {
                allegroChoice
            } else {
                // Pasek zajmuje tylko wysokość treści. Szczegóły otwieramy bez odtwarzania WKWebView.
                hint
                Hairline()
                browser.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .dsScreenBackground()
        .sheet(isPresented: $showsHelp) {
            CarrierConnectionHelp(carrier: target.carrier, hint: hintText)
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L("Anuluj")) {
                    if target.carrier == .allegro {
                        sessionCheck?.cancel()
                        pending = nil
                    }
                    dismiss()
                }
            }
            if !needsAllegroChoice {
                ToolbarItem(placement: .topBarTrailing) {
                    if errorText == nil && (isLoadingPage || isFinishing) {
                        ProgressView()
                            .accessibilityLabel(Text(isFinishing ? L("Kończę logowanie…") : target.carrier.displayName))
                    } else {
                        Button {
                            restart()
                        } label: {
                            Label(L("Od nowa"), systemImage: "arrow.clockwise")
                        }
                    }
                }
            }
        }
        .onAppear {
            if pending == nil && !needsAllegroChoice {
                restart()
            }
        }
    }

    private var allegroChoice: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(L("Wybierz, które zakupy z Allegro chcesz śledzić na tym koncie."))
                    .font(DSFont.body)
                    .foregroundStyle(DS.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 4)
                allegroOption(business: false)
                allegroOption(business: true)
            }
            .padding(DS.margin)
            .frame(maxWidth: DSLayout.readableWidth)
            .frame(maxWidth: .infinity)
        }
    }

    private func allegroOption(business: Bool) -> some View {
        let brand = business ? "Allegro Business" : "Allegro"
        let subtitle = business ? L("Na firmę") : L("Prywatnie")
        return Button {
            restart(allegroBusiness: business)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: business ? "briefcase.fill" : "person.fill")
                    .font(DSFont.heading)
                    .foregroundStyle(DS.accent)
                    .frame(minWidth: 36, minHeight: 36)
                    .background(DS.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: DS.chipRadius))
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: brand).font(DSFont.heading)
                    Text(subtitle).font(DSFont.secondary).foregroundStyle(DS.text2)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward")
                    .font(DSFont.secondaryStrong)
                    .foregroundStyle(DS.text3)
            }
        }
        .buttonStyle(DSButtonStyle(kind: .secondary, height: 74))
        .accessibilityLabel(Text(verbatim: "\(brand), \(subtitle)"))
        .accessibilityIdentifier(business ? "allegroBusiness" : "allegroPrivate")
    }

    private var businessHint: String {
        L("Zaloguj się i wybierz „Na firmę” w menu Allegro.")
    }

    private var hint: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock")
                .font(DSFont.secondaryStrong)
                .foregroundStyle(DS.green)
                .accessibilityHidden(true)
            if allegroBusiness == true {
                Text(businessHint)
                    .font(DSFont.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if target.carrier.usesLoginWithoutPhone {
                Text(target.carrier.loginHint)
                    .font(DSFont.secondary)
                    .lineLimit(2)
            } else {
                Text(PhoneNumber.formatted(target.profile.phone))
                    .font(DSFont.secondaryStrong.monospacedDigit())
                    .privacySensitive()
                    .accessibilityLabel(Text(L("Numer telefonu")))
                    .accessibilityValue(Text(PhoneNumber.formatted(target.profile.phone)).speechSpellsOutCharacters())
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
            Spacer(minLength: 4)
            Button { showsHelp = true } label: {
                Group {
                    if allegroBusiness == true {
                        Image(systemName: "questionmark.circle")
                    } else {
                        ViewThatFits(in: .horizontal) {
                            Label(L("Pierwsze logowanie?"), systemImage: "questionmark.circle")
                                .fixedSize()
                            Image(systemName: "questionmark.circle")
                        }
                    }
                }
                .font(DSFont.secondaryStrong)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(L("Pierwsze logowanie?")))
            .accessibilityHint(Text(hintText))
        }
        .padding(.horizontal, DS.margin)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var hintText: String {
        if allegroBusiness == true { return businessHint }
        if target.carrier.usesLoginWithoutPhone {
            return L("\(target.carrier.loginHint). To oryginalna strona \(target.carrier.displayName) — hasło nie trafia do aplikacji. Po zalogowaniu okno zamknie się samo.")
        }
        return L("\(target.carrier.loginHint). Numer: \(PhoneNumber.formatted(target.profile.phone)). To oryginalna strona przewoźnika — hasło nie trafia do aplikacji.")
    }

    @ViewBuilder
    private var browser: some View {
        if let errorText {
            ContentUnavailableView {
                Label(L("Logowanie nie powiodło się"), systemImage: "exclamationmark.triangle")
                    .accessibilityFocused($errorFocused)
                    .task(id: errorText) { errorFocused = true }
            } description: {
                Text(errorText)
                if target.carrier.usesLoginWithoutPhone {
                    Text(target.carrier.loginHint)
                    Text(registrationWithoutPhone)
                } else {
                    Text(retryTip)
                    Text(registrationTip)
                }
            } actions: {
                Button(L("Spróbuj ponownie")) {
                    restart()
                }
                .buttonStyle(DSButtonStyle(kind: .primary, expands: false))
                CarrierSetupLink(carrier: target.carrier)
            }
        } else if isFinishing {
            VStack(spacing: 12) {
                ProgressView()
                Text(L("Kończę logowanie…"))
                    .font(DSFont.body)
                    .foregroundStyle(DS.text2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(L("Kończę logowanie…")))
        } else if let pending, let request = pending.webRequest {
            LoginWebView(
                startURL: request.startURL,
                callbackPrefix: request.callbackPrefix,
                storeIdentifier: UUID(uuidString: pending.accountID) ?? UUID(),
                onCallback: { url in
                    finish(pending, callbackURL: url)
                },
                onLoading: { loading in
                    isLoadingPage = loading
                }
            )
            .id(attempt)
        } else if let pending, let request = pending.cookieRequest, let business = allegroBusiness {
            LoginWebView(
                startURL: business ? AllegroProvider.businessPage : request.startURL,
                sessionCookie: request,
                storeIdentifier: UUID(uuidString: pending.accountID) ?? UUID(),
                onSessionCookie: { cookie in
                    checkSession(pending, cookie: cookie, business: business)
                },
                onLoading: { loading in
                    guard self.pending === pending else { return }
                    if loading { sessionCheck?.cancel() }
                    isLoadingPage = loading
                }
            )
            .id(attempt)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func restart(allegroBusiness business: Bool? = nil) {
        sessionCheck?.cancel()
        lastSessionCheck = .distantPast
        pending = nil
        allegroBusiness = business
        errorText = nil
        isFinishing = false
        isLoadingPage = true
        guard target.carrier != .allegro || business != nil else { return }
        do {
            pending = try store.deps.engine.beginLogin(
                carrier: target.carrier,
                profileID: target.profile.id,
                login: target.profile.phone,
                existingAccountID: target.existingAccountID,
                confirmedNoticeVersion: confirmedNoticeVersion
            )
            attempt += 1
        } catch {
            pending = nil
            errorText = error.loginMessage
        }
    }

    /// Przy szybkich przekierowaniach sprawdzamy ostatnią stronę, najwyżej raz na 2 sekundy.
    private func checkSession(_ login: PendingLogin, cookie: String, business: Bool) {
        guard pending === login, !isFinishing else { return }
        sessionCheck?.cancel()
        sessionCheck = Task {
            do {
                let delay = 2 - Date().timeIntervalSince(lastSessionCheck)
                if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
                guard !Task.isCancelled, pending === login else { return }
                lastSessionCheck = Date()
                guard let name = try await store.deps.engine.completeCookieLogin(login, cookie: cookie, allegroBusiness: business),
                      !Task.isCancelled, pending === login else { return }
                isFinishing = true
                let account: CarrierAccount = try store.completeLogin(login, loginName: name)
                AppEnvironment.shared.askForNotificationsIfNeeded()
                let appStore = store
                Task {
                    _ = await appStore.refreshAccount(account.id)
                }
                dismiss()
            } catch {
                guard !Task.isCancelled, pending === login else { return }
                errorText = error.loginMessage
            }
        }
    }

    private func finish(_ login: PendingLogin, callbackURL: URL) {
        guard !isFinishing else { return }
        isFinishing = true
        Task {
            do {
                _ = try await store.deps.engine.completeWebLogin(login, callbackURL: callbackURL)
                let account: CarrierAccount = try store.completeLogin(login)
                AppEnvironment.shared.askForNotificationsIfNeeded()
                let appStore = store
                Task {
                    _ = await appStore.refreshAccount(account.id)
                }
                dismiss()
            } catch {
                isFinishing = false
                errorText = error.loginMessage
            }
        }
    }
}
