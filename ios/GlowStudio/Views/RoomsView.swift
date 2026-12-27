import SwiftUI

/// Hjem: oversikt over hjemmet, som i Apple Hjem – status øverst, favorittscener og en flis per rom.
struct RoomsView: View {
    @EnvironmentObject var hue: HueStore
    @EnvironmentObject var music: MusicSync
    @EnvironmentObject var apple: AppleHomeStore
    @State private var showScenes = false
    @AppStorage("GlowBGVersion") private var bgVersion = 0
    @State private var adding: AddDevicesView.Kind?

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
                    let extra = apple.enabled ? apple.extraRooms(hueRooms: hue.rooms) : []
                    if !extra.isEmpty {
                        SectionTitle(text: String(localized: "Apple Home"))
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 320), spacing: 12)], spacing: 12) {
                            ForEach(extra) { HKRoomTile(room: $0) }
                        }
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
            .background {
                // eget bakgrunnsbilde på Hjem (Innstillinger → Utseende), som på PC-en
                let _ = bgVersion                       // tegn på nytt når du har valgt et nytt bilde
                if let img = HomeBackground.image {
                    // låst til hele skjermen: før fulgte bildet området under tittelen, og flyttet seg når «Hjem» krympet ved blaing
                    GeometryReader { g in
                        Image(uiImage: img).resizable().scaledToFill()
                            .frame(width: g.size.width, height: g.size.height).clipped().opacity(0.35)
                            .overlay(LinearGradient(colors: [.black.opacity(0.2), .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                }
            }
            .glowPage(hue.glowColors)
            .navigationTitle(String(localized: "Home"))
            .navigationDestination(for: String.self) { id in
                if id.hasPrefix("hk:") { HKRoomDetail(roomId: String(id.dropFirst(3))) } else { RoomDetailView(roomId: id) }
            }
            .refreshable { await hue.refresh() }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    // som pluss-knappen i Hue-appen
                    Menu {
                        Button { adding = .lights } label: { Label(String(localized: "Add lights"), systemImage: "lightbulb.fill") }
                        Button { adding = .accessory } label: { Label(String(localized: "Add accessories"), systemImage: "switch.2") }
                    } label: { Image(systemName: "plus") }
                    .accessibilityLabel(String(localized: "Add"))
                    Button { showScenes = true } label: { Image(systemName: "sparkles") }
                        .accessibilityLabel(String(localized: "Scenes"))
                    Button {
                        let anyOn = lightsOn > 0
                        if anyOn { Haptics.heavy() } else { Haptics.toggle(true) }
                        withAnimation {
                            hue.rooms.filter { !$0.isZone }.forEach { hue.setRoom($0, on: !anyOn) }
                            if apple.enabled { apple.setRoom(Array(apple.lights.values), on: !anyOn) }
                        }
                    } label: { Image(systemName: "power") }
                        .accessibilityLabel(lightsOn > 0 ? String(localized: "Turn off") : String(localized: "Turn on"))
                }
            }
            .sheet(isPresented: $showScenes) { ScenesView().presentationDragIndicator(.visible) }
            .sheet(item: $adding) { AddDevicesView(kind: $0).presentationDragIndicator(.visible) }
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
                    Haptics.heavy()
                    withAnimation {
                        hue.rooms.filter { !$0.isZone }.forEach { hue.setRoom($0, on: false) }
                        if apple.enabled { apple.setRoom(Array(apple.lights.values), on: false) }
                    }
                } label: {
                    StatusChip(symbol: "power", title: String(localized: "Everything"), value: String(localized: "Turn off"), active: false)
                }
                .buttonStyle(PressableStyle())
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
                    // favorittene dine først (stjerne i scenemenyen), så de du har brukt sist
                    let favs = Favorites.ids
                    let recent = SceneUsage.recent(hue.scenes)         // sist brukte – bare her på Hjem
                    let list = recent.filter { favs.contains($0.id) } + recent.filter { !favs.contains($0.id) }
                    ForEach(list.prefix(12)) { s in
                        Button { withAnimation { hue.recall(s) } } label: { ScenePill(scene: s, room: hue.rooms.first { $0.id == s.groupId }?.name) }
                            .buttonStyle(PressableStyle())
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func grid(_ rooms: [HueRoom]) -> some View {
        // Brede kort som i Hue: ett rom per rad på telefon, flere ved siden av hverandre på iPad/iPhone Duo.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 330, maximum: 600), spacing: 12)], spacing: 12) {
            ForEach(rooms) { room in RoomCard(room: room) }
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
                        Haptics.toggle(!on)
                        withAnimation(.spring(response: 0.3)) { hue.setRoom(room, on: !on) }
                    } label: {
                        LightGlyph(symbol: Symbols.room(room.archetype, zone: room.isZone), on: on, color: color, size: 42)
                    }
                    .buttonStyle(.plain)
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
                MiniBrightness(value: hue.roomBrightness(room), on: on, color: color) { v in
                    hue.setRoom(room, brightness: v)
                }
                .padding(.top, 10)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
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


/// Lysstyrke rett på romflisen: dra bortover på stripen. Fylt del = lysstyrke, i lysets farge.
struct MiniBrightness: View {
    var value: Double
    var on: Bool
    var color: Color
    var onChange: (Double) -> Void
    @State private var dragging: Double?
    @State private var axis: Axis?
    @State private var steps = StepHaptics()

    var body: some View {
        GeometryReader { geo in
            let v = dragging ?? (on ? value : 0)
            ZStack(alignment: .leading) {
                Capsule().fill(.black.opacity(0.3))
                Capsule()
                    .fill(LinearGradient(colors: [color.opacity(0.75), color], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(on || dragging != nil ? 14 : 0, geo.size.width * v / 100))
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.leading, 7)
            }
            .contentShape(Rectangle())
            // Bare sidelengs dra endrer lysstyrken. Sveiper du opp/ned for å rulle, skjer ingenting her.
            .simultaneousGesture(
                DragGesture(minimumDistance: 10)
                    .onChanged { g in
                        if axis == nil {
                            let dx = abs(g.translation.width), dy = abs(g.translation.height)
                            axis = dx > dy * 1.4 ? .horizontal : .vertical
                            if axis == .horizontal { steps.begin(on ? value : 0) }
                        }
                        guard axis == .horizontal else { return }
                        let nv = max(1, min(100, Double(g.location.x / geo.size.width) * 100))
                        dragging = nv
                        steps.update(nv)
                        onChange(nv)
                    }
                    .onEnded { _ in dragging = nil; axis = nil; steps.end() }
            )
            .onTapGesture(coordinateSpace: .local) { p in
                let nv = max(1, min(100, Double(p.x / geo.size.width) * 100))
                Haptics.tap()
                onChange(nv)
            }
        }
        .frame(height: 22)
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Brightness"))
        .accessibilityValue("\(Int(value)) %")
        .accessibilityAdjustableAction { dir in
            onChange(max(1, min(100, value + (dir == .increment ? 10 : -10))))
        }
    }
}
