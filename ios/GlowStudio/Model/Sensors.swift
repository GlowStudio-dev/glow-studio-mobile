import SwiftUI

/// Sensorer og brytere – samme logikk som PC- og Android-appen: bevegelse, temperatur, lysnivå, batteri,
/// dør/vindu og knapper. Knappeoppsett lagres som Bridge-regler (v1 /rules) med navn «GS <sensor> <knapp> <handling>».
struct HueButton: Hashable { let id: String; let control: Int; let event: String?; let updated: String? }

struct HueSensor: Identifiable, Hashable {
    enum Kind: Int { case motion, contact, toggleSwitch }
    var id: String { device }
    let device: String
    var name: String, model: String, product: String
    var kind: Kind
    var battery: Int? = nil, batteryLow = false
    var temp: Double? = nil, lux: Double? = nil
    var motionId: String? = nil, contactId: String? = nil
    var enabled = true, motion = false, changed: String? = nil
    var sensitivity: Int? = nil, sensMax: Int? = nil, open = false
    var idV1: String? = nil
    var buttons: [HueButton] = []
    var v1Num: String? { idV1.flatMap { $0.split(separator: "/").last }.map(String.init).flatMap { Int($0) != nil ? $0 : nil } }
}

struct ButtonRule: Hashable { var action: String; var group: String?; var scene: String?; var ruleIds: [String] }

struct ButtonKey: Hashable { let sensor: String; let control: Int }

struct SensorSnapshot {
    var sensors: [HueSensor] = []
    var rules: [ButtonKey: ButtonRule] = [:]
    var behaviors: [[String: Any]] = []
}

enum Sensors {
    static let actions = ["toggle", "scene", "up", "down", "off", "alloff"]
    static let actionKeys = ["hue"] + actions
    static func actionText(_ k: String) -> String {
        switch k {
        case "hue": return String(localized: "As in the Hue app")
        case "toggle": return String(localized: "Toggle the room")
        case "scene": return String(localized: "Pick a scene")
        case "up": return String(localized: "Brighter (hold for more)")
        case "down": return String(localized: "Dimmer (hold for more)")
        case "off": return String(localized: "Turn the room off")
        default: return String(localized: "Turn off all lights")
        }
    }
    private static let buttonNames: [String: [String.LocalizationValue]] = [
        "RWL020": ["On", "Brighter", "Dimmer", "Off"], "RWL021": ["On", "Brighter", "Dimmer", "Off"],
        "RWL022": ["On/off", "Brighter", "Dimmer", "Hue button"], "ROM001": ["The button"]]

    static func lux(_ level: Int?) -> Double? {
        guard let level else { return nil }
        return (pow(10, Double(max(1, level) - 1) / 10000) * 10).rounded() / 10
    }
    static func lightWord(_ lx: Double?) -> String {
        guard let lx else { return "–" }
        if lx < 5 { return String(localized: "Dark") }
        if lx < 50 { return String(localized: "Dim") }
        if lx < 300 { return String(localized: "Indoor light") }
        if lx < 2000 { return String(localized: "Bright") }
        return String(localized: "Daylight")
    }
    static func sensitivityWord(_ n: Int?, _ max: Int?) -> String {
        guard let n, let max, max > 0 else { return "–" }
        let t = Double(n) / Double(max)
        if t <= 0.25 { return String(localized: "Low") }
        if t <= 0.5 { return String(localized: "Medium") }
        if t <= 0.75 { return String(localized: "High") }
        return String(localized: "Very high")
    }
    static func buttonLabel(_ model: String, _ control: Int) -> String {
        if let n = buttonNames[model], control >= 1, control <= n.count { return String(localized: n[control - 1]) }
        return String(localized: "Button \(control)")
    }
    static func date(_ s: String?) -> Date? {
        let t = SceneUsage.parse(s)
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }
    static func ago(_ s: String?, now: Date = Date()) -> String? {
        guard let d = date(s) else { return nil }
        let sec = Int(max(0, now.timeIntervalSince(d)))
        if sec < 60 { return String(localized: "just now") }
        if sec < 3600 { return String(localized: "\(sec / 60) min ago") }
        if sec < 86400 { return String(localized: "\(sec / 3600) h ago") }
        return String(localized: "\(sec / 86400) d ago")
    }

    private static func owner(_ o: [String: Any]) -> String? { (o["owner"] as? [String: Any])?["rid"] as? String }

    static func collect(_ res: [String: [[String: Any]]]) -> [HueSensor] {
        var parts: [String: [String: [[String: Any]]]] = [:]
        for k in ["motion", "temperature", "light_level", "device_power", "button", "contact"] {
            for o in res[k] ?? [] { if let ow = owner(o) { parts[ow, default: [:]][k, default: []].append(o) } }
        }
        var out: [HueSensor] = []
        for dev in res["device"] ?? [] {
            guard let id = dev["id"] as? String, let p = parts[id], ["motion", "button", "contact"].contains(where: { p[$0] != nil }) else { continue }
            let pd = dev["product_data"] as? [String: Any] ?? [:]
            let name = ((dev["metadata"] as? [String: Any])?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (pd["product_name"] as? String ?? "?")
            var s = HueSensor(device: id, name: name, model: pd["model_id"] as? String ?? "", product: pd["product_name"] as? String ?? "",
                              kind: p["motion"] != nil ? .motion : p["contact"] != nil ? .contact : .toggleSwitch)
            if let ps = p["device_power"]?.first?["power_state"] as? [String: Any] {
                s.battery = ps["battery_level"] as? Int
                s.batteryLow = ["low", "critical"].contains(ps["battery_state"] as? String ?? "") || (s.battery ?? 100) <= 15
            }
            if let m = p["motion"]?.first {
                let mo = m["motion"] as? [String: Any] ?? [:]
                let rep = mo["motion_report"] as? [String: Any]
                let sens = m["sensitivity"] as? [String: Any]
                s.motionId = m["id"] as? String
                s.enabled = m["enabled"] as? Bool ?? true
                s.motion = rep?["motion"] as? Bool ?? mo["motion"] as? Bool ?? false
                s.changed = rep?["changed"] as? String
                s.sensitivity = sens?["sensitivity"] as? Int
                s.sensMax = sens?["sensitivity_max"] as? Int
                s.idV1 = m["id_v1"] as? String
            }
            if let te = p["temperature"]?.first?["temperature"] as? [String: Any], te["temperature_valid"] as? Bool ?? true,
               let v = ((te["temperature_report"] as? [String: Any])?["temperature"] as? Double) ?? (te["temperature"] as? Double) {
                s.temp = (v * 10).rounded() / 10
            }
            if let lv = p["light_level"]?.first?["light"] as? [String: Any], lv["light_level_valid"] as? Bool ?? true {
                s.lux = lux(((lv["light_level_report"] as? [String: Any])?["light_level"] as? Int) ?? (lv["light_level"] as? Int))
            }
            if let c = p["contact"]?.first {
                let rep = c["contact_report"] as? [String: Any]
                s.contactId = c["id"] as? String
                s.open = rep?["state"] as? String == "no_contact"
                s.changed = rep?["changed"] as? String
                s.enabled = c["enabled"] as? Bool ?? true
            }
            let btns = (p["button"] ?? []).map { b -> (HueButton, String?) in
                let bb = b["button"] as? [String: Any] ?? [:]
                let rep = bb["button_report"] as? [String: Any]
                let ev = (rep?["event"] as? String) ?? (bb["last_event"] as? String)
                return (HueButton(id: b["id"] as? String ?? "", control: (b["metadata"] as? [String: Any])?["control_id"] as? Int ?? 0,
                                  event: ev, updated: rep?["updated"] as? String), b["id_v1"] as? String)
            }.sorted { $0.0.control < $1.0.control }
            if !btns.isEmpty { s.buttons = btns.map(\.0); if s.idV1 == nil { s.idV1 = btns.first?.1 } }
            out.append(s)
        }
        return out.sorted { $0.kind.rawValue != $1.kind.rawValue ? $0.kind.rawValue < $1.kind.rawValue
            : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Regler for én knapp – samme format som PC- og Android-appen.
    static func rules(sensor: String, control: Int, action: String, group: String?, scene: String?) -> [[String: Any]]? {
        guard actions.contains(action), action == "alloff" || !(group ?? "").isEmpty, action != "scene" || !(scene ?? "").isEmpty else { return nil }
        let path = "/sensors/\(sensor)/state"
        func cond(_ a: String, _ op: String, _ v: String? = nil) -> [String: Any] {
            var c: [String: Any] = ["address": a, "operator": op]; if let v { c["value"] = v }; return c
        }
        let short = [cond("\(path)/buttonevent", "eq", "\(control)002"), cond("\(path)/lastupdated", "dx")]
        let hold = [cond("\(path)/buttonevent", "eq", "\(control)001"), cond("\(path)/lastupdated", "dx")]
        let name = "GS \(sensor) \(control) \(action)"
        let g = group ?? "0"
        func rule(_ cs: [[String: Any]], _ body: [String: Any], _ suffix: String = "", _ addr: String? = nil) -> [String: Any] {
            ["name": String((name + suffix).prefix(32)), "conditions": cs,
             "actions": [["address": addr ?? "/groups/\(g)/action", "method": "PUT", "body": body]]]
        }
        switch action {
        case "toggle":
            return [rule(short + [cond("/groups/\(g)/state/any_on", "eq", "true")], ["on": false], " a"),
                    rule(short + [cond("/groups/\(g)/state/any_on", "eq", "false")], ["on": true], " b")]
        case "scene": return [rule(short, ["scene": scene ?? ""])]
        case "up", "down":
            let inc = action == "up" ? 30 : -30
            return [rule(short, ["bri_inc": inc, "transitiontime": 4], " a"), rule(hold, ["bri_inc": inc, "transitiontime": 8], " b")]
        case "off": return [rule(short, ["on": false])]
        default: return [rule(short, ["on": false], "", "/groups/0/action")]
        }
    }

    static func parseRules(_ rules: [String: Any]?) -> [ButtonKey: ButtonRule] {
        var out: [ButtonKey: ButtonRule] = [:]
        let rx = try? NSRegularExpression(pattern: "^GS (\\d+) (\\d+) (toggle|scene|up|down|off|alloff)(?: [ab])?$")
        for (rid, v) in rules ?? [:] {
            guard let r = v as? [String: Any], let name = r["name"] as? String,
                  let m = rx?.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) else { continue }
            func grp(_ i: Int) -> String { (Range(m.range(at: i), in: name).map { String(name[$0]) }) ?? "" }
            let key = ButtonKey(sensor: grp(1), control: Int(grp(2)) ?? 0)
            let act = (r["actions"] as? [[String: Any]])?.first
            let addr = act?["address"] as? String ?? ""
            let g = addr.hasPrefix("/groups/") ? addr.split(separator: "/").dropFirst().first.map(String.init) : nil
            if var e = out[key] { e.ruleIds.append(rid); out[key] = e }
            else { out[key] = ButtonRule(action: grp(3), group: g, scene: (act?["body"] as? [String: Any])?["scene"] as? String, ruleIds: [rid]) }
        }
        return out
    }

    static func hueBehaviors(_ list: [[String: Any]], device: String) -> [(id: String, on: Bool)] {
        list.filter { (($0["configuration"] as? [String: Any])?["device"] as? [String: Any])?["rid"] as? String == device }
            .map { ($0["id"] as? String ?? "", $0["enabled"] as? Bool ?? false) }
    }

    // MARK: demo (samme hjem som PC- og Android-demoen)
    static var demoRules: [String: Any] = [:]
    static var demoHueOn = true
    static var demoMotionOn = true
    static var demoSensitivity = 2

    static func demo() -> [HueSensor] {
        let f = ISO8601DateFormatter()
        let ago = { (s: Double) in f.string(from: Date().addingTimeInterval(-s)) }
        return [
            HueSensor(device: "dm", name: String(localized: "Hallway motion"), model: "SML003", product: "Hue motion sensor", kind: .motion,
                      battery: 86, temp: 21.4, lux: lux(18062), motionId: "m1", enabled: demoMotionOn, changed: ago(240),
                      sensitivity: demoSensitivity, sensMax: 4, idV1: "/sensors/12"),
            HueSensor(device: "dc", name: String(localized: "Front door"), model: "SOC001", product: "Hue secure contact sensor", kind: .contact,
                      battery: 100, contactId: "c1", changed: ago(5700)),
            HueSensor(device: "ds", name: String(localized: "Living room dimmer"), model: "RWL022", product: "Hue dimmer switch", kind: .toggleSwitch,
                      battery: 14, batteryLow: true, idV1: "/sensors/14",
                      buttons: (1...4).map { HueButton(id: "b\($0)", control: $0, event: $0 == 1 ? "short_release" : nil, updated: $0 == 1 ? ago(2100) : nil) }),
        ]
    }
}

extension HueStore {
    func loadSensors() async -> SensorSnapshot {
        if demo {
            return SensorSnapshot(sensors: Sensors.demo(), rules: Sensors.parseRules(Sensors.demoRules),
                                  behaviors: [["id": "hb", "enabled": Sensors.demoHueOn, "configuration": ["device": ["rid": "ds"]]]])
        }
        guard let c = client else { return SensorSnapshot() }
        var res: [String: [[String: Any]]] = [:]
        for k in ["device", "motion", "temperature", "light_level", "device_power", "button", "contact"] {
            res[k] = (try? await c.get(k)) ?? []
        }
        let rules = (try? await c.v1("GET", "/rules")) as? [String: Any]
        let beh = (try? await c.get("behavior_instance")) ?? []
        return SensorSnapshot(sensors: Sensors.collect(res), rules: Sensors.parseRules(rules), behaviors: beh)
    }

    func setSensorEnabled(_ s: HueSensor, _ on: Bool) async throws {
        if demo { if s.kind == .motion { Sensors.demoMotionOn = on }; return }
        guard let c = client else { throw HueError.notConnected }
        if s.kind == .motion, let id = s.motionId { try await c.put("motion", id, ["enabled": on]) }
        else if let id = s.contactId { try await c.put("contact", id, ["enabled": on]) }
    }

    func setSensitivity(_ s: HueSensor, _ n: Int) async throws {
        if demo { Sensors.demoSensitivity = n; return }
        guard let c = client, let id = s.motionId else { throw HueError.notConnected }
        try await c.put("motion", id, ["sensitivity": ["sensitivity": n]])
    }

    /// choices: knapp -> (handling, rom-v1, scene-v1). «hue» = la Hue-appen bestemme.
    func saveButtons(_ s: HueSensor, _ snap: SensorSnapshot, _ choices: [Int: (String, String?, String?)], pauseHue: Bool) async throws {
        guard let num = s.v1Num else { throw HueError.bad(String(localized: "The Bridge doesn't support button setup for this switch.")) }
        var plan: [([String], [[String: Any]])] = []
        for (control, ch) in choices.sorted(by: { $0.key < $1.key }) {
            let cur = snap.rules[ButtonKey(sensor: num, control: control)]
            if ch.0 == "hue" { if let cur { plan.append((cur.ruleIds, [])) }; continue }
            if let cur, cur.action == ch.0, cur.group == ch.1, ch.0 != "scene" || cur.scene == ch.2 { continue }
            guard let new = Sensors.rules(sensor: num, control: control, action: ch.0, group: ch.1, scene: ch.2) else {
                throw HueError.bad(String(localized: "Pick a room and scene for \(Sensors.buttonLabel(s.model, control))."))
            }
            plan.append((cur?.ruleIds ?? [], new))
        }
        if demo {
            for (old, new) in plan {
                old.forEach { Sensors.demoRules.removeValue(forKey: $0) }
                for r in new { Sensors.demoRules[String((Sensors.demoRules.keys.compactMap { Int($0) }.max() ?? 0) + 1)] = r }
            }
            if pauseHue { Sensors.demoHueOn = false }
            return
        }
        guard let c = client else { throw HueError.notConnected }
        for (old, new) in plan {
            for rid in old { _ = try await c.v1("DELETE", "/rules/\(rid)") }
            for r in new { _ = try await c.v1("POST", "/rules", body: r) }
        }
        if pauseHue {
            for b in Sensors.hueBehaviors(snap.behaviors, device: s.device) where b.on { try await c.put("behavior_instance", b.id, ["enabled": false]) }
        }
    }

    func restoreSwitch(_ s: HueSensor, _ snap: SensorSnapshot) async throws {
        let ids = snap.rules.filter { $0.key.sensor == s.v1Num }.flatMap { $0.value.ruleIds }
        if demo { ids.forEach { Sensors.demoRules.removeValue(forKey: $0) }; Sensors.demoHueOn = true; return }
        guard let c = client else { throw HueError.notConnected }
        for rid in ids { _ = try await c.v1("DELETE", "/rules/\(rid)") }
        for b in Sensors.hueBehaviors(snap.behaviors, device: s.device) { try await c.put("behavior_instance", b.id, ["enabled": true]) }
    }
}
