import SwiftUI
import ParcelKit
import ParcelAppCore

/// Ekran blokady i zasłona prywatności. Zablokowana aplikacja pokazuje przycisk odblokowania;
/// sama zasłona (przełącznik aplikacji) — tylko znak aplikacji.
struct LockScreen: View {
    @Environment(AppSession.self) private var session

    var body: some View {
        ZStack {
            DS.bg.ignoresSafeArea()
            VStack(spacing: 18) {
                Spacer()
                AppMark(size: 84)
                Text("Multi Parcels")
                    .font(DSFont.title)
                    .foregroundStyle(DS.text)
                if session.lock.isLocked {
                    Text(L("Aplikacja jest zablokowana"))
                        .font(DSFont.body)
                        .foregroundStyle(DS.text2)
                }
                Spacer()
                if session.lock.isLocked {
                    unlockControls
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 36)
        }
    }

    private var unlockControls: some View {
        VStack(spacing: 12) {
            if let message = session.lockMessage {
                Text(message)
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                Task {
                    await session.unlock()
                }
            } label: {
                Label(session.biometry.unlockTitle, systemImage: session.biometry.symbol)
            }
            .buttonStyle(DSButtonStyle(kind: .primary, height: 50))
            .disabled(session.isAuthenticating)
        }
        // Na iPadzie przycisk nie rozciąga się na cały ekran.
        .frame(maxWidth: DSLayout.buttonWidth)
    }
}

/// Znak aplikacji: ten sam rysunek co na ikonie (pinezka z paczką i kropką przypomnienia).
/// Obraz powstaje razem z ikoną: `tools/make_app_icon.py`.
struct AppMark: View {
    var size: CGFloat = 72

    var body: some View {
        Image("AppMark")
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .strokeBorder(DS.lineStrong, lineWidth: DS.hairline)
            }
            .accessibilityHidden(true)
    }
}
