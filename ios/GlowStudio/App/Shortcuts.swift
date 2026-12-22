import AppIntents

/// Siri-fraser og Snarveier som er klare uten oppsett.
struct GlowShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AllOffIntent(), phrases: ["Turn everything off with \(.applicationName)",
                                                      "\(.applicationName) all off"],
                    shortTitle: "Turn everything off", systemImageName: "power")
        AppShortcut(intent: RecallSceneIntent(), phrases: ["Activate \(\.$scene) in \(.applicationName)",
                                                           "\(.applicationName) scene \(\.$scene)"],
                    shortTitle: "Activate a scene", systemImageName: "photo")
        AppShortcut(intent: ToggleRoomIntent(), phrases: ["Toggle \(\.$room) with \(.applicationName)",
                                                          "\(.applicationName) \(\.$room)"],
                    shortTitle: "Toggle a room", systemImageName: "lightbulb")
    }
}
