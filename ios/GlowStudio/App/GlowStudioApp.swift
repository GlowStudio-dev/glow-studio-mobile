import SwiftUI

@main
struct GlowStudioApp: App {
    @StateObject private var hue = HueStore()
    @StateObject private var home = HomeStore()
    @StateObject private var sync = SyncStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(hue)
                .environmentObject(home)
                .environmentObject(sync)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .task { await hue.start() }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var hue: HueStore

    var body: some View {
        if hue.bridge == nil && !hue.demo {
            ConnectBridgeView()
        } else {
            TabView {
                RoomsView().tabItem { Label(String(localized: "Home"), systemImage: "house") }
                ScenesView().tabItem { Label(String(localized: "Scenes"), systemImage: "photo.on.rectangle") }
                PlanView().tabItem { Label(String(localized: "My home"), systemImage: "square.split.bottomrightquarter") }
                AutomationView().tabItem { Label(String(localized: "Automation"), systemImage: "clock") }
                SettingsView().tabItem { Label(String(localized: "Settings"), systemImage: "gearshape") }
            }
        }
    }
}

enum Theme {
    static let accent = Color(red: 0.49, green: 0.42, blue: 1.0)
    static let panel = Color(red: 0.10, green: 0.11, blue: 0.15)
    static let background = Color(red: 0.06, green: 0.07, blue: 0.09)
}
