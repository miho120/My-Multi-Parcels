import SwiftUI
import ParcelAppCore

/// Cienki pasek czasu na odbiór: wypełnienie to czas, który jeszcze został, więc pasek skraca się aż do terminu.
/// Bursztynowy jak znak „do odbioru”, w ostatniej dobie czerwony — razem z terminem obok.
/// Po terminie zostaje sam czerwony tor.
struct PickupCountdownBar: View {
    @Environment(\.motionEnabled) private var motionEnabled
    let countdown: PickupCountdown
    var height: CGFloat = 3

    var body: some View {
        // Pasek przesuwa się sam, także gdy lista długo stoi otwarta bez odświeżania.
        TimelineView(.periodic(from: Date(), by: 60)) { context in
            bar(fraction: countdown.fraction(at: context.date), phase: countdown.phase(at: context.date))
        }
        .frame(height: height)
        // Termin stoi obok słowami („Odbierz dziś do 12:57”) — pasek niczego do niego nie dodaje dla VoiceOver.
        .accessibilityHidden(true)
    }

    private func bar(fraction: Double, phase: PickupCountdown.Phase) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(trackColor(phase))
                if phase != .expired {
                    Capsule()
                        .fill(fillColor(phase))
                        .frame(width: fillWidth(total: proxy.size.width, fraction: fraction))
                }
            }
            .animation(motionEnabled ? Animation.snappy(duration: 0.4) : nil, value: fraction)
        }
    }

    private func trackColor(_ phase: PickupCountdown.Phase) -> Color {
        phase == .expired ? DS.red.opacity(0.35) : DS.fillStrong
    }

    private func fillColor(_ phase: PickupCountdown.Phase) -> Color {
        phase == .ending ? DS.red : DS.amber
    }

    /// Końcówka nie znika przed terminem: zostaje przynajmniej kropka.
    private func fillWidth(total: CGFloat, fraction: Double) -> CGFloat {
        let width: CGFloat = total * CGFloat(fraction)
        return min(total, max(height, width))
    }
}
