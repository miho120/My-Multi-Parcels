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
            ContentUnavailableView("Brak logowania", systemImage: "person.slash",
                                   description: Text("Paczki tego przewoźnika dodasz ręcznie po numerze przesyłki."))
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
        Form {
            Section {
                VStack(spacing: 14) {
                    CarrierBadge(carrier: target.carrier, height: 44)
                    Text(target.profile.displayName)
                        .font(.headline)
                    Text(PhoneNumber.formatted(target.profile.phone))
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            } footer: {
                Text("Logujesz się tak samo jak w aplikacji przewoźnika: kod przychodzi SMS-em na ten numer. Kod i tokeny zostają wyłącznie w pęku kluczy tego telefonu.")
            }
            if codeWasSent {
                codeSection
            } else {
                sendSection
            }
            if let errorText {
                Section {
                    Label(errorText, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.red)
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Anuluj") {
                    dismiss()
                }
            }
        }
        .successHaptics(trigger: didSucceed)
    }

    private var sendSection: some View {
        Section {
            Button {
                Task {
                    await sendCode()
                }
            } label: {
                HStack {
                    Spacer()
                    if isWorking {
                        ProgressView()
                    } else {
                        Label("Wyślij kod SMS", systemImage: "message.fill")
                            .font(.headline)
                    }
                    Spacer()
                }
            }
            .disabled(isWorking)
        }
    }

    private var codeSection: some View {
        Section {
            TextField("Kod z SMS-a", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .font(.title2.weight(.semibold).monospacedDigit())
                .multilineTextAlignment(.center)
                .focused($codeFocused)
            Button {
                Task {
                    await confirm()
                }
            } label: {
                HStack {
                    Spacer()
                    if isWorking {
                        ProgressView()
                    } else {
                        Label("Zaloguj", systemImage: "checkmark.circle.fill")
                            .font(.headline)
                    }
                    Spacer()
                }
            }
            .disabled(isWorking || code.trimmingCharacters(in: .whitespaces).count < 4)
            TimelineView(.periodic(from: Date(), by: 1)) { context in
                resendButton(now: context.date)
            }
        } header: {
            Text("Kod weryfikacyjny")
        }
    }

    private func resendButton(now: Date) -> some View {
        let remaining: Int = Int(resendAllowedAt.timeIntervalSince(now).rounded(.up))
        return Button {
            Task {
                await sendCode()
            }
        } label: {
            Text(remaining > 0 ? "Wyślij ponownie za \(remaining) s" : "Wyślij kod ponownie")
                .font(.subheadline)
                .monospacedDigit()
        }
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
            let account: CarrierAccount = store.completeLogin(pending)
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
            Divider()
            browser
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Anuluj") {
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
                        Label("Od nowa", systemImage: "arrow.clockwise")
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
        HStack(spacing: 10) {
            Image(systemName: "lock.shield.fill")
                .foregroundStyle(Color.green)
            Text(hintText)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.screenPadding)
        .padding(.vertical, 10)
    }

    private var hintText: String {
        if target.carrier.isMarketplace {
            return "\(target.carrier.loginHint). To oryginalna strona \(target.carrier.displayName) — hasło nie trafia do aplikacji. Po zalogowaniu okno zamknie się samo."
        }
        return "\(target.carrier.loginHint). Numer: \(PhoneNumber.formatted(target.profile.phone)). To oryginalna strona przewoźnika — hasło nie trafia do aplikacji."
    }

    @ViewBuilder
    private var browser: some View {
        if let errorText {
            ContentUnavailableView {
                Label("Logowanie nie powiodło się", systemImage: "exclamationmark.triangle")
            } description: {
                Text(errorText)
            } actions: {
                Button("Spróbuj ponownie") {
                    restart()
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.brandFill)
            }
        } else if isFinishing {
            VStack(spacing: 12) {
                ProgressView()
                Text("Kończę logowanie…")
                    .foregroundStyle(.secondary)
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
                let account: CarrierAccount = store.completeLogin(login, loginName: name)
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
                let account: CarrierAccount = store.completeLogin(login)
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
