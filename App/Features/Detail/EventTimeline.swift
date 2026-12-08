import SwiftUI
import ParcelKit
import ParcelAppCore

/// Historia przesyłki jako oś czasu; wiersze pojawiają się kaskadowo.
struct EventTimelineCard: View {
    @Environment(\.motionEnabled) private var motionEnabled
    let entries: [TimelineEntry]
    let tint: Color

    @State private var isVisible: Bool = false
    @State private var showsAll: Bool = false

    private static let collapsedCount: Int = 6

    private var shownEntries: [TimelineEntry] {
        if showsAll || entries.count <= Self.collapsedCount {
            return entries
        }
        return Array(entries.prefix(Self.collapsedCount))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Historia")
                .font(.headline)
                .padding(.bottom, 14)
            ForEach(Array(shownEntries.enumerated()), id: \.element.id) { index, entry in
                TimelineRow(entry: entry, isLast: index == shownEntries.count - 1, tint: tint)
                    .opacity(isVisible ? 1 : 0)
                    .offset(y: isVisible ? 0 : 14)
                    .animation(rowAnimation(index), value: isVisible)
            }
            if entries.count > Self.collapsedCount {
                Button {
                    withMotion(motionEnabled) {
                        showsAll.toggle()
                    }
                } label: {
                    Label(showsAll ? "Pokaż mniej" : "Pokaż wszystkie (\(entries.count))",
                          systemImage: showsAll ? "chevron.up" : "chevron.down")
                        .font(.subheadline.weight(.semibold))
                }
                .padding(.top, 4)
            }
        }
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
        .onAppear {
            isVisible = true
        }
    }

    private func rowAnimation(_ index: Int) -> Animation? {
        guard motionEnabled else { return nil }
        return Animation.spring(duration: 0.5, bounce: 0.2).delay(0.08 + Double(index) * 0.06)
    }
}

struct TimelineRow: View {
    let entry: TimelineEntry
    let isLast: Bool
    let tint: Color

    private var dotColor: Color {
        if let status = entry.status, status.isProblem {
            return status.color
        }
        return entry.isLatest ? tint : Color.secondary.opacity(0.5)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            rail
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title)
                    .font(entry.isLatest ? Font.subheadline.weight(.bold) : Font.subheadline.weight(.medium))
                    .foregroundStyle(entry.isLatest ? Color.primary : Color.primary.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = entry.detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(meta)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.bottom, isLast ? 0 : 16)
            Spacer(minLength: 0)
        }
    }

    private var rail: some View {
        ZStack(alignment: .top) {
            Rectangle()
                .fill(Color.secondary.opacity(0.25))
                .frame(width: 2)
                .frame(maxHeight: .infinity)
                .padding(.top, 14)
                .opacity(isLast ? 0 : 1)
            Circle()
                .fill(dotColor)
                .frame(width: entry.isLatest ? 14 : 10, height: entry.isLatest ? 14 : 10)
                .overlay {
                    Circle().strokeBorder(Theme.cardBackground, lineWidth: 2)
                }
                .padding(.top, entry.isLatest ? 2 : 4)
        }
        .frame(width: 16)
    }

    private var meta: String {
        var parts: [String] = []
        if let day = entry.dayText {
            parts.append(day)
        }
        if let time = entry.timeText {
            parts.append(time)
        }
        if let place = entry.place {
            parts.append(place)
        }
        return parts.joined(separator: " · ")
    }
}
