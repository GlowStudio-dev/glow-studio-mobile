import SwiftUI

@main
struct GlowStudioApp: App {
    @StateObject private var hue = HueStore()
    @StateObject private var home = HomeStore()
    @StateObject private var sync = SyncStore()
    @StateObject private var music = MusicSync()
    @StateObject private var apple = AppleHomeStore()
    @Environment(\.scenePhase) private var phase
    @AppStorage("GlowAccent") private var accent = "violet"
    @AppStorage("GlowLook") private var look = "glow"

    init() { WatchBridge.shared.activate(); _ = ProStore.shared; _ = HomeAway.shared }   // HomeAway må lages ved oppstart for å få beskjed om hjemme/borte

    var body: some Scene {
        WindowGroup {
            RootView()
                .id(accent + look)   // ny aksentfarge eller stil tegnes over alt med en gang
                .environmentObject(hue)
                .environmentObject(home)
                .environmentObject(sync)
                .environmentObject(music)
                .environmentObject(apple)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .task {
                    // Til skjermbilder i skyen: -GlowDemo YES -GlowTab 2 starter demo på en bestemt fane.
                    let ah = apple
                    AppleHomeRef.store = ah
                    hue.roomHook = { [weak ah] room, on, bri in
                        guard let ah, ah.enabled else { return }
                        ah.setRoom(ah.lights(matching: room), on: on, brightness: bri)
                    }
                    if UserDefaults.standard.bool(forKey: "GlowDemo") {
                        hue.startDemo(); home.loadDemoIfEmpty()
                        if UserDefaults.standard.bool(forKey: "GlowAppleHome") { apple.loadDemo(hueRooms: hue.rooms) }
                    }
                    else { await hue.start() }
                }
                .onChange(of: phase) { _, p in
                    // lytt på Bridge bare mens appen er i bruk
                    if p == .active { Task { await hue.refresh(); hue.startEvents() } }
                    else if p == .background { hue.stopEvents() }
                }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var hue: HueStore
    // Fanen huskes, så den står der den var når skjermen tegnes på nytt (f.eks. etter ny aksentfarge).
    @State private var tab = (UserDefaults.standard.object(forKey: "GlowTabNow") as? Int) ?? UserDefaults.standard.integer(forKey: "GlowTab")

    var body: some View {
        if (hue.bridge == nil && !hue.demo) || hue.adding {
            ConnectBridgeView()
        } else {
            TabView(selection: Binding(get: { tab }, set: { tab = $0; UserDefaults.standard.set($0, forKey: "GlowTabNow") })) {
                RoomsView().tag(0).tabItem { Label(String(localized: "Home"), systemImage: "house.fill") }
                ScenesView().tag(1).tabItem { Label(String(localized: "Scenes"), systemImage: "sparkles") }
                ProGate(symbol: "bolt.fill", color: .orange, title: String(localized: "Automation"),
                        text: String(localized: "Wake-up, bedtime, timers and scenes at set times – runs on the Bridge.")) { AutomationView() }.tag(3).tabItem { Label(String(localized: "Automation"), systemImage: "bolt.fill") }
                ProGate(symbol: "cube.transparent", color: .cyan, title: String(localized: "My home in 3D"),
                        text: String(localized: "Scan your rooms and see the light in 3D and AR.")) { PlanView() }.tag(2).tabItem { Label(String(localized: "My home"), systemImage: "cube.transparent") }
                SettingsView().tag(4).tabItem { Label(String(localized: "Settings"), systemImage: "gearshape.fill") }
            }
            .overlay(alignment: .bottom) { LinkStatusBar().padding(.bottom, 62) }
        }
    }
}

