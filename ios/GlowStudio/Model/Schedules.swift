import Foundation

/// Tidsplaner som lagres på selve Hue Bridge (v1 /schedules) – samme format som PC-appen (schedules.py),
/// så de vises riktig begge steder og virker selv når telefonen og PC-en er av.
struct GlowSchedule: Identifiable, Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case scene, wake, sleep, on, off, timer
        var id: String { rawValue }
        /// Typene man kan velge i redigeringen (tidtaker startes fra egen knapp).
        static var editable: [Kind] { [.scene, .wake, .sleep, .on, .off] }
        /// Lagres som Hue-automasjon (vises i Hue-appen).
        var isHueAutomation: Bool { self == .wake || self == .sleep }
        var title: String {
            switch self {
            case .scene: return String(localized: "Scene")
            case .wake: return String(localized: "Wake-up")
            case .sleep: return String(localized: "Wind down")
            case .on: return String(localized: "Turn on")
            case .off: return String(localized: "Turn off")
            case .timer: return String(localized: "Timer")
            }
        }
        var icon: String {
            switch self {
            case .scene: return "photo"
            case .wake: return "sunrise"
            case .sleep: return "moon"
            case .on: return "lightbulb"
            case .off: return "power"
            case .timer: return "timer"
            }
        }
    }

    var id: String = ""
    var name: String = ""
    var kind: Kind = .scene
    var hour = 7
    var minute = 0
    var days: Set<Int> = Set(0..<7)        // 0 = mandag
    var minutes = 20                       // overgang
    var enabled = true
    var group: String?                     // v2 rom-ID
    var scene: String?                     // v2 scene-ID
    var api = "v1"                         // "v1" = Bridge-tidsplan, "v2" = Hue-automasjon
    var rawConfig: String?                 // v2: konfigurasjonen slik Bridgen har den (JSON), så Hue-appens valg beholdes
    var groups = 1                         // v2: antall rom automasjonen gjelder
    var lastError = ""
    var once = false

    var timeText: String { String(format: "%02d:%02d", hour, minute) }
}

enum ScheduleCodec {
    static let tag = "Glow Studio"
    static let bits = [64, 32, 16, 8, 4, 2, 1]
    static let maxFade = 60

    static func mask(_ days: Set<Int>) -> Int { days.reduce(0) { $0 + bits[$1] } }
    static func days(_ m: Int) -> Set<Int> { Set(bits.indices.filter { m & bits[$0] != 0 }) }

    static func v1Number(_ idV1: String?) -> String? {
        guard let s = idV1, let last = s.split(separator: "/").last else { return nil }
        return String(last)
    }

    static func body(_ s: GlowSchedule, sceneV1: String?) -> [String: Any] {
        let fade = max(0, min(maxFade, s.minutes))
        switch s.kind {
        case .scene:
            var b: [String: Any] = ["scene": sceneV1 ?? ""]
            if fade > 0 { b["transitiontime"] = fade * 600 }
            return b
        case .wake: return ["on": true, "bri": 254, "ct": 300, "transitiontime": max(1, fade) * 600]
        case .sleep: return ["on": false, "transitiontime": max(1, fade) * 600]
        case .on: return ["on": true]
        case .off, .timer: return ["on": false]
        }
    }

    /// Oppvåkning starter `minutes` før ønsket tid (kan flytte dagene én dag bakover).
    static func start(_ s: GlowSchedule) -> (Int, Int, Set<Int>) {
        guard s.kind == .wake else { return (s.hour, s.minute, s.days) }
        var total = s.hour * 60 + s.minute - max(1, min(maxFade, s.minutes))
        var shift = 0
        while total < 0 { total += 1440; shift -= 1 }
        return (total / 60, total % 60, Set(s.days.map { (($0 + shift) % 7 + 7) % 7 }))
    }

    static func toV1(_ s: GlowSchedule, groupV1: String, sceneV1: String?, key: String) -> [String: Any] {
        let (h, m, d) = start(s)
        return ["name": String((s.name.isEmpty ? tag : s.name).prefix(32)),
                "description": tag,
                "command": ["address": "/api/\(key)/groups/\(groupV1)/action", "method": "PUT", "body": body(s, sceneV1: sceneV1)],
                "localtime": String(format: "W%d/T%02d:%02d:00", mask(d), h, m),
                "status": s.enabled ? "enabled" : "disabled",
                "autodelete": false]
    }

    static func fromV1(id: String, raw: [String: Any], rooms: [HueRoom], scenes: [HueScene]) -> GlowSchedule? {
        guard (raw["description"] as? String)?.hasPrefix(tag) == true,
              let cmd = raw["command"] as? [String: Any], let body = cmd["body"] as? [String: Any],
              let lt = raw["localtime"] as? String, let addr = cmd["address"] as? String else { return nil }
        let r = lt.range(of: #"^W(\d+)/T(\d{2}):(\d{2}):\d{2}$"#, options: .regularExpression)
        guard r != nil else { return nil }
        let parts = lt.dropFirst().split(whereSeparator: { "/T:".contains($0) })
        guard parts.count >= 3, let mk = Int(parts[0]), var h = Int(parts[1]), var mi = Int(parts[2]) else { return nil }
        var s = GlowSchedule()
        s.id = id
        s.name = raw["name"] as? String ?? ""
        s.enabled = (raw["status"] as? String ?? "enabled") == "enabled"
        s.minutes = Int(((body["transitiontime"] as? Double) ?? 0) / 600)
        if body["scene"] != nil { s.kind = .scene }
        else if body["on"] as? Bool == true { s.kind = body["transitiontime"] != nil ? .wake : .on }
        else if body["on"] as? Bool == false { s.kind = body["transitiontime"] != nil ? .sleep : .off }
        else { return nil }
        var days = self.days(mk)
        if s.kind == .wake {
            var total = h * 60 + mi + s.minutes
            let shift = total / 1440
            total %= 1440
            h = total / 60; mi = total % 60
            days = Set(days.map { ($0 + shift) % 7 })
        }
        s.hour = h; s.minute = mi; s.days = days
        let gnum = addr.split(separator: "/").dropLast().last.map(String.init)
        s.group = rooms.first { v1Number($0.idV1) == gnum && $0.idV1?.contains("/groups/") == true }?.id
        if let sv = body["scene"] as? String { s.scene = scenes.first { v1Number($0.idV1) == sv }?.id }
        return s
    }

    static func nextRun(_ s: GlowSchedule, from now: Date = Date()) -> Date? {
        guard s.enabled, !s.days.isEmpty else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        for add in 0..<8 {
            guard let day = cal.date(byAdding: .day, value: add, to: now),
                  let cand = cal.date(bySettingHour: s.hour, minute: s.minute, second: 0, of: day) else { continue }
            let wd = (cal.component(.weekday, from: cand) + 5) % 7          // 0 = mandag
            if s.days.contains(wd) && cand > now { return cand }
        }
        return nil
    }
}

extension HueStore {
    func loadSchedules() async -> [GlowSchedule] {
        if demo {
            return [GlowSchedule(id: "d1", name: String(localized: "Wake-up"), kind: .wake, hour: 7, minute: 0, days: Set(0..<5), minutes: 20, group: rooms.first?.id),
                    GlowSchedule(id: "d2", name: String(localized: "Evening glow"), kind: .scene, hour: 19, minute: 30, minutes: 0,
                                 group: rooms.first?.id, scene: scenes.first?.id)]
        }
        guard let c = client else { return [] }
        var out: [GlowSchedule] = []
        if let list = try? await c.get("behavior_script") {
            let sc = HueAutomationCodec.scripts(list)
            automationScripts = sc
            if let inst = try? await c.get("behavior_instance") {
                out += inst.compactMap { HueAutomationCodec.from($0, scripts: sc) }
            }
        }
        if let obj = try? await c.v1("GET", "/schedules") as? [String: Any] {
            out += obj.compactMap { id, raw in (raw as? [String: Any]).flatMap { ScheduleCodec.fromV1(id: id, raw: $0, rooms: rooms, scenes: scenes) } }
        }
        return out.sorted { ($0.kind == .timer ? -1 : $0.hour * 60 + $0.minute) < ($1.kind == .timer ? -1 : $1.hour * 60 + $1.minute) }
    }

    private func scriptId(_ kind: GlowSchedule.Kind) async throws -> String {
        guard let c = client else { throw HueError.notConnected }
        if automationScripts.isEmpty { automationScripts = HueAutomationCodec.scripts((try? await c.get("behavior_script")) ?? []) }
        guard let id = automationScripts[kind] else {
            throw HueError.bad(String(localized: "The Bridge doesn't have this automation. Update the Bridge in the Hue app."))
        }
        return id
    }

    func setScheduleEnabled(_ s: GlowSchedule, _ on: Bool) async throws {
        if demo { return }
        guard let c = client, !s.id.isEmpty else { throw HueError.notConnected }
        if s.api == "v2" { try await c.put("behavior_instance", s.id, ["enabled": on]) }
        else { _ = try await c.v1("PUT", "/schedules/\(s.id)", body: ["status": on ? "enabled" : "disabled"]) }
    }

    func saveSchedule(_ s: GlowSchedule) async throws {
        if demo { return }
        guard let c = client, let b = bridge else { throw HueError.notConnected }
        guard let room = rooms.first(where: { $0.id == s.group }) else { throw HueError.bad(String(localized: "Choose a room.")) }
        if s.kind.isHueAutomation {
            let cfg = HueAutomationCodec.config(s, room: room)
            let name = String((s.name.isEmpty ? ScheduleCodec.tag : s.name).prefix(32))
            if s.api == "v2" && !s.id.isEmpty {
                try await c.put("behavior_instance", s.id, ["enabled": s.enabled, "metadata": ["name": name], "configuration": cfg])
            } else {
                let sid = try await scriptId(s.kind)
                try await c.post("behavior_instance", ["type": "behavior_instance", "script_id": sid,
                                                       "enabled": s.enabled, "metadata": ["name": name], "configuration": cfg])
                if s.api == "v1" && !s.id.isEmpty { _ = try? await c.v1("DELETE", "/schedules/\(s.id)") }
            }
            return
        }
        guard let g = ScheduleCodec.v1Number(room.idV1) else { throw HueError.bad(String(localized: "Choose a room.")) }
        var sceneV1: String?
        if s.kind == .scene {
            guard let sc = scenes.first(where: { $0.id == s.scene }), let v = ScheduleCodec.v1Number(sc.idV1) else {
                throw HueError.bad(String(localized: "Choose a scene."))
            }
            sceneV1 = v
        }
        let body = ScheduleCodec.toV1(s, groupV1: g, sceneV1: sceneV1, key: b.key)
        if s.id.isEmpty || s.api == "v2" {
            _ = try await c.v1("POST", "/schedules", body: body)
            if s.api == "v2" && !s.id.isEmpty { try? await c.delete("behavior_instance", s.id) }
        } else {
            var upd = body
            upd.removeValue(forKey: "autodelete")
            _ = try await c.v1("PUT", "/schedules/\(s.id)", body: upd)
        }
    }

    /// Tidtaker: slår rommet av om `minutes` minutter. Kjører på Bridgen (virker selv om telefonen er av) og sletter seg selv etterpå.
    func startTimer(room: HueRoom, minutes: Int) async throws {
        if demo { return }
        guard let c = client, let b = bridge else { throw HueError.notConnected }
        let m = max(1, min(23 * 60, minutes))
        let name = String(String(String(localized: "Timer") + " · " + room.name).prefix(32))
        // Hue-automasjon først (vises i Hue-appen), ellers Bridgens enkle tidsplan.
        if let sid = try? await scriptId(.timer),
           (try? await c.post("behavior_instance", ["type": "behavior_instance", "script_id": sid, "enabled": true, "metadata": ["name": name],
                                                    "configuration": ["duration": ["seconds": m * 60], "end_state": "turn_off",
                                                                      "where": HueAutomationCodec.whereList(room)]])) != nil {
            return
        }
        guard let g = ScheduleCodec.v1Number(room.idV1) else { throw HueError.bad(String(localized: "Choose a room.")) }
        let body: [String: Any] = [
            "name": String(String(localized: "Timer") + " · " + room.name).prefix(32).description,
            "description": ScheduleCodec.tag + " timer",
            "command": ["address": "/api/\(b.key)/groups/\(g)/action", "method": "PUT", "body": ["on": false, "transitiontime": 50]],
            "localtime": String(format: "PT%02d:%02d:00", m / 60, m % 60),
            "autodelete": true,
        ]
        _ = try await c.v1("POST", "/schedules", body: body)
    }

    func deleteSchedule(_ s: GlowSchedule) async {
        guard !demo, let c = client, !s.id.isEmpty else { return }
        if s.api == "v2" { try? await c.delete("behavior_instance", s.id) }
        else { _ = try? await c.v1("DELETE", "/schedules/\(s.id)") }
    }
}


/// Vekking, leggetid og tidtaker som Bridgens egne automasjoner (behavior_instance) – samme format som Hue-appen,
/// så de vises og kan endres der også. Scene/lys på/lys av til fast tid har ingen offentlig mal og bruker v1.
enum HueAutomationCodec {
    static let week = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    static let wakeScript = "ff8957e3-2eb9-4699-a0c8-ad2cb3ede704"
    static let timerScript = "e73bc72d-96b1-46f8-aa57-729861f80c78"

    static func scripts(_ list: [[String: Any]]) -> [GlowSchedule.Kind: String] {
        var out: [GlowSchedule.Kind: String] = [.wake: wakeScript, .timer: timerScript]
        for s in list {
            guard let id = s["id"] as? String else { continue }
            let name = ((s["metadata"] as? [String: Any])?["name"] as? String ?? "").lowercased()
            if name.contains("wake") { out[.wake] = id }
            else if name.contains("sleep") { out[.sleep] = id }
            else if name.hasPrefix("timer") { out[.timer] = id }
        }
        return out
    }

    static func whereList(_ room: HueRoom) -> [[String: Any]] {
        [["group": ["rid": room.id, "rtype": room.isZone ? "zone" : "room"]]]
    }

    static func config(_ s: GlowSchedule, room: HueRoom) -> [String: Any] {
        var cfg: [String: Any] = [:]
        if let raw = s.rawConfig, let d = raw.data(using: .utf8),
           let old = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { cfg = old }
        var when = cfg["when"] as? [String: Any] ?? [:]
        when["recurrence_days"] = s.days.sorted().map { week[$0] }
        when["time_point"] = ["type": "time", "time": ["hour": s.hour, "minute": s.minute]]
        cfg["when"] = when
        let oldWhere = cfg["where"] as? [[String: Any]] ?? []
        if ((oldWhere.first?["group"] as? [String: Any])?["rid"] as? String) != room.id { cfg["where"] = whereList(room) }
        let fade = max(1, min(ScheduleCodec.maxFade, s.minutes)) * 60
        if s.kind == .wake {
            cfg["fade_in_duration"] = ["seconds": fade]
            if cfg["end_brightness"] == nil { cfg["end_brightness"] = 100.0 }
            if cfg["style"] == nil { cfg["style"] = "sunrise" }
        } else {
            cfg["fade_out_duration"] = ["seconds": fade]
            if cfg["end_state"] == nil { cfg["end_state"] = "turn_off" }
            if cfg["style"] == nil { cfg["style"] = "basic" }
        }
        return cfg
    }

    static func from(_ inst: [String: Any], scripts: [GlowSchedule.Kind: String]) -> GlowSchedule? {
        guard let id = inst["id"] as? String, let sid = inst["script_id"] as? String,
              let kind = scripts.first(where: { $0.value == sid })?.key else { return nil }
        let cfg = inst["configuration"] as? [String: Any] ?? [:]
        let wh = cfg["where"] as? [[String: Any]] ?? []
        var s = GlowSchedule()
        s.id = id; s.api = "v2"; s.kind = kind
        s.name = (inst["metadata"] as? [String: Any])?["name"] as? String ?? ""
        s.enabled = inst["enabled"] as? Bool ?? true
        s.group = (wh.first?["group"] as? [String: Any])?["rid"] as? String
        s.groups = max(1, wh.count)
        s.lastError = inst["last_error"] as? String ?? ""
        if let d = try? JSONSerialization.data(withJSONObject: cfg) { s.rawConfig = String(data: d, encoding: .utf8) }
        if kind == .timer {
            let secs = ((cfg["duration"] as? [String: Any])?["seconds"] as? NSNumber)?.intValue ?? 0
            s.minutes = max(1, Int((Double(secs) / 60).rounded())); s.days = []; s.hour = 0; s.minute = 0
            return s
        }
        let when = cfg["when"] as? [String: Any] ?? [:]
        guard let t = (when["time_point"] as? [String: Any])?["time"] as? [String: Any],
              let h = (t["hour"] as? NSNumber)?.intValue else { return nil }
        s.hour = h; s.minute = (t["minute"] as? NSNumber)?.intValue ?? 0
        let rd = (when["recurrence_days"] as? [String]) ?? []
        s.once = rd.isEmpty
        s.days = rd.isEmpty ? Set(0..<7) : Set(rd.compactMap { week.firstIndex(of: $0) })
        let fk = kind == .wake ? "fade_in_duration" : "fade_out_duration"
        let secs = ((cfg[fk] as? [String: Any])?["seconds"] as? NSNumber)?.intValue ?? 0
        s.minutes = max(1, Int((Double(secs) / 60).rounded()))
        return s
    }
}
