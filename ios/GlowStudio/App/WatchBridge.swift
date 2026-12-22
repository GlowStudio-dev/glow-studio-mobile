import Foundation
import WatchConnectivity
import SwiftUI

/// Apple Watch spør iPhonen, og iPhonen snakker med Bridge. Virker også når appen ligger i bakgrunnen
/// (klokka vekker den). Hjemme går det rett til Bridge, borte via Hue-kontoen hvis «Styr hjemmefra» er på.
final class WatchBridge: NSObject, WCSessionDelegate {
    static let shared = WatchBridge()

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func session(_ s: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}
    func sessionDidBecomeInactive(_ s: WCSession) {}
    func sessionDidDeactivate(_ s: WCSession) { WCSession.default.activate() }

    func session(_ s: WCSession, didReceiveMessage msg: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        Task {
            let reply = await Self.handle(msg)
            replyHandler(reply)
        }
    }

    /// Klient til Bridge: lokalt hvis den svarer, ellers via Hue-kontoen.
    private static func client() async -> HueClient? {
        guard let c = HueDirect.client else { return nil }
        if await c.reachableLocally() { return c }
        if let a = try? await HueRemote.fresh(), a.appKey != nil { c.remote = a; return c }
        return c
    }

    static func handle(_ msg: [String: Any]) async -> [String: Any] {
        guard let c = await client() else { return ["error": String(localized: "Open Glow Studio on your iPhone and connect to the Hue Bridge.")] }
        do {
            switch msg["cmd"] as? String {
            case "set":
                if let gl = msg["gl"] as? String {
                    var body: [String: Any] = [:]
                    if let on = msg["on"] as? Bool { body["on"] = ["on": on] }
                    if let b = msg["bri"] as? Double { body["dimming"] = ["brightness": max(1, b)]; body["on"] = ["on": true] }
                    try await c.put("grouped_light", gl, body)
                }
                return ["ok": true]
            case "scene":
                if let id = msg["id"] as? String { try await c.put("scene", id, ["recall": ["action": "active"]]) }
                return ["ok": true]
            case "alloff":
                for g in try await c.get("grouped_light") where (g["owner"] as? [String: Any])?["rtype"] as? String == "bridge_home" {
                    if let id = g["id"] as? String { try await c.put("grouped_light", id, ["on": ["on": false]]) }
                }
                return ["ok": true]
            default:
                return try await state(c)
            }
        } catch {
            return ["error": error.localizedDescription]
        }
    }

    /// Rom med av/på, lysstyrke og fargen lampene lyser i, og scenene per rom.
    private static func state(_ c: HueClient) async throws -> [String: Any] {
        async let r = c.get("room")
        async let z = c.get("zone")
        async let g = c.get("grouped_light")
        async let l = c.get("light")
        async let s = c.get("scene")
        async let d = c.get("device")
        let (rooms, zones, groups, lights, scenes, devices) = try await (r, z, g, l, s, d)
        var gOn: [String: Bool] = [:], gBri: [String: Double] = [:]
        for x in groups {
            let id = x["id"] as? String ?? ""
            gOn[id] = (x["on"] as? [String: Any])?["on"] as? Bool ?? false
            gBri[id] = (x["dimming"] as? [String: Any])?["brightness"] as? Double ?? 0
        }
        var lightsOfDevice: [String: [String]] = [:]
        for dv in devices {
            lightsOfDevice[dv["id"] as? String ?? ""] = (dv["services"] as? [[String: Any]] ?? [])
                .filter { $0["rtype"] as? String == "light" }.compactMap { $0["rid"] as? String }
        }
        var hexOf: [String: String] = [:]
        for x in lights {
            guard let id = x["id"] as? String, (x["on"] as? [String: Any])?["on"] as? Bool == true else { continue }
            if let xy = (x["color"] as? [String: Any])?["xy"] as? [String: Any], let px = xy["x"] as? Double, let py = xy["y"] as? Double,
               (x["color_temperature"] as? [String: Any])?["mirek_valid"] as? Bool != true {
                hexOf[id] = ColorMath.xyToColor(x: px, y: py).hexString
            } else if let m = (x["color_temperature"] as? [String: Any])?["mirek"] as? Double {
                hexOf[id] = ColorMath.mirekToColor(m).hexString
            }
        }
        func room(_ x: [String: Any], zone: Bool) -> [String: Any]? {
            guard let id = x["id"] as? String else { return nil }
            let gl = (x["services"] as? [[String: Any]] ?? []).first { $0["rtype"] as? String == "grouped_light" }?["rid"] as? String ?? ""
            var ids: [String] = []
            for ch in x["children"] as? [[String: Any]] ?? [] {
                let rid = ch["rid"] as? String ?? ""
                if ch["rtype"] as? String == "device" { ids += lightsOfDevice[rid] ?? [] } else if ch["rtype"] as? String == "light" { ids.append(rid) }
            }
            return ["id": id, "name": (x["metadata"] as? [String: Any])?["name"] as? String ?? "",
                    "arch": (x["metadata"] as? [String: Any])?["archetype"] as? String ?? "", "zone": zone,
                    "gl": gl, "on": gOn[gl] ?? false, "bri": gBri[gl] ?? 0,
                    "colors": Array(ids.compactMap { hexOf[$0] }.prefix(4))]
        }
        let all = rooms.compactMap { room($0, zone: false) }.sorted { ($0["name"] as? String ?? "") < ($1["name"] as? String ?? "") }
            + zones.compactMap { room($0, zone: true) }.sorted { ($0["name"] as? String ?? "") < ($1["name"] as? String ?? "") }
        // Sist brukte scener først (Bridge lagrer når hver scene sist ble slått på; ISO-tid kan sorteres som tekst).
        let lastUsed: ([String: Any]) -> String = { ($0["status"] as? [String: Any])?["last_recall"] as? String ?? "" }
        let sorted = scenes.sorted { lastUsed($0) != lastUsed($1) ? lastUsed($0) > lastUsed($1)
            : (($0["metadata"] as? [String: Any])?["name"] as? String ?? "") < (($1["metadata"] as? [String: Any])?["name"] as? String ?? "") }
        let sc: [[String: Any]] = sorted.compactMap { x in
            guard let id = x["id"] as? String, let grp = (x["group"] as? [String: Any])?["rid"] as? String else { return nil }
            return ["id": id, "name": (x["metadata"] as? [String: Any])?["name"] as? String ?? "", "group": grp]
        }
        return ["rooms": all, "scenes": sc, "away": c.isRemote]
    }
}
