import Foundation

/// Døgnrytme lagret på Bridge (som i PC-appen): fire hvite scener og en smart scene som bytter mellom dem.
/// Den kjører på selve Bridge og vises i Hue-appen.
enum Daylight {
    struct Slot { let key: String; let en: String; let mirek: Int; let bri: Int; let hour: Int?; let minute: Int }
    static let slots = [Slot(key: "morning", en: "Morning", mirek: 300, bri: 80, hour: 6, minute: 30),
                        Slot(key: "day", en: "Day", mirek: 233, bri: 100, hour: 9, minute: 0),
                        Slot(key: "evening", en: "Evening", mirek: 400, bri: 70, hour: nil, minute: 0),     // ved solnedgang
                        Slot(key: "night", en: "Night", mirek: 454, bri: 25, hour: 22, minute: 30)]
    static let week = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]

    static func smartBody(name: String, group: [String: Any], ids: [String: String], sunsetFallback: (Int, Int)?) -> [String: Any] {
        let timeslots: [[String: Any]] = slots.map { s in
            let start: [String: Any]
            if s.hour == nil && sunsetFallback == nil {
                start = ["kind": "sunset"]
            } else {
                let (h, m) = s.hour.map { ($0, s.minute) } ?? sunsetFallback!
                start = ["kind": "time", "time": ["hour": h, "minute": m, "second": 0]]
            }
            return ["start_time": start, "target": ["rid": ids[s.key] ?? "", "rtype": "scene"]]
        }
        return ["type": "smart_scene", "metadata": ["name": String(name.prefix(32))], "group": group,
                "week_timeslots": [["timeslots": timeslots, "recurrence": week]], "transition_duration": 60000]
    }
}

extension HueStore {
    /// Lagrer døgnrytmen på Bridge for rommet. Gamle Glow-døgnrytmer for rommet fjernes først.
    func saveDaylight(room: HueRoom) async throws {
        if demo { return }
        guard let c = client else { throw HueError.notConnected }
        let key = "daylight-\(room.id)"
        if let old = UserDefaults.standard.dictionary(forKey: key) as? [String: String] {
            for (k, id) in old { try? await c.delete(k == "smart" ? "smart_scene" : "scene", id) }
        }
        let group: [String: Any] = ["rid": room.id, "rtype": room.isZone ? "zone" : "room"]
        let ls = lightsIn(room).filter { $0.hasCT || $0.hasColor }
        var ids: [String: String] = [:]
        for s in Daylight.slots {
            let actions: [[String: Any]] = ls.map { l in
                var a: [String: Any] = ["on": ["on": true], "dimming": ["brightness": s.bri]]
                if l.hasCT { a["color_temperature"] = ["mirek": Int(min(l.mirek.upperBound, max(l.mirek.lowerBound, Double(s.mirek))))] }
                return ["target": ["rid": l.id, "rtype": "light"], "action": a]
            }
            ids[s.key] = try await c.post("scene", ["type": "scene", "metadata": ["name": String(localized: "Rhythm") + " · " + String(localized: String.LocalizationValue(s.en))],
                                                    "group": group, "actions": actions])
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        let name = String(localized: "Glow daylight")
        let smart: String
        do { smart = try await c.post("smart_scene", Daylight.smartBody(name: name, group: group, ids: ids, sunsetFallback: nil)) }
        catch { smart = try await c.post("smart_scene", Daylight.smartBody(name: name, group: group, ids: ids, sunsetFallback: (19, 30))) }
        try? await c.put("smart_scene", smart, ["recall": ["action": "activate"]])
        var saved = ids
        saved["smart"] = smart
        UserDefaults.standard.set(saved, forKey: key)
    }

    func removeDaylight(room: HueRoom) async {
        let key = "daylight-\(room.id)"
        guard let old = UserDefaults.standard.dictionary(forKey: key) as? [String: String] else { return }
        if let c = client, !demo {
            for (k, id) in old { try? await c.delete(k == "smart" ? "smart_scene" : "scene", id) }
        }
        UserDefaults.standard.removeObject(forKey: key)
    }

    func hasDaylight(_ room: HueRoom) -> Bool { UserDefaults.standard.dictionary(forKey: "daylight-\(room.id)") != nil }
}
