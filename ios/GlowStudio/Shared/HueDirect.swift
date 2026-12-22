import Foundation

/// Enkle Hue-kall uten resten av appen – brukes av Siri/Snarveier og widgetene.
enum HueDirect {
    struct Group: Hashable { let id: String; let name: String; let grouped: String?; let on: Bool }
    struct SceneRef: Hashable { let id: String; let name: String; let group: String }

    static var client: HueClient? { Keychain.codable(BridgeInfo.self, "bridge").map { HueClient(info: $0) } }

    static func groups() async -> [Group] {
        guard let c = client else { return [] }
        async let rooms = try? c.get("room")
        async let zones = try? c.get("zone")
        async let gl = try? c.get("grouped_light")
        let (r, z, g) = await (rooms ?? [], zones ?? [], gl ?? [])
        var onOf: [String: Bool] = [:]
        for x in g { onOf[x["id"] as? String ?? ""] = (x["on"] as? [String: Any])?["on"] as? Bool ?? false }
        return (r + z).compactMap { x in
            guard let id = x["id"] as? String else { return nil }
            let name = (x["metadata"] as? [String: Any])?["name"] as? String ?? ""
            let gid = (x["services"] as? [[String: Any]] ?? []).first { $0["rtype"] as? String == "grouped_light" }?["rid"] as? String
            return Group(id: id, name: name, grouped: gid, on: gid.flatMap { onOf[$0] } ?? false)
        }.sorted { $0.name < $1.name }
    }

    static func scenes() async -> [SceneRef] {
        guard let c = client, let s = try? await c.get("scene") else { return [] }
        return s.compactMap { x in
            guard let id = x["id"] as? String, let g = (x["group"] as? [String: Any])?["rid"] as? String else { return nil }
            return SceneRef(id: id, name: (x["metadata"] as? [String: Any])?["name"] as? String ?? "", group: g)
        }.sorted { $0.name < $1.name }
    }

    static func setGroup(_ groupedLight: String, on: Bool) async throws {
        guard let c = client else { throw HueError.notConnected }
        try await c.put("grouped_light", groupedLight, ["on": ["on": on]])
    }

    static func allOff() async throws {
        guard let c = client else { throw HueError.notConnected }
        for g in try await c.get("grouped_light") {
            guard let id = g["id"] as? String, (g["owner"] as? [String: Any])?["rtype"] as? String == "bridge_home" else { continue }
            try await c.put("grouped_light", id, ["on": ["on": false]])
            return
        }
        for g in await groups() where g.on { if let gl = g.grouped { try? await c.put("grouped_light", gl, ["on": ["on": false]]) } }
    }

    static func recall(_ sceneId: String) async throws {
        guard let c = client else { throw HueError.notConnected }
        try await c.put("scene", sceneId, ["recall": ["action": "active"]])
    }
}
