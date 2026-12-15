import SwiftUI
import ParcelKit
import ParcelAppCore

// Własne „pociągnij, aby odświeżyć” dla listy paczek.
//
// Systemowy wskaźnik (`refreshable`) rysuje pasek nawigacji — przy tytule w trybie `inlineLarge`
// i polu wyszukiwania wypada on dokładnie na tym polu. Tutaj wskaźnik należy do ekranu:
// jedna nieruchoma linia pokazuje gest i wynik synchronizacji pod filtrami.

/// Wymiary gestu.
enum PullRefreshMetrics {
    /// Odciągnięcie treści (w punktach), przy którym zaczyna się odświeżanie.
    static let threshold: CGFloat = 84
    /// Dalej położenie nie jest już śledzone — wskaźnik i tak jest pełny.
    static let trackedLimit: CGFloat = 120
    /// Linia nie znika szybciej, żeby krótkie odświeżenie nie mignęło.
    static let minimumVisible: Duration = .milliseconds(700)
}

/// Stan gestu i odświeżania. Położenie zmienia się co klatkę, więc czyta je tylko sam wskaźnik.
@MainActor
@Observable
final class PullRefreshModel {
    /// O ile treść jest odciągnięta poniżej położenia spoczynkowego.
    private(set) var pull: CGFloat = 0
    /// Palec przewija listę (a nie: lista sama dobija po rzucie).
    private(set) var isDragging: Bool = false
    private(set) var isRefreshing: Bool = false
    /// Rośnie przy każdym rozpoczęciu odświeżania — wyzwala haptykę.
    private(set) var startCount: Int = 0

    /// Czy system w ogóle zgłasza fazy przewijania; bez nich próg działa także bez palca.
    @ObservationIgnored private var phaseReported: Bool = false
    /// Jedno pociągnięcie zaczyna jedno odświeżenie; kolejne dopiero po powrocie na górę.
    @ObservationIgnored private var armed: Bool = true

    /// Pomijamy odbicie po zakończeniu przewijania.
    var showsProgress: Bool {
        !isRefreshing && (isDragging || !phaseReported)
    }

    func scrolled(pull newPull: CGFloat, action: @escaping () async -> Void) {
        pull = newPull
        if newPull < 2 {
            armed = true
        }
        guard armed, newPull >= PullRefreshMetrics.threshold, isDragging || !phaseReported else { return }
        armed = false
        start(action: action)
    }

    func phaseChanged(to phase: ScrollPhase) {
        phaseReported = true
        let dragging: Bool = phase == .interacting
        if dragging != isDragging {
            isDragging = dragging
        }
    }

    /// Zaczyna odświeżanie (także spoza gestu, np. z czynności dostępności).
    func start(action: @escaping () async -> Void) {
        guard !isRefreshing else { return }
        startCount += 1
        isRefreshing = true
        Task {
            let clock = ContinuousClock()
            let started = clock.now
            await action()
            let remaining: Duration = PullRefreshMetrics.minimumVisible - (clock.now - started)
            if remaining > .zero {
                try? await Task.sleep(for: remaining)
            }
            self.isRefreshing = false
        }
    }
}

private struct PullToRefresh: ViewModifier {
    @Environment(\.hapticsEnabled) private var hapticsEnabled
    let model: PullRefreshModel
    let action: () async -> Void

    func body(content: Content) -> some View {
        content
            .scrollBounceBehavior(.always)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                // W spoczynku przesunięcie treści równa się ujemnej wysokości górnych wstawek.
                let distance: CGFloat = -(geometry.contentOffset.y + geometry.contentInsets.top)
                return min(max(0, distance.rounded()), PullRefreshMetrics.trackedLimit)
            } action: { _, distance in
                model.scrolled(pull: distance, action: action)
            }
            .onScrollPhaseChange { _, phase in
                model.phaseChanged(to: phase)
            }
            .sensoryFeedback(trigger: model.startCount) { _, _ in
                hapticsEnabled ? SensoryFeedback.impact(weight: .medium) : nil
            }
    }
}

extension View {
    /// Odświeżanie po odciągnięciu listy w dół.
    func pullToRefresh(_ model: PullRefreshModel, action: @escaping () async -> Void) -> some View {
        modifier(PullToRefresh(model: model, action: action))
    }
}

/// Tekst obok znaku pozostaje czytelny również przy ograniczonym ruchu.
struct ParcelRefreshIndicator: View {
    @Environment(\.motionEnabled) private var motionEnabled

    var body: some View {
        Group {
            if motionEnabled {
                ProgressView()
                    .controlSize(.small)
                    .tint(DS.accent)
            } else {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(DSFont.secondaryStrong)
                    .foregroundStyle(DS.accent)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Linia zawsze zajmuje to samo miejsce. Zmienia wypełnienie tylko w odpowiedzi na gest lub zakończenie zadania.
struct ParcelRefreshLine: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorSchemeContrast) private var contrast
    let model: PullRefreshModel
    let isRefreshing: Bool

    /// VoiceOver nadal podaje postęp i nazwy przewoźników bez numerów ani aliasów.
    private var progressDescription: String {
        guard let progress = store.refreshProgress else { return "" }
        let names = store.accounts.filter { progress.activeAccountIDs.contains($0.id) }.map { $0.carrier.displayName }
        var values = Set(names).sorted()
        if progress.totalCount > 1 {
            let fraction = Double(progress.completedCount) / Double(progress.totalCount)
            values.insert(fraction.formatted(.percent), at: 0)
        }
        return values.joined(separator: ", ")
    }

    var body: some View {
        // Nie rysuj animacji w pętli. Dla jednego zadania lub przed pierwszym wynikiem
        // zostaje spokojna kreska bez sugerowania fikcyjnego postępu.
        let progress = store.refreshProgress
        let total = progress?.totalCount ?? 0
        let completed = progress?.completedCount ?? 0
        let measured = isRefreshing && total > 1
        let pull = !isRefreshing && model.showsProgress ? max(0, model.pull - 10) : 0
        let drag = min(1, pull / (PullRefreshMetrics.threshold - 10))
        let fraction = measured ? min(1, CGFloat(completed) / CGFloat(total)) : drag
        let strong = contrast == .increased
        Rectangle()
            .fill(DS.accent.opacity(isRefreshing ? (strong ? 0.6 : 0.22) : 0))
            .overlay {
                if fraction > 0 {
                    Rectangle()
                        .fill(DS.accent.opacity(strong ? 1 : 0.46))
                        .scaleEffect(x: fraction, y: 1, anchor: .leading)
                }
            }
            .frame(height: strong ? 2 : 1)
            .frame(height: 4)
            .padding(.horizontal, DS.margin)
            .transaction { $0.animation = nil }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(L("Sprawdzam paczki")))
            .accessibilityValue(Text(verbatim: progressDescription))
            .accessibilityIdentifier("parcelSyncProgress")
            .accessibilityHidden(!isRefreshing)
    }
}
