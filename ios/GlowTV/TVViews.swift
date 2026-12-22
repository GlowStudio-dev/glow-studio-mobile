import SwiftUI

extension Color {
    static func avg(_ cs: [Color]) -> Color {
        guard !cs.isEmpty else { return .orange }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        for c in cs { var cr: CGFloat = 0, cg: CGFloat = 0, cb: CGFloat = 0, a: CGFloat = 0; UIColor(c).getRed(&cr, green: &cg, blue: &cb, alpha: &a); r += cr; g += cg; b += cb }
        let n = CGFloat(cs.count)
        return Color(red: r / n, green: g / n, blue: b / n)
    }
}

enum TVSymbols {
    static func room(_ a: String, zone: Bool) -> String {
        if zone { return "square.stack.3d.up.fill" }
        switch a {
        case "living_room", "lounge", "tv": return "sofa.fill"
        case "kitchen": return "refrigerator.fill"
        case "dining": return "fork.knife"
        case "bedroom", "kids_bedroom", "guest_room": return "bed.double.fill"
        case "bathroom", "toilet": return "shower.fill"
        case "office", "computer", "studio": return "desktopcomputer"
        case "hallway", "staircase", "front_door": return "door.left.hand.open"
        case "garden", "terrace", "balcony", "porch": return "tree.fill"
        default: return "house.fill"
        }
    }
}

/// Bakgrunn som gløder i fargene til lyset som er på.
struct TVGlow: View {
    var colors: [Color]
    var body: some View {
        let c = colors.isEmpty ? [Color(red: 0.55, green: 0.47, blue: 1), .blue] : Array(colors.prefix(3))
        ZStack {
            Color(red: 0.03, green: 0.035, blue: 0.05)
            Circle().fill(c[0].opacity(0.35)).frame(width: 1400).offset(x: -500, y: -380).blur(radius: 160)
            Circle().fill(c[min(1, c.count - 1)].opacity(0.25)).frame(width: 1200).offset(x: 600, y: 200).blur(radius: 160)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 1), value: colors.map(\.description))
    }
}

struct TVHome: View {
    @EnvironmentObject var store: TVStore
    @State private var tab = UserDefaults.standard.integer(forKey: "GlowTab")

    var body: some View {
        TabView(selection: $tab) {
            TVRooms().tag(0).tabItem { Label(String(localized: "Home"), systemImage: "house.fill") }
            TVScenes().tag(1).tabItem { Label(String(localized: "Scenes"), systemImage: "sparkles") }
            TVSettings().tag(2).tabItem { Label(String(localized: "Settings"), systemImage: "gearshape.fill") }
        }
        .background(TVGlow(colors: store.rooms.filter(\.on).flatMap(\.colors)))
    }
}

struct TVRooms: View {
    @EnvironmentObject var store: TVStore

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    HStack {
                        Text(String(localized: "Rooms")).font(.title2.bold())
                        Spacer()
                        Button { store.allOff() } label: { Label(String(localized: "Turn everything off"), systemImage: "power") }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 40), count: 4), spacing: 40) {
                        ForEach(store.rooms) { r in
                            NavigationLink(value: r.id) { TVRoomCard(room: r) }
                                .buttonStyle(.card)
                                .contextMenu {
                                    Button(r.on ? String(localized: "Turn off") : String(localized: "Turn on")) { store.toggle(r) }
                                }
                        }
                    }
                    if let e = store.error { Text(e).foregroundStyle(.orange) }
                }
                .padding(.horizontal, 60)
            }
            .navigationDestination(for: String.self) { TVRoomDetail(roomId: $0) }
        }
    }
}

struct TVRoomCard: View {
    let room: TVRoom
    var body: some View {
        let color = Color.avg(room.colors)
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: TVSymbols.room(room.arch, zone: room.zone))
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(room.on ? .black.opacity(0.75) : .white)
                .frame(width: 80, height: 80)
                .background(Circle().fill(room.on ? AnyShapeStyle(color.gradient) : AnyShapeStyle(Color.white.opacity(0.15))))
            Spacer(minLength: 0)
            Text(room.name).font(.headline).lineLimit(1)
            Text(room.on ? "\(Int(room.bri.rounded())) %" : String(localized: "Off")).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(30)
        .frame(maxWidth: .infinity, minHeight: 300, alignment: .topLeading)
        .background(room.on ? color.opacity(0.28) : Color.white.opacity(0.06))
    }
}

struct TVRoomDetail: View {
    @EnvironmentObject var store: TVStore
    let roomId: String
    private var room: TVRoom? { store.rooms.first { $0.id == roomId } }

    var body: some View {
        if let room {
            ScrollView {
                VStack(alignment: .leading, spacing: 40) {
                    HStack(spacing: 40) {
                        Button { store.toggle(room) } label: {
                            Label(room.on ? String(localized: "Turn off") : String(localized: "Turn on"), systemImage: "power").font(.title3)
                        }
                        ForEach([10.0, 25, 50, 75, 100], id: \.self) { v in
                            Button("\(Int(v)) %") { store.setBrightness(room, v) }
                                .tint(room.on && abs(room.bri - v) < 6 ? .white : nil)
                        }
                    }
                    let scenes = store.scenes.filter { $0.group == room.id }
                    if !scenes.isEmpty {
                        Text(String(localized: "Scenes")).font(.title3.bold())
                        ScrollView(.horizontal) {
                            HStack(spacing: 40) {
                                ForEach(scenes) { s in
                                    Button { store.recall(s) } label: { TVSceneCard(name: s.name, colors: s.colors) }.buttonStyle(.card)
                                }
                            }
                            .padding(.vertical, 30)
                        }
                    }
                    Text(String(localized: "Scene templates")).font(.title3.bold())
                    ScrollView(.horizontal) {
                        HStack(spacing: 40) {
                            ForEach(Moods.all) { m in
                                Button { store.apply(m, to: room) } label: { TVSceneCard(name: m.name, colors: m.colors.map { Color(hex: $0) }) }
                                    .buttonStyle(.card)
                            }
                        }
                        .padding(.vertical, 30)
                    }
                }
                .padding(60)
            }
            .navigationTitle(room.name)
        }
    }
}

struct TVSceneCard: View {
    let name: String
    let colors: [Color]
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: colors.count > 1 ? colors : colors + colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .center, endPoint: .bottom)
            Text(name).font(.headline).foregroundStyle(.white).padding(20)
        }
        .frame(width: 340, height: 190)
    }
}

struct TVScenes: View {
    @EnvironmentObject var store: TVStore
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                ForEach(store.rooms) { r in
                    let scenes = store.scenes.filter { $0.group == r.id }
                    if !scenes.isEmpty {
                        Text(r.name).font(.title3.bold())
                        ScrollView(.horizontal) {
                            HStack(spacing: 40) {
                                ForEach(scenes) { s in
                                    Button { store.recall(s) } label: { TVSceneCard(name: s.name, colors: s.colors) }.buttonStyle(.card)
                                }
                            }
                            .padding(.vertical, 30)
                        }
                    }
                }
            }
            .padding(.horizontal, 60)
        }
    }
}

struct TVSettings: View {
    @EnvironmentObject var store: TVStore
    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            Text("Glow Studio").font(.largeTitle.bold())
            Text(store.demo ? String(localized: "Demo mode") : String(localized: "Connected") + " · " + (store.client?.info.ip ?? ""))
                .foregroundStyle(.secondary)
            Button(store.demo ? String(localized: "End demo mode") : String(localized: "Forget the connection"), role: .destructive) { store.forget() }
            Spacer()
            Text(String(localized: "Glow Studio is made by Hildrehyn and is not an app, product or service from Signify. Philips Hue is a trademark of Signify."))
                .font(.footnote).foregroundStyle(.secondary)
            Text(String(localized: "Health warning: some light effects can cause discomfort and, in rare cases, trigger seizures in people with photosensitive epilepsy."))
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(80)
    }
}

struct TVConnectView: View {
    @EnvironmentObject var store: TVStore
    @State private var found: [FoundBridge] = []
    @State private var searching = false
    @State private var pairing: String?
    @State private var message: String?
    @State private var ip = ""

    var body: some View {
        HStack(alignment: .top, spacing: 80) {
            VStack(alignment: .leading, spacing: 20) {
                Image("AppIconTV").resizable().frame(width: 200, height: 120).clipShape(RoundedRectangle(cornerRadius: 20))
                Text("Glow Studio").font(.largeTitle.bold())
                Text(String(localized: "for Philips Hue")).font(.title3).foregroundStyle(Color(red: 0.55, green: 0.47, blue: 1))
                Text(String(localized: "Glow Studio talks only to your Hue Bridge on your home network. No account, no cloud."))
                    .foregroundStyle(.secondary)
                Button(String(localized: "Try demo mode")) { store.startDemo() }
            }
            .frame(width: 700, alignment: .leading)
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Text(String(localized: "Hue Bridges on your network")).font(.title3.bold())
                    if searching { ProgressView() }
                }
                ForEach(found, id: \.ip) { b in
                    Button { Task { await pair(b.ip) } } label: {
                        HStack { Text(b.name).font(.headline); Spacer(); Text(b.ip).foregroundStyle(.secondary) }
                    }
                }
                if !searching && found.isEmpty { Text(String(localized: "No Bridge found.")).foregroundStyle(.secondary) }
                HStack {
                    TextField(String(localized: "Or enter the IP address"), text: $ip).keyboardType(.numbersAndPunctuation)
                    Button(String(localized: "Connect")) { Task { await pair(ip) } }.disabled(ip.isEmpty)
                }
                Button(String(localized: "Search again")) { Task { await search() } }
                if let pairing { Label(String(localized: "Press the button on the Bridge …") + " (\(pairing))", systemImage: "button.programmable").font(.headline) }
                if let message { Text(message).foregroundStyle(.orange) }
            }
        }
        .padding(80)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TVGlow(colors: []))
        .task { await search() }
    }

    private func search() async {
        searching = true
        found = await BridgeDiscovery().scan()
        searching = false
    }

    private func pair(_ ip: String) async {
        pairing = ip
        defer { pairing = nil }
        for _ in 0..<15 {
            do {
                store.connect(try await HueClient.pair(ip: ip, device: "AppleTV"))
                return
            } catch HueError.linkButton {
                message = HueError.linkButton.localizedDescription
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            } catch {
                message = error.localizedDescription
                return
            }
        }
    }
}
