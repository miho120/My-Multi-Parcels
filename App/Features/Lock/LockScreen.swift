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
    }
}

/// Znak aplikacji rysowany w kodzie: paczka na ciemnym kafelku, jak na ikonie.
struct AppMark: View {
    var size: CGFloat = 72

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(Color(uiColor: UIColor(rgb: 0x1C1C1E)))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: size * 0.46, weight: .medium))
                    .foregroundStyle(Color.white)
            }
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .strokeBorder(DS.lineStrong, lineWidth: DS.hairline)
            }
            .accessibilityHidden(true)
    }
}
