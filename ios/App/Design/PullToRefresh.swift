import SwiftUI
import ParcelKit
import ParcelAppCore

// Własne „pociągnij, aby odświeżyć” dla listy paczek.
//
// Systemowy wskaźnik (`refreshable`) rysuje pasek nawigacji — przy tytule w trybie `inlineLarge`
// i polu wyszukiwania wypada on dokładnie na tym polu. Tutaj wskaźnik należy do ekranu:
// podczas ciągnięcia widać pierścień w odstępie między filtrami a pierwszym wierszem,
// a w czasie odświeżania — wiersz z kółkiem postępu na górze listy.

/// Wymiary gestu.
enum PullRefreshMetrics {
    /// Odciągnięcie treści (w punktach), przy którym zaczyna się odświeżanie.
    static let threshold: CGFloat = 84
    /// Dalej położenie nie jest już śledzone — wskaźnik i tak jest pełny.
    static let trackedLimit: CGFloat = 120
    /// Wiersz postępu nie znika szybciej, żeby krótkie odświeżenie nie mignęło.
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

    /// Pierścień widać tylko podczas ciągnięcia palcem i przed rozpoczęciem odświeżania.
    var showsProgress: Bool {
        !isRefreshing && (isDragging || !phaseReported)
    }

    func scrolled(pull newPull: CGFloat, animated: Bool, action: @escaping () async -> Void) {
        pull = newPull
        if newPull < 2 {
            armed = true
        }
        guard armed, newPull >= PullRefreshMetrics.threshold, isDragging || !phaseReported else { return }
        armed = false
        start(animated: animated, action: action)
    }

    func phaseChanged(to phase: ScrollPhase) {
        phaseReported = true
        let dragging: Bool = phase == .interacting
        if dragging != isDragging {
            isDragging = dragging
        }
    }

    /// Zaczyna odświeżanie (także spoza gestu, np. z czynności dostępności).
    func start(animated: Bool, action: @escaping () async -> Void) {
        guard !isRefreshing else { return }
        startCount += 1
        withMotion(animated) {
            isRefreshing = true
        }
        Task {
            let clock = ContinuousClock()
            let started = clock.now
            await action()
            let remaining: Duration = PullRefreshMetrics.minimumVisible - (clock.now - started)
            if remaining > .zero {
                try? await Task.sleep(for: remaining)
            }
            withMotion(animated) {
                self.isRefreshing = false
            }
        }
    }
}

private struct PullToRefresh: ViewModifier {
    @Environment(\.motionEnabled) private var motionEnabled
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
                model.scrolled(pull: distance, animated: motionEnabled, action: action)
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
    /// Odświeżanie po odciągnięciu listy w dół; wskaźniki: `pullRefreshProgress` i `PullRefreshRow`.
    func pullToRefresh(_ model: PullRefreshModel, action: @escaping () async -> Void) -> some View {
        modifier(PullToRefresh(model: model, action: action))
    }

    /// Dowiesza pierścień postępu tuż pod tym widokiem (nagłówkiem przypiętym nad listą).
    func pullRefreshProgress(_ model: PullRefreshModel) -> some View {
        overlay(alignment: .bottom) {
            PullRefreshRing(model: model)
                .alignmentGuide(VerticalAlignment.bottom) { dimensions in
                    dimensions[VerticalAlignment.top]
                }
                .allowsHitTesting(false)
        }
    }
}

/// Pierścień wypełniający się w miarę ciągnięcia; trzyma się środka odstępu nad pierwszym wierszem.
private struct PullRefreshRing: View {
    private static let size: CGFloat = 20
    let model: PullRefreshModel

    var body: some View {
        let pull: CGFloat = model.pull
        let progress: CGFloat = min(1, pull / PullRefreshMetrics.threshold)
        let fade: CGFloat = min(1, max(0, (pull - Self.size - 6) / 22))
        ZStack {
            Circle()
                .stroke(DS.line, lineWidth: 2)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(DS.text3, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: Self.size, height: Self.size)
        .opacity(model.showsProgress ? Double(fade) : 0)
        .offset(y: max(4, (pull - Self.size) / 2))
        .accessibilityHidden(true)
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

/// Sprawdzanie kont i paczek dodanych ręcznie, także bez gestu odświeżania.
struct PullRefreshRow: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Dwa numery u tego samego przewoźnika mają osobne wskaźniki w zakładce Konta.
    /// Na liście paczek nie ujawniamy numerów ani aliasów.
    private var carriers: String {
        guard let progress = store.refreshProgress else { return "" }
        let names = store.accounts.filter { progress.activeAccountIDs.contains($0.id) }.map { $0.carrier.displayName }
        return Set(names).sorted().joined(separator: ", ")
    }

    var body: some View {
        let names = carriers
        let progress = store.refreshProgress
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 10))
        layout {
            HStack(spacing: 10) {
                ParcelRefreshIndicator()
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Sprawdzam paczki…"))
                        .font(DSFont.secondaryStrong)
                        .foregroundStyle(DS.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(Text(L("Sprawdzam paczki")))
                    if !names.isEmpty {
                        Text(verbatim: names)
                            .font(DSFont.meta)
                            .foregroundStyle(DS.text2)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let progress, progress.totalCount > 1 {
                Text(verbatim: "\(progress.completedCount) / \(progress.totalCount)")
                    .font(DSFont.secondaryStrong.monospacedDigit())
                    .foregroundStyle(DS.accent)
                    .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
                    .accessibilityLabel(Text((Double(progress.completedCount) / Double(progress.totalCount)).formatted(.percent)))
            }
        }
        .padding(.horizontal, DS.margin)
        .padding(.vertical, 6)
        .background(DS.bg)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("parcelSyncProgress")
    }
}
