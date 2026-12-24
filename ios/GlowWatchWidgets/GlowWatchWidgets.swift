import WidgetKit
import SwiftUI

/// Komplikasjon på urskiven: ett trykk åpner Glow Studio på klokka (rom, scener og lysstyrke).
@main
struct GlowWatchWidgets: WidgetBundle {
    var body: some Widget { GlowComplication() }
}

struct ComplicationEntry: TimelineEntry { let date: Date }

struct ComplicationProvider: TimelineProvider {
    func placeholder(in context: Context) -> ComplicationEntry { ComplicationEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (ComplicationEntry) -> Void) { completion(ComplicationEntry(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ComplicationEntry>) -> Void) {
        completion(Timeline(entries: [ComplicationEntry(date: .now)], policy: .never))
    }
}

struct GlowComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GlowWatchComplication", provider: ComplicationProvider()) { _ in ComplicationView() }
            .configurationDisplayName("Glow Studio")
            .description(String(localized: "Open your lights from the watch face."))
            .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

struct ComplicationView: View {
    @Environment(\.widgetFamily) var family
    var body: some View {
        switch family {
        case .accessoryRectangular:
            HStack {
                Image(systemName: "lightbulb.fill")
                VStack(alignment: .leading) {
                    Text("Glow Studio").font(.headline)
                    Text(String(localized: "Rooms and scenes")).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .containerBackground(for: .widget) { Color.clear }
        case .accessoryInline:
            Label("Glow Studio", systemImage: "lightbulb.fill")
                .containerBackground(for: .widget) { Color.clear }
        case .accessoryCorner:
            Image(systemName: "lightbulb.fill").font(.title2)
                .widgetLabel("Glow")
                .containerBackground(for: .widget) { Color.clear }
        default:
            ZStack { AccessoryWidgetBackground(); Image(systemName: "lightbulb.fill").font(.title2) }
                .containerBackground(for: .widget) { Color.clear }
        }
    }
}
