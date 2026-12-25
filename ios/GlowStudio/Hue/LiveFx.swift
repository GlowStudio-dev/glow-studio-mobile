import SwiftUI

/// Levende effekter i et rom – samme effekter som PC- og Android-appen.
/// Hjemme brukes Hue sin strømmemodus (Entertainment) når det går: da får lampene ny farge 50 ganger i sekundet,
/// like fort som musikk-synk i Hue-appen. Ellers vanlige kommandoer (maks ti i sekundet – Bridgens grense).
/// Lysene settes tilbake slik de var når effekten stoppes (eller etter 30 minutter).
struct LiveEffect { let id: String; let desc: String; let a: String; let b: String }

@MainActor
final class LiveFx: ObservableObject {
    static let shared = LiveFx()
    struct Running: Equatable { let room: String; let effect: String }
    @Published private(set) var running: Running?
    @Published private(set) var mode = "stream"     // valgt modus for effekten som går: "stream" eller "slow"
    private var task: Task<Void, Never>?
    /// Farten kan endres mens effekten går (0–100).
    var speed: Double = 75
    private var gen = 0               // hvilken kjøring dette er
    private var noRestoreGen = -1     // kjøringen som ble avbrutt av deg (skal ikke sette lysene tilbake)
    private var stoppedGen = -1       // kjøringer til og med denne skal stoppe (uten Task.cancel, så tilbakestillingen får gå ferdig)
    private var doneGen = -1          // siste kjøring som er helt ferdig (lampene sluppet og satt tilbake)
    /// Slik rommet var før effekten startet: scenen som var på (settes på igjen), ellers hver lampe.
    private var before: (room: String, scene: String?, dynamic: Bool, lights: [HueLight])?

    private func alive(_ g: Int) -> Bool { gen == g && stoppedGen < g }
    /// Venter, men våkner med en gang effekten stoppes.
    private func nap(_ secs: Double, _ g: Int) async {
        var left = secs
        while left > 0 && alive(g) {
            let d = min(0.1, left)
            try? await Task.sleep(nanoseconds: UInt64(d * 1_000_000_000))
            left -= d
        }
    }

    static let effects: [LiveEffect] = [
        LiveEffect(id: "Wave", desc: "Colour wave gliding through the lights in the room.", a: "27CFFF", b: "A900FF"),
        LiveEffect(id: "Police", desc: "Red and blue flashing lights alternating around the room.", a: "FF1744", b: "1456FF"),
        LiveEffect(id: "Fire & Ice", desc: "Warm colours on some lights, cool blue on the rest.", a: "FF6D10", b: "00CFFF"),
        LiveEffect(id: "Disco", desc: "Staggered rainbow colours. Not music-synced.", a: "FF2FB3", b: "13F0D2"),
        LiveEffect(id: "Thunderstorm", desc: "Dark blue mood with calm, cool light pulses.", a: "2038D2", b: "B3D9FF"),
        LiveEffect(id: "Fireworks", desc: "Colourful bursts that light up and fade around the room.", a: "FF2D55", b: "FFD60A"),
        LiveEffect(id: "Candlelight", desc: "Warm lights flickering gently like real candles.", a: "FF8A1F", b: "FFC46B"),
        LiveEffect(id: "Christmas lights", desc: "Red, green and gold twinkling slowly like Christmas lights.", a: "E01E37", b: "1FA54A"),
        LiveEffect(id: "Snowfall", desc: "White and icy blue glimmers falling through the room.", a: "DCEBFF", b: "7FB8FF"),
        LiveEffect(id: "Strobe", desc: "Powerful white flashes to the beat – party strobe. Fastest with streaming.", a: "FFFFFF", b: "9FB4FF"),
    ]
    /// true mens effekten strømmes (Entertainment)
    @Published private(set) var streaming = false
    /// Hvor lenge en scene/av-knapp må vente etter at effekten ble avbrutt (strømmen må slippes av Bridge først).
    private(set) var interruptWaitNs: UInt64 = 600_000_000

    nonisolated static func mix(_ a: String, _ b: String, _ t0: Double) -> String {
        let t = min(1, max(0, t0))
        let x = UInt32(a, radix: 16) ?? 0, y = UInt32(b, radix: 16) ?? 0
        return [16, 8, 0].map { sh -> String in
            let p = Double((x >> UInt32(sh)) & 255), q = Double((y >> UInt32(sh)) & 255)
            return String(format: "%02X", Int((p * (1 - t) + q * t).rounded()))
        }.joined()
    }
    nonisolated static func smooth(_ x: Double) -> Double { (1 + sin(2 * .pi * x)) / 2 }
    nonisolated static func noise(_ step: Int, _ i: Int) -> Double { let v = sin(Double(step) * 12.9898 + Double(i) * 78.233) * 43758.5453; return v - floor(v) }

    /// (farge, lysstyrke 1–80) for hver lampe i rekkefølge.
    nonisolated static func frame(_ name: String, step: Int, intensity: Double, count n: Int, sides: [Int?]? = nil) -> [(String, Int)] {
        let k = min(100, max(10, intensity)) / 100
        return (0..<n).map { i in
            let side = sides.flatMap { i < $0.count ? $0[i] : nil }
            let wave = smooth(Double(step) / 8 - Double(i) / Double(max(1, n)))
            var c = "FFFFFF", lv = 50.0
            switch name {
            case "Wave": c = mix("14DFFF", "A000FF", wave); lv = 25 + 65 * wave
            case "Police":
                if let sd = side { c = sd == 0 ? "FF1744" : "1456FF"; lv = (step + sd) % 2 == 0 ? 90 : 3 }
                else { c = mix("FF1744", "1456FF", smooth(Double(step) / 4 + Double(i % 2) * 0.5)); lv = 55 }
            case "Fire & Ice":
                c = (side.map { $0 == 0 } ?? (i < max(1, n / 2))) ? mix("FF3A05", "FFB04A", wave) : mix("1247FF", "00DAFF", wave); lv = 40 + 35 * wave
            case "Disco":
                let h = (Double(step) / 8 + Double(i) / Double(max(1, n))).truncatingRemainder(dividingBy: 1)
                c = UIColor(hue: h, saturation: 0.88, brightness: 1, alpha: 1).hexString6; lv = 35 + 50 * wave
            case "Thunderstorm":
                let p = max(0, 1 - abs(Double((step + i % 3) % 8) - 4) / 2); c = mix("14209E", "A1C6EF", p * 0.8); lv = 12 + 43 * p
            case "Fireworks":
                let fade = [1.0, 0.75, 0.45, 0.2, 0.06][(step + i * 3) % 5]
                let col = ["FF2D55", "FFD60A", "2EC5FF", "B14DFF", "3DFF8F", "FF8A1F"][(step / 5 + i) % 6]
                c = mix("0A0A2A", col, fade); lv = 8 + 72 * fade
            case "Candlelight": let f = noise(step, i); c = mix("FF6A00", "FFC46B", f); lv = 28 + 30 * f
            case "Christmas lights": c = ["E01E37", "1FA54A", "FFC93C"][(i + step / 3) % 3]; lv = 30 + 40 * noise(step, i)
            case "Snowfall": let f = smooth(Double(step) / 6 - Double(i) * 0.37); c = mix("7FB8FF", "F4F9FF", f); lv = 15 + 55 * f * f
            case "Strobe": c = "FFFFFF"; lv = step % 2 == 0 ? 100 : 1
            default: break
            }
            return (c, max(1, Int((lv * k).rounded())))
        }
    }

    // MARK: strømming – kontinuerlig «takt»-posisjon, samme formler som PC-appen

    /// Fart 0–100 -> takter i sekundet: 0,2 helt rolig … 6 (full fest). Lampene klarer ikke å vise mer enn ca. 6 skift
    /// i sekundet, så en raskere kurve føltes «like rask hele tiden» – nå er hele glideren til nytte (samme som PC).
    nonisolated static func beatsPerSecond(_ speed: Double) -> Double { 0.2 + 5.8 * pow(min(100, max(0, speed)) / 100, 1.3) }

    nonisolated static func lerp(_ a: String, _ b: String, _ t: Double) -> String { mix(a, b, t) }
    nonisolated static func smoothNoise(_ pos: Double, _ i: Int) -> Double {
        let a = floor(pos); var f = pos - a; f = f * f * (3 - 2 * f)
        return noise(Int(a), i) * (1 - f) + noise(Int(a) + 1, i) * f
    }

    /// (farge, lysstyrke 0–100) for hver av n kanaler ved takt-posisjon pos.
    nonisolated static func streamFrame(_ name: String, pos: Double, intensity: Double, count n: Int, sides: [Int?]? = nil) -> [(hex: String, bri: Double)] {
        let k = min(100, max(10, intensity)) / 100
        let beat = Int(floor(pos)), frac = pos - floor(pos)
        return (0..<n).map { i in
            let side = sides.flatMap { i < $0.count ? $0[i] : nil }
            let off = Double(i) / Double(max(1, n))
            var c = "FFFFFF", b = 1.0
            switch name {
            case "Wave": let w = smooth(pos / 4 - off); c = mix("14DFFF", "A000FF", w); b = 0.25 + 0.75 * w
            case "Police":
                if let sd = side { c = sd == 0 ? "FF1030" : "1040FF"; b = (beat + sd) % 2 == 0 && frac < 0.7 ? 1 : 0 }
                else { c = (beat + i) % 2 == 0 ? "FF1030" : "1040FF"; b = frac < 0.55 ? 1 : 0 }
            case "Fire & Ice":
                let v = smoothNoise(pos, i)
                c = (side.map { $0 == 0 } ?? (i < max(1, n / 2))) ? mix("FF3A05", "FFB04A", v) : mix("1247FF", "00DAFF", v); b = 0.4 + 0.6 * v
            case "Disco":
                c = UIColor(hue: noise(beat, i), saturation: 1, brightness: 1, alpha: 1).hexString6; b = max(0.15, 1 - frac * 1.4)
            case "Thunderstorm":
                c = "14209E"; b = 0.15 + 0.1 * smoothNoise(pos / 3, i)
                if noise(beat, i % 3 + 7) < 0.18 {
                    var f = exp(-frac * 6)
                    if beat % 3 == 0 && frac > 0.3 && frac < 0.4 { f = max(f, 0.9) }
                    c = mix("14209E", "F2F6FF", f); b = max(b, f)
                }
            case "Fireworks":
                let p = pos + Double(i) * 1.7
                let age = p.truncatingRemainder(dividingBy: 3), cyc = Int(floor(p / 3))
                let col = ["FF2D55", "FFD60A", "2EC5FF", "B14DFF", "3DFF8F", "FF8A1F"][abs(cyc + i) % 6]
                let f = exp(-age * 1.8); c = mix("0A0A2A", col, f); b = 0.05 + 0.95 * f
            case "Candlelight": let v = smoothNoise(pos * 1.5, i); c = mix("FF6A00", "FFC46B", v); b = 0.35 + 0.4 * v
            case "Christmas lights": c = ["E01E37", "1FA54A", "FFC93C"][(i + beat / 3) % 3]; b = 0.35 + 0.65 * smoothNoise(pos, i)
            case "Snowfall": let f = smooth(pos / 3 - Double(i) * 0.37); c = mix("7FB8FF", "F4F9FF", f); b = 0.15 + 0.85 * f * f
            case "Strobe": c = "FFFFFF"; b = frac < 0.3 ? 1 : 0
            default: break
            }
            return (c, b * k * 100)
        }
    }

    nonisolated static func interval(_ speed: Double) -> Double { 5 - 4.4 * min(100, max(0, speed)) / 100 }   // 5 s … 0,6 s (vanlig modus)

    // MARK: lamper og sider (f.eks. høyre side blått og venstre rødt) – lagres per rom

    enum Side: String, CaseIterable { case a = "A", b = "B", off }
    static func sides(room: String) -> [String: Side] {
        let all = UserDefaults.standard.dictionary(forKey: "GlowLiveLamps") as? [String: [String: String]] ?? [:]
        return (all[room] ?? [:]).compactMapValues { Side(rawValue: $0) }
    }
    static func setSides(room: String, _ v: [String: Side]) {
        var all = UserDefaults.standard.dictionary(forKey: "GlowLiveLamps") as? [String: [String: String]] ?? [:]
        all[room] = v.mapValues(\.rawValue)
        UserDefaults.standard.set(all, forKey: "GlowLiveLamps")
    }

    /// mode: "stream" = strømmemodus (raskt, faller tilbake til vanlig om det ikke går) · "slow" = rolige overganger
    func start(_ hue: HueStore, room: HueRoom, effect: String, speed: Double = 75, intensity: Double = 65, minutes: Double = 30, mode: String = "stream") {
        let prev = task
        // bytter du modus i samme rom: ikke sett lysene tilbake imellom, og husk hvordan rommet var før første start
        let switching = running?.room == room.id && alive(gen)
        if switching { noRestoreGen = gen }
        stop()
        let cfg = Self.sides(room: room.id)
        func pick() -> [HueLight] {
            room.lightIds.compactMap { hue.lights[$0] }
                .filter { cfg[$0.id] != .off }
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        guard !pick().isEmpty else { return }
        if !(switching && before?.room == room.id) {
            let sc = hue.scenes.filter { $0.groupId == room.id && $0.active }.max { $0.lastUsed < $1.lastUsed }
            before = (room.id, sc?.id, sc?.dynamic ?? false, room.lightIds.compactMap { hue.lights[$0] })
        }
        running = Running(room: room.id, effect: effect)
        self.mode = mode
        self.speed = speed
        let prevGen = gen
        gen += 1
        let myGen = gen
        _ = prev
        task = Task { [weak self] in
            defer { if (self?.doneGen ?? 0) < myGen { self?.doneGen = myGen } }
            // Bytter du fra strømmemodus til slow (eller omvendt): vent til den forrige har sluppet lampene og satt dem
            // tilbake – men høyst 3 sekunder, så en treg Bridge aldri gjør at den nye effekten aldri starter.
            let deadline = Date().addingTimeInterval(3)
            while (self?.doneGen ?? myGen) < prevGen && Date() < deadline { try? await Task.sleep(nanoseconds: 100_000_000) }
            guard self?.alive(myGen) == true else { return }
            // Slow: en strømmeøkt som henger igjen (f.eks. etter at appen ble lukket) gjør at Bridgen overser vanlige
            // kommandoer til lampene – stopp den først.
            if mode == "slow", let c = hue.client, !hue.demo {
                let ids = Set(room.lightIds)
                for conf in (try? await c.get("entertainment_configuration")) ?? [] {
                    guard (conf["status"] as? String) == "active", let cid = conf["id"] as? String else { continue }
                    let locs = ((conf["light_services"] as? [[String: Any]]) ?? []).compactMap { $0["rid"] as? String }
                    if locs.isEmpty || !ids.isDisjoint(with: locs) {
                        try? await c.put("entertainment_configuration", cid, ["action": "stop"])
                        try? await Task.sleep(nanoseconds: 400_000_000)
                    }
                }
            }
            let lights = pick()
            let sides: [Int?]? = cfg.isEmpty ? nil : lights.enumerated().map { i, l in
                switch cfg[l.id] { case .a: return 0; case .b: return 1; default: return i % 2 }
            }
            let until = Date().addingTimeInterval(minutes * 60)
            // Hjemme: prøv strømmemodus først (samme som musikk-synk) – mye raskere
            if mode != "slow", let c = hue.client, !hue.demo, !c.isRemote,
               let stream = try? await EntertainmentStream.open(client: c, room: room, lights: Set(lights.map(\.id))) {
                self?.streaming = true
                self?.interruptWaitNs = 1_500_000_000
                var pos = 0.0, last = Date(), frameNo = 0
                while self?.alive(myGen) == true && Date() < until {
                    let now = Date()
                    pos += now.timeIntervalSince(last) * Self.beatsPerSecond(self?.speed ?? speed)
                    last = now
                    let cols = Self.streamFrame(effect, pos: pos, intensity: intensity, count: lights.count, sides: sides)
                    stream.send(cols)
                    frameNo += 1
                    if frameNo % 12 == 0 {            // vis fargene i appen ca. 4 ganger i sekundet
                        for (i, l) in lights.enumerated() {
                            hue.lights[l.id]?.color = Color(hex: cols[i].hex)
                            hue.lights[l.id]?.brightness = max(1, cols[i].bri)
                            hue.lights[l.id]?.on = true
                        }
                    }
                    try? await Task.sleep(nanoseconds: 20_000_000)       // 50 pakker i sekundet (som PC og Hue sin anbefaling)
                }
                await stream.close()
                self?.streaming = false
                try? await Task.sleep(nanoseconds: 800_000_000)          // la Bridge slippe lampene
                await self?.restore(hue, myGen)
                if self?.gen == myGen { self?.running = nil; self?.interruptWaitNs = 600_000_000 }
                return
            }
            var step = 0, fails = 0, sent = 0
            while self?.alive(myGen) == true && Date() < until {
                let t0 = Date()
                let period = Self.interval(self?.speed ?? speed)
                for (i, (hex, bri)) in Self.frame(effect, step: step, intensity: intensity, count: lights.count, sides: sides).enumerated() {
                    if self?.alive(myGen) != true { break }
                    let l = lights[i]
                    let hard = effect == "Strobe" || effect == "Police"
                    var body: [String: Any] = ["on": ["on": true], "dimming": ["brightness": bri], "dynamics": ["duration": hard ? 0 : Int(period * 1000)]]
                    if l.hasColor { let (x, y) = Generator.xy(hex); body["color"] = ["xy": ["x": x, "y": y]] }
                    let ok = await hue.writeLight(l.id, body, color: Color(hex: hex), brightness: Double(bri), on: true)
                    sent += 1; if !ok { fails += 1 }
                    if sent == 6 && fails == sent {
                        hue.error = String(localized: "The Bridge doesn't accept commands for these lights right now. Try again in a moment, or use streaming mode.")
                    }
                    // Hjemme: ca. 10 kommandoer i sekundet (det Bridge tåler). Borte via Philips' sky: forsiktigere.
                    try? await Task.sleep(nanoseconds: hue.away ? 400_000_000 : 100_000_000)
                }
                step += 1
                let wait = period - Date().timeIntervalSince(t0)
                if wait > 0 { await self?.nap(wait, myGen) }
            }
            // Sett lysene tilbake slik de var – men ikke når du selv har valgt en scene eller slått av imens
            await self?.restore(hue, myGen)
            if self?.gen == myGen { self?.running = nil }
        }
    }

    func stop() { stoppedGen = gen; running = nil }

    /// Tilbake til scenen som var på før effekten (også dynamisk), ellers hver lampe slik den var.
    private func restore(_ hue: HueStore, _ myGen: Int) async {
        guard noRestoreGen != myGen, let b = before else { return }
        if gen == myGen { before = nil }
        if let sid = b.scene, let c = hue.client, !hue.demo {
            if (try? await c.put("scene", sid, ["recall": ["action": b.dynamic ? "dynamic_palette" : "active"]])) != nil {
                await hue.refresh()
                return
            }
        }
        for l in b.lights {
            var body: [String: Any] = ["on": ["on": l.on]]
            if l.on { body["dimming"] = ["brightness": max(1, l.brightness)] }
            if l.hasColor { let (x, y) = Generator.xy(l.color.hexString); body["color"] = ["xy": ["x": x, "y": y]] }
            await hue.writeLight(l.id, body, color: l.color, brightness: l.brightness, on: l.on)
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
    }

    /// Du valgte en scene eller slo av lyset mens effekten gikk: stopp uten å sette lysene tilbake. True hvis en gikk.
    @discardableResult
    func interrupt() -> Bool {
        guard running != nil, alive(gen) else { return false }
        noRestoreGen = gen
        stop()
        running = nil
        return true
    }
}

private extension UIColor {
    var hexString6: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

extension HueStore {
    /// Skriver én lampe direkte (levende effekter) og viser endringen i appen med en gang.
    @discardableResult
    func writeLight(_ id: String, _ body: [String: Any], color: Color, brightness: Double, on: Bool) async -> Bool {
        lights[id]?.on = on
        lights[id]?.brightness = brightness
        lights[id]?.color = color
        if demo { return true }
        guard let c = client else { return false }
        do { try await c.put("light", id, body); return true } catch { return false }
    }
}
