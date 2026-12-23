import Foundation
import AVFoundation
import Network
import SwiftUI

/// Musikk-synk: lampene følger musikken i rommet, via mikrofonen på telefonen.
/// Lyden analyseres i minnet noen millisekunder om gangen – ingenting tas opp, lagres eller sendes.
/// Trygt (krav fra Signify): ingen strobe, fargeskift maks ca. tre ganger i sekundet og lysstyrken endres i små steg.
/// Raskeste vei er Hue Entertainment (kryptert UDP, som Hue-appen bruker). Går ikke det, brukes vanlige kommandoer.
@MainActor
final class MusicSync: ObservableObject {
    static let palettes: [(id: String, name: String, colors: [String])] = [
        ("party", String(localized: "Party"), ["FF2FB3", "7A00FF", "00E5FF", "FFB300", "FF3D3D", "39FF14"]),
        ("neon", "Neon", ["FF00C8", "00F0FF", "7A00FF", "2D5BFF"]),
        ("sunset", String(localized: "Sunset"), ["FF5E3A", "FF3D7F", "B53DFF", "FFB347"]),
        ("ocean", String(localized: "Ocean"), ["00B4D8", "0077B6", "48CAE4", "00F5D4"]),
        ("warm", String(localized: "Warm"), ["FF8C1A", "FFB347", "FF6A00", "FFD166"]),
    ]

    @Published private(set) var running = false
    @Published private(set) var roomId: String?
    @Published private(set) var level: Double = 0
    @Published private(set) var beatCount = 0
    @Published private(set) var fast = false            // true = Entertainment-strømming
    @Published var paletteId = "party"
    @Published var intensity = 0.8
    /// Stil som i Hue: «pulse» følger slagene, «wave» lar fargene vandre mellom lampene, «calm» er rolig og myk.
    @Published var style = "pulse"
    /// Høyeste lysstyrke (0,1–1).
    @Published var maxBrightness = 1.0
    @Published var error: String?

    private let engine = AVAudioEngine()
    private var analyzer = BeatAnalyzer()
    private var mapper = LightMapper()
    private weak var hue: HueStore?
    private var stream: EntertainmentStream?
    private var lights: [String] = []
    private var restore: [(String, [String: Any])] = []
    private var timer: Timer?
    private var pendingLevel: Float = 0
    private var pendingBeat = false
    private var restIndex = 0

    var palette: [String] { Self.palettes.first { $0.id == paletteId }?.colors ?? Self.palettes[0].colors }

    func start(room: HueRoom, hue: HueStore) async {
        await stop()
        error = nil
        guard await AVAudioApplication.requestRecordPermission() else {
            error = String(localized: "Glow Studio needs the microphone for music sync. Turn it on in Settings → Glow Studio.")
            return
        }
        self.hue = hue
        roomId = room.id
        lights = hue.lightsIn(room).map(\.id)
        mapper = LightMapper()
        analyzer = BeatAnalyzer()
        if let c = hue.client, !hue.demo, !c.isRemote {
            // husk hvordan lampene var, så vi kan sette dem tilbake
            if let all = try? await c.get("light") {
                restore = all.compactMap { l in
                    guard let id = l["id"] as? String, lights.contains(id) else { return nil }
                    var b: [String: Any] = ["on": ["on": (l["on"] as? [String: Any])?["on"] as? Bool ?? false]]
                    if let d = (l["dimming"] as? [String: Any])?["brightness"] { b["dimming"] = ["brightness": d] }
                    if let ct = l["color_temperature"] as? [String: Any], ct["mirek_valid"] as? Bool == true, let m = ct["mirek"] {
                        b["color_temperature"] = ["mirek": m]
                    } else if let xy = (l["color"] as? [String: Any])?["xy"] {
                        b["color"] = ["xy": xy]
                    }
                    return (id, b)
                }
            }
            stream = try? await EntertainmentStream.open(client: c, room: room, lights: Set(lights))
        } else if hue.client?.isRemote == true {
            error = String(localized: "Music sync only works at home, on the same network as the Bridge.")
            return
        }
        fast = stream != nil
        do {
            try startAudio()
        } catch {
            self.error = String(localized: "Couldn’t start the microphone.")
            await stop()
            return
        }
        running = true
        // ca. 25 oppdateringer i sekundet med strømming, ellers 8 (Bridge tåler ikke mer)
        timer = Timer.scheduledTimer(withTimeInterval: fast ? 0.04 : 0.125, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() async {
        timer?.invalidate(); timer = nil
        if engine.isRunning { engine.inputNode.removeTap(onBus: 0); engine.stop() }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        if let s = stream { await s.close() }
        stream = nil
        if let c = hue?.client, !(hue?.demo ?? true) {
            for (id, body) in restore { try? await c.put("light", id, body) }
            await hue?.refresh()
        }
        restore = []
        running = false
        level = 0
        roomId = nil
    }

    private func startAudio() throws {
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
        try s.setActive(true)
        let input = engine.inputNode
        let fmt = input.outputFormat(forBus: 0)
        analyzer.rate = Float(fmt.sampleRate)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] buf, _ in
            guard let ch = buf.floatChannelData?[0] else { return }
            let n = Int(buf.frameLength)
            let samples = Array(UnsafeBufferPointer(start: ch, count: n))
            Task { @MainActor in self?.feed(samples) }
        }
        engine.prepare()
        try engine.start()
    }

    private func feed(_ samples: [Float]) {
        let (lvl, beat) = analyzer.feed(samples, now: CACurrentMediaTime())
        pendingLevel = lvl
        if beat { pendingBeat = true }
    }

    private func tick() {
        guard running, let hue else { return }
        let beat = pendingBeat
        pendingBeat = false
        level = Double(pendingLevel)
        if beat { beatCount += 1 }
        let out = mapper.update(lights: lights, palette: palette, level: Double(pendingLevel), beat: beat, intensity: intensity,
                                    style: style, maxBrightness: maxBrightness)
        if let stream {
            stream.send(mapper.current)
        } else if !out.isEmpty {
            // vanlig modus: én lampe per kommando, rundt omkring, maks ca. 8 i sekundet
            let ids = out.keys.sorted()
            let id = ids[restIndex % ids.count]
            restIndex += 1
            if let (hex, bri) = out[id] {
                hue.musicSet(id, hex: hex, brightness: bri)
            }
        }
    }
}

/// Lydbiter → nivå (0–1) og «slag». Samme regler som PC-appen.
struct BeatAnalyzer {
    var rate: Float = 48000
    private var peak: Float = 1e-4
    private var bassPeak: Float = 1e-4
    private var bassAvg: Float = 0
    private var lastBeat: Double = -10
    private var lp: Float = 0
    static let beatGap = 0.36

    mutating func feed(_ x: [Float], now: Double) -> (Float, Bool) {
        guard x.count >= 64 else { return (0, false) }
        var sum: Float = 0, bassSum: Float = 0
        let a = 1 - expf(-2 * .pi * 150 / rate)          // lavpass ca. 150 Hz = bass
        for v in x {
            sum += v * v
            lp += a * (v - lp)
            bassSum += lp * lp
        }
        let rms = sqrtf(sum / Float(x.count)), bass = sqrtf(bassSum / Float(x.count))
        peak = max(rms, peak * 0.995, 1e-4)
        bassPeak = max(bass, bassPeak * 0.995, 1e-4)
        let level = min(1, rms / peak), b = min(1, bass / bassPeak)
        bassAvg = bassAvg * 0.9 + b * 0.1
        let silent = rms < 0.003
        let beat = !silent && b > 0.55 && b > bassAvg * 1.35 && now - lastBeat >= Self.beatGap
        if beat { lastBeat = now }
        return (silent ? 0 : level, beat)
    }
}

/// Bestemmer farge og lysstyrke per lampe ut fra musikken, uten brå hopp.
struct LightMapper {
    static let maxStep = 22.0
    private var offset = 0
    private var beats = 0
    private var bri: [String: Double] = [:]
    private var sent: [String: (String, Double)] = [:]
    private(set) var current: [(hex: String, bri: Double)] = []

    mutating func update(lights: [String], palette: [String], level: Double, beat: Bool, intensity: Double,
                         style: String = "pulse", maxBrightness: Double = 1) -> [String: (String, Double)] {
        if beat { beats += 1; if style != "calm" || beats % 2 == 0 { offset += 1 } }
        var out: [String: (String, Double)] = [:]
        current = []
        let swing = style == "calm" ? 0.35 : 0.75
        for (i, id) in lights.enumerated() {
            // «wave»: hver lampe ligger ett steg etter den forrige, så fargene vandrer bortover rommet
            let col = palette[((style == "wave" ? i * 2 : i) + offset) % palette.count]
            let target = max(1, min(100, (10 + 90 * ((1 - swing) + swing * level)) * max(0.3, intensity) * max(0.1, maxBrightness)))
            let prev = bri[id]
            let b = prev.map { max($0 - Self.maxStep, min($0 + Self.maxStep, target)) } ?? target
            bri[id] = b
            current.append((col, b))
            if let last = sent[id], last.0 == col, abs(last.1 - b) < 4 { continue }
            sent[id] = (col, b)
            out[id] = (col, b)
        }
        return out
    }
}

/// Hue Entertainment: én kryptert UDP-pakke (DTLS 1.2 med delt nøkkel) med fargen til alle lampene, mange ganger i sekundet.
final class EntertainmentStream {
    private let conn: NWConnection
    private let client: HueClient
    private let configId: String
    private let channels: [UInt8]
    private var seq: UInt8 = 0

    private init(conn: NWConnection, client: HueClient, configId: String, channels: [UInt8]) {
        self.conn = conn; self.client = client; self.configId = configId; self.channels = channels
    }

    /// Finner (eller lager) et Entertainment-område for rommet og kobler til. nil hvis det ikke går.
    static func open(client: HueClient, room: HueRoom, lights: Set<String>) async throws -> EntertainmentStream? {
        guard let psk = client.info.clientKey, let pskData = Data(hex: psk), client.info.pin != nil else { return nil }
        let confs = try await client.get("entertainment_configuration")
        let ents = try await client.get("entertainment")
        func lightOf(_ entId: String) -> String? {
            let e = ents.first { $0["id"] as? String == entId }
            return ((e?["renderer_reference"] as? [String: Any])?["rid"] as? String)
        }
        func lightsIn(_ c: [String: Any]) -> Set<String> {
            var s = Set<String>()
            for ch in c["channels"] as? [[String: Any]] ?? [] {
                for m in ch["members"] as? [[String: Any]] ?? [] {
                    if let rid = (m["service"] as? [String: Any])?["rid"] as? String, let l = lightOf(rid) { s.insert(l) }
                }
            }
            return s
        }
        let name = "Glow · \(room.name)"
        var best: [String: Any]?
        var bestN = 0
        for c in confs {
            let ids = lightsIn(c)
            let n = ids.intersection(lights).count
            if !ids.isEmpty && ids.isSubset(of: lights) && n > bestN { best = c; bestN = n }
        }
        if best == nil || Double(bestN) < Double(lights.count) * 0.6 {
            // lag «Glow · rom» med lampene fordelt fra venstre mot høyre
            let svc = ents.filter { ($0["renderer"] as? Bool) == true && lights.contains(((($0["renderer_reference"] as? [String: Any])?["rid"] as? String) ?? "")) }
            guard !svc.isEmpty else { return nil }
            if let mine = confs.first(where: { ($0["metadata"] as? [String: Any])?["name"] as? String == name }), let id = mine["id"] as? String {
                try? await client.delete("entertainment_configuration", id)
            }
            let n = svc.count
            let locs: [[String: Any]] = svc.enumerated().map { i, e in
                let x = n == 1 ? 0.0 : -1 + 2 * Double(i) / Double(n - 1)
                return ["service": ["rid": e["id"] as? String ?? "", "rtype": "entertainment"], "positions": [["x": x, "y": 0.8, "z": 0.0]]]
            }
            let cid = try await client.post("entertainment_configuration", [
                "type": "entertainment_configuration", "metadata": ["name": String(name.prefix(32))],
                "configuration_type": "screen", "locations": ["service_locations": locs]])
            best = try await client.get("entertainment_configuration").first { $0["id"] as? String == cid }
        }
        guard let conf = best, let cid = conf["id"] as? String, cid.count == 36 else { return nil }
        let chans = ((conf["channels"] as? [[String: Any]]) ?? [])
            .sorted { (($0["position"] as? [String: Any])?["x"] as? Double ?? 0) < (($1["position"] as? [String: Any])?["x"] as? Double ?? 0) }
            .compactMap { ($0["channel_id"] as? Int).map { UInt8(truncatingIfNeeded: $0) } }
        try await client.put("entertainment_configuration", cid, ["action": "start"])

        let tls = NWProtocolTLS.Options()
        let sec = tls.securityProtocolOptions
        let pskDD = pskData.withUnsafeBytes { DispatchData(bytes: $0) }
        let idDD = Data(client.info.key.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(sec, pskDD as __DispatchData, idDD as __DispatchData)
        if let cs = tls_ciphersuite_t(rawValue: 0x00A8) { sec_protocol_options_append_tls_ciphersuite(sec, cs) }   // PSK-AES128-GCM-SHA256
        sec_protocol_options_set_min_tls_protocol_version(sec, .DTLSv12)
        sec_protocol_options_set_max_tls_protocol_version(sec, .DTLSv12)
        let params = NWParameters(dtls: tls, udp: NWProtocolUDP.Options())
        let conn = NWConnection(host: NWEndpoint.Host(client.info.ip), port: 2100, using: params)
        let ok: Bool = await withCheckedContinuation { cont in
            var done = false
            conn.stateUpdateHandler = { st in
                guard !done else { return }
                switch st {
                case .ready: done = true; cont.resume(returning: true)
                case .failed, .cancelled: done = true; cont.resume(returning: false)
                default: break
                }
            }
            conn.start(queue: .global(qos: .userInteractive))
            DispatchQueue.global().asyncAfter(deadline: .now() + 6) {
                if !done { done = true; conn.cancel(); cont.resume(returning: false) }
            }
        }
        guard ok else {
            try? await client.put("entertainment_configuration", cid, ["action": "stop"])
            return nil
        }
        return EntertainmentStream(conn: conn, client: client, configId: cid, channels: chans)
    }

    /// colors: én (hex, lysstyrke) per lampe; fordeles på kanalene fra venstre mot høyre.
    func send(_ colors: [(hex: String, bri: Double)]) {
        guard !colors.isEmpty else { return }
        var d = Data("HueStream".utf8)
        d.append(contentsOf: [2, 0, seq, 0, 0, 0, 0] as [UInt8])
        seq &+= 1
        d += Data(configId.utf8)
        for (i, ch) in channels.prefix(20).enumerated() {
            let c = colors[i % colors.count]
            let v = UInt32(c.hex.prefix(6), radix: 16) ?? 0
            let k = max(0, min(1, c.bri / 100))
            d.append(ch)
            for comp in [(v >> 16) & 255, (v >> 8) & 255, v & 255] {
                let x = UInt16(min(65535, Double(comp) * 257 * k))     // 16 bit per farge, høy byte først
                d.append(UInt8(x >> 8))
                d.append(UInt8(x & 255))
            }
        }
        conn.send(content: d, completion: .idempotent)
    }

    func close() async {
        conn.cancel()
        try? await client.put("entertainment_configuration", configId, ["action": "stop"])
    }
}

extension Data {
    init?(hex: String) {
        let s = hex.trimmingCharacters(in: .whitespaces)
        guard s.count % 2 == 0 else { return nil }
        var out = Data(capacity: s.count / 2)
        var i = s.startIndex
        while i < s.endIndex {
            let j = s.index(i, offsetBy: 2)
            guard let b = UInt8(s[i..<j], radix: 16) else { return nil }
            out.append(b)
            i = j
        }
        self = out
    }
}

extension HueStore {
    /// Én lampe i musikk-synk (vanlig modus): farge og lysstyrke på ca. 0,1 s.
    func musicSet(_ id: String, hex: String, brightness: Double) {
        lights[id]?.color = Color(hex: hex)
        lights[id]?.brightness = brightness
        lights[id]?.on = true
        guard !demo, let c = client else { return }
        let (x, y) = Generator.xy(hex)
        Task { try? await c.put("light", id, ["on": ["on": true], "dimming": ["brightness": max(1, brightness)],
                                              "color": ["xy": ["x": x, "y": y]], "dynamics": ["duration": 100]]) }
    }
}
