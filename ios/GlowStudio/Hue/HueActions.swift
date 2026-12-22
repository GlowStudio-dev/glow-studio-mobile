import SwiftUI

/// Mer avanserte handlinger: lagre scener, forhåndsvise, effekter i lampene, tidsplaner og døgnrytme på Bridge.
extension HueStore {
    func lightsIn(_ room: HueRoom) -> [HueLight] { room.lightIds.compactMap { lights[$0] } }

    func action(for light: HueLight, _ d: Draft) -> [String: Any] {
        var a: [String: Any] = ["on": ["on": d.on]]
        guard d.on else { return a }
        a["dimming"] = ["brightness": max(1, min(100, d.brightness))]
        if light.hasColor {
            let (x, y) = Generator.xy(d.hex)
            a["color"] = ["xy": ["x": x, "y": y]]
        } else if light.hasCT {
            let (h, s, _) = Generator.hsv(d.hex)
            let warm = (h < 0.17 || h > 0.9) ? 1 - s * 0.2 : 0.4
            a["color_temperature"] = ["mirek": Int(light.mirek.lowerBound + (light.mirek.upperBound - light.mirek.lowerBound) * warm)]
        }
        return a
    }

    /// Viser utkastet på de ekte lampene (forhåndsvisning).
    func preview(_ drafts: [String: Draft]) {
        for (id, d) in drafts {
            lights[id]?.on = d.on
            lights[id]?.color = Color(hex: d.hex)
            lights[id]?.brightness = d.brightness
        }
        guard !demo, let c = client else { return }
        let items = drafts.compactMap { id, d in lights[id].map { (id, action(for: $0, d)) } }
        Task {
            for (id, a) in items {
                try? await c.put("light", id, a)
                try? await Task.sleep(nanoseconds: 90_000_000)     // Bridge tåler ca. 10 kommandoer i sekundet
            }
        }
    }

    /// Lagrer en ny scene på Bridge for rommet. Returnerer scene-ID.
    @discardableResult
    func saveScene(name: String, room: HueRoom, drafts: [String: Draft], activate: Bool) async throws -> String {
        let clean = String(name.trimmingCharacters(in: .whitespaces).prefix(32))
        guard !clean.isEmpty else { throw HueError.bad(String(localized: "The scene name must be 1–32 characters.")) }
        if demo {
            let id = UUID().uuidString
            scenes.append(HueScene(id: id, name: clean, groupId: room.id, colors: drafts.values.map { Color(hex: $0.hex) }))
            return id
        }
        guard let c = client else { throw HueError.notConnected }
        let actions: [[String: Any]] = drafts.compactMap { id, d in
            lights[id].map { ["target": ["rid": id, "rtype": "light"], "action": action(for: $0, d)] }
        }
        let body: [String: Any] = ["type": "scene", "metadata": ["name": clean],
                                   "group": ["rid": room.id, "rtype": room.isZone ? "zone" : "room"], "actions": actions]
        let id = try await c.post("scene", body)
        if activate && !id.isEmpty { try? await c.put("scene", id, ["recall": ["action": "active"]]) }
        await refresh()
        return id
    }

    func deleteScene(_ s: HueScene) async {
        scenes.removeAll { $0.id == s.id }
        guard !demo, let c = client else { return }
        try? await c.delete("scene", s.id)
    }

    /// Får lampen til å blinke, så du ser hvilken det er.
    func identify(_ lightId: String) {
        guard !demo, let c = client else { return }
        Task { try? await c.put("light", lightId, ["identify": ["action": "identify"]]) }
    }

    // MARK: effekter i lampene (stearinlys, peis, prisme …)
    func setEffect(_ lightId: String, _ effect: String) {
        lights[lightId]?.effect = effect
        guard !demo, let c = client else { return }
        Task { try? await c.put("light", lightId, ["effects": ["effect": effect], "on": ["on": true]]) }
    }

    func setEffect(room: HueRoom, _ effect: String) {
        for l in lightsIn(room) where effect == "no_effect" || l.effects.contains(effect) { setEffect(l.id, effect) }
    }

    func effectsIn(_ room: HueRoom) -> [String] {
        var seen: [String] = []
        for l in lightsIn(room) { for e in l.effects where e != "no_effect" && !seen.contains(e) { seen.append(e) } }
        return seen
    }
}

enum EffectNames {
    static let en: [String: String] = ["no_effect": "No effect", "candle": "Candle", "fire": "Fireplace", "prism": "Prism",
        "sparkle": "Sparkle", "opal": "Opal", "glisten": "Glisten", "underwater": "Underwater", "cosmos": "Cosmos",
        "sunbeam": "Sunbeam", "enchant": "Enchant"]
    static func name(_ e: String) -> String {
        String(localized: String.LocalizationValue(en[e] ?? e.replacingOccurrences(of: "_", with: " ").capitalized))
    }
}

extension HueStore {
    /// Slår en lampe av/på straks (uten overgang). Brukes av lampesøket; endrer ikke det appen viser.
    func flash(_ id: String, on: Bool, brightness: Double? = nil) async {
        guard !demo, let c = client else { return }
        var body: [String: Any] = ["on": ["on": on], "dynamics": ["duration": 0]]
        if let b = brightness, on { body["dimming"] = ["brightness": max(1, b)] }
        _ = try? await c.put("light", id, body)
    }
}
