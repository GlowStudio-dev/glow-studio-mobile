import SwiftUI

@main
struct GlowTVApp: App {
    @StateObject private var store = TVStore()
    @ObservedObject private var pro = ProStore.shared
    var body: some Scene {
        WindowGroup {
            Group {
                // Apple TV-appen er en del av Glow Studio Pro (samme kjøp som på iPhone – Universal Purchase)
                if !pro.isPro { ProLockedScreen().frame(maxWidth: 900) }
                else if store.client == nil && !store.demo { TVConnectView() } else { TVHome() }
            }
            .environmentObject(store)
            .preferredColorScheme(.dark)
            .task {
                if UserDefaults.standard.bool(forKey: "GlowDemo") { store.startDemo() } else { await store.start() }
            }
        }
    }
}

struct TVRoom: Identifiable, Hashable {
    let id: String
    var name: String
    var arch: String
    var zone: Bool
    var gl: String
    var on: Bool
    var bri: Double
    var colors: [Color]
}

struct TVScene: Identifiable, Hashable { let id: String; let name: String; let group: String; let colors: [Color] }

/// Apple TV snakker rett med Bridge på hjemmenettet, med egen nøkkel (trykk på knappen på Bridge én gang).
@MainActor
final class TVStore: ObservableObject {
    @Published var client: HueClient?
    @Published var demo = false
    @Published var rooms: [TVRoom] = []
    @Published var scenes: [TVScene] = []
    @Published var lightsOfRoom: [String: [String]] = [:]
    @Published var error: String?

    func start() async {
        if let info = Keychain.codable(BridgeInfo.self, "tv-bridge") { connect(info) }
    }

    func connect(_ info: BridgeInfo) {
        let c = HueClient(info: info)
        c.onPinned = { _ in Task { @MainActor in Keychain.setCodable(c.info, for: "tv-bridge") } }
        client = c
        Keychain.setCodable(info, for: "tv-bridge")
        Task { await refresh() }
    }

    func forget() {
        Keychain.set(nil, for: "tv-bridge")
        client = nil; demo = false; rooms = []; scenes = []
    }

    func refresh() async {
        guard let c = client else { return }
        do {
            async let r = c.get("room"); async let z = c.get("zone"); async let g = c.get("grouped_light")
            async let l = c.get("light"); async let s = c.get("scene"); async let d = c.get("device")
            let (rs, zs, gs, ls, ss, ds) = try await (r, z, g, l, s, d)
            var gOn: [String: Bool] = [:], gBri: [String: Double] = [:]
            for x in gs {
                let id = x["id"] as? String ?? ""
                gOn[id] = (x["on"] as? [String: Any])?["on"] as? Bool ?? false
                gBri[id] = (x["dimming"] as? [String: Any])?["brightness"] as? Double ?? 0
            }
            var byDevice: [String: [String]] = [:]
            for dv in ds {
                byDevice[dv["id"] as? String ?? ""] = (dv["services"] as? [[String: Any]] ?? []).filter { $0["rtype"] as? String == "light" }.compactMap { $0["rid"] as? String }
            }
            var colOf: [String: Color] = [:]
            for x in ls {
                guard let id = x["id"] as? String, (x["on"] as? [String: Any])?["on"] as? Bool == true else { continue }
                if let xy = (x["color"] as? [String: Any])?["xy"] as? [String: Any], let px = xy["x"] as? Double, let py = xy["y"] as? Double,
                   (x["color_temperature"] as? [String: Any])?["mirek_valid"] as? Bool != true {
                    colOf[id] = TVColor.xy(px, py)
                } else { colOf[id] = Color(red: 1, green: 0.8, blue: 0.55) }
            }
            var lor: [String: [String]] = [:]
            func make(_ x: [String: Any], zone: Bool) -> TVRoom? {
                guard let id = x["id"] as? String else { return nil }
                let gl = (x["services"] as? [[String: Any]] ?? []).first { $0["rtype"] as? String == "grouped_light" }?["rid"] as? String ?? ""
                var ids: [String] = []
                for ch in x["children"] as? [[String: Any]] ?? [] {
                    let rid = ch["rid"] as? String ?? ""
                    if ch["rtype"] as? String == "device" { ids += byDevice[rid] ?? [] } else if ch["rtype"] as? String == "light" { ids.append(rid) }
                }
                lor[id] = ids
                return TVRoom(id: id, name: (x["metadata"] as? [String: Any])?["name"] as? String ?? "",
                              arch: (x["metadata"] as? [String: Any])?["archetype"] as? String ?? "", zone: zone, gl: gl,
                              on: gOn[gl] ?? false, bri: gBri[gl] ?? 0, colors: ids.compactMap { colOf[$0] })
            }
            rooms = rs.compactMap { make($0, zone: false) }.sorted { $0.name < $1.name } + zs.compactMap { make($0, zone: true) }.sorted { $0.name < $1.name }
            lightsOfRoom = lor
            // Sist brukte scener først.
            let lastUsed: ([String: Any]) -> String = { ($0["status"] as? [String: Any])?["last_recall"] as? String ?? "" }
            let nm: ([String: Any]) -> String = { ($0["metadata"] as? [String: Any])?["name"] as? String ?? "" }
            let ssSorted = ss.sorted { lastUsed($0) != lastUsed($1) ? lastUsed($0) > lastUsed($1) : nm($0) < nm($1) }
            scenes = ssSorted.compactMap { x in
                guard let id = x["id"] as? String, let grp = (x["group"] as? [String: Any])?["rid"] as? String else { return nil }
                let cols: [Color] = (x["actions"] as? [[String: Any]] ?? []).prefix(4).compactMap { a in
                    guard let xy = (((a["action"] as? [String: Any])?["color"] as? [String: Any])?["xy"] as? [String: Any]),
                          let px = xy["x"] as? Double, let py = xy["y"] as? Double else { return nil }
                    return TVColor.xy(px, py)
                }
                return TVScene(id: id, name: (x["metadata"] as? [String: Any])?["name"] as? String ?? "", group: grp,
                               colors: cols.isEmpty ? [.orange, .pink] : cols)
            }
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    func toggle(_ r: TVRoom) {
        guard let i = rooms.firstIndex(of: r) else { return }
        rooms[i].on.toggle()
        let on = rooms[i].on
        Task { try? await client?.put("grouped_light", r.gl, ["on": ["on": on]]); await refreshSoon() }
    }

    func setBrightness(_ r: TVRoom, _ v: Double) {
        guard let i = rooms.firstIndex(where: { $0.id == r.id }) else { return }
        rooms[i].bri = v; rooms[i].on = true
        Task { try? await client?.put("grouped_light", r.gl, ["dimming": ["brightness": max(1, v)], "on": ["on": true]]) }
    }

    func recall(_ s: TVScene) {
        if let i = rooms.firstIndex(where: { $0.id == s.group }) { rooms[i].on = true; rooms[i].colors = s.colors }
        Task { try? await client?.put("scene", s.id, ["recall": ["action": "active"]]); await refreshSoon() }
    }

    /// Bruker en ferdig fargestemning på rommet med én gang.
    func apply(_ mood: Mood, to r: TVRoom) {
        guard let i = rooms.firstIndex(of: r) else { return }
        let ids = lightsOfRoom[r.id] ?? []
        rooms[i].on = true
        rooms[i].colors = mood.colors.map { Color(hex: $0) }
        guard let c = client else { return }
        Task {
            for (k, id) in ids.enumerated() {
                let hex = mood.colors[k % mood.colors.count]
                let (x, y) = Generator.xy(hex)
                try? await c.put("light", id, ["on": ["on": true], "color": ["xy": ["x": x, "y": y]],
                                               "dimming": ["brightness": (mood.bri.lowerBound + mood.bri.upperBound) / 2]])
                try? await Task.sleep(nanoseconds: 110_000_000)
            }
        }
    }

    func allOff() {
        for i in rooms.indices { rooms[i].on = false }
        Task {
            guard let c = client else { return }
            for g in (try? await c.get("grouped_light")) ?? [] where (g["owner"] as? [String: Any])?["rtype"] as? String == "bridge_home" {
                if let id = g["id"] as? String { try? await c.put("grouped_light", id, ["on": ["on": false]]) }
            }
        }
    }

    private func refreshSoon() async {
        try? await Task.sleep(nanoseconds: 700_000_000)
        await refresh()
    }

    func startDemo() {
        demo = true
        rooms = [TVRoom(id: "r1", name: String(localized: "Living room"), arch: "living_room", zone: false, gl: "g1", on: true, bri: 70, colors: [.pink, .purple, .cyan]),
                 TVRoom(id: "r2", name: String(localized: "Kitchen"), arch: "kitchen", zone: false, gl: "g2", on: true, bri: 60, colors: [.yellow, .orange]),
                 TVRoom(id: "r3", name: String(localized: "Bedroom"), arch: "bedroom", zone: false, gl: "g3", on: false, bri: 40, colors: [])]
        scenes = [TVScene(id: "s1", name: "Neon", group: "r1", colors: [.pink, .purple, .cyan]),
                  TVScene(id: "s2", name: String(localized: "Relax"), group: "r1", colors: [.orange, .yellow]),
                  TVScene(id: "s3", name: String(localized: "Concentrate"), group: "r2", colors: [.white, .cyan])]
    }
}

enum TVColor {
    static func xy(_ x: Double, _ y: Double) -> Color {
        let z = 1 - x - y, Y = 1.0, X = Y / max(y, 0.0001) * x, Z = Y / max(y, 0.0001) * z
        var r = X * 1.656492 - Y * 0.354851 - Z * 0.255038
        var g = -X * 0.707196 + Y * 1.655397 + Z * 0.036152
        var b = X * 0.051713 - Y * 0.121364 + Z * 1.011530
        let m = max(r, g, b, 1); r /= m; g /= m; b /= m
        func gm(_ v: Double) -> Double { v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        return Color(red: max(0, gm(r)), green: max(0, gm(g)), blue: max(0, gm(b)))
    }
}
