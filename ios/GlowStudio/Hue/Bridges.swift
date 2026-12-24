import SwiftUI

/// Opptil fem lagrede Hue Bridger (f.eks. hjemme og på hytta). Én er i bruk om gangen, og du bytter med ett trykk.
/// Nøklene ligger kryptert i nøkkelringen – også innloggingen for «Styr hjemmefra», som hører til hver sin Bridge.
let maxBridges = 5

struct SavedBridge: Codable, Identifiable, Equatable {
    var info: BridgeInfo
    var remote: RemoteAuth?
    var id: String { info.ip }
    var title: String { (info.name ?? "").isEmpty ? "Hue Bridge" : info.name! }
}

extension HueStore {
    nonisolated static func loadSavedBridges() -> [SavedBridge] {
        var list = Keychain.codable([SavedBridge].self, "bridges") ?? []
        // Eldre versjoner husket bare én Bridge
        if let cur = Keychain.codable(BridgeInfo.self, "bridge"), !list.contains(where: { $0.info.ip == cur.ip }) {
            list.insert(SavedBridge(info: cur, remote: HueRemote.saved), at: 0)
        }
        return Array(list.prefix(maxBridges))
    }

    private func storeBridges() { Keychain.setCodable(savedBridges, for: "bridges") }

    /// Lagrer Bridgen som er i bruk i lista (med navn og hjemmefra-innlogging).
    func rememberBridge() {
        guard let b = bridge, !demo else { return }
        var list = savedBridges
        let entry = SavedBridge(info: b, remote: HueRemote.saved)
        if let i = list.firstIndex(where: { $0.info.ip == b.ip }) { list[i] = entry } else { list.append(entry) }
        savedBridges = Array(list.prefix(maxBridges))
        storeBridges()
    }

    func canAddBridge(ip: String) -> Bool {
        savedBridges.contains { $0.info.ip == ip } || savedBridges.count < maxBridges
    }

    /// Henter navnet på Bridgen (f.eks. «Hytta»), så det er lett å velge riktig.
    func fetchBridgeName() async {
        guard let c = client, !demo, let cfg = try? await c.v1("GET", "/config") as? [String: Any],
              let name = cfg["name"] as? String, !name.isEmpty, bridge?.name != name else { return }
        bridge?.name = name
        if let b = bridge { Keychain.setCodable(b, for: "bridge") }
        rememberBridge()
    }

    func switchTo(_ b: SavedBridge) {
        if b.info.ip == bridge?.ip && !demo { adding = false; return }
        LiveFx.shared.stop()
        rememberBridge()
        stopEvents()
        HueRemote.save(b.remote)
        client?.remote = nil
        remoteLinked = b.remote != nil
        away = false
        rooms = []; lights = [:]; scenes = []
        adding = false
        connect(b.info)
    }

    func forgetSaved(_ b: SavedBridge) {
        if b.info.ip == bridge?.ip && !demo { forget(); return }
        savedBridges.removeAll { $0.info.ip == b.info.ip }
        storeBridges()
    }

    /// Viser tilkoblingssiden for å legge til en Bridge til. Den som er i bruk nå, er husket.
    func addBridge() {
        guard savedBridges.count < maxBridges else { return }
        rememberBridge()
        adding = true
    }

    /// Fjerner Bridgen som er i bruk fra lista (kalles av forget()).
    func dropCurrentBridge() -> SavedBridge? {
        if let ip = bridge?.ip { savedBridges.removeAll { $0.info.ip == ip } }
        storeBridges()
        return savedBridges.first
    }
}
