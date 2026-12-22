import SwiftUI

/// Hjem: oversikt over hjemmet, som i Apple Hjem – status øverst, favorittscener og en flis per rom.
struct RoomsView: View {
    @EnvironmentObject var hue: HueStore
    @EnvironmentObject var music: MusicSync

    private var realRooms: [HueRoom] { hue.rooms.filter { !$0.isZone } }
    private var zones: [HueRoom] { hue.rooms.filter(\.isZone) }
    private var lightsOn: Int { hue.lights.values.filter(\.on).count }
    @State private var path: [String] = UserDefaults.standard.string(forKey: "GlowRoom").map { [$0] } ?? []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    summary
                    if !hue.scenes.isEmpty { favourites }
                    if !realRooms.isEmpty {
                        SectionTitle(text: String(localized: "Rooms"))
                        grid(realRooms)
                    }
                    if !zones.isEmpty {
                        SectionTitle(text: String(localized: "Zones"))
                        grid(zones)
                    }
                    if let e = hue.error {
                        Label(e, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote).foregroundStyle(.orange)
                            .padding(14).frame(maxWidth: .infinity, alignment: .leading).glassCard()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 30)
            }
            .glowPage(hue.glowColors)
            .navigationTitle(String(localized: "Home"))
            .navigationDestination(for: String.self) { RoomDetailView(roomId: $0) }
            .refreshable { await hue.refresh() }
        }
    }

    /// Statusbrikker øverst: hvor mange lys som er på, og slå alt av.
    private var summary: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                StatusChip(symbol: "lightbulb.fill", title: String(localized: "Lights"),
                           value: lightsOn == 0 ? String(localized: "All off") : String(localized: "\(lightsOn) on"),
                           active: lightsOn > 0)
                Button {
                    withAnimation { hue.rooms.filter { !$0.isZone }.forEach { hue.setRoom($0, on: false) } }
                } label: {
                    StatusChip(symbol: "power", title: String(localized: "Everything"), value: String(localized: "Turn off"), active: false)
                }
                .buttonStyle(PressableStyle())
                .sensoryFeedback(.impact(weight: .heavy), trigger: lightsOn == 0)
                if music.running {
                    Button { Task { await music.stop() } } label: {
                        StatusChip(symbol: "music.note", title: String(localized: "Music sync"), value: String(localized: "Tap to stop"), active: true)
                    }
                    .buttonStyle(PressableStyle())
                }
                if hue.away {
                    StatusChip(symbol: "globe.europe.africa.fill", title: String(localized: "Away"), value: String(localized: "Via Hue account"), active: true)
                }
                if hue.demo {
                    StatusChip(symbol: "play.circle.fill", title: String(localized: "Demo mode"), value: String(localized: "Simulated"), active: false)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var favourites: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: String(localized: "Scenes"))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(hue.scenes.prefix(12)) { s in
                        Button { withAnimation { hue.recall(s) } } label: { ScenePill(scene: s, room: hue.rooms.first { $0.id == s.groupId }?.name) }
                            .buttonStyle(PressableStyle())
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func grid(_ rooms: [HueRoom]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ForEach(rooms) { room in RoomTile(room: room) }
        }
    }
}

struct StatusChip: View {
    let symbol: String
    let title: String
    let value: String
    var active: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(active ? Theme.warm : .white.opacity(0.85))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption.weight(.semibold))
                Text(value).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .glassCard(corner: 16)
    }
}

/// Scene som avlang «pille» med fargene i scenen.
struct ScenePill: View {
    let scene: HueScene
    var room: String?

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(AngularGradient(colors: scene.colors + [scene.colors.first ?? .white], center: .center))
                Circle().fill(.white.opacity(0.18)).padding(9)
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(scene.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                if let room { Text(room).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
        .padding(.leading, 8).padding(.trailing, 16).padding(.vertical, 8)
        .glassCard(corner: 26)
    }
}

/// Romflis: trykk på ikonet slår av/på, trykk på flisen åpner rommet. Lyser i fargen til lampene.
struct RoomTile: View {
    @EnvironmentObject var hue: HueStore
    let room: HueRoom

    private var lit: [HueLight] { hue.lightsIn(room).filter(\.on) }

    var body: some View {
        let on = hue.roomOn(room) || !lit.isEmpty
        let color = Color.blend(lit.map(\.color))
        NavigationLink(value: room.id) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    Button {
                        withAnimation(.spring(response: 0.3)) { hue.setRoom(room, on: !on) }
                    } label: {
                        LightGlyph(symbol: Symbols.room(room.archetype, zone: room.isZone), on: on, color: color, size: 42)
                    }
                    .buttonStyle(.plain)
                    .sensoryFeedback(.impact(weight: .light), trigger: on)
                    Spacer()
                    if on {
                        Text("\(Int(hue.roomBrightness(room).rounded())) %")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
                Spacer(minLength: 14)
                Text(room.name).font(.headline).foregroundStyle(.white).lineLimit(1)
                Text(on ? String(localized: "\(lit.count) of \(room.lightIds.count) on") : String(localized: "Off"))
                    .font(.caption).foregroundStyle(.white.opacity(0.65))
                if on && lit.count > 1 {
                    HStack(spacing: -5) {
                        ForEach(Array(lit.prefix(6).enumerated()), id: \.offset) { _, l in
                            Circle().fill(l.color).frame(width: 12, height: 12).overlay(Circle().stroke(.black.opacity(0.3), lineWidth: 1))
                        }
                    }
                    .padding(.top, 6)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
            .glassCard(tint: on ? color.opacity(0.22) : nil)
        }
        .buttonStyle(PressableStyle())
        .contextMenu {
            Button { hue.setRoom(room, on: !on) } label: { Label(on ? String(localized: "Turn off") : String(localized: "Turn on"), systemImage: "power") }
            ForEach(hue.scenes.filter { $0.groupId == room.id }.prefix(6)) { s in
                Button { hue.recall(s) } label: { Label(s.name, systemImage: "sparkles") }
            }
        }
    }
}
