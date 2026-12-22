import SwiftUI

struct RoomsView: View {
    @EnvironmentObject var hue: HueStore

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
                    ForEach(hue.rooms) { room in RoomCard(room: room) }
                }
                .padding()
                if let e = hue.error { Text(e).foregroundStyle(.orange).padding() }
            }
            .background(Theme.background)
            .navigationTitle(String(localized: "Home"))
            .navigationDestination(for: String.self) { RoomDetailView(roomId: $0) }
            .refreshable { await hue.refresh() }
            .toolbar {
                Button { hue.rooms.forEach { hue.setRoom($0, on: false) } } label: { Image(systemName: "power") }
            }
        }
    }
}

struct RoomCard: View {
    @EnvironmentObject var hue: HueStore
    let room: HueRoom

    var colors: [Color] { room.lightIds.compactMap { hue.lights[$0] }.filter(\.on).map(\.color) }

    var body: some View {
        let on = hue.roomOn(room)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: room.isZone ? "square.stack.3d.up" : "lightbulb").foregroundStyle(on ? .white : .secondary)
                Spacer()
                Toggle("", isOn: Binding(get: { on }, set: { hue.setRoom(room, on: $0) })).labelsHidden()
            }
            NavigationLink(value: room.id) {
                HStack(spacing: 4) {
                    Text(room.name).font(.headline).lineLimit(1)
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            Text(on ? String(localized: "\(colors.count) of \(room.lightIds.count) on") : String(localized: "Off"))
                .font(.caption).foregroundStyle(.secondary)
            Slider(value: Binding(get: { hue.roomBrightness(room) }, set: { hue.setRoom(room, brightness: $0) }), in: 1...100)
                .disabled(!on)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(on && !colors.isEmpty ? AnyShapeStyle(LinearGradient(colors: colors.map { $0.opacity(0.55) } + [Theme.panel],
                                                                            startPoint: .topLeading, endPoint: .bottomTrailing))
                                            : AnyShapeStyle(Theme.panel))
        )
    }
}
