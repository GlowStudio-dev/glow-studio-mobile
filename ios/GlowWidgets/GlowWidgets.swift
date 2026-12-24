import WidgetKit
import SwiftUI
import AppIntents

@main
struct GlowWidgetBundle: WidgetBundle {
    var body: some Widget {
        RoomsWidget()
        SceneCycleWidget()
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
        .description("Turn all the lights off.")
    }
}


// MARK: - Bla mellom scener: én widget for et rom, trykk for neste scene (opptil fire)
struct SceneCycleConfig: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Scenes in a room"
    static var description = IntentDescription("Tap to switch between up to four scenes in a room.")
    @Parameter(title: "Room") var room: RoomEntity?
    init() {}
}

struct NextSceneIntent: AppIntent {
    static var title: LocalizedStringResource = "Next scene"
    @Parameter(title: "Room") var roomId: String
    init() {}
    init(roomId: String) { self.roomId = roomId }

    func perform() async throws -> some IntentResult {
        let list = Array(await HueDirect.scenes().filter { $0.group == roomId }.prefix(4))
        guard !list.isEmpty else { return .result() }
        let key = "GlowCycle." + roomId
        let next = (UserDefaults.standard.integer(forKey: key) + 1) % list.count
        UserDefaults.standard.set(next, forKey: key)
        try await HueDirect.recall(list[next].id)
        return .result()
    }
}

struct SceneCycleEntry: TimelineEntry {
    let date: Date
    let room: String?
    let roomName: String
    let scenes: [String]
    let index: Int
}

struct SceneCycleProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SceneCycleEntry {
        SceneCycleEntry(date: .now, room: nil, roomName: "Living room", scenes: ["Relax", "Read", "Movie", "Party"], index: 0)
    }
    func snapshot(for configuration: SceneCycleConfig, in context: Context) async -> SceneCycleEntry { placeholder(in: context) }
    func timeline(for configuration: SceneCycleConfig, in context: Context) async -> Timeline<SceneCycleEntry> {
        let groups = await HueDirect.groups()
        let room = configuration.room.flatMap { r in groups.first { $0.id == r.id } } ?? groups.first
        let all = await HueDirect.scenes()
        let list = Array(all.filter { $0.group == room?.id }.prefix(4).map(\.name))
        let idx = room.map { UserDefaults.standard.integer(forKey: "GlowCycle." + $0.id) } ?? 0
        let e = SceneCycleEntry(date: .now, room: room?.id, roomName: room?.name ?? "", scenes: list, index: list.isEmpty ? 0 : idx % list.count)
        return Timeline(entries: [e], policy: .after(.now.addingTimeInterval(30 * 60)))
    }
}

struct SceneCycleWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "GlowSceneCycle", intent: SceneCycleConfig.self, provider: SceneCycleProvider()) { e in
            SceneCycleView(entry: e)
        }
        .configurationDisplayName(String(localized: "Scenes in a room"))
        .description(String(localized: "Tap to switch between up to four scenes in a room."))
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

struct SceneCycleView: View {
    @Environment(\.widgetFamily) var family
    let entry: SceneCycleEntry
    private let accent = Color(red: 0.49, green: 0.42, blue: 1.0)

    var body: some View {
        Group {
            if let room = entry.room, !entry.scenes.isEmpty {
                Button(intent: NextSceneIntent(roomId: room)) {
                    switch family {
                    case .accessoryCircular:
                        ZStack { AccessoryWidgetBackground(); Image(systemName: "sparkles").font(.title3) }
                    case .accessoryRectangular:
                        VStack(alignment: .leading) {
                            Text(entry.roomName).font(.caption2).foregroundStyle(.secondary)
                            Text(entry.scenes[entry.index]).font(.headline).lineLimit(1)
                        }
                    default:
                        VStack(alignment: .leading, spacing: 6) {
                            HStack { Image(systemName: "sparkles").foregroundStyle(accent); Text(entry.roomName).font(.caption.bold()).lineLimit(1) }
                            Spacer(minLength: 0)
                            Text(entry.scenes[entry.index]).font(.title3.bold()).lineLimit(2)
                            HStack(spacing: 5) {
                                ForEach(entry.scenes.indices, id: \.self) { i in
                                    Circle().fill(i == entry.index ? accent : Color.gray.opacity(0.4)).frame(width: 7, height: 7)
                                }
                            }
                            Text(String(localized: "Tap for the next scene")).font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .buttonStyle(.plain)
            } else {
                Text(String(localized: "Open Glow Studio and connect to the Hue Bridge.")).font(.caption).multilineTextAlignment(.center)
            }
        }
        .containerBackground(for: .widget) { Color(red: 0.07, green: 0.08, blue: 0.1) }
    }
}
