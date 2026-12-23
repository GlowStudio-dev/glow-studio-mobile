import Foundation

/// Tidsplaner som lagres på selve Hue Bridge (v1 /schedules) – samme format som PC-appen (schedules.py),
/// så de vises riktig begge steder og virker selv når telefonen og PC-en er av.
struct GlowSchedule: Identifiable, Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case scene, wake, sleep, on, off
        var id: String { rawValue }
        var title: String {
            switch self {
            case .scene: return String(localized: "Scene")
            case .wake: return String(localized: "Wake-up")
            case .sleep: return String(localized: "Wind down")
            case .on: return String(localized: "Turn on")
            case .off: return String(localized: "Turn off")
            }
        }
        var icon: String {
            switch self {
            case .scene: return "photo"
            case .wake: return "sunrise"
            case .sleep: return "moon"
            case .on: return "lightbulb"
            case .off: return "power"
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
        case .off: return ["on": false]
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
        guard let c = client, let obj = try? await c.v1("GET", "/schedules") as? [String: Any] else { return [] }
        return obj.compactMap { id, raw in (raw as? [String: Any]).flatMap { ScheduleCodec.fromV1(id: id, raw: $0, rooms: rooms, scenes: scenes) } }
            .sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
    }

    func saveSchedule(_ s: GlowSchedule) async throws {
        if demo { return }
        guard let c = client, let b = bridge else { throw HueError.notConnected }
        guard let room = rooms.first(where: { $0.id == s.group }), let g = ScheduleCodec.v1Number(room.idV1) else {
            throw HueError.bad(String(localized: "Choose a room."))
        }
        var sceneV1: String?
        if s.kind == .scene {
            guard let sc = scenes.first(where: { $0.id == s.scene }), let v = ScheduleCodec.v1Number(sc.idV1) else {
                throw HueError.bad(String(localized: "Choose a scene."))
            }
            sceneV1 = v
        }
        let body = ScheduleCodec.toV1(s, groupV1: g, sceneV1: sceneV1, key: b.key)
        if s.id.isEmpty {
            _ = try await c.v1("POST", "/schedules", body: body)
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
        guard let g = ScheduleCodec.v1Number(room.idV1) else { throw HueError.bad(String(localized: "Choose a room.")) }
        let m = max(1, min(23 * 60, minutes))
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
        _ = try? await c.v1("DELETE", "/schedules/\(s.id)")
    }
}
