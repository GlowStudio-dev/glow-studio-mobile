import WidgetKit
import SwiftUI
import AppIntents

@main
struct GlowWidgetBundle: WidgetBundle {
    var body: some Widget {
        RoomsWidget()
        if #available(iOS 18.0, *) {
            AllOffControl()
        }
    }
}

struct RoomsEntry: TimelineEntry {
    let date: Date
    let rooms: [HueDirect.Group]
    let connected: Bool
}

struct RoomsProvider: TimelineProvider {
    func placeholder(in context: Context) -> RoomsEntry {
        RoomsEntry(date: .now, rooms: [HueDirect.Group(id: "1", name: "Living room", grouped: nil, on: true),
                                      HueDirect.Group(id: "2", name: "Kitchen", grouped: nil, on: false)], connected: true)
    }
    func getSnapshot(in context: Context, completion: @escaping (RoomsEntry) -> Void) { completion(placeholder(in: context)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<RoomsEntry>) -> Void) {
        Task {
            let rooms = await HueDirect.groups()
            let entry = RoomsEntry(date: .now, rooms: rooms, connected: HueDirect.client != nil)
            completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(15 * 60))))
        }
    }
}

struct RoomsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GlowRooms", provider: RoomsProvider()) { e in RoomsWidgetView(entry: e) }
            .configurationDisplayName("Glow Studio")
            .description(String(localized: "Turn your rooms on and off from the Home Screen."))
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct RoomsWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: RoomsEntry
    private var count: Int { family == .systemSmall ? 2 : family == .systemMedium ? 4 : 8 }
    private let accent = Color(red: 0.49, green: 0.42, blue: 1.0)

    var body: some View {
        Group {
            if !entry.connected {
                Text(String(localized: "Open Glow Studio and connect to the Hue Bridge.")).font(.caption).multilineTextAlignment(.center)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: "lightbulb.fill").foregroundStyle(accent)
                        Text("Glow Studio").font(.caption.bold())
                        Spacer()
                        Button(intent: AllOffIntent()) { Image(systemName: "power") }.buttonStyle(.plain).font(.caption)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: family == .systemSmall ? 1 : 2), spacing: 6) {
                        ForEach(entry.rooms.prefix(count), id: \.id) { r in
                            Button(intent: ToggleRoomIntent(room: RoomEntity(id: r.id, name: r.name, grouped: r.grouped))) {
                                HStack {
                                    Circle().fill(r.on ? accent : Color.gray.opacity(0.4)).frame(width: 8, height: 8)
                                    Text(r.name).font(.caption.bold()).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 8).padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 10).fill(r.on ? accent.opacity(0.25) : Color.gray.opacity(0.15)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .containerBackground(for: .widget) { Color(red: 0.07, green: 0.08, blue: 0.1) }
    }
}

@available(iOS 18.0, *)
struct AllOffControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "GlowAllOff") {
            ControlWidgetButton(action: AllOffIntent()) {
                Label(String(localized: "Turn everything off"), systemImage: "lightbulb.slash")
            }
        }
        .displayName("Glow Studio")
        .description(String(localized: "Turn all the lights off."))
    }
}
