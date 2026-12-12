import SwiftUI
import ParcelKit
import ParcelAppCore

/// Arkusz logowania do przewoźnika: formularz SMS albo strona logowania w przeglądarce.
struct LoginFlowSheet: View {
    let target: LoginTarget

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(target.carrier.displayName)
                .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled()
    }

    @ViewBuilder
    private var content: some View {
        switch target.carrier.loginMethod {
        case .sms:
            SMSLoginView(target: target)
        case .web:
            WebLoginView(target: target)
        case .none:
            ContentUnavailableView(L("Brak logowania"), systemImage: "person.slash",
                                   description: Text(L("Paczki tego przewoźnika dodasz ręcznie po numerze przesyłki.")))
        }
    }
}

/// Logowanie numerem telefonu i kodem SMS (DPD, DHL, ORLEN Paczka).
struct SMSLoginView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.motionEnabled) private var motionEnabled

    let target: LoginTarget

    @State private var pending: PendingLogin?
    @State private var code: String = ""
    @State private var isWorking: Bool = false
    @State private var errorText: String?
    @State private var resendAllowedAt: Date = Date.distantPast
    @State private var didSucceed: Bool = false
    @FocusState private var codeFocused: Bool

    private var codeWasSent: Bool { pending != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if codeWasSent {
                    codeBlock
                } else {
                    sendBlock
                }
                if let errorText {
                    Label(errorText, systemImage: "exclamationmark.triangle")
                        .font(DSFont.body)
                        .foregroundStyle(DS.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(L("Logujesz się tak samo jak w aplikacji przewoźnika: kod przychodzi SMS-em na ten numer. Kod i tokeny zostają wyłącznie w pęku kluczy tego telefonu."))
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, DS.margin)
            .padding(.top, 16)
            .padding(.bottom, 28)
        }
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
        HStack(spacing: 14) {
            CarrierIcon(carrier: target.carrier, size: 46)
            VStack(alignment: .leading, spacing: 4) {
                ProfileTagLabel(name: target.profile.displayName, color: target.profile.color)
                Text(PhoneNumber.formatted(target.profile.phone))
                    .font(.system(size: 22, weight: .semibold, design: .monospaced))
                    .foregroundStyle(DS.text)
            }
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
        .disabled(isWorking)
    }

    private var codeBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            DSSectionLabel(title: L("Kod weryfikacyjny"))
            TextField(L("Kod z SMS-a"), text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .font(.system(size: 26, weight: .semibold, design: .monospaced))
                .multilineTextAlignment(.center)
                .focused($codeFocused)
                .frame(height: 58)
                .dsCard(radius: DS.controlRadius)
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
                existingAccountID: target.existingAccountID
            )
            try await engine.requestCode(login)
            withMotion(motionEnabled) {
                pending = login
            }
            // Grzeczność wobec przewoźnika (i limitów SMS): kolejny kod najwcześniej za minutę.
            resendAllowedAt = Date().addingTimeInterval(60)
            codeFocused = true
        } catch {
            errorText = error.userMessage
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
            errorText = error.userMessage
        }
    }
}

/// Logowanie na stronie przewoźnika we wbudowanej przeglądarce (InPost, GLS, Pocztex) albo serwisu zakupowego (Allegro).
struct WebLoginView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let target: LoginTarget

    @State private var pending: PendingLogin?
    @State private var attempt: Int = 0
    @State private var isLoadingPage: Bool = true
    @State private var isFinishing: Bool = false
    @State private var errorText: String?
    /// Sprawdzanie ciasteczka sesji w toku (logowanie sesją strony).
    @State private var isCheckingSession: Bool = false
    @State private var lastSessionCheck: Date = Date.distantPast

    var body: some View {
        VStack(spacing: 0) {
            hint
            Hairline()
            browser
        }
        .dsScreenBackground()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L("Anuluj")) {
                    dismiss()
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if isLoadingPage || isFinishing {
                    ProgressView()
                } else {
                    Button {
                        restart()
                    } label: {
                        Label(L("Od nowa"), systemImage: "arrow.clockwise")
                    }
                }
            }
        }
        .onAppear {
            if pending == nil {
                restart()
            }
        }
    }

    private var hint: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock")
                .font(DSFont.secondaryStrong)
                .foregroundStyle(DS.green)
                .padding(.top, 1)
            Text(hintText)
                .font(DSFont.secondary)
                .foregroundStyle(DS.text2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, DS.margin)
        .padding(.vertical, 10)
    }

    private var hintText: String {
        if target.carrier.isMarketplace {
            return L("\(target.carrier.loginHint). To oryginalna strona \(target.carrier.displayName) — hasło nie trafia do aplikacji. Po zalogowaniu okno zamknie się samo.")
        }
        return L("\(target.carrier.loginHint). Numer: \(PhoneNumber.formatted(target.profile.phone)). To oryginalna strona przewoźnika — hasło nie trafia do aplikacji.")
    }

    @ViewBuilder
    private var browser: some View {
        if let errorText {
            ContentUnavailableView {
                Label(L("Logowanie nie powiodło się"), systemImage: "exclamationmark.triangle")
            } description: {
                Text(errorText)
            } actions: {
                Button(L("Spróbuj ponownie")) {
                    restart()
                }
                .buttonStyle(DSButtonStyle(kind: .primary, expands: false))
            }
        } else if isFinishing {
            VStack(spacing: 12) {
                ProgressView()
                Text(L("Kończę logowanie…"))
                    .font(DSFont.body)
                    .foregroundStyle(DS.text2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        } else if let pending, let request = pending.cookieRequest {
            LoginWebView(
                startURL: request.startURL,
                sessionCookie: request,
                storeIdentifier: UUID(uuidString: pending.accountID) ?? UUID(),
                onSessionCookie: { cookie in
                    checkSession(pending, cookie: cookie)
                },
                onLoading: { loading in
                    isLoadingPage = loading
                }
            )
            .id(attempt)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func restart() {
        errorText = nil
        isFinishing = false
        isLoadingPage = true
        do {
            pending = try store.deps.engine.beginLogin(
                carrier: target.carrier,
                profileID: target.profile.id,
                login: target.profile.phone,
                existingAccountID: target.existingAccountID
            )
            attempt += 1
        } catch {
            pending = nil
            errorText = error.userMessage
        }
    }

    /// Po każdej załadowanej stronie: czy sesja jest już zalogowana. Najwyżej jedno sprawdzenie naraz i co 2 sekundy.
    private func checkSession(_ login: PendingLogin, cookie: String) {
        let now = Date()
        guard !isFinishing, !isCheckingSession, now.timeIntervalSince(lastSessionCheck) >= 2 else { return }
        isCheckingSession = true
        lastSessionCheck = now
        Task {
            defer { isCheckingSession = false }
            do {
                guard let name = try await store.deps.engine.completeCookieLogin(login, cookie: cookie) else { return }
                isFinishing = true
                let account: CarrierAccount = try store.completeLogin(login, loginName: name)
                AppEnvironment.shared.askForNotificationsIfNeeded()
                let appStore = store
                Task {
                    _ = await appStore.refreshAccount(account.id)
                }
                dismiss()
            } catch {
                errorText = error.userMessage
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
                errorText = error.userMessage
            }
        }
    }
}
