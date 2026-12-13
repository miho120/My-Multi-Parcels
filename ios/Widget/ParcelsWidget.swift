import WidgetKit
import SwiftUI
import ParcelKit
import ParcelAppCore

/// Wpis osi czasu widżetu: treść policzona dla konkretnej chwili.
struct ParcelsEntry: TimelineEntry {
    let date: Date
    let content: WidgetContent
}

/// Czyta dane zostawione przez aplikację i układa z nich oś czasu na najbliższą dobę.
struct ParcelsProvider: TimelineProvider {
    func placeholder(in context: Context) -> ParcelsEntry {
        let now = Date()
        _ = WidgetStorage.loadApplyingLanguage()
        return ParcelsEntry(date: now, content: WidgetContent.sample(now: now))
    }

    func getSnapshot(in context: Context, completion: @escaping (ParcelsEntry) -> Void) {
        let now = Date()
        var content: WidgetContent = WidgetContent.make(data: WidgetStorage.loadApplyingLanguage(), now: now)
        // Galeria widżetów: zamiast pustego kafelka pokazujemy przykład.
        if context.isPreview, content.rows.isEmpty {
            content = WidgetContent.sample(now: now)
        }
        completion(ParcelsEntry(date: now, content: content))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ParcelsEntry>) -> Void) {
        let now = Date()
        let contents: [WidgetContent] = WidgetContent.timeline(data: WidgetStorage.loadApplyingLanguage(), from: now)
        let entries: [ParcelsEntry] = contents.map { ParcelsEntry(date: $0.date, content: $0) }
        completion(Timeline(entries: entries, policy: .after(WidgetContent.reloadDate(from: now))))
    }
}

/// Wybiera układ dla rodziny widżetu.
struct ParcelsWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ParcelsEntry

    var body: some View {
        layout
            .widgetURL(destination)
            .containerBackground(for: .widget) {
                WidgetBackdrop()
            }
    }

    @ViewBuilder
    private var layout: some View {
        switch family {
        case .systemSmall:
            ParcelWidgetView(content: entry.content, size: .small)
        case .systemLarge:
            ParcelWidgetView(content: entry.content, size: .large)
        case .accessoryRectangular:
            LockRectangularWidget(content: entry.content)
        case .accessoryCircular:
            LockCircularWidget(content: entry.content)
        case .accessoryInline:
            LockInlineWidget(content: entry.content)
        default:
            ParcelWidgetView(content: entry.content, size: .medium)
        }
    }

    /// Stuknięcie w mały widżet otwiera pokazaną paczkę; w pozostałych — listę (wiersze mają własne odnośniki).
    private var destination: URL {
        if family == .systemSmall, let row = entry.content.first {
            return WidgetLink.parcel(row.id)
        }
        return WidgetLink.list
    }
}

struct ParcelsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetStorage.kind, provider: ParcelsProvider()) { entry in
            ParcelsWidgetEntryView(entry: entry)
        }
        .configurationDisplayName(L("Paczki"))
        .description(L("Paczki do odbioru i w drodze — ze wszystkich numerów naraz."))
        .supportedFamilies([
            .systemSmall, .systemMedium, .systemLarge,
            .accessoryRectangular, .accessoryCircular, .accessoryInline,
        ])
    }
}

@main
struct MyMultiParcelsWidgetBundle: WidgetBundle {
    init() {
        // Nazwa i opis w galerii widżetów też mają być w języku wybranym w aplikacji.
        _ = WidgetStorage.loadApplyingLanguage()
    }

    var body: some Widget {
        ParcelsWidget()
    }
}
