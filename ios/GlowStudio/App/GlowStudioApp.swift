import SwiftUI

@main
struct GlowStudioApp: App {
    @StateObject private var hue = HueStore()
    @StateObject private var home = HomeStore()
    @StateObject private var sync = SyncStore()
    @StateObject private var music = MusicSync()
    @StateObject private var apple = AppleHomeStore()
    @Environment(\.scenePhase) private var phase

    init() { WatchBridge.shared.activate() }

    var body: some Scene {
        WindowGroup {
            RootView()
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
    @State private var tab = UserDefaults.standard.integer(forKey: "GlowTab")

    var body: some View {
        if hue.bridge == nil && !hue.demo {
            ConnectBridgeView()
        } else {
            TabView(selection: $tab) {
                RoomsView().tag(0).tabItem { Label(String(localized: "Home"), systemImage: "house.fill") }
                AutomationView().tag(3).tabItem { Label(String(localized: "Automation"), systemImage: "bolt.fill") }
                SyncView().tag(5).tabItem { Label(String(localized: "Sync"), systemImage: "dot.radiowaves.left.and.right") }
                PlanView().tag(2).tabItem { Label(String(localized: "My home"), systemImage: "cube.transparent") }
                SettingsView().tag(4).tabItem { Label(String(localized: "Settings"), systemImage: "gearshape.fill") }
                if tab == 1 { ScenesView().tag(1).tabItem { Label(String(localized: "Scenes"), systemImage: "sparkles") } }
            }
        }
    }
}

