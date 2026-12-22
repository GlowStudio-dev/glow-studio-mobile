import SwiftUI

/// Det lille av fargeverktøyet fra iPhone-appen som Apple TV trenger.
enum Generator {
    static func xy(_ hexStr: String) -> (Double, Double) {
        let v = UInt32(hexStr.prefix(6), radix: 16) ?? 0xFFFFFF
        func lin(_ c: Double) -> Double { c > 0.04045 ? pow((c + 0.055) / 1.055, 2.4) : c / 12.92 }
        let r = lin(Double((v >> 16) & 255) / 255), g = lin(Double((v >> 8) & 255) / 255), b = lin(Double(v & 255) / 255)
        let X = r * 0.664511 + g * 0.154324 + b * 0.162028
        let Y = r * 0.283881 + g * 0.668433 + b * 0.047685
        let Z = r * 0.000088 + g * 0.072310 + b * 0.986039
        let sum = X + Y + Z
        return sum > 0 ? (X / sum, Y / sum) : (0.3227, 0.329)
    }
}

extension Color {
    init(hex: String) {
        let v = UInt32(hex.prefix(6), radix: 16) ?? 0xFFFFFF
        self.init(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
}
