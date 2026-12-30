import SwiftUI
import UIKit

/// Ekstrafunksjoner (samme som PC-appen, extras.py): ferie-modus, scene fra bilde, smart fargefordeling,
/// lampeveiviser (oppstart, bytt ut lampe, hvitt lys, finn lamper), gradient-lamper, Hue-appens automasjoner
/// og kopiering av scener mellom rom.
enum Extras {
    // MARK: ferie-modus – lagres som Bridge-tidsplaner med tilfeldig tid (virker uten telefon)
    static let vacationTag = "Glow Studio ferie"

    static func randomLocaltime(hour: Int, minute: Int, spread: Int) -> String {
        let s = max(0, min(90, spread))
        var out = String(format: "W127/T%02d:%02d:00", hour, minute)
        if s > 0 { out += String(format: "A%02d:%02d:00", s / 60, s % 60) }
        return out
    }

    static func vacationBodies(groups: [String], key: String, on: (Int, Int), off: (Int, Int), spread: Int) -> [[String: Any]] {
        var out: [[String: Any]] = []
        for (i, g) in groups.enumerated() {
            let start = (on.0 * 60 + on.1 + (i * 7) % 40) % 1440          // hvert rom litt forskjellig
            let stop = (off.0 * 60 + off.1 + (i * 11) % 45) % 1440
            out.append(["name": "Ferie på \(i + 1)", "description": vacationTag,
                        "command": ["address": "/api/\(key)/groups/\(g)/action", "method": "PUT",
                                    "body": ["on": true, "bri": 178, "ct": 370, "transitiontime": 20]],
                        "localtime": randomLocaltime(hour: start / 60, minute: start % 60, spread: spread),
                        "status": "enabled", "autodelete": false])
            out.append(["name": "Ferie av \(i + 1)", "description": vacationTag,
                        "command": ["address": "/api/\(key)/groups/\(g)/action", "method": "PUT",
                                    "body": ["on": false, "transitiontime": 30]],
                        "localtime": randomLocaltime(hour: stop / 60, minute: stop % 60, spread: spread),
                        "status": "enabled", "autodelete": false])
        }
        return out
    }

    static func vacationIds(_ schedules: [String: Any]) -> [String] {
        schedules.compactMap { id, raw in ((raw as? [String: Any])?["description"] as? String) == vacationTag ? id : nil }
    }

    /// Gruppene (v1-nummer) som har ferie-modus på.
    static func vacationGroups(_ schedules: [String: Any]) -> [String] {
        var out: [String] = []
        for id in vacationIds(schedules) {
            guard let raw = schedules[id] as? [String: Any], let addr = (raw["command"] as? [String: Any])?["address"] as? String else { continue }
            let parts = addr.split(separator: "/")
            if let i = parts.firstIndex(of: "groups"), parts.indices.contains(i + 1) {
                let g = String(parts[i + 1])
                if !out.contains(g) { out.append(g) }
            }
        }
        return out
    }

    // MARK: scene fra bilde
    /// De viktigste fargene i et bilde (hex), mest fargerike og vanligste først.
    static func imagePalette(_ image: UIImage, count n: Int = 5) -> [String] {
        let size = 64
        guard let cg = image.cgImage else { return ["FFC46B"] }
        var data = [UInt8](repeating: 0, count: size * size * 4)
        guard let ctx = CGContext(data: &data, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return ["FFC46B"] }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))
        var px: [SIMD3<Double>] = []
        for i in stride(from: 0, to: data.count, by: 4) {
            let p = SIMD3(Double(data[i]), Double(data[i + 1]), Double(data[i + 2]))
            if max(p.x, p.y, p.z) / 255 < 0.12 { continue }          // nesten svart teller ikke
            px.append(p)
        }
        return palette(px, count: n)
    }

    static func palette(_ px: [SIMD3<Double>], count n: Int) -> [String] {
        guard !px.isEmpty else { return ["FFC46B"] }
        func d(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { let x = a - b; return (x * x).sum() }
        var rng = SeededRandom(1)
        var centers = [px[0]]
        while centers.count < min(n, px.count) {                        // k-means++
            let dist = px.map { p in centers.map { d(p, $0) }.min() ?? 0 }
            let tot = max(1, dist.reduce(0, +))
            var x = Double.random(in: 0..<tot, using: &rng)
            var pick = px.last!
            for (p, dd) in zip(px, dist) { x -= dd; if x <= 0 { pick = p; break } }
            centers.append(pick)
        }
        var groups: [[SIMD3<Double>]] = []
        for _ in 0..<12 {
            groups = Array(repeating: [], count: centers.count)
            for p in px {
                let i = centers.indices.min { d(p, centers[$0]) < d(p, centers[$1]) } ?? 0
                groups[i].append(p)
            }
            centers = centers.indices.map { i in groups[i].isEmpty ? centers[i] : groups[i].reduce(SIMD3<Double>(), +) / Double(groups[i].count) }
        }
        var scored: [(Double, String)] = []
        for (c, g) in zip(centers, groups) {
            let hexRaw = String(format: "%02X%02X%02X", Int(c.x), Int(c.y), Int(c.z))
            let (h, s, _) = Generator.hsv(hexRaw)
            scored.append((Double(g.count) * (0.35 + s), Generator.hex(h, min(1, s * 1.25 + 0.1), 1)))
        }
        var out: [String] = []
        for (_, hx) in scored.sorted(by: { $0.0 > $1.0 }) {
            let v = rgb(hx)
            if out.allSatisfy({ d(rgb($0), v) > 1600 }) { out.append(hx) }
        }
        return Array(out.prefix(n))
    }

    static func rgb(_ hex: String) -> SIMD3<Double> {
        let v = UInt32(hex.prefix(6), radix: 16) ?? 0
        return SIMD3(Double((v >> 16) & 255), Double((v >> 8) & 255), Double(v & 255))
    }

    static func paletteDrafts(_ lights: [HueLight], colors: [String], brightness: Double = 70) -> [String: Draft] {
        let cols = colors.isEmpty ? ["FFC46B"] : colors
        var out: [String: Draft] = [:]
        for (i, l) in lights.sorted(by: { $0.name < $1.name }).enumerated() {
            let hx = cols[i % cols.count]
            let (_, s, v) = Generator.hsv(hx)
            out[l.id] = Draft(hex: hx, brightness: max(5, min(100, brightness * (0.85 + 0.3 * v) - 10 * (1 - s))))
        }
        return out
    }

    // MARK: smart fargefordeling – fargene glir fra den ene siden av rommet til den andre (etter Min bolig)
    static func lampPositions() -> [String: (Double, Double)] {
        let f = HomeStore.docs.appendingPathComponent("home_plan.json")
        guard let plan = try? JSONDecoder().decode(HomePlan.self, from: Data(contentsOf: f)) else { return [:] }
        var out: [String: (Double, Double)] = [:]
        for fl in plan.floors { for l in fl.lamps { out[l.lid] = (l.x, l.y) } }
        return out
    }

    static func spatial(_ drafts: [String: Draft], positions: [String: (Double, Double)]) -> [String: Draft] {
        let placed = drafts.keys.filter { positions[$0] != nil }
        guard placed.count >= 2 else { return drafts }
        let xs = placed.map { positions[$0]!.0 }, ys = placed.map { positions[$0]!.1 }
        let cx = xs.reduce(0, +) / Double(xs.count), cy = ys.reduce(0, +) / Double(ys.count)
        var sxx = 0.0, syy = 0.0, sxy = 0.0
        for (x, y) in zip(xs, ys) { sxx += (x - cx) * (x - cx); syy += (y - cy) * (y - cy); sxy += (x - cx) * (y - cy) }
        let ang = 0.5 * atan2(2 * sxy, sxx - syy)
        let ax = cos(ang), ay = sin(ang)
        var proj: [String: Double] = [:]
        for l in placed { proj[l] = (positions[l]!.0 - cx) * ax + (positions[l]!.1 - cy) * ay }
        let lo = proj.values.min() ?? 0, hi = proj.values.max() ?? 0
        let cols = Array(Set(placed.map { drafts[$0]!.hex })).sorted { Generator.hsv($0).0 < Generator.hsv($1).0 }
        var out = drafts
        for l in placed {
            let t = hi == lo ? 0 : (proj[l]! - lo) / (hi - lo)
            var hx = cols[0]
            if cols.count > 1 {
                let pos = t * Double(cols.count - 1)
                let i = min(cols.count - 2, Int(pos))
                hx = LiveFx.mix(cols[i], cols[i + 1], pos - Double(i))
            }
            out[l]?.hex = hx
        }
        return out
    }

    // MARK: Hue-appens automasjoner
    struct HueAutomation: Identifiable {
        let id: String
        var name: String
        var kind: String?          // oversatt type (Tidsplan, Naturlig lys …), nil når den ikke sier noe nyttig
        var enabled: Bool
        var group: String?
        var groups = 1
        var when: String           // «19:30», «Solnedgang – Soloppgang» …
        var days: Set<Int> = Set(0..<7)
        var icon = "sparkles"
        var refs: [String: Set<String>] = [:]   // alt automasjonen peker på: rtype -> id-er (rom, soner, lamper, scener)
        var sunEditable = false                  // Hue-skriptet «Schedule» (som Utelys) – kan endres i Glow
    }

    /// Finner alle {rid, rtype} i oppsettet til en automasjon (rom, soner, lamper og scener den bruker).
    static func references(_ v: Any, into out: inout [String: Set<String>]) {
        if let d = v as? [String: Any] {
            if let rid = d["rid"] as? String, let rt = d["rtype"] as? String { out[rt, default: []].insert(rid) }
            for x in d.values { references(x, into: &out) }
        } else if let a = v as? [Any] { for x in a { references(x, into: &out) } }
    }

    /// Hue-appens egne navn på automasjonstypene, oversatt. nil = intern eller ukjent (vises ikke som type).
    static func scriptName(_ raw: String) -> String? {
        switch raw.lowercased() {
        case "basic goto scene": return String(localized: "Scene at a set time")
        case "schedule": return String(localized: "Schedule")
        case "natural light": return String(localized: "Natural light")
        case "coming home": return String(localized: "Coming home")
        case "leaving home": return String(localized: "Leaving home")
        case "timers", "countdown timer": return String(localized: "Timer")
        case "lights out": return String(localized: "Lights off")
        default: return nil
        }
    }

    /// Hue sine interne automasjoner som ikke skal vises (f.eks. lyset etter Entertainment-strømming).
    static func isInternal(_ script: String, _ name: String) -> Bool {
        let s = script.lowercased(), n = name.lowercased()
        return s.contains("streaming") || n.contains("streaming") || (n.contains("_") && !n.contains(" "))
    }

    static func timeText(_ tp: [String: Any]) -> String {
        switch tp["type"] as? String {
        case "time":
            let t = tp["time"] as? [String: Any] ?? [:]
            return String(format: "%02d:%02d", t["hour"] as? Int ?? 0, t["minute"] as? Int ?? 0)
        case "sunset", "sunrise":
            let off = (tp["offset"] as? [String: Any])?["minutes"] as? Int ?? 0
            var text = (tp["type"] as? String == "sunset") ? String(localized: "Sunset") : String(localized: "Sunrise")
            if off != 0 { text += " \(off > 0 ? "+" : "−")\(abs(off)) min" }
            return text
        default: return ""
        }
    }

    static let weekdays = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]

    /// Alle automasjoner fra Hue-appen som ikke er vekking/leggetid/tidtaker (de vises allerede) eller hører til en bryter/sensor.
    static func hueAutomations(instances: [[String: Any]], scripts: [[String: Any]], known: Set<String>) -> [HueAutomation] {
        instances.compactMap { inst in
            guard let id = inst["id"] as? String, !known.contains(id) else { return nil }
            let cfg = inst["configuration"] as? [String: Any] ?? [:]
            // brytere har egen side; sensorer som styrer lys (f.eks. utelys bare fra solnedgang til soloppgang) vises her
            if cfg["buttons"] != nil || (cfg["device"] != nil && cfg["motion_sensor"] == nil && cfg["source"] == nil && cfg["when"] == nil && cfg["when_extended"] == nil) { return nil }
            let sensor = cfg["motion_sensor"] != nil || cfg["source"] != nil || cfg["settings"] != nil
            let sid = inst["script_id"] as? String
            let script = scripts.first { $0["id"] as? String == sid }
            let sname = ((script?["metadata"] as? [String: Any])?["name"] as? String) ?? ""
            let lname = sname.lowercased()
            if lname.contains("wake") || lname.contains("sleep") || lname.hasPrefix("timer") { return nil }
            let iname = ((inst["metadata"] as? [String: Any])?["name"] as? String) ?? ""
            if isInternal(sname, iname) { return nil }
            let whereList = cfg["where"] as? [[String: Any]] ?? []
            let groups = whereList.compactMap { ($0["group"] as? [String: Any])?["rid"] as? String }
            let when = cfg["when"] as? [String: Any] ?? cfg["when_extended"] as? [String: Any] ?? [:]
            let start = when["time_point"] as? [String: Any] ?? ((when["start_at"] as? [String: Any])?["time_point"] as? [String: Any]) ?? [:]
            let end = (when["end_at"] as? [String: Any])?["time_point"] as? [String: Any] ?? [:]
            var text = timeText(start)
            let endText = timeText(end)
            if !endText.isEmpty { text += (text.isEmpty ? "" : " – ") + endText }
            let rd = (when["recurrence_days"] as? [String]) ?? []
            let days = Set(rd.compactMap { weekdays.firstIndex(of: $0) })
            let isSun = ["sunset", "sunrise"].contains(start["type"] as? String ?? "") || ["sunset", "sunrise"].contains(end["type"] as? String ?? "")
            let icon = sensor ? "sensor.fill" : isSun ? "sunset.fill" : lname.contains("natural") ? "sun.max.fill" : lname.contains("home") ? "house.fill"
                : iname.lowercased().contains("tilstede") || lname.contains("presence") ? "person.fill.questionmark" : "sparkles"
            return HueAutomation(id: id, name: iname.isEmpty ? (scriptName(sname) ?? String(localized: "Hue automation")) : iname,
                                 kind: scriptName(sname) ?? (sensor ? String(localized: "Motion sensor") : nil), enabled: inst["enabled"] as? Bool ?? true, group: groups.first,
                                 groups: max(1, groups.count), when: text, days: days.isEmpty ? Set(0..<7) : days, icon: icon,
                                 refs: { var r: [String: Set<String>] = [:]; references(cfg, into: &r); return r }(),
                                 sunEditable: lname == "schedule" && cfg["when_extended"] != nil && cfg["what"] != nil)
        }
    }

    // MARK: lampeveiviser
    static let powerupPresets: [(String, String)] = [
        ("powerfail", String(localized: "As before the power cut (same colour and brightness)")),
        ("last_on_state", String(localized: "Off or on as before")),
        ("safety", String(localized: "Normal white light (Hue default)")),
    ]

    /// Scener der den gamle lampen er med: den nye får samme innstilling.
    static func replacePlan(scenes: [[String: Any]], old: String, new: String) -> [(String, [[String: Any]])] {
        scenes.compactMap { s in
            guard let id = s["id"] as? String, let acts = s["actions"] as? [[String: Any]],
                  let o = acts.first(where: { ($0["target"] as? [String: Any])?["rid"] as? String == old }) else { return nil }
            var out = acts.filter { let r = ($0["target"] as? [String: Any])?["rid"] as? String; return r != old && r != new }
            out.append(["target": ["rid": new, "rtype": "light"], "action": o["action"] ?? [:]])
            return (id, out)
        }
    }

    static func serials(_ text: String) -> [String] {
        var out: [String] = []
        let ns = text as NSString
        let re = try? NSRegularExpression(pattern: "[0-9A-Fa-f]{6}")
        for m in re?.matches(in: text, range: NSRange(location: 0, length: ns.length)) ?? [] {
            let s = ns.substring(with: m.range).uppercased()
            if !out.contains(s) { out.append(s) }
        }
        return Array(out.prefix(10))
    }

    /// QR-koden på Hue-produkter: «HUE:Z:<installasjonskode> M:<MAC> D:<serienummer> …».
    struct HueQR: Equatable, Identifiable {
        var id: String { mac ?? serial ?? raw }
        let raw: String
        var installCode: String?
        var mac: String?
        var serial: String?
    }
    static func parseHueQR(_ text: String) -> HueQR? {
        let t = text.uppercased()
        guard t.hasPrefix("HUE:") else { return nil }
        func field(_ key: String) -> String? {
            guard let r = t.range(of: "(^|[ :])\(key):([0-9A-F]+)", options: .regularExpression) else { return nil }
            let part = t[r]
            return part.split(separator: ":").last.map(String.init)
        }
        var q = HueQR(raw: text)
        q.installCode = field("Z")
        q.mac = field("M")
        if let d = field("D"), d.count == 6 { q.serial = d }
        return (q.installCode != nil || q.serial != nil) ? q : nil
    }

    /// En enhet Bridge nettopp har funnet (lampe eller tilbehør).
    struct NewDevice: Identifiable, Equatable {
        let id: String
        var name: String
        var product: String
        var isLight: Bool
        var lightId: String?
    }
}

extension HueStore {
    // MARK: ferie-modus
    func vacationStatus() async -> [String] {
        guard !demo, let c = client, let obj = try? await c.v1("GET", "/schedules") as? [String: Any] else { return demoVacation }
        return Extras.vacationGroups(obj)
    }

    func startVacation(rooms: [HueRoom], on: (Int, Int), off: (Int, Int), spread: Int) async throws {
        let nums = rooms.compactMap { ScheduleCodec.v1Number($0.idV1) }
        if demo { demoVacation = nums; return }
        guard let c = client, let b = bridge else { throw HueError.notConnected }
        await stopVacation()
        for body in Extras.vacationBodies(groups: nums, key: b.key, on: on, off: off, spread: spread) {
            _ = try await c.v1("POST", "/schedules", body: body)
        }
    }

    func stopVacation() async {
        if demo { demoVacation = []; return }
        guard let c = client, let obj = try? await c.v1("GET", "/schedules") as? [String: Any] else { return }
        for id in Extras.vacationIds(obj) { _ = try? await c.v1("DELETE", "/schedules/\(id)") }
    }

    // MARK: Hue-appens automasjoner
    func loadHueAutomations() async -> [Extras.HueAutomation] {
        if demo {
            return [Extras.HueAutomation(id: "demo-ute", name: String(localized: "Outdoor lights"), kind: String(localized: "Scene at a set time"),
                                         enabled: true, group: rooms.first?.id, when: String(localized: "Sunset") + " −15 min")]
        }
        guard let c = client else { return [] }
        let inst = (try? await c.get("behavior_instance")) ?? []
        let scripts = (try? await c.get("behavior_script")) ?? []
        // tidsplaner og rutiner som allerede vises i lista over (vekking, leggetid, tidtaker …)
        let known = Set((await loadSchedules()).filter { $0.api == "v2" }.map(\.id))
        var out = Extras.hueAutomations(instances: inst, scripts: scripts, known: known)
        // eldre rutiner fra Hue-appen ligger som v1-tidsplaner (f.eks. «Utelys» ved solnedgang)
        if let obj = try? await c.v1("GET", "/schedules") as? [String: Any] {
            for (id, raw) in obj {
                guard let r = raw as? [String: Any], let name = r["name"] as? String else { continue }
                let desc = (r["description"] as? String) ?? ""
                if desc.hasPrefix(ScheduleCodec.tag) || desc == Extras.vacationTag || desc.lowercased().contains("glow") { continue }
                if Extras.isInternal("", name) { continue }
                let lt = (r["localtime"] as? String) ?? ""
                var when = ""
                if let t = lt.range(of: #"T(\d{2}):(\d{2})"#, options: .regularExpression) { when = String(lt[t].dropFirst().prefix(5)) }
                out.append(Extras.HueAutomation(id: "v1:" + id, name: name, kind: String(localized: "Schedule"),
                                                enabled: (r["status"] as? String) != "disabled", group: nil, when: when, icon: "clock.fill"))
            }
        }
        return out
    }

    func setHueAutomation(_ id: String, enabled: Bool) async {
        guard !demo, let c = client else { return }
        if id.hasPrefix("v1:") {
            _ = try? await c.v1("PUT", "/schedules/\(id.dropFirst(3))", body: ["status": enabled ? "enabled" : "disabled"])
            return
        }
        try? await c.put("behavior_instance", id, ["enabled": enabled])
    }

    /// Bytter scenen en Hue-automasjon slår på (f.eks. «Honolulu» i Utelys) – overalt i oppsettet der den gamle står.
    // MARK: sol opp / ned (Hue-skriptet «Schedule», samme som Utelys i Hue-appen) – likt Windows-appen
    struct SunPoint: Equatable { var kind = "sunset"; var hour = 22; var minute = 0; var offset = 0 }
    struct SunPlan { var name = ""; var groupId = ""; var sceneId = ""; var start = SunPoint(); var end: SunPoint? = SunPoint(kind: "sunrise"); var days = Set(0..<7) }

    private static func timePoint(_ p: SunPoint) -> [String: Any] {
        if p.kind == "time" { return ["type": "time", "time": ["hour": p.hour, "minute": p.minute]] }
        var tp: [String: Any] = ["type": p.kind]
        if p.offset != 0 { tp["offset"] = ["minutes": p.offset] }   // bare en forskyvning laget i Hue-appen beholdes
        return tp
    }
    private static func sunPoint(_ tp: [String: Any]?) -> SunPoint? {
        guard let tp, let k = tp["type"] as? String else { return nil }
        let t = tp["time"] as? [String: Any] ?? [:]
        return SunPoint(kind: k, hour: t["hour"] as? Int ?? 22, minute: t["minute"] as? Int ?? 0,
                        offset: (tp["offset"] as? [String: Any])?["minutes"] as? Int ?? 0)
    }

    func loadSunPlan(_ id: String) async throws -> SunPlan {
        guard let c = client, let inst = try await c.get("behavior_instance").first(where: { $0["id"] as? String == id }) else {
            throw HueError.bad(String(localized: "Could not save"))
        }
        let cfg = inst["configuration"] as? [String: Any] ?? [:]
        let what = (cfg["what"] as? [[String: Any]])?.first ?? [:]
        let w = cfg["when_extended"] as? [String: Any] ?? [:]
        var p = SunPlan()
        p.name = ((inst["metadata"] as? [String: Any])?["name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        p.groupId = (what["group"] as? [String: Any])?["rid"] as? String ?? ""
        p.sceneId = (what["recall"] as? [String: Any])?["rid"] as? String ?? ""
        p.start = Self.sunPoint((w["start_at"] as? [String: Any])?["time_point"] as? [String: Any]) ?? SunPoint()
        p.end = Self.sunPoint((w["end_at"] as? [String: Any])?["time_point"] as? [String: Any])
        let d = Set(((w["recurrence_days"] as? [String]) ?? []).compactMap { Extras.weekdays.firstIndex(of: $0) })
        p.days = d.isEmpty ? Set(0..<7) : d
        return p
    }

    /// Lagrer på Bridge (virker selv om telefonen er av, og vises i Hue-appen). id = nil: ny.
    func saveSunPlan(_ p: SunPlan, id: String?) async throws {
        guard !demo, let c = client else { return }
        guard let g = rooms.first(where: { $0.id == p.groupId }) else { throw HueError.bad(String(localized: "Could not save")) }
        var cfg: [String: Any] = [:]
        if let id, let inst = try await c.get("behavior_instance").first(where: { $0["id"] as? String == id }) {
            cfg = inst["configuration"] as? [String: Any] ?? [:]
        }
        let ref: [String: Any] = ["rid": g.id, "rtype": g.isZone ? "zone" : "room"]
        cfg["where"] = [["group": ref]]
        cfg["what"] = [["group": ref, "recall": ["rid": p.sceneId, "rtype": "scene"]]]
        var when = cfg["when_extended"] as? [String: Any] ?? [:]
        when["start_at"] = ["time_point": Self.timePoint(p.start)]
        if let e = p.end { when["end_at"] = ["time_point": Self.timePoint(e)] } else { when.removeValue(forKey: "end_at") }
        when["recurrence_days"] = p.days.sorted().map { Extras.weekdays[$0] }
        cfg["when_extended"] = when
        cfg.removeValue(forKey: "when")
        if let id {
            try await c.put("behavior_instance", id, ["configuration": cfg, "metadata": ["name": p.name]])
        } else {
            let scripts = try await c.get("behavior_script")
            guard let sid = scripts.first(where: { (($0["metadata"] as? [String: Any])?["name"] as? String)?.lowercased() == "schedule" })?["id"] as? String else {
                throw HueError.bad(String(localized: "Could not find the Hue schedule on the Bridge."))
            }
            _ = try await c.post("behavior_instance", ["type": "behavior_instance", "script_id": sid, "enabled": true,
                                                      "metadata": ["name": p.name], "configuration": cfg])
        }
    }

    func setHueAutomationScene(_ id: String, from old: String, to new: String) async throws {
        guard !demo, let c = client, !id.hasPrefix("v1:") else { return }
        guard let inst = try await c.get("behavior_instance").first(where: { $0["id"] as? String == id }),
              let cfg = inst["configuration"] else { throw HueError.bad(String(localized: "Could not save")) }
        func swap(_ v: Any) -> Any {
            if var d = v as? [String: Any] {
                if d["rtype"] as? String == "scene", d["rid"] as? String == old { d["rid"] = new; return d }
                for (k, x) in d { d[k] = swap(x) }
                return d
            }
            if let a = v as? [Any] { return a.map(swap) }
            return v
        }
        try await c.put("behavior_instance", id, ["configuration": swap(cfg)])
    }

    // MARK: kopier scene til et annet rom
    /// Bridge krever at paletten har alle tre listene (farge, lysstyrke, hvit) – også når en er tom –
    /// og at hver farge har lysstyrke. Ellers avvises hele scenen («missing dimming, color_temperature»).
    static func cleanPalette(_ pal: [String: Any]) -> [String: Any]? {
        let colors: [[String: Any]] = (pal["color"] as? [[String: Any]] ?? []).compactMap { c in
            guard let col = c["color"] else { return nil }
            return ["color": col, "dimming": c["dimming"] ?? ["brightness": 70.0]]
        }
        let cts: [[String: Any]] = (pal["color_temperature"] as? [[String: Any]] ?? []).compactMap { c in
            guard let ct = c["color_temperature"] else { return nil }
            return ["color_temperature": ct, "dimming": c["dimming"] ?? ["brightness": 70.0]]
        }
        guard !colors.isEmpty || !cts.isEmpty else { return nil }
        let dim = (pal["dimming"] as? [[String: Any]]).flatMap { $0.isEmpty ? nil : $0 } ?? [["brightness": 70.0]]
        return ["color": colors, "color_temperature": cts, "dimming": dim]
    }

    func copyScene(_ s: HueScene, to room: HueRoom) async throws {
        let targets = lightsIn(room).sorted { $0.name < $1.name }
        guard !targets.isEmpty else { throw HueError.bad(String(localized: "The room has no lights.")) }
        if demo {
            scenes.append(HueScene(id: UUID().uuidString, name: s.name, groupId: room.id, colors: s.colors))
            return
        }
        guard let c = client else { throw HueError.notConnected }
        guard let raw = try await c.get("scene").first(where: { $0["id"] as? String == s.id }) else { throw HueError.bad("scene") }
        var src = (raw["actions"] as? [[String: Any]] ?? []).compactMap { $0["action"] as? [String: Any] }
        if src.isEmpty {
            src = ((raw["palette"] as? [String: Any])?["color"] as? [[String: Any]] ?? []).compactMap { p in
                guard let col = p["color"] else { return nil }
                return ["on": ["on": true], "color": col, "dimming": p["dimming"] ?? ["brightness": 70]]
            }
        }
        guard !src.isEmpty else { throw HueError.bad(String(localized: "The scene has no colours that can be copied.")) }
        // lamper som også er i kildescenen, beholder sin egen innstilling; lyser de fleste likt (Slapp av med
        // Ensis up i lilla), får de andre den fargen – den ene som skiller seg ut, kopieres ikke. Som på PC-en.
        var perLamp: [String: [String: Any]] = [:]
        for x in raw["actions"] as? [[String: Any]] ?? [] {
            if let rid = (x["target"] as? [String: Any])?["rid"] as? String, let a = x["action"] as? [String: Any] { perLamp[rid] = a }
        }
        let main = SceneSync.mainAction(src)
        let actions: [[String: Any]] = targets.enumerated().map { i, l in
            var a = perLamp[l.id] ?? main ?? src[i % src.count]
            if a["color"] != nil && !l.hasColor {                        // hvit lampe: bruk varm hvit i stedet for farge
                a.removeValue(forKey: "color")
                if l.hasCT { a["color_temperature"] = ["mirek": 370] }
            }
            if a["color_temperature"] != nil && !l.hasCT { a.removeValue(forKey: "color_temperature") }
            a.removeValue(forKey: "gradient")
            a.removeValue(forKey: "effects")
            return ["target": ["rid": l.id, "rtype": "light"], "action": a]
        }
        var body: [String: Any] = ["type": "scene", "metadata": ["name": String(s.name.prefix(32))],
                                   "group": ["rid": room.id, "rtype": room.isZone ? "zone" : "room"], "actions": actions]
        if let pal = raw["palette"] as? [String: Any], let p = Self.cleanPalette(pal) {
            body["palette"] = p; body["speed"] = raw["speed"] ?? 0.4
        }
        _ = try await c.post("scene", body)
        await refresh()
    }

    // MARK: lampeveiviser
    func setPowerup(_ ids: [String], preset: String) async throws {
        if !demo {
            guard let c = client else { throw HueError.notConnected }
            for id in ids where lights[id]?.powerup == true { try await c.put("light", id, ["powerup": ["preset": preset]]) }
        }
        for id in ids where lights[id]?.powerup == true { lights[id]?.powerupPreset = preset }
    }

    /// Dagslys (ca. 5500 K, full styrke) eller glødelampe (ca. 2200 K, dempet).
    func setWhite(_ ids: [String], daylight: Bool) async {
        for id in ids {
            guard let l = lights[id] else { continue }
            let m = daylight ? 182.0 : 454.0
            let mirek = min(l.mirek.upperBound, max(l.mirek.lowerBound, m))
            let bri = daylight ? 100.0 : 60.0
            var body: [String: Any] = ["on": ["on": true], "dimming": ["brightness": bri]]
            if l.hasCT { body["color_temperature"] = ["mirek": Int(mirek)] }
            await writeLight(id, body, color: ColorMath.mirekToColor(mirek), brightness: bri, on: true)
        }
    }

    func replaceLight(old: String, new: String) async throws {
        guard let o = lights[old], let n = lights[new], old != new else { throw HueError.bad(String(localized: "Choose two different lights.")) }
        if demo { lights[new]?.name = o.name; return }
        guard let c = client else { throw HueError.notConnected }
        for (sid, acts) in Extras.replacePlan(scenes: try await c.get("scene"), old: old, new: new) {
            try await c.put("scene", sid, ["actions": acts])
        }
        // samme rom som den gamle
        if let room = rooms.first(where: { !$0.isZone && $0.lightIds.contains(old) }), !room.lightIds.contains(new),
           let raw = try await c.get("room").first(where: { $0["id"] as? String == room.id }) {
            var children = raw["children"] as? [[String: Any]] ?? []
            if !n.device.isEmpty && !children.contains(where: { $0["rid"] as? String == n.device }) {
                children.append(["rid": n.device, "rtype": "device"])
                try await c.put("room", room.id, ["children": children])
            }
        }
        let oldName = o.name
        if !o.device.isEmpty { try? await c.put("device", o.device, ["metadata": ["name": String((oldName + " (" + String(localized: "old") + ")").prefix(32))]]) }
        if !n.device.isEmpty { try await c.put("device", n.device, ["metadata": ["name": String(oldName.prefix(32))]]) }
        await refresh()
    }

    func searchLights(serials: [String], qr: [Extras.HueQR] = []) async throws {
        if demo { return }
        guard let c = client else { throw HueError.notConnected }
        guard let d = try await c.get("zigbee_device_discovery").first, let id = d["id"] as? String else {
            throw HueError.bad(String(localized: "The Bridge does not support light search."))
        }
        let codes = Array(Set(serials + qr.compactMap(\.serial))).prefix(10)
        var action: [String: Any] = ["action_type": "search"]
        if !codes.isEmpty { action["search_codes"] = Array(codes) }
        let ics = qr.compactMap { q -> [String: Any]? in
            guard let m = q.mac, let ic = q.installCode else { return nil }
            return ["mac_address": stride(from: 0, to: m.count, by: 2).map { i -> String in
                let a = m.index(m.startIndex, offsetBy: i); return String(m[a..<m.index(a, offsetBy: min(2, m.count - i))]).lowercased() }.joined(separator: ":"),
                    "ic": ic]
        }
        if !ics.isEmpty {
            // Installasjonskoden fra QR-koden lar Bridge koble til produktet sikkert (Zigbee 3.0).
            // Eldre Bridge-programvare kjenner ikke feltet – da søker vi med serienumrene alene.
            var withIC = action; withIC["install_codes"] = ics
            if (try? await c.put("zigbee_device_discovery", id, ["action": withIC])) != nil { return }
        }
        try await c.put("zigbee_device_discovery", id, ["action": action])
    }

    func touchlink() async throws {
        if demo { return }
        guard let c = client else { throw HueError.notConnected }
        _ = try await c.v1("PUT", "/config", body: ["touchlink": true])
    }

    // MARK: gradient-lamper
    func setGradient(_ id: String, colors: [Color]) async {
        guard let l = lights[id], l.gradientPoints >= 2 else { return }
        let pts = colors.prefix(l.gradientPoints).map { c -> [String: Any] in
            let (x, y) = Generator.xy(c.hexString)
            return ["color": ["xy": ["x": x, "y": y]]]
        }
        lights[id]?.gradient = Array(colors.prefix(l.gradientPoints))
        lights[id]?.color = colors.first ?? l.color
        lights[id]?.on = true
        guard !demo, let c = client, pts.count >= 2 else { return }
        try? await c.put("light", id, ["on": ["on": true], "gradient": ["points": pts]])
    }

    /// Nytt navn på en lampe. Lagres på lampen, og på enheten når den bare har denne ene lampen (Ensis opp/ned beholder enhetsnavnet).
    func renameLight(_ id: String, to name: String) async throws {
        let clean = String(name.trimmingCharacters(in: .whitespaces).prefix(32))
        guard !clean.isEmpty else { throw HueError.bad(String(localized: "The name must be 1–32 characters.")) }
        lights[id]?.name = clean
        if demo { return }
        guard let c = client, let l = lights[id] else { throw HueError.notConnected }
        // Navnet eies av enheten (slik Hue-appen gjør det). Nyere Bridger godtar ikke lenger navn på selve lampen,
        // så enheten først – og lampen bare som ekstra (eller alene for armaturer med flere lys, f.eks. Ensis opp/ned).
        let single = !l.device.isEmpty && lights.values.filter({ $0.device == l.device }).count <= 1
        var devOk = false
        if single { devOk = (try? await c.put("device", l.device, ["metadata": ["name": clean]])) != nil }
        do { try await c.put("light", id, ["metadata": ["name": clean]]) }
        catch { if !devOk { throw error } }
    }

    /// Rommet (ikke sone) som lampen hører til.
    func roomOf(_ lightId: String) -> HueRoom? { rooms.first { !$0.isZone && $0.lightIds.contains(lightId) } }
}

// MARK: legg til lamper og tilbehør
extension HueStore {
    func deviceIds() async -> Set<String> {
        guard let c = client, !demo else { return [] }
        return Set(((try? await c.get("device")) ?? []).compactMap { $0["id"] as? String })
    }

    /// Enheter som ikke fantes da søket startet.
    func newDevices(since old: Set<String>) async -> [Extras.NewDevice] {
        guard let c = client, !demo else { return [] }
        let devs = (try? await c.get("device")) ?? []
        return devs.compactMap { d in
            guard let id = d["id"] as? String, !old.contains(id) else { return nil }
            let svc = d["services"] as? [[String: Any]] ?? []
            if svc.contains(where: { $0["rtype"] as? String == "bridge" }) { return nil }
            let lid = svc.first { $0["rtype"] as? String == "light" }?["rid"] as? String
            let meta = d["metadata"] as? [String: Any] ?? [:]
            let pd = d["product_data"] as? [String: Any] ?? [:]
            return Extras.NewDevice(id: id, name: meta["name"] as? String ?? "",
                                    product: pd["product_name"] as? String ?? (meta["name"] as? String ?? "Hue"),
                                    isLight: lid != nil, lightId: lid)
        }
    }

    /// Gir den nye enheten navn, og flytter en lampe til rommet du valgte (en enhet kan bare være i ett rom).
    func setupNewDevice(_ d: Extras.NewDevice, name: String, roomId: String?) async {
        guard let c = client, !demo else { return }
        let clean = String(name.trimmingCharacters(in: .whitespaces).prefix(32))
        if !clean.isEmpty {
            try? await c.put("device", d.id, ["metadata": ["name": clean]])
            if let lid = d.lightId { try? await c.put("light", lid, ["metadata": ["name": clean]]) }
        }
        if let roomId {
            let rooms = (try? await c.get("room")) ?? []
            // først ut av det gamle rommet (Bridge nekter en enhet i to rom), så inn i det nye
            for r in rooms {
                guard let rid = r["id"] as? String, rid != roomId else { continue }
                var ch = r["children"] as? [[String: Any]] ?? []
                if ch.contains(where: { $0["rid"] as? String == d.id }) {
                    ch.removeAll { $0["rid"] as? String == d.id }
                    try? await c.put("room", rid, ["children": ch])
                }
            }
            if let r = rooms.first(where: { $0["id"] as? String == roomId }) {
                var ch = r["children"] as? [[String: Any]] ?? []
                if !ch.contains(where: { $0["rid"] as? String == d.id }) {
                    ch.append(["rid": d.id, "rtype": "device"])
                    try? await c.put("room", roomId, ["children": ch])
                }
            }
        }
        await refresh()
    }
}
