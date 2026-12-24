import SwiftUI
import WatchConnectivity

@main
struct GlowWatchApp: App {
    @StateObject private var store = WatchStore()
    @ObservedObject private var pro = ProStore.shared
    var body: some Scene {
        WindowGroup {
            // Klokke-appen er en del av Glow Studio Pro (samme kjøp som på iPhone)
            if pro.isPro { RoomsList().environmentObject(store) } else { ProLockedScreen() }
        }
    }
}

struct WRoom: Identifiable, Hashable {
    let id: String
    var name: String
    var arch: String
    var zone: Bool
    var gl: String
    var on: Bool
    var bri: Double
    var colors: [String]
}

struct WScene: Identifiable, Hashable { let id: String; let name: String; let group: String }

/// Klokka har ingen egen nøkkel til Bridge: den ber iPhonen gjøre jobben (WatchConnectivity).
@MainActor
final class WatchStore: NSObject, ObservableObject, WCSessionDelegate {
    @Published var rooms: [WRoom] = []
    @Published var scenes: [WScene] = []
    @Published var loading = false
    @Published var error: String?
    @Published var away = false
    let demo = UserDefaults.standard.bool(forKey: "GlowDemo")

    override init() {
        super.init()
        if demo { loadDemo(); return }
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    nonisolated func session(_ s: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.refresh() }
    }

    func refresh() {
        guard !demo else { return }
        loading = true
        send(["cmd": "state"]) { [weak self] r in
            guard let self else { return }
            self.loading = false
            if let e = r["error"] as? String { self.error = e; return }
            self.error = nil
            self.away = r["away"] as? Bool ?? false
            self.rooms = (r["rooms"] as? [[String: Any]] ?? []).map {
                WRoom(id: $0["id"] as? String ?? "", name: $0["name"] as? String ?? "", arch: $0["arch"] as? String ?? "",
                      zone: $0["zone"] as? Bool ?? false, gl: $0["gl"] as? String ?? "", on: $0["on"] as? Bool ?? false,
                      bri: $0["bri"] as? Double ?? 0, colors: $0["colors"] as? [String] ?? [])
            }
            self.scenes = (r["scenes"] as? [[String: Any]] ?? []).map {
                WScene(id: $0["id"] as? String ?? "", name: $0["name"] as? String ?? "", group: $0["group"] as? String ?? "")
            }.sorted { $0.name < $1.name }
        }
    }

    func toggle(_ r: WRoom) {
        guard let i = rooms.firstIndex(of: r) else { return }
        rooms[i].on.toggle()
        send(["cmd": "set", "gl": r.gl, "on": rooms[i].on])
    }

    private var briTask: Task<Void, Never>?
    func setBrightness(_ id: String, _ v: Double) {
        guard let i = rooms.firstIndex(where: { $0.id == id }) else { return }
        rooms[i].bri = v
        rooms[i].on = true
        let gl = rooms[i].gl
        briTask?.cancel()                       // send bare siste verdi når kronen står stille
        briTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if !Task.isCancelled { send(["cmd": "set", "gl": gl, "bri": v]) }
        }
    }

    func recall(_ s: WScene) {
        if let i = rooms.firstIndex(where: { $0.id == s.group }) { rooms[i].on = true }
        send(["cmd": "scene", "id": s.id]) { [weak self] _ in self?.refresh() }
    }

    func allOff() {
        for i in rooms.indices { rooms[i].on = false }
        send(["cmd": "alloff"])
    }

    private func send(_ msg: [String: Any], reply: (([String: Any]) -> Void)? = nil) {
        guard !demo else { return }
        guard WCSession.default.activationState == .activated else {
            error = String(localized: "Open Glow Studio on your iPhone.")
            loading = false
            return
        }
        WCSession.default.sendMessage(msg, replyHandler: { r in
            Task { @MainActor in reply?(r) }
        }, errorHandler: { [weak self] _ in
            Task { @MainActor in
                self?.loading = false
                self?.error = String(localized: "Can’t reach your iPhone. Keep it nearby with Bluetooth or Wi‑Fi on.")
            }
        })
    }

    private func loadDemo() {
        rooms = [WRoom(id: "r1", name: String(localized: "Living room"), arch: "living_room", zone: false, gl: "g1", on: true, bri: 70,
                       colors: ["FF4FA3", "8B5CF6", "3DDBD9"]),
                 WRoom(id: "r2", name: String(localized: "Kitchen"), arch: "kitchen", zone: false, gl: "g2", on: true, bri: 60,
                       colors: ["FFE29A", "FFB347"]),
                 WRoom(id: "r3", name: String(localized: "Bedroom"), arch: "bedroom", zone: false, gl: "g3", on: false, bri: 40, colors: [])]
        scenes = [WScene(id: "s1", name: "Neon", group: "r1"), WScene(id: "s2", name: String(localized: "Relax"), group: "r1"),
                  WScene(id: "s3", name: String(localized: "Concentrate"), group: "r2")]
    }
}
