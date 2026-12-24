import SwiftUI

/// Levende effekter i et rom – samme effekter og sikkerhetsgrenser som PC- og Android-appen:
/// myke overganger (0,6–5 s etter fart), maks 80 % lysstyrke, ingen strobe, maks ti kommandoer i sekundet hjemme (Bridgens grense).
/// Lysene settes tilbake slik de var når effekten stoppes (eller etter 30 minutter).
struct LiveEffect { let id: String; let desc: String; let a: String; let b: String }

@MainActor
final class LiveFx: ObservableObject {
    static let shared = LiveFx()
    struct Running: Equatable { let room: String; let effect: String }
    @Published private(set) var running: Running?
    private var task: Task<Void, Never>?
    /// Farten kan endres mens effekten går (0–100).
    var speed: Double = 75
    private var gen = 0               // hvilken kjøring dette er
    private var noRestoreGen = -1     // kjøringen som ble avbrutt av deg (skal ikke sette lysene tilbake)

    static let effects: [LiveEffect] = [
        LiveEffect(id: "Wave", desc: "Colour wave gliding through the lights in the room.", a: "27CFFF", b: "A900FF"),
        LiveEffect(id: "Police", desc: "Soft fade between red and blue. No strobe.", a: "FF1744", b: "1456FF"),
        LiveEffect(id: "Fire & Ice", desc: "Warm colours on some lights, cool blue on the rest.", a: "FF6D10", b: "00CFFF"),
        LiveEffect(id: "Disco", desc: "Staggered rainbow colours. Not music-synced.", a: "FF2FB3", b: "13F0D2"),
        LiveEffect(id: "Thunderstorm", desc: "Dark blue mood with calm, cool light pulses.", a: "2038D2", b: "B3D9FF"),
        LiveEffect(id: "Fireworks", desc: "Colourful “bursts” that light up and fade around the room. No strobe.", a: "FF2D55", b: "FFD60A"),
        LiveEffect(id: "Candlelight", desc: "Warm lights flickering gently like real candles.", a: "FF8A1F", b: "FFC46B"),
        LiveEffect(id: "Christmas lights", desc: "Red, green and gold twinkling slowly like Christmas lights.", a: "E01E37", b: "1FA54A"),
        LiveEffect(id: "Snowfall", desc: "White and icy blue glimmers falling through the room.", a: "DCEBFF", b: "7FB8FF"),
    ]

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
    nonisolated static func frame(_ name: String, step: Int, intensity: Double, count n: Int) -> [(String, Int)] {
        let k = min(80, max(10, intensity)) / 100
        return (0..<n).map { i in
            let wave = smooth(Double(step) / 8 - Double(i) / Double(max(1, n)))
            var c = "FFFFFF", lv = 50.0
            switch name {
            case "Wave": c = mix("14DFFF", "A000FF", wave); lv = 25 + 65 * wave
            case "Police": c = mix("FF1744", "1456FF", smooth(Double(step) / 4 + Double(i % 2) * 0.5)); lv = 55
            case "Fire & Ice":
                c = i < max(1, n / 2) ? mix("FF3A05", "FFB04A", wave) : mix("1247FF", "00DAFF", wave); lv = 40 + 35 * wave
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
            default: break
            }
            return (c, max(1, Int((lv * k).rounded())))
        }
    }

    nonisolated static func interval(_ speed: Double) -> Double { 5 - 4.4 * min(100, max(0, speed)) / 100 }   // 5 s … 0,6 s, alltid myke overganger

    func start(_ hue: HueStore, room: HueRoom, effect: String, speed: Double = 75, intensity: Double = 65, minutes: Double = 30) {
        stop()
        let lights = room.lightIds.compactMap { hue.lights[$0] }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        guard !lights.isEmpty else { return }
        running = Running(room: room.id, effect: effect)
        self.speed = speed
        gen += 1
        let myGen = gen
        task = Task { [weak self] in
            let until = Date().addingTimeInterval(minutes * 60)
            var step = 0
            while !Task.isCancelled && Date() < until {
                let t0 = Date()
                let period = Self.interval(self?.speed ?? speed)
                for (i, (hex, bri)) in Self.frame(effect, step: step, intensity: intensity, count: lights.count).enumerated() {
                    if Task.isCancelled { break }
                    let l = lights[i]
                    var body: [String: Any] = ["on": ["on": true], "dimming": ["brightness": bri], "dynamics": ["duration": Int(period * 1000)]]
                    if l.hasColor { let (x, y) = Generator.xy(hex); body["color"] = ["xy": ["x": x, "y": y]] }
                    await hue.writeLight(l.id, body, color: Color(hex: hex), brightness: Double(bri), on: true)
                    // Hjemme: ca. 10 kommandoer i sekundet (det Bridge tåler). Borte via Philips' sky: forsiktigere.
                    try? await Task.sleep(nanoseconds: hue.away ? 400_000_000 : 100_000_000)
                }
                step += 1
                let wait = period - Date().timeIntervalSince(t0)
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            }
            // Sett lysene tilbake slik de var – men ikke når du selv har valgt en scene eller slått av imens
            for l in lights where self?.noRestoreGen != myGen {
                var body: [String: Any] = ["on": ["on": l.on]]
                if l.on { body["dimming"] = ["brightness": max(1, l.brightness)] }
                if l.hasColor { let (x, y) = Generator.xy(l.color.hexString); body["color"] = ["xy": ["x": x, "y": y]] }
                await hue.writeLight(l.id, body, color: l.color, brightness: l.brightness, on: l.on)
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            if self?.gen == myGen { self?.running = nil }
        }
    }

    func stop() { task?.cancel(); task = nil }

    /// Du valgte en scene eller slo av lyset mens effekten gikk: stopp uten å sette lysene tilbake. True hvis en gikk.
    @discardableResult
    func interrupt() -> Bool {
        guard running != nil, task != nil else { return false }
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
    func writeLight(_ id: String, _ body: [String: Any], color: Color, brightness: Double, on: Bool) async {
        lights[id]?.on = on
        lights[id]?.brightness = brightness
        lights[id]?.color = color
        if demo { return }
        try? await client?.put("light", id, body)
    }
}
