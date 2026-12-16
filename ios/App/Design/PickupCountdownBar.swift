import SwiftUI
import ParcelAppCore

/// Cienki pasek czasu na odbiór: wypełnienie to czas, który jeszcze został, więc pasek skraca się aż do terminu.
/// Kolor przechodzi płynnie od zielonego przez bursztynowy (została doba) do czerwonego (termin).
/// Po terminie przewoźnika zostaje czerwony tor. Szacunkowy pasek po prostu znika.
struct PickupCountdownBar: View {
    @Environment(\.motionEnabled) private var motionEnabled
    let countdown: PickupCountdown
    var height: CGFloat = 3

    var body: some View {
        // Pasek przesuwa się sam, także gdy lista długo stoi otwarta bez odświeżania.
        TimelineView(.periodic(from: Date(), by: 60)) { context in
            let expired = countdown.phase(at: context.date) == .expired
            if !expired || !countdown.isEstimated {
                bar(fraction: countdown.fraction(at: context.date), heat: countdown.heat(at: context.date),
                    isExpired: expired)
            }
        }
        .frame(height: height)
        // Termin stoi obok słowami („Odbierz dziś do 12:57”) — pasek niczego do niego nie dodaje dla VoiceOver.
        .accessibilityHidden(true)
    }

    private func bar(fraction: Double, heat: Double, isExpired: Bool) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(isExpired ? DS.red.opacity(0.35) : DS.fillStrong)
                if !isExpired {
                    Capsule()
                        .fill(fillColor(heat: heat))
                        .frame(width: fillWidth(total: proxy.size.width, fraction: fraction))
                }
            }
            .animation(motionEnabled ? Animation.snappy(duration: 0.4) : nil, value: fraction)
        }
    }

    /// Skala w dwóch odcinkach, żeby środek był czystym bursztynem, a nie burą mieszanką zieleni z czerwienią.
    private func fillColor(heat: Double) -> Color {
        if heat < 0.5 {
            return DS.green.mix(with: DS.amber, by: heat * 2)
        }
        return DS.amber.mix(with: DS.red, by: (heat - 0.5) * 2)
    }

    /// Końcówka nie znika przed terminem: zostaje przynajmniej kropka.
    private func fillWidth(total: CGFloat, fraction: Double) -> CGFloat {
        let width: CGFloat = total * CGFloat(fraction)
        return min(total, max(height, width))
    }
}
