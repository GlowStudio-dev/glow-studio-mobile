import Foundation
import CryptoKit

/// Hold scener med samme navn like – samme regler som PC-appen (scene_sync.py) og Android.
/// Har du «Hvile» i både «1. etasje» og «Stue», lyser lampene de har felles likt. Endrer du den ene
/// (her, på PC-en eller i Hue-appen), følger de andre med. Den som er endret, kjennes igjen på et
/// fingeravtrykk vi husker fra forrige gang. Første gang brukes scenen med flest lamper.
/// Scenene fra Bridgen (bare tekst og tall) – trygt å lese i bakgrunnen.
struct SceneBox: @unchecked Sendable { let list: [[String: Any]]; init(_ l: [[String: Any]]) { list = l } }

enum SceneSync {
    static func fold(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    static func actions(_ s: [String: Any]) -> [String: [String: Any]] {
        var m: [String: [String: Any]] = [:]
        for a in s["actions"] as? [[String: Any]] ?? [] {
            if let lid = (a["target"] as? [String: Any])?["rid"] as? String { m[lid] = a["action"] as? [String: Any] ?? [:] }
        }
        return m
    }

    static func fingerprints(_ list: [[String: Any]]) -> [String: String] {
        var m: [String: String] = [:]
        for s in list { if let id = s["id"] as? String { m[id] = fingerprint(s) } }
        return m
    }

    static func fingerprint(_ s: [String: Any]) -> String {
        let acts = actions(s).sorted { $0.key < $1.key }.map { [$0.key, $0.value] as [Any] }
        let obj: [Any] = [acts, s["palette"] ?? NSNull(), s["speed"] ?? NSNull()]
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data()
        return SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func same(_ a: [String: Any], _ b: [String: Any]) -> Bool {
        let onA = (a["on"] as? [String: Any])?["on"] as? Bool ?? true, onB = (b["on"] as? [String: Any])?["on"] as? Bool ?? true
        if onA != onB { return false }
        if !onA { return true }
        if let x = (a["dimming"] as? [String: Any])?["brightness"] as? Double, let y = (b["dimming"] as? [String: Any])?["brightness"] as? Double, abs(x - y) > 3 { return false }
        let xa = (a["color"] as? [String: Any])?["xy"] as? [String: Any], xb = (b["color"] as? [String: Any])?["xy"] as? [String: Any]
        if (xa == nil) != (xb == nil) { return false }
        if let xa, let xb {
            if abs(((xa["x"] as? Double) ?? 0) - ((xb["x"] as? Double) ?? 0)) > 0.012 || abs(((xa["y"] as? Double) ?? 0) - ((xb["y"] as? Double) ?? 0)) > 0.012 { return false }
        }
        let ma = (a["color_temperature"] as? [String: Any])?["mirek"] as? Double, mb = (b["color_temperature"] as? [String: Any])?["mirek"] as? Double
        if (ma == nil) != (mb == nil) { return false }
        if let ma, let mb, abs(ma - mb) > 8 { return false }
        return true
    }

    struct Change: @unchecked Sendable { let id: String; let body: [String: Any] }

    /// Tilpasser en innstilling til lampa (har farge, har hvittone). Gradient og effekter tas bort.
    static func fit(_ action: [String: Any], _ cap: (Bool, Bool)?) -> [String: Any] {
        var a = action.filter { ["on", "dimming", "color", "color_temperature"].contains($0.key) }
        guard let c = cap else { return a }
        let (hasColor, hasCT) = c
        if a["color"] != nil && !hasColor { a["color"] = nil; if hasCT { a["color_temperature"] = ["mirek": 370] } }
        if a["color_temperature"] != nil && !hasCT { a["color_temperature"] = nil }
        return a
    }

    /// Lamper som bare finnes i én av scenene (f.eks. «Fest» i stua og på kjøkkenet), får fargene fra kilden etter tur,
    /// så scenene ser like ut i alle rom – samme regel som PC og Android.
    static func plan(_ scenes: [[String: Any]], snapshot: [String: String], lastUsed: [String: Double] = [:],
                     caps: [String: (Bool, Bool)] = [:], preferred: String? = nil) -> [Change] {
        var groups: [String: [[String: Any]]] = [:]
        for s in scenes {
            let n = fold(((s["metadata"] as? [String: Any])?["name"] as? String) ?? "")
            if !n.isEmpty { groups[n, default: []].append(s) }
        }
        var out: [Change] = []
        for (_, group) in groups where group.count > 1 {
            let acts = Dictionary(uniqueKeysWithValues: group.map { ($0["id"] as? String ?? "", actions($0)) })
            let changed = group.filter { s in
                guard let id = s["id"] as? String, let old = snapshot[id] else { return false }
                return old != fingerprint(s)
            }
            // scenen du nettopp lagret er alltid fasit – ellers kunne en annen «endret» scene skrive over det du lagret
            if let p = preferred, let mine = group.first(where: { $0["id"] as? String == p }) {
                out += changes(from: mine, group: group, acts: acts, caps: caps)
                continue
            }
            let pool = changed.isEmpty ? group : changed
            guard let src = pool.max(by: { a, b in
                let ia = a["id"] as? String ?? "", ib = b["id"] as? String ?? ""
                let na = acts[ia]?.count ?? 0, nb = acts[ib]?.count ?? 0
                return na != nb ? na < nb : (lastUsed[ia] ?? 0) < (lastUsed[ib] ?? 0)
            }) else { continue }
            // Er gruppen allerede lik ut fra én av scenene, gjør vi ingenting – ellers kunne PC og telefon
            // rette på hverandre i ring, fordi de ser hverandres endringer som «endret av deg».
            if group.contains(where: { changes(from: $0, group: group, acts: acts, caps: caps).isEmpty }) { continue }
            out += changes(from: src, group: group, acts: acts, caps: caps)
        }
        return out
    }

    /// Innstillingen minst 70 % av lampene har – ellers nil (flerfarget scene). Én lampe som skiller seg ut, teller ikke.
    static func mainAction(_ vals: [[String: Any]]) -> [String: Any]? {
        var best: [String: Any]? = nil, nBest = 0
        for v in vals {
            let n = vals.filter { same(v, $0) }.count
            if n > nBest { best = v; nBest = n }
        }
        return Double(nBest) >= 0.7 * Double(vals.count) && !vals.isEmpty ? best : nil
    }

    /// Hva som må endres for at de andre scenene skal bli lik `src`. Paletten kopieres ikke (Bridge skriver den om).
    static func changes(from src: [String: Any], group: [[String: Any]], acts: [String: [String: [String: Any]]],
                        caps: [String: (Bool, Bool)]) -> [Change] {
        guard let sid = src["id"] as? String, let sa = acts[sid] else { return [] }
        let order = sa.keys.sorted().compactMap { sa[$0] }
        let main = mainAction(order)
        var out: [Change] = []
        for t in group {
            guard let tid = t["id"] as? String, tid != sid, var ta = acts[tid] else { continue }
            var diff = false
            // Deler scenene lamper (et rom i en sone), røres de andre lampene ikke – før fikk de kildens farger
            // «etter tur», og da kunne en lampe i gangen få Ensis ups lilla. Uten felles lamper (stue og kjøkken):
            // fargen de fleste lampene i kilden har; flerfargede scener (Fest) etter tur. Som på PC-en.
            let shares = ta.keys.contains { sa[$0] != nil }
            let own = ta.keys.filter { sa[$0] == nil }.sorted()
            for (lid, a) in ta {
                let want: [String: Any]
                if let s = sa[lid] { want = s }
                else if shares || order.isEmpty { continue }
                else if let m = main { want = fit(m, caps[lid]) }
                else if let i = own.firstIndex(of: lid) { want = fit(order[i % order.count], caps[lid]) }
                else { continue }
                if !same(a, want) { ta[lid] = want; diff = true }
            }
            if !diff { continue }
            out.append(Change(id: tid, body: ["actions": ta.map { ["target": ["rid": $0.key, "rtype": "light"], "action": $0.value] }]))
        }
        return out
    }
}

extension HueStore {
    /// Kjøres etter hver oppdatering: gjør scener med samme navn like (kan slås av i Innstillinger).
    func keepScenesAlike(_ raw: [[String: Any]]) async {
        guard !demo, let c = client, UserDefaults.standard.object(forKey: "GlowKeepAlike") as? Bool ?? true, !alikeBusy else { return }
        // bremse: høyst én runde i minuttet, så to apper aldri kan rette på hverandre i ring
        let last = UserDefaults.standard.double(forKey: "GlowAlikeLast")
        let now = Date().timeIntervalSince1970
        let saved = UserDefaults.standard.double(forKey: "GlowSceneSavedAt")
        let mine = saved > last && now - saved < 60          // du lagret nettopp en scene her: gjør de like med en gang
        if !mine && now - last < 60 { return }
        // tell også runder uten endringer – før ble alle scenene sammenlignet på nytt ved hver henting fra Bridgen,
        // på hovedtråden, og det ga små hakk på Hjem nå og da
        UserDefaults.standard.set(now, forKey: "GlowAlikeLast")
        let snap = UserDefaults.standard.dictionary(forKey: "GlowAlikeSnap") as? [String: String] ?? [:]
        let used = Dictionary(uniqueKeysWithValues: scenes.map { ($0.id, $0.lastUsed) })
        let caps = lights.mapValues { ($0.hasColor, $0.hasCT) }
        let preferred = mine ? UserDefaults.standard.string(forKey: "GlowSceneSavedId") : nil
        // sammenligningen (alle scenene, med fingeravtrykk) gjøres i bakgrunnen – på hovedtråden ga den et hakk på Hjem én gang i minuttet
        let box = SceneBox(raw)
        let (todo, fresh0) = await Task.detached(priority: .utility) { () -> ([SceneSync.Change], [String: String]) in
            let t = SceneSync.plan(box.list, snapshot: snap, lastUsed: used, caps: caps, preferred: preferred)
            return (t, t.isEmpty ? SceneSync.fingerprints(box.list) : [:])
        }.value
        if mine { UserDefaults.standard.removeObject(forKey: "GlowSceneSavedId") }
        func save(_ list: [[String: Any]]) async {
            let b = SceneBox(list)
            let m = await Task.detached(priority: .utility) { SceneSync.fingerprints(b.list) }.value
            UserDefaults.standard.set(m, forKey: "GlowAlikeSnap")
        }
        guard !todo.isEmpty else { UserDefaults.standard.set(fresh0, forKey: "GlowAlikeSnap"); return }
        alikeBusy = true
        defer { alikeBusy = false }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "GlowAlikeLast")
        UserDefaults.standard.set(true, forKey: "GlowAlikeSyncing")
        for ch in todo { try? await c.put("scene", ch.id, ch.body) }
        UserDefaults.standard.set(false, forKey: "GlowAlikeSyncing")
        if let fresh = try? await c.get("scene") { await save(fresh) }
        setLink(String(localized: "\(todo.count) scenes with the same name were made alike."), hideAfter: 3)
        await refresh()
    }
}
