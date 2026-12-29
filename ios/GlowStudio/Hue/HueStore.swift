import SwiftUI

struct HueRoom: Identifiable, Hashable {
    let id: String
    var name: String
    var archetype: String
    var groupedLight: String?
    var lightIds: [String]
    var isZone = false
    var idV1: String?
}

/// Scener med samme navn som er ulike – med forslag til hvilken som er «riktig».
struct SceneConflict: Identifiable {
    let id: String
    let name: String
    let scenes: [HueScene]
    let suggested: HueScene
}

struct HueLight: Identifiable, Hashable {
    let id: String
    var name: String
    var on: Bool
    var brightness: Double          // 0–100
    var color: Color
    var hasColor = true
    var hasCT = true
    var mirek: ClosedRange<Double> = 153...500
    var effects: [String] = []
    var effect = "no_effect"
    var archetype = ""
    var device = ""              // lamper med samme enhet (f.eks. Ensis opp/ned) hører sammen
    var gradientPoints = 0       // gradient-lamper (Play-lysstripe, Festavia …): hvor mange farger lampen kan vise samtidig
    var gradient: [Color] = []
    var powerup = false          // støtter innstilling for hva lampen gjør etter strømbrudd
    var powerupPreset = ""      // safety, powerfail, last_on_state eller custom
    var reachable = true         // false når lampen ikke svarer (f.eks. strømmen er slått av på veggbryteren) – «Ikke tilkoblet»
}

struct HueScene: Identifiable, Hashable {
    let id: String
    var name: String
    var groupId: String
    var colors: [Color]
    var idV1: String?
    var lastUsed: Double = 0
    var dynamic = false          // fargene ruller (dynamisk modus) akkurat nå
    var active = false           // scenen er på akkurat nå (statisk eller dynamisk)
}

/// Sist brukte scener først: tidspunkt fra Bridge (status.last_recall, gjelder også Philips Hue-appen) eller fra denne appen.
enum SceneUsage {
    /// Sist brukte først (bare til Hjem).
    static func recent(_ a: [HueScene]) -> [HueScene] {
        a.sorted { $0.lastUsed != $1.lastUsed ? $0.lastUsed > $1.lastUsed : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    private static let key = "sceneLastUsed"
    static func local() -> [String: Double] { UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:] }
    static func mark(_ id: String) {
        var d = local(); d[id] = Date().timeIntervalSince1970
        UserDefaults.standard.set(d, forKey: key)
    }
    static func parse(_ s: String?) -> Double {
        guard let s else { return 0 }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d.timeIntervalSince1970 }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)?.timeIntervalSince1970 ?? 0
    }
    static func sort(_ a: [HueScene]) -> [HueScene] {
        // alfabetisk overalt – sist brukte vises bare på Hjem (recent), likt i alle appene
        a.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

@MainActor
final class HueStore: ObservableObject {
    private var refreshAgain = false
    @Published var bridge: BridgeInfo?
    @Published var demo = false
    @Published var rooms: [HueRoom] = []
    /// Bridgens automasjonsmaler (vekking/leggetid/tidtaker) – hentes når automasjonene lastes.
    var automationScripts: [GlowSchedule.Kind: String] = [:]
    @Published var lights: [String: HueLight] = [:]
    @Published var groupOn: [String: Bool] = [:]          // grouped_light id -> på
    @Published var groupBri: [String: Double] = [:]
    @Published var scenes: [HueScene] = []
    @Published var error: String?
    private(set) var loading = false                     // henter fra Bridgen nå (ikke @Published: ingen visning bruker den, og hver henting tegnet alt på nytt)
    @Published private(set) var hasLoaded = false        // har fått svar minst én gang siden appen startet
    /// Liten statuslinje nederst: «Kobler til Hue Bridge …», «Tilkoblet …» (forsvinner av seg selv) eller «Mistet kontakten …».
    @Published private(set) var linkText: String?
    @Published private(set) var linkProblem = false
    private var linkHide: Task<Void, Never>?

    func setLink(_ text: String?, problem: Bool = false, hideAfter: Double? = nil) {
        linkHide?.cancel()
        linkText = text; linkProblem = problem
        if let t = hideAfter {
            linkHide = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(t * 1_000_000_000))
                if !Task.isCancelled { self?.linkText = nil }
            }
        }
    }
    private var refreshing = false
    private(set) var client: HueClient?
    /// Lagrede Bridger (opptil fem) og om brukeren er i ferd med å legge til en ny.
    @Published var savedBridges: [SavedBridge] = HueStore.loadSavedBridges()
    @Published var adding = false
    @Published var demoVacation: [String] = []      // ferie-modus i demomodus (lagres ikke)
    var alikeBusy = false                            // holder scener med samme navn like akkurat nå

    init() { HueStoreRef.store = self }

    func start() async {
        if let saved = Keychain.codable(BridgeInfo.self, "bridge") { connect(saved) }
    }

    func connect(_ info: BridgeInfo) {
        bridge = info
        demo = false
        let c = HueClient(info: info)
        c.onPinned = { [weak self] _ in
            Task { @MainActor in
                guard let self, let i = self.client?.info else { return }
                self.bridge = i
                Keychain.setCodable(i, for: "bridge")
            }
        }
        client = c
        Keychain.setCodable(info, for: "bridge")
        adding = false
        setLink(String(localized: "Connecting to the Hue Bridge …"))
        rememberBridge()
        Task { await refresh(); startEvents(); await fetchBridgeName() }
    }

    // MARK: endringer med en gang
    private var eventTask: Task<Void, Never>?
    private var refreshSoon: Task<Void, Never>?

    /// Lytter på Bridge, så appen viser endringer fra Hue-appen, brytere og tidsplaner med en gang.
    func startEvents() {
        guard !demo, client != nil, eventTask == nil else { return }
        eventTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let c = self?.client else { break }
                do {
                    for try await batch in c.events() {
                        guard let self else { return }
                        for ev in batch {
                            let type = ev["type"] as? String ?? ""
                            for item in ev["data"] as? [[String: Any]] ?? [] { self.apply(item, type: type) }
                        }
                    }
                } catch {}
                if !Task.isCancelled, self?.client?.isRemote == false { self?.setLink(String(localized: "Reconnecting to the Hue Bridge …")) }
                // brudd: prøv igjen om litt. Borte (via skyen) finnes ingen hendelser, så vi henter på nytt jevnlig.
                let away = self?.client?.isRemote ?? false
                try? await Task.sleep(nanoseconds: away ? 60_000_000_000 : 3_000_000_000)   // Signify: maks 50 000 skykall i døgnet – borte henter vi bare hvert minutt
                await self?.refresh()
            }
        }
    }

    func stopEvents() {
        eventTask?.cancel()
        eventTask = nil
    }

    /// Det du nettopp har endret selv: da ignorerer vi Bridge sine (eldre) beskjeder om det et par sekunder,
    /// så glidebrytere og brytere ikke hopper tilbake mens Bridge henger etter.
    private var touched: [String: Date] = [:]
    private func touch(_ ids: [String]) {
        let now = Date()
        for i in ids { touched[i] = now }
        if touched.count > 200 { touched = touched.filter { now.timeIntervalSince($0.value) < 5 } }   // ikke la listen vokse for alltid
    }
    /// Det du nettopp har endret selv: så lenge en beskjed til lampen står i kø (og 2,5 s etter at den er sendt),
    /// viser vi din verdi – ikke en eldre verdi Bridgen melder i mellomtiden (da hoppet f.eks. 30 % opp til 50 %).
    private func recentlyTouched(_ id: String) -> Bool {
        sending.contains(id) || pending[id] != nil || equalizing.contains(id) || (touched[id].map { Date().timeIntervalSince($0) } ?? 99) < 2.5
    }
    private var equalizing = Set<String>()
    /// lampens gamle (v1) adresse, f.eks. «/lights/3» – brukes til hovedbryter-valget som deles via Bridge
    private(set) var lightV1: [String: String] = [:]
    private var dimmerSyncedAt = Date.distantPast

    // Bridge sender mange små oppdateringer i sekundet (særlig med dynamiske scener og effekter).
    // Vi samler dem og oppdaterer skjermen maks ca. 6 ganger i sekundet – i stedet for ved hver enkelt –
    // så Hjem ikke henger mens lysene endrer seg.
    private var bufLights: [String: HueLight] = [:]
    private(set) var offlineDevices = Set<String>()
    private var bufOn: [String: Bool] = [:]
    private var bufBri: [String: Double] = [:]
    private var flushTask: Task<Void, Never>?
    private func scheduleFlush() {
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            self?.flush()
        }
    }
    private func flush() {
        flushTask = nil
        if !bufLights.isEmpty {
            var l = lights, changed = false
            // bare endringer du kan se: dynamiske scener sender små fargeendringer hele tiden, og hver av dem tegnet Hjem på nytt
            for (id, v) in bufLights where !recentlyTouched(id) {
                guard let old = l[id], old != v, Self.visiblyDifferent(old, v) else { continue }
                l[id] = v; changed = true
            }
            bufLights = [:]
            if changed { lights = l }
        }
        if !bufOn.isEmpty {
            var g = groupOn, changed = false
            for (id, v) in bufOn where g[id] != v && !recentlyTouched(id) { g[id] = v; changed = true }
            bufOn = [:]
            if changed { groupOn = g }
        }
        if !bufBri.isEmpty {
            var g = groupBri, changed = false
            for (id, v) in bufBri where abs((g[id] ?? -1) - v) > 0.5 && !recentlyTouched(id) { g[id] = v; changed = true }
            bufBri = [:]
            if changed { groupBri = g }
        }
    }

    /// To lampetilstander som ser like ut på skjermen (bare små forskjeller i farge/lysstyrke) regnes som like.
    static func visiblyDifferent(_ a: HueLight, _ b: HueLight) -> Bool {
        if a.on != b.on || a.reachable != b.reachable || a.effect != b.effect { return true }
        if abs(a.brightness - b.brightness) >= 1 { return true }
        func q(_ c: Color) -> Int {
            var r: CGFloat = 0, g: CGFloat = 0, bl: CGFloat = 0, al: CGFloat = 0
            UIColor(c).getRed(&r, green: &g, blue: &bl, alpha: &al)
            return Int(r * 40) * 10_000 + Int(g * 40) * 100 + Int(bl * 40)
        }
        return q(a.color) != q(b.color) || a != b && a.name != b.name
    }

    private func apply(_ d: [String: Any], type: String) {
        let id = d["id"] as? String ?? ""
        if recentlyTouched(id) { return }
        switch d["type"] as? String {
        case "light" where type == "update":
            guard var l = bufLights[id] ?? lights[id] else { return }
            if let on = (d["on"] as? [String: Any])?["on"] as? Bool { l.on = on }
            if let b = (d["dimming"] as? [String: Any])?["brightness"] as? Double { l.brightness = b }
            if let xy = (d["color"] as? [String: Any])?["xy"] as? [String: Any], let x = xy["x"] as? Double, let y = xy["y"] as? Double {
                l.color = ColorMath.xyToColor(x: x, y: y)
            } else if let ct = d["color_temperature"] as? [String: Any], ct["mirek_valid"] as? Bool != false, let m = ct["mirek"] as? Double {
                l.color = ColorMath.mirekToColor(m)
            }
            if let fx = (d["effects"] as? [String: Any])?["status"] as? String { l.effect = fx }
            bufLights[id] = l
            scheduleFlush()
        case "zigbee_connectivity" where type == "update":
            // en lampe mistet eller fikk tilbake strømmen (veggbryteren)
            guard let dev = (d["owner"] as? [String: Any])?["rid"] as? String, let st = d["status"] as? String else { return }
            let ok = st == "connected"
            if ok { offlineDevices.remove(dev) } else { offlineDevices.insert(dev) }
            for (lid, l0) in lights where l0.device == dev {
                var l = bufLights[lid] ?? l0
                l.reachable = ok
                bufLights[lid] = l
            }
            scheduleFlush()
            if ok { Task { await refresh() } }       // hent riktig av/på og farge når den er tilbake
        case "grouped_light" where type == "update":
            if let on = (d["on"] as? [String: Any])?["on"] as? Bool { bufOn[id] = on }
            if let b = (d["dimming"] as? [String: Any])?["brightness"] as? Double { bufBri[id] = b }
            scheduleFlush()
        case "scene" where type == "update" && Set(d.keys).isSubset(of: ["id", "id_v1", "type", "status"]):
            // en scene ble satt (her, i Hue-appen eller av en automasjon): bare «sist brukt» endres –
            // oppdater den ene scenen i stedet for å hente alt fra Bridgen på nytt (det ga hakk på Hjem)
            guard let i = scenes.firstIndex(where: { $0.id == id }), let st = d["status"] as? [String: Any] else { return }
            var s = scenes[i]
            if let act = st["active"] as? String { s.active = act == "static" || act == "dynamic_palette"; s.dynamic = act == "dynamic_palette" }
            let t = SceneUsage.parse(st["last_recall"] as? String)
            if t > s.lastUsed { s.lastUsed = t }
            if s != scenes[i] {
                var list = scenes; list[i] = s
                scenes = SceneUsage.sort(list)
            }
        case "scene", "room", "zone", "light", "device":
            // nye eller slettede ting: hent alt på nytt litt senere (samler flere endringer)
            refreshSoon?.cancel()
            refreshSoon = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 800_000_000)
                if !Task.isCancelled { await self?.refresh() }
            }
        default: break
        }
    }

    // MARK: én lampe
    func setLight(_ id: String, brightness: Double) {
        lights[id]?.brightness = brightness
        lights[id]?.on = true
        send(id, ["dimming": ["brightness": max(1, brightness)], "on": ["on": true]])
    }

    func setLight(_ id: String, hex: String) {
        lights[id]?.color = Color(hex: hex)
        lights[id]?.on = true
        let (x, y) = Generator.xy(hex)
        var body: [String: Any] = ["color": ["xy": ["x": x, "y": y]], "on": ["on": true]]
        // gradient-lamper (lysstriper o.l.) beholder ellers de gamle fargene sine – gi alle punktene samme farge
        if let gp = lights[id]?.gradientPoints, gp >= 2 {
            body["gradient"] = ["points": Array(repeating: ["color": ["xy": ["x": x, "y": y]]], count: min(5, gp))]
            lights[id]?.gradient = []
        }
        send(id, body)
    }

    func setLight(_ id: String, mirek: Double) {
        guard let l = lights[id] else { return }
        let m = min(l.mirek.upperBound, max(l.mirek.lowerBound, mirek))
        lights[id]?.color = ColorMath.mirekToColor(m)
        lights[id]?.on = true
        send(id, ["color_temperature": ["mirek": Int(m)], "on": ["on": true]])
    }

    /// Sender maks ca. 10 kommandoer i sekundet per lampe mens du drar (Bridge tåler ikke mer).
    private var pending: [String: [String: Any]] = [:]
    private var lastSent: [String: Date] = [:]
    private var recentIds: [String: Date] = [:]
    private var sending = Set<String>()
    private var nextSlot = Date.distantPast
    private func send(_ id: String, _ body: [String: Any], every: Double = 0.1) {
        touch([id])
        guard !demo, let c = client else { return }
        pending[id] = body
        // styrer du flere lamper samtidig (stabel / «Still inn flere»), deles Bridgens ca. 10 kommandoer i sekundet
        // mellom dem – ellers hoper kommandoene seg opp og lampene henger etter eller ikke følger med
        let now = Date()
        recentIds[id] = now
        recentIds = recentIds.filter { now.timeIntervalSince($0.value) < 0.6 }
        guard !sending.contains(id) else { return }       // en sending er alt i gang: den tar med siste verdi
        sending.insert(id)
        Task { [weak self] in
            guard let self else { return }
            // Én sløyfe per lampe som alltid sender den nyeste verdien til den er tom. (Før kunne en avvist kommando
            // gjøre at lampen aldri fikk flere beskjeder – den ble stående, f.eks. rosa, til appen ble startet på nytt.)
            defer { self.sending.remove(id); self.touch([id]) }
            while true {
                let gap = max(every, 0.1 * Double(min(8, max(1, self.recentIds.count))))
                let wait = max(0, gap - Date().timeIntervalSince(self.lastSent[id] ?? .distantPast))
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
                guard let b = self.pending.removeValue(forKey: id) else { return }
                // felles kø for alle lamper: høyst ca. 10 beskjeder i sekundet til Bridgen, jevnt fordelt.
                // Før gikk 10 lamper ut samtidig – Bridgen avviste noen, og de lampene fikk aldri ny styrke.
                let slot = max(Date(), self.nextSlot)
                self.nextSlot = slot.addingTimeInterval(0.1)
                let until = slot.timeIntervalSinceNow
                if until > 0 { try? await Task.sleep(nanoseconds: UInt64(until * 1e9)) }
                self.lastSent[id] = Date()
                for attempt in 0..<4 {
                    if (try? await c.put("light", id, b)) != nil { break }
                    if self.pending[id] != nil { break }            // du har valgt noe nytt – det sendes i neste runde
                    try? await Task.sleep(nanoseconds: UInt64(300_000_000 * (attempt + 1)))
                    let again = max(Date(), self.nextSlot); self.nextSlot = again.addingTimeInterval(0.1)
                    if again.timeIntervalSinceNow > 0 { try? await Task.sleep(nanoseconds: UInt64(again.timeIntervalSinceNow * 1e9)) }
                }
            }
        }
    }

    /// Glemmer Bridgen som er i bruk. Har du flere, bytter appen til neste. I demomodus: avslutter demoen.
    func forget() {
        stopEvents()
        if demo {
            demo = false
            rooms = []; lights = [:]; scenes = []
            if let b = bridge { connect(b) }
            return
        }
        unlinkRemote()
        let next = dropCurrentBridge()
        Keychain.set(nil, for: "bridge")
        bridge = nil; client = nil; demo = false
        rooms = []; lights = [:]; scenes = []
        if let next { switchTo(next) }
    }

    func startDemo() {
        demo = true
        adding = false
        let pal: [Color] = [.pink, .purple, .cyan, .orange, .yellow, .mint]
        rooms = [HueRoom(id: "r1", name: String(localized: "Living room"), archetype: "living_room", groupedLight: "g1", lightIds: ["l1", "l2", "l3", "l4"]),
                 HueRoom(id: "r2", name: String(localized: "Kitchen"), archetype: "kitchen", groupedLight: "g2", lightIds: ["l5", "l6", "l7"]),
                 HueRoom(id: "r3", name: String(localized: "Bedroom"), archetype: "bedroom", groupedLight: "g3", lightIds: ["l8", "l9"])]
        lights = [:]
        for (i, id) in (1...9).map({ "l\($0)" }).enumerated() {
            lights[id] = HueLight(id: id, name: String(localized: "Light") + " \(i + 1)", on: i < 7, brightness: 70, color: pal[i % pal.count])
        }
        // demo: taklampe, gulvlampe, Ensis (opp + ned i samme armatur), lysstripe, Play, Go …
        let types = ["ceiling_round", "floor_shade", "up_and_down_up", "up_and_down_down", "pendant_round", "hue_lightstrip", "hue_play", "hue_go", "table_shade"]
        for (i, id) in (1...9).map({ "l\($0)" }).enumerated() {
            lights[id]?.archetype = types[i]
            lights[id]?.device = (id == "l3" || id == "l4") ? "demo-ensis" : "demo-\(id)"
        }
        lights["l3"]?.name = "Ensis ↑"
        lights["l4"]?.name = "Ensis ↓"
        groupOn = ["g1": true, "g2": true, "g3": false]
        groupBri = ["g1": 70, "g2": 60, "g3": 40]
        scenes = [HueScene(id: "s1", name: "Neon", groupId: "r1", colors: [.pink, .purple, .cyan]),
                  HueScene(id: "s2", name: String(localized: "Relax"), groupId: "r1", colors: [.orange, .yellow]),
                  HueScene(id: "s3", name: String(localized: "Concentrate"), groupId: "r2", colors: [.white, .cyan])]
    }

    // MARK: hjemme eller borte
    @Published var away = false                       // kommandoene går via Philips' sky nå
    @Published var remoteLinked = HueRemote.saved != nil

    /// Bruk hjemmenettet når Bridgen svarer der, ellers Hue-kontoen (hvis brukeren har slått på «Styr hjemmefra»).
    func chooseRoute() async {
        guard let c = client, !demo, HueRemote.saved != nil else { away = false; return }
        if await c.reachableLocally() {
            c.remote = nil
        } else if let a = try? await HueRemote.fresh(), a.appKey != nil {
            c.remote = a
            rememberBridge()          // ny nøkkel fra skyen hører til denne Bridgen
        }
        away = c.isRemote
    }

    func linkRemote() async throws {
        _ = try await HueRemote.signIn(device: UIDeviceName.current)
        remoteLinked = true
        rememberBridge()
        await refresh()
    }

    func unlinkRemote() {
        HueRemote.signOut()
        client?.remote = nil
        remoteLinked = false
        away = false
        rememberBridge()
    }

    func refresh() async {
        guard let c = client else { return }
        // to henting samtidig gjorde appen treg – men en lagring midt i en henting må likevel vises: ta én runde til etterpå
        if refreshing { refreshAgain = true; return }
        refreshing = true
        loading = true
        defer {
            refreshing = false; loading = false; hasLoaded = true
            if refreshAgain { refreshAgain = false; Task { await refresh() } }
        }
        await chooseRoute()
        do {
            async let r = c.get("room")
            async let z = c.get("zone")
            async let l = c.get("light")
            async let g = c.get("grouped_light")
            async let s = c.get("scene")
            async let d = c.get("device")
            async let zc = c.get("zigbee_connectivity")
            let (rooms, zones, lights, groups, scenes, devices) = try await (r, z, l, g, s, d)
            // enheter som ikke svarer (strøm av på bryteren e.l.) – vises som «Ikke tilkoblet», som i Hue-appen
            var offline = Set<String>()
            for x in (try? await zc) ?? [] {
                let st = x["status"] as? String ?? "connected"
                if st != "connected", let o = (x["owner"] as? [String: Any])?["rid"] as? String { offline.insert(o) }
            }
            if offline != self.offlineDevices { self.offlineDevices = offline }
            var lightOfDevice: [String: [String]] = [:]
            for dev in devices {
                let id = dev["id"] as? String ?? ""
                let svc = (dev["services"] as? [[String: Any]] ?? []).filter { $0["rtype"] as? String == "light" }
                lightOfDevice[id] = svc.compactMap { $0["rid"] as? String }
            }
            // Hue-appen gir navnet til enheten; lyset beholder ofte fabrikknavnet («Extended color light 18»).
            // Enheter med ett lys bruker enhetens navn – likt med Hue-appen og Windows.
            var devName: [String: String] = [:]
            for dev in devices {
                guard let id = dev["id"] as? String, (lightOfDevice[id] ?? []).count == 1, let lid = lightOfDevice[id]?.first,
                      let n = (dev["metadata"] as? [String: Any])?["name"] as? String, !n.isEmpty else { continue }
                devName[lid] = n
            }
            func parseGroup(_ g: [String: Any], zone: Bool) -> HueRoom {
                let meta = g["metadata"] as? [String: Any] ?? [:]
                let children = g["children"] as? [[String: Any]] ?? []
                var ids: [String] = []
                for ch in children {
                    let rid = ch["rid"] as? String ?? ""
                    if ch["rtype"] as? String == "device" { ids += lightOfDevice[rid] ?? [] } else if ch["rtype"] as? String == "light" { ids.append(rid) }
                }
                let gl = (g["services"] as? [[String: Any]] ?? []).first { $0["rtype"] as? String == "grouped_light" }?["rid"] as? String
                return HueRoom(id: g["id"] as? String ?? "", name: meta["name"] as? String ?? "", archetype: meta["archetype"] as? String ?? "",
                               groupedLight: gl, lightIds: ids, isZone: zone, idV1: g["id_v1"] as? String)
            }
            // bare publiser det som faktisk er endret – ellers tegnes alle skjermene på nytt ved hver henting
            let newRooms = rooms.map { parseGroup($0, zone: false) }.sorted { $0.name < $1.name } +
                           zones.map { parseGroup($0, zone: true) }.sorted { $0.name < $1.name }
            if newRooms != self.rooms { self.rooms = newRooms }
            var ls: [String: HueLight] = [:]
            var v1map: [String: String] = [:]
            for l in lights {
                let id = l["id"] as? String ?? ""
                if let v = l["id_v1"] as? String, !v.isEmpty { v1map[id] = v }
                let on = (l["on"] as? [String: Any])?["on"] as? Bool ?? false
                let bri = (l["dimming"] as? [String: Any])?["brightness"] as? Double ?? 100
                var col = Color(red: 1, green: 0.82, blue: 0.6)
                if let xy = ((l["color"] as? [String: Any])?["xy"] as? [String: Any]), let x = xy["x"] as? Double, let y = xy["y"] as? Double,
                   (l["color_temperature"] as? [String: Any])?["mirek_valid"] as? Bool != true {
                    col = ColorMath.xyToColor(x: x, y: y)
                } else if let m = (l["color_temperature"] as? [String: Any])?["mirek"] as? Double {
                    col = ColorMath.mirekToColor(m)
                }
                let ct = l["color_temperature"] as? [String: Any]
                let sch = ct?["mirek_schema"] as? [String: Any]
                let fx = l["effects"] as? [String: Any]
                ls[id] = HueLight(id: id, name: devName[id] ?? (l["metadata"] as? [String: Any])?["name"] as? String ?? "", on: on, brightness: bri, color: col,
                                  hasColor: l["color"] != nil, hasCT: ct != nil,
                                  mirek: (sch?["mirek_minimum"] as? Double ?? 153)...(sch?["mirek_maximum"] as? Double ?? 500),
                                  effects: fx?["effect_values"] as? [String] ?? [], effect: fx?["status"] as? String ?? "no_effect",
                                  archetype: (l["metadata"] as? [String: Any])?["archetype"] as? String ?? "",
                                  device: (l["owner"] as? [String: Any])?["rid"] as? String ?? "")
                if let gr = l["gradient"] as? [String: Any] {
                    ls[id]?.gradientPoints = gr["points_capable"] as? Int ?? 0
                    ls[id]?.gradient = (gr["points"] as? [[String: Any]] ?? []).compactMap { p in
                        guard let xy = (p["color"] as? [String: Any])?["xy"] as? [String: Any],
                              let x = xy["x"] as? Double, let y = xy["y"] as? Double else { return nil }
                        return ColorMath.xyToColor(x: x, y: y)
                    }
                }
                ls[id]?.powerup = l["powerup"] != nil
                ls[id]?.powerupPreset = (l["powerup"] as? [String: Any])?["preset"] as? String ?? ""
                if let dev = ls[id]?.device, offline.contains(dev) { ls[id]?.reachable = false }
            }
            // det du nettopp har endret selv beholdes (Bridge kan svare med eldre verdier et øyeblikk)
            for (id, l) in self.lights where recentlyTouched(id) && ls[id] != nil { ls[id] = l }
            if ls != self.lights { self.lights = ls }
            self.lightV1 = v1map
            var gOn = groupOn, gBri = groupBri
            for g in groups {
                let id = g["id"] as? String ?? ""
                if recentlyTouched(id) { continue }
                gOn[id] = (g["on"] as? [String: Any])?["on"] as? Bool ?? false
                gBri[id] = (g["dimming"] as? [String: Any])?["brightness"] as? Double ?? 0
            }
            if gOn != groupOn { groupOn = gOn }
            if gBri != groupBri { groupBri = gBri }
            let used = SceneUsage.local()
            let newScenes: [HueScene] = scenes.compactMap { s in
                guard let id = s["id"] as? String, let grp = (s["group"] as? [String: Any])?["rid"] as? String else { return nil }
                let name = (s["metadata"] as? [String: Any])?["name"] as? String ?? ""
                let cols: [Color] = (s["actions"] as? [[String: Any]] ?? []).prefix(5).compactMap { a in
                    let act = a["action"] as? [String: Any] ?? [:]
                    if let xy = (act["color"] as? [String: Any])?["xy"] as? [String: Any], let x = xy["x"] as? Double, let y = xy["y"] as? Double {
                        return ColorMath.xyToColor(x: x, y: y)
                    }
                    if let m = (act["color_temperature"] as? [String: Any])?["mirek"] as? Double { return ColorMath.mirekToColor(m) }
                    return nil
                }
                let bridgeUsed = SceneUsage.parse((s["status"] as? [String: Any])?["last_recall"] as? String)
                return HueScene(id: id, name: name, groupId: grp, colors: cols.isEmpty ? [.orange] : cols, idV1: s["id_v1"] as? String,
                                lastUsed: max(bridgeUsed, used[id] ?? 0),
                                dynamic: ((s["status"] as? [String: Any])?["active"] as? String) == "dynamic_palette",
                                active: ["static", "dynamic_palette"].contains(((s["status"] as? [String: Any])?["active"] as? String) ?? ""))
            }
            let sortedScenes = SceneUsage.sort(newScenes)
            if sortedScenes != self.scenes { self.scenes = sortedScenes }
            var acts: [String: [String: [String: Any]]] = [:]
            for sc in scenes {
                guard let id = sc["id"] as? String else { continue }
                var m: [String: [String: Any]] = [:]
                for a in sc["actions"] as? [[String: Any]] ?? [] {
                    if let lid = (a["target"] as? [String: Any])?["rid"] as? String, let act = a["action"] as? [String: Any] { m[lid] = act }
                }
                acts[id] = m
            }
            sceneActions = acts
            let conflicts = findSceneConflicts()
            if conflicts.map(\.id) != sceneConflicts.map(\.id) || conflicts.map { $0.scenes.map(\.id) } != sceneConflicts.map { $0.scenes.map(\.id) } {
                sceneConflicts = conflicts
            }
            let rawScenes = scenes
            Task { await self.keepScenesAlike(rawScenes) }
            if Date().timeIntervalSince(self.dimmerSyncedAt) > 30 {
                self.dimmerSyncedAt = Date()
                Task { await self.syncDimmersFromBridge() }
            }
            error = nil
            if linkText != nil || !hasLoaded {
                let name = (bridge?.name ?? "").isEmpty ? "Hue Bridge" : bridge!.name!
                setLink(away ? String(localized: "Connected to \(name) via Philips Hue (away from home)")
                             : String(localized: "Connected to \(name)"), hideAfter: 2.5)
            }
        } catch HueError.http(429) {
            // Bridge var bare opptatt et øyeblikk – prøv stille igjen litt senere, ingen feilmelding.
            Task { [weak self] in try? await Task.sleep(nanoseconds: 1_500_000_000); await self?.refresh() }
        } catch {
            self.error = error.localizedDescription
            setLink(String(localized: "Can't reach the Hue Bridge – trying again"), problem: true)
        }
    }

    // MARK: like scener
    /// Hva hver scene gjør med hver lampe (scene-ID → lampe-ID → innstilling), slik Bridge har det lagret.
    private(set) var sceneActions: [String: [String: [String: Any]]] = [:]
    /// Scener med samme navn i flere rom/soner som setter de samme lampene ulikt.
    @Published private(set) var sceneConflicts: [SceneConflict] = []

    private static func fold(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// To innstillinger for samme lampe er «like» hvis forskjellen ikke synes (litt slingring i lysstyrke og farge).
    private static func sameAction(_ a: [String: Any], _ b: [String: Any]) -> Bool {
        let onA = (a["on"] as? [String: Any])?["on"] as? Bool ?? true, onB = (b["on"] as? [String: Any])?["on"] as? Bool ?? true
        if onA != onB { return false }
        if !onA { return true }
        let ba = (a["dimming"] as? [String: Any])?["brightness"] as? Double, bb = (b["dimming"] as? [String: Any])?["brightness"] as? Double
        if let ba, let bb, abs(ba - bb) > 3 { return false }
        let xa = (a["color"] as? [String: Any])?["xy"] as? [String: Any], xb = (b["color"] as? [String: Any])?["xy"] as? [String: Any]
        if (xa == nil) != (xb == nil) { return false }
        if let xa, let xb {
            let dx = ((xa["x"] as? Double) ?? 0) - ((xb["x"] as? Double) ?? 0), dy = ((xa["y"] as? Double) ?? 0) - ((xb["y"] as? Double) ?? 0)
            if abs(dx) > 0.012 || abs(dy) > 0.012 { return false }
        }
        let ma = (a["color_temperature"] as? [String: Any])?["mirek"] as? Double, mb = (b["color_temperature"] as? [String: Any])?["mirek"] as? Double
        if (ma == nil) != (mb == nil) { return false }
        if let ma, let mb, abs(ma - mb) > 8 { return false }
        return true
    }

    private func findSceneConflicts() -> [SceneConflict] {
        let byName = Dictionary(grouping: scenes) { Self.fold($0.name) }
        var out: [SceneConflict] = []
        for (key, list) in byName where list.count > 1 {
            var differs = false
            outer: for i in list.indices {
                for j in list.indices where j > i {
                    let a = sceneActions[list[i].id] ?? [:], b = sceneActions[list[j].id] ?? [:]
                    for (lid, act) in a { if let other = b[lid], !Self.sameAction(act, other) { differs = true; break outer } }
                }
            }
            guard differs else { continue }
            // Forslag: scenen som dekker flest lamper (f.eks. sonen «1. etg»), ellers den sist brukte.
            let best = list.max { a, b in
                let na = sceneActions[a.id]?.count ?? 0, nb = sceneActions[b.id]?.count ?? 0
                return na != nb ? na < nb : a.lastUsed < b.lastUsed
            } ?? list[0]
            out.append(SceneConflict(id: key, name: list[0].name, scenes: list, suggested: best))
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func otherScenes(sameNameAs s: HueScene) -> [HueScene] {
        scenes.filter { $0.id != s.id && Self.fold($0.name) == Self.fold(s.name) }
    }

    /// Gjør alle scener med samme navn like `source` for lampene de har felles – lagres på Bridgen, så det er likt i alle apper.
    @discardableResult
    func makeScenesLike(_ source: HueScene) async -> Int {
        guard let c = client, !demo, let src = sceneActions[source.id] else { return 0 }
        var changed = 0
        for t in otherScenes(sameNameAs: source) {
            guard var acts = sceneActions[t.id] else { continue }
            var diff = false
            for (lid, act) in acts { if let s = src[lid], !Self.sameAction(act, s) { acts[lid] = s; diff = true } }
            guard diff else { continue }
            let body: [[String: Any]] = acts.map { ["target": ["rid": $0.key, "rtype": "light"], "action": $0.value] }
            do { try await c.put("scene", t.id, ["actions": body]); changed += 1 } catch {}
        }
        await refresh()
        return changed
    }

    // MARK: handlinger
    /// Andre lys i samme rom (Apple Home) følger med når rommet slås av/på eller dimmes.
    var roomHook: ((HueRoom, Bool?, Double?) -> Void)?

    func setRoom(_ room: HueRoom, on: Bool) {
        roomHook?(room, on, nil)
        guard let g = room.groupedLight else { return }
        touch([g] + room.lightIds)
        groupOn[g] = on
        for id in room.lightIds { lights[id]?.on = on }
        // Rom og soner som deler lamper med denne (f.eks. Stue og Gang i «Første etasje») følger med med en gang
        let mine = Set(room.lightIds)
        for other in rooms where other.id != room.id {
            guard let og = other.groupedLight, !mine.isDisjoint(with: other.lightIds) else { continue }
            groupOn[og] = other.lightIds.contains { lights[$0]?.on == true }
            touch([og])
        }
        let fxWasRunning = LiveFx.shared.interrupt()
        let wait = LiveFx.shared.interruptWaitNs
        guard !demo, let c = client else { return }
        Task {
            if fxWasRunning { try? await Task.sleep(nanoseconds: wait) }
            try? await c.put("grouped_light", g, ["on": ["on": on]])
        }
    }

    func setRoom(_ room: HueRoom, brightness: Double) {
        // du har valgt at hovedbryteren bare skal dimme noen av lampene
        if let only = LampStacks.shared.dimmerIds(room) {
            // skjermen følger fingeren; lampene får én samlet runde med siste verdi når du stopper/slipper
            // (før: én beskjed per lampe for hver bevegelse – de hopet seg opp, og lampene endte ulikt)
            touch(only)
            for id in only { lights[id]?.brightness = brightness; lights[id]?.on = true }
            guard !demo, let c = client else { return }
            equalizeTask[room.id]?.cancel()
            equalizeTask[room.id] = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled, let self else { return }
                let body: [String: Any] = ["dimming": ["brightness": max(1, brightness)], "on": ["on": true]]
                self.equalizing.formUnion(only)
                defer { self.equalizing.subtract(only); self.touch(only) }
                for id in only {
                    guard !Task.isCancelled else { return }
                    try? await c.put("light", id, body)
                }
            }
            return
        }
        roomHook?(room, nil, brightness)
        guard let g = room.groupedLight else { return }
        touch([g] + room.lightIds)
        groupBri[g] = brightness
        for id in room.lightIds { lights[id]?.brightness = brightness }
        groupOn[g] = true
        guard !demo, let c = client else { return }
        // Små rom (opptil 4 lys): send til hver lampe – Bridge tar ca. 10 lampekommandoer i sekundet, så det følger fingeren.
        let ids = room.lightIds.filter { lights[$0] != nil }
        if !ids.isEmpty && ids.count <= 4 && !c.isRemote {
            for id in ids { send(id, ["dimming": ["brightness": max(1, brightness)], "on": ["on": true]], every: 0.14 * Double(ids.count)) }
            return
        }
        // Større rom: Bridge tar bare ca. én gruppekommando i sekundet – flere legges i kø og gjør alt tregt.
        // Derfor: første verdi med en gang, så høyst én per 0,5 s med en myk overgang, og alltid den siste verdien til slutt.
        groupPending[g] = brightness
        guard !groupBusy.contains(g) else { return }
        groupBusy.insert(g)
        Task { [weak self] in
            var last = brightness
            while let self, let b = self.groupPending.removeValue(forKey: g) {
                last = b
                try? await c.put("grouped_light", g, ["dimming": ["brightness": max(1, b)], "on": ["on": true],
                                                      "dynamics": ["duration": 400]])
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            self?.groupBusy.remove(g)
            _ = last
        }
        // Som i Hue-appen: én beskjed til hele gruppen – Bridgen skalerer lampene og forskjellene mellom dem blir stående.
    }
    private var equalizeTask: [String: Task<Void, Never>] = [:]
    private var groupPending: [String: Double] = [:]
    private var groupBusy = Set<String>()

    func toggleLight(_ id: String) {
        guard var l = lights[id] else { return }
        touch([id])
        l.on.toggle()
        lights[id] = l
        guard !demo, let c = client else { return }
        Task { try? await c.put("light", id, ["on": ["on": l.on]]) }
    }

    /// Scenen som sist ble satt på dette rommet – også når den ble satt fra en sone/et rom som rommet ligger helt inni
    /// (velger du «Slapp av» i «Første etasje», står det «Slapp av» på Stue og Gang også).
    func currentScene(for room: HueRoom) -> HueScene? {
        let mine = Set(room.lightIds)
        let parents = Set(rooms.filter { $0.id != room.id && !mine.isEmpty && mine.isSubset(of: Set($0.lightIds)) }.map(\.id))
        return scenes.filter { ($0.groupId == room.id || parents.contains($0.groupId)) && $0.lastUsed > 0 }
            .max { $0.lastUsed < $1.lastUsed }
    }

    /// Hvilken av rommets egne scener som skal få ring: den sist brukte, eller rommets scene med samme navn
    /// som scenen som ble satt fra sonen.
    func activeSceneId(in room: HueRoom) -> String? {
        guard let cur = currentScene(for: room) else { return nil }
        if cur.groupId == room.id { return cur.id }
        return scenes.first { $0.groupId == room.id && $0.name.compare(cur.name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }?.id
    }

    func recall(_ scene: HueScene) {
        for i in scenes.indices where scenes[i].groupId == scene.groupId { scenes[i].dynamic = false }   // en vanlig scene stopper fargene som ruller
        Haptics.toggle(true)          // kjennes med en gang, uansett hvor scenen velges fra
        SceneUsage.mark(scene.id)
        if let i = scenes.firstIndex(where: { $0.id == scene.id }) {
            scenes[i].lastUsed = Date().timeIntervalSince1970
            withAnimation(.snappy) { scenes = SceneUsage.sort(scenes) }
        }
        if demo {
            if let r = rooms.first(where: { $0.id == scene.groupId }) {
                for (i, id) in r.lightIds.enumerated() {
                    lights[id]?.on = true
                    lights[id]?.color = scene.colors[i % scene.colors.count]
                }
                if let g = r.groupedLight { groupOn[g] = true }
            }
            return
        }
        guard let c = client else { return }
        // Vis scenen med en gang (lysstyrke og farger fra scenen slik Bridge har den lagret),
        // så appen ikke venter på svar fra Bridge før den oppdaterer seg.
        if let r = rooms.first(where: { $0.id == scene.groupId }), let g = r.groupedLight { groupOn[g] = true }
        if let acts = sceneActions[scene.id], !acts.isEmpty {
            touch(Array(acts.keys))
            var bris: [Double] = []
            for (lid, act) in acts {
                guard var l = lights[lid] else { continue }
                if let on = (act["on"] as? [String: Any])?["on"] as? Bool { l.on = on } else { l.on = true }
                if let b = (act["dimming"] as? [String: Any])?["brightness"] as? Double { l.brightness = b }
                if let xy = (act["color"] as? [String: Any])?["xy"] as? [String: Any], let x = xy["x"] as? Double, let y = xy["y"] as? Double {
                    l.color = ColorMath.xyToColor(x: x, y: y)
                } else if let m = (act["color_temperature"] as? [String: Any])?["mirek"] as? Double {
                    l.color = ColorMath.mirekToColor(m)
                }
                if l.on { bris.append(l.brightness) }
                lights[lid] = l
            }
            if let r = rooms.first(where: { $0.id == scene.groupId }), let g = r.groupedLight, !bris.isEmpty {
                groupBri[g] = bris.reduce(0, +) / Double(bris.count)
            }
        }
        let fxWasRunning = LiveFx.shared.interrupt()
        let wait = LiveFx.shared.interruptWaitNs
        Task {
            // en levende effekt kan ha en siste kommando på vei – vent litt, så scenen ikke blir overskrevet
            if fxWasRunning { try? await Task.sleep(nanoseconds: wait) }
            try? await c.put("scene", scene.id, ["recall": ["action": "active"]])
            if c.isRemote { try? await Task.sleep(nanoseconds: 400_000_000); await refresh() }
        }
    }

    /// Rommet er på hvis minst én av lampene er på. Lampene oppdateres med en gang når du trykker (også via en sone),
    /// mens Bridge sender gruppens egen status litt senere – derfor regnes det ut fra lampene når vi kjenner dem.
    func roomOn(_ r: HueRoom) -> Bool {
        let known = r.lightIds.compactMap { lights[$0] }
        if !known.isEmpty { return known.contains(where: \.on) }
        return r.groupedLight.flatMap { groupOn[$0] } ?? false
    }
    /// Lysstyrken regnes ut fra lampene som er på (samme tall som inne i rommet). Gruppens egen verdi fra Bridge
    /// kom ikke alltid fram når du skrudde på rommet, så kortet kunne stå på 0 % mens lyset var på.
    func roomBrightness(_ r: HueRoom) -> Double {
        let lit = r.lightIds.compactMap { lights[$0] }.filter(\.on)
        if !lit.isEmpty { return lit.map(\.brightness).reduce(0, +) / Double(lit.count) }
        return r.groupedLight.flatMap { groupBri[$0] } ?? 0
    }
}

enum ColorMath {
    static func xyToColor(x: Double, y: Double) -> Color {
        let z = 1.0 - x - y
        let Y = 1.0
        let X = (Y / max(y, 0.0001)) * x
        let Z = (Y / max(y, 0.0001)) * z
        var r = X * 1.656492 - Y * 0.354851 - Z * 0.255038
        var g = -X * 0.707196 + Y * 1.655397 + Z * 0.036152
        var b = X * 0.051713 - Y * 0.121364 + Z * 1.011530
        let m = max(r, g, b, 1)
        r /= m; g /= m; b /= m
        func gamma(_ v: Double) -> Double { v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        return Color(red: max(0, gamma(r)), green: max(0, gamma(g)), blue: max(0, gamma(b)))
    }

    static func mirekToColor(_ mirek: Double) -> Color {
        let t = min(1, max(0, (mirek - 153) / (500 - 153)))
        return Color(red: 1, green: 0.95 - 0.25 * t, blue: 0.95 - 0.6 * t)
    }
}


extension HueStore {
    /// Hvordan hver lampe ser ut i en scene (farge, lysstyrke, på) – for forhåndsvisning i 3D uten å endre lyset.
    func sceneLook(_ scene: HueScene) -> [String: (Color, Double, Bool)] {
        var out: [String: (Color, Double, Bool)] = [:]
        if let acts = sceneActions[scene.id], !acts.isEmpty {
            for (lid, act) in acts {
                let on = (act["on"] as? [String: Any])?["on"] as? Bool ?? true
                let bri = (act["dimming"] as? [String: Any])?["brightness"] as? Double ?? 70
                var col = lights[lid]?.color ?? .white
                if let xy = (act["color"] as? [String: Any])?["xy"] as? [String: Any], let x = xy["x"] as? Double, let y = xy["y"] as? Double {
                    col = ColorMath.xyToColor(x: x, y: y)
                } else if let m = (act["color_temperature"] as? [String: Any])?["mirek"] as? Double { col = ColorMath.mirekToColor(m) }
                out[lid] = (col, bri, on)
            }
        } else if let r = rooms.first(where: { $0.id == scene.groupId }) {            // demo: fargene etter tur
            for (i, l) in lightsIn(r).enumerated() { out[l.id] = (scene.colors[i % max(1, scene.colors.count)], 70, true) }
        }
        return out
    }
}


// MARK: hovedbryter-valget deles via Bridge (en «lenke» i Bridgen), så iPhone, iPad, Android og PC viser det samme
extension HueStore {
    private static let dimmerPrefix = "GlowDimmer "

    private func dimmerLinks() async -> [String: [String: Any]] {
        guard !demo, let c = client, !c.isRemote,
              let raw = try? await c.v1("GET", "/resourcelinks") as? [String: Any] else { return [:] }
        var out: [String: [String: Any]] = [:]
        for (k, v) in raw {
            guard var o = v as? [String: Any], let n = o["name"] as? String, n.hasPrefix(Self.dimmerPrefix) else { continue }
            o["_id"] = k
            out[String(n.dropFirst(Self.dimmerPrefix.count))] = o
        }
        return out
    }

    /// Leser valget fra Bridge. Har Bridge ikke noe for et rom, men telefonen har det fra før, sendes det opp.
    func syncDimmersFromBridge() async {
        guard !demo, client != nil else { return }
        let links = await dimmerLinks()
        let byV1 = Dictionary(lightV1.map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        for r in rooms {
            guard let gv1 = r.idV1 else { continue }
            if let o = links[gv1] {
                let ids = (o["links"] as? [String] ?? []).compactMap { byV1[$0] }.filter(r.lightIds.contains)
                let cur = LampStacks.shared.dimmerIds(r) ?? []
                if Set(ids) != Set(cur) { LampStacks.shared.setDimmer(ids, in: r.id) }
            } else if let local = LampStacks.shared.dimmerIds(r) {
                await saveDimmerToBridge(local, room: r)
            }
        }
    }

    /// Lagrer valget på Bridge (tomt = alle lamper: lenken fjernes).
    func saveDimmerToBridge(_ ids: [String], room: HueRoom) async {
        guard !demo, let c = client, !c.isRemote, let gv1 = room.idV1 else { return }
        let existing = await dimmerLinks()[gv1]
        let paths = ids.compactMap { lightV1[$0] }
        do {
            if paths.isEmpty || paths.count >= room.lightIds.count {
                if let id = existing?["_id"] as? String { _ = try await c.v1("DELETE", "/resourcelinks/\(id)") }
            } else if let id = existing?["_id"] as? String {
                _ = try await c.v1("PUT", "/resourcelinks/\(id)", body: ["links": [gv1] + paths])
            } else {
                _ = try await c.v1("POST", "/resourcelinks", body: ["name": Self.dimmerPrefix + gv1, "description": "Glow Studio",
                                                                  "type": "Link", "classid": 20101, "recycle": false,
                                                                  "links": [gv1] + paths])
            }
        } catch { print("Hovedbryter til Bridge feilet:", error) }
    }
}
