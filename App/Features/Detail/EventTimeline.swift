import SwiftUI
import ParcelKit
import ParcelAppCore

/// Historia przesyłki jako oś czasu; wiersze pojawiają się kaskadowo.
struct EventTimeline: View {
    @Environment(\.motionEnabled) private var motionEnabled
    let entries: [HistoryEntry]

    @State private var isVisible: Bool = false
    @State private var showsAll: Bool = false

    private static let collapsedCount: Int = 6

    private var shownEntries: [HistoryEntry] {
        if showsAll || entries.count <= Self.collapsedCount {
            return entries
        }
        return Array(entries.prefix(Self.collapsedCount))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DSSectionLabel(title: L("Historia"), count: entries.count)
                .padding(.bottom, 14)
            ForEach(Array(shownEntries.enumerated()), id: \.element.id) { index, entry in
                TimelineRow(entry: entry, isLast: index == shownEntries.count - 1)
                    .opacity(isVisible ? 1 : 0)
                    .offset(y: isVisible ? 0 : 10)
                    .animation(rowAnimation(index), value: isVisible)
            }
            if entries.count > Self.collapsedCount {
                Button {
                    withMotion(motionEnabled) {
                        showsAll.toggle()
                    }
                } label: {
                    Label(showsAll ? L("Pokaż mniej") : L("Pokaż wszystkie"), systemImage: showsAll ? "chevron.up" : "chevron.down")
                }
                .buttonStyle(DSButtonStyle(kind: .secondary, expands: false, height: 36))
                .padding(.top, 14)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            isVisible = true
        }
    }

    private func rowAnimation(_ index: Int) -> Animation? {
        guard motionEnabled else { return nil }
        return Animation.spring(duration: 0.45, bounce: 0.15).delay(0.06 + Double(index) * 0.05)
    }
}

struct TimelineRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let entry: HistoryEntry
    let isLast: Bool

    private var isProblem: Bool {
        entry.status?.isProblem ?? false
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            rail
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if typeSize >= .xxLarge { timestamp }
                Text(entry.title)
                    .font(entry.isLatest ? DSFont.bodyStrong : DSFont.body)
                    .foregroundStyle(isProblem ? DS.red : (entry.isLatest ? DS.text : DS.text2))
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = entry.detail {
                    Text(detail)
                        .font(DSFont.secondary)
                        .foregroundStyle(DS.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let place = entry.place {
                    Text(place)
                        .font(DSFont.secondary)
                        .foregroundStyle(DS.text3)
                }
            }
            .padding(.bottom, isLast ? 0 : 16)
            if typeSize < .xxLarge {
                Spacer(minLength: 8)
                timestamp
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var timestamp: some View {
        Text(when)
            .font(DSFont.meta)
            .monospacedDigit()
            .foregroundStyle(DS.text3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 2)
    }

    /// Szyna osi: linia łącząca zdarzenia i znacznik — pełny dla najnowszego, pusty dla starszych.
    private var rail: some View {
        ZStack(alignment: .top) {
            Rectangle()
                .fill(DS.lineStrong)
                .frame(width: 1)
                .frame(maxHeight: .infinity)
                .padding(.top, 13)
                .opacity(isLast ? 0 : 1)
            marker
                .padding(.top, 5)
        }
        .frame(width: 11)
    }

    @ViewBuilder
    private var marker: some View {
        if isProblem {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(DS.red)
        } else if entry.isLatest {
            Circle()
                .fill(DS.text)
                .frame(width: 9, height: 9)
        } else {
            Circle()
                .fill(DS.bg)
                .frame(width: 9, height: 9)
                .overlay {
                    Circle().strokeBorder(DS.text4, lineWidth: 1.2)
                }
        }
    }

    private var when: String {
        var parts: [String] = []
        if let day = entry.dayText {
            parts.append(day)
        }
        if let time = entry.timeText {
            parts.append(time)
        }
        return parts.joined(separator: " ")
    }
}
