import SwiftUI

/// Scenegeneratoren fra PC-appen: farger ut fra stemning og fargeharmoni, ett utkast per lampe.
enum Harmony: String, CaseIterable, Identifiable {
    case style = "Style colours", analogous = "Analogous", complementary = "Complementary",
         triad = "Triad", mono = "Monochrome", surprise = "Surprise me"
    var id: String { rawValue }
    var name: String { String(localized: String.LocalizationValue(rawValue)) }
}

struct Draft: Equatable {
    var hex: String
    var brightness: Double
    var on = true
}

struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

enum Generator {
    static func hsv(_ hex: String) -> (Double, Double, Double) {
        let v = UInt32(hex.prefix(6), radix: 16) ?? 0xFFFFFF
        let r = Double((v >> 16) & 255) / 255, g = Double((v >> 8) & 255) / 255, b = Double(v & 255) / 255
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        var h = 0.0
        if d > 0 {
            if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == g { h = (b - r) / d + 2 }
            else { h = (r - g) / d + 4 }
            h /= 6
            if h < 0 { h += 1 }
        }
        return (h, mx == 0 ? 0 : d / mx, mx)
    }

    static func hex(_ h: Double, _ s: Double, _ v: Double) -> String {
        let hh = (h.truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1)
        let ss = min(1, max(0, s)), vv = min(1, max(0, v))
        let i = Int(hh * 6) % 6, f = hh * 6 - Double(Int(hh * 6))
        let p = vv * (1 - ss), q = vv * (1 - f * ss), t = vv * (1 - (1 - f) * ss)
        let (r, g, b): (Double, Double, Double) = [(vv, t, p), (q, vv, p), (p, vv, t), (p, q, vv), (t, p, vv), (vv, p, q)][i]
        return String(format: "%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }

    static func moodFromText(_ text: String) -> Mood? {
        let words = text.lowercased().replacingOccurrences(of: ",", with: " ").split(separator: " ").map(String.init)
        var best: Mood?, score = 0
        for m in Moods.all {
            var s = 0
            for w in words {
                for k in m.keywords {
                    if w == k { s += 2 }
                    else if (k.count >= 3 && w.hasPrefix(k)) || (w.count >= 4 && k.hasPrefix(w)) { s += 1 }
                }
            }
            if s > score { best = m; score = s }
        }
        return best
    }

    static func palette(_ harmony: Harmony, base: String, mood: Mood, rng: inout SeededRandom) -> [String] {
        var (h, s, _) = hsv(base)
        s = max(s, 0.55)
        switch harmony {
        case .style: return mood.colors
        case .analogous: return [-40.0, -20, 0, 20, 40].map { hex(h + $0 / 360, s, 1) }
        case .complementary: return [hex(h, s, 1), hex(h + 0.5, s, 1), hex(h + 0.04, s * 0.7, 1), hex(h + 0.54, s * 0.8, 1), hex(h - 0.04, s, 1)]
        case .triad:
            var out: [String] = []
            for j in 0..<2 {
                for k in 0..<3 {
                    let hue: Double = h + Double(k) / 3.0 + Double(j) * 0.03
                    let sat: Double = s * (1.0 - Double(j) * 0.2)
                    out.append(hex(hue, sat, 1))
                }
            }
            return Array(out.prefix(5))
        case .mono: return [1, 0.85, 0.7, 0.55, 0.4].map { hex(h, $0, 1) }
        case .surprise:
            let start = Double.random(in: 0..<1, using: &rng)
            let step = [0.08, 0.15, 0.33, 0.5, 0.62].randomElement(using: &rng) ?? 0.33
            return (0..<5).map { hex(start + Double($0) * step, Double.random(in: 0.6...1, using: &rng), 1) }
        }
    }

    /// lights: lampe-ID-er (sorteres på navn), brightness/variation 0–100.
    static func generate(lights: [HueLight], harmony: Harmony, mood: Mood, base: String = "7C6CFF",
                         brightness: Double = 60, variation: Double = 40, seed: UInt64) -> [String: Draft] {
        var rng = SeededRandom(seed)
        var colors = palette(harmony, base: base, mood: mood, rng: &rng)
        colors.shuffle(using: &rng)
        let range: ClosedRange<Double> = harmony == .style ? mood.bri : 25...90
        let v = max(0, min(100, variation)) / 100
        var out: [String: Draft] = [:]
        for (i, l) in lights.sorted(by: { $0.name < $1.name }).enumerated() {
            var (hh, ss, vv) = hsv(colors[i % colors.count])
            hh += Double.random(in: -1...1, using: &rng) * v * 0.04
            ss *= 1 - Double.random(in: 0...max(0.0001, v * 0.25), using: &rng)
            var level = range.lowerBound + (range.upperBound - range.lowerBound) * brightness / 100
            level *= 1 + Double.random(in: -1...1, using: &rng) * v * 0.45
            out[l.id] = Draft(hex: hex(hh, ss, vv), brightness: max(3, min(100, level.rounded())))
        }
        return out
    }

    private static let adjectives: [(Double, String)] = [(0, "Glowing"), (0.06, "Amber"), (0.12, "Golden"), (0.2, "Fresh"), (0.33, "Emerald"),
        (0.45, "Turquoise"), (0.55, "Arctic"), (0.63, "Midnight"), (0.72, "Cosmic"), (0.8, "Violet"), (0.88, "Magenta"), (0.95, "Ruby")]
    private static let nouns = ["Dream", "Evening", "Glow", "Lounge", "Sky", "Moment", "Wave", "Pulse", "Shimmer", "Calm"]

    static func suggestName(_ drafts: [String: Draft], seed: UInt64) -> String {
        guard !drafts.isEmpty else { return String(localized: "New scene") }
        var rng = SeededRandom(seed)
        let hues = drafts.values.map { hsv($0.hex).0 }.sorted()
        let avg = hues[hues.count / 2]
        let adj = adjectives.last { avg >= $0.0 }?.1 ?? "Glowing"
        return String("\(adj) \(nouns.randomElement(using: &rng) ?? "Glow")".prefix(32))
    }

    /// sRGB-hex -> CIE xy (Hue bruker xy; Bridge klipper selv til lampas fargeområde).
    static func xy(_ hexStr: String) -> (Double, Double) {
        let v = UInt32(hexStr.prefix(6), radix: 16) ?? 0xFFFFFF
        func lin(_ c: Double) -> Double { c > 0.04045 ? pow((c + 0.055) / 1.055, 2.4) : c / 12.92 }
        let r = lin(Double((v >> 16) & 255) / 255), g = lin(Double((v >> 8) & 255) / 255), b = lin(Double(v & 255) / 255)
        let X = r * 0.664511 + g * 0.154324 + b * 0.162028
        let Y = r * 0.283881 + g * 0.668433 + b * 0.047685
        let Z = r * 0.000088 + g * 0.072310 + b * 0.986039
        let sum = X + Y + Z
        return sum > 0 ? ((X / sum * 10000).rounded() / 10000, (Y / sum * 10000).rounded() / 10000) : (0.3227, 0.329)
    }
}

extension Color {
    init(hex: String) {
        let v = UInt32(hex.prefix(6), radix: 16) ?? 0xFFFFFF
        self.init(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
}
