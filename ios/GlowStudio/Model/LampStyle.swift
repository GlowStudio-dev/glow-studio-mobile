import Foundation

/// Hvordan en lampe ser ut og lyser i 3D, ut fra arketypen Bridge oppgir (samme regler som PC-appen).
enum LampStyle {
    enum Shape { case ceiling, pendant, floor, table, wall, strip, bar, orb, spot, ground }
    enum Beam { case omni, down, up }

    /// Opp-og-ned-lamper (Ensis, Ingo …) er to lys i én armatur. Bridge kaller dem ofte bare «pendant_long» –
    /// navnet («… up 1» / «… down 1») sier hvilken som lyser opp og hvilken som lyser ned.
    static func resolve(_ a: String, name: String) -> String {
        if a.hasPrefix("up_and_down_") { return a }
        let n = " " + name.lowercased() + " "
        guard a == "up_and_down" || a == "pendant_long" || n.contains("ensis") || n.contains("ingo") else { return a }
        if n.contains(" up ") || n.contains(" opp ") { return "up_and_down_up" }
        if n.contains(" down ") || n.contains(" ned ") { return "up_and_down_down" }
        return a
    }

    static func shape(_ a: String) -> Shape {
        switch a {
        case "ceiling_round", "ceiling_square", "ceiling_horizontal", "ceiling_tube", "recessed_ceiling", "hue_centris": return .ceiling
        case "pendant_round", "pendant_long", "pendant_spot", "up_and_down", "up_and_down_up", "up_and_down_down": return .pendant
        case "floor_shade", "floor_lantern", "hue_signe", "hue_tube": return .floor
        case "table_shade", "table_wash", "desk_lamp", "flexible_lamp": return .table
        case "wall_spot", "wall_lantern", "wall_washer": return .wall
        case "hue_lightstrip", "string_light", "christmas_tree": return .strip
        case "hue_play": return .bar
        case "hue_go", "hue_bloom", "hue_iris": return .orb
        case "single_spot", "double_spot", "spot_bulb": return .spot
        case "recessed_floor", "ground_spot", "bollard": return .ground
        default: return .table
        }
    }

    static func beam(_ a: String) -> Beam {
        switch a {
        case "up_and_down_up", "wall_washer": return .up
        case "up_and_down_down", "pendant_spot", "recessed_ceiling", "single_spot", "double_spot", "spot_bulb", "ceiling_round",
             "ceiling_square", "ceiling_horizontal", "hue_centris": return .down
        default: return .omni
        }
    }

    /// Standardhøyde i meter når lampen ikke er pekt ut i AR.
    static func height(_ a: String, ceiling: Double = 2.5) -> Double {
        switch shape(a) {
        case .ceiling: return ceiling - 0.05
        case .pendant: return ceiling - 0.75
        case .floor: return 1.5
        case .table: return 0.8
        case .wall: return 1.8
        case .strip: return 0.5
        case .bar: return 0.55
        case .orb: return 0.35
        case .spot: return ceiling - 0.1
        case .ground: return 0.05
        }
    }
}
