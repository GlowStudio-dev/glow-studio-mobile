import SwiftUI

/// Kontroller for én lampe – eller flere samtidig (en stabel eller lamper du har valgt): lysstyrke, farge og hvitt lys.
struct LightControlSheet: View {
    @EnvironmentObject var hue: HueStore
    @Environment(\.dismiss) private var dismiss
    let lightIds: [String]
    init(lightId: String) { lightIds = [lightId] }
    init(lightIds: [String]) { self.lightIds = lightIds }
    private var lightId: String { lightIds.first ?? "" }
    private var all: [HueLight] { lightIds.compactMap { hue.lights[$0] } }
    @State private var bri: Double = 50
    @State private var mode = 0                      // 0 = farge, 1 = hvitt

    private var light: HueLight? {
        // Flere lamper: oppfør deg som én – på hvis noen er på, felles farge, og kan farge/hvitt hvis alle kan det
        guard var l = hue.lights[lightId] else { return nil }
        if lightIds.count > 1 {
            l.on = all.contains(where: \.on)
            l.hasColor = all.allSatisfy(\.hasColor) || (all.contains(where: \.hasColor) && !all.contains(where: \.hasCT))
            l.hasCT = all.contains(where: \.hasCT)
            l.name = String(localized: "\(all.count) lights together")
        }
        return l
    }

    private let presets = ["FF6A3D", "FFB347", "FFE29A", "9BE564", "3DDBD9", "4C8DFF", "8B5CF6", "FF4FA3"]
    private let whites: [(String, Double)] = [("2200 K", 454), ("2700 K", 370), ("4000 K", 250), ("6500 K", 153)]

    var body: some View {
        if let light {
            NavigationStack {
                ScrollView {
                    VStack(spacing: 26) {
                        HStack(alignment: .center, spacing: 22) {
                            BrightnessPill(value: $bri, on: light.on, color: light.color) { v in for id in lightIds { hue.setLight(id, brightness: v) } }
                                .frame(width: 104, height: 230)
                            VStack(alignment: .leading, spacing: 12) {
                                Text(light.on ? "\(Int(bri.rounded())) %" : String(localized: "Off"))
                                    .font(.system(size: 42, weight: .bold, design: .rounded))
                                    .contentTransition(.numericText())
                                Button {
                                    Haptics.toggle(!light.on)
                                    withAnimation { if lightIds.count > 1 { hue.setLights(lightIds, on: !light.on) } else { hue.toggleLight(lightId) } }
                                } label: {
                                    Label(light.on ? String(localized: "Turn off") : String(localized: "Turn on"), systemImage: "power")
                                        .font(.headline).padding(.horizontal, 16).padding(.vertical, 11)
                                        .glassCard(corner: 18)
                                }
                                .buttonStyle(PressableStyle())
                                Button { for id in lightIds { hue.identify(id) } } label: {
                                    Label(String(localized: "Blink"), systemImage: "light.beacon.max").font(.subheadline)
                                }
                            }
                            Spacer(minLength: 0)
                        }

                        if light.hasColor && light.hasCT {
                            Picker("", selection: $mode) {
                                Text(String(localized: "Colour")).tag(0)
                                Text(String(localized: "White")).tag(1)
                            }
                            .pickerStyle(.segmented)
                        }

                        if light.hasColor && (mode == 0 || !light.hasCT) {
                            ColorWheel(current: light.color) { hex in for id in lightIds where hue.lights[id]?.hasColor == true { hue.setLight(id, hex: hex) } }
                                .frame(width: 270, height: 270)
                            HStack(spacing: 10) {
                                ForEach(presets, id: \.self) { h in
                                    Button { Haptics.tap(); for id in lightIds where hue.lights[id]?.hasColor == true { hue.setLight(id, hex: h) } } label: {
                                        Circle().fill(Color(hex: h)).frame(width: 32, height: 32)
                                            .overlay(Circle().stroke(.white.opacity(0.5), lineWidth: 1.5))
                                    }
                                }
                            }
                        } else if light.hasCT {
                            WhiteSlider(range: light.mirek) { m in for id in lightIds { hue.setLight(id, mirek: m) } }
                                .frame(height: 64)
                            HStack(spacing: 10) {
                                ForEach(whites, id: \.0) { w in
                                    Button { for id in lightIds { hue.setLight(id, mirek: w.1) } } label: {
                                        VStack(spacing: 6) {
                                            Circle().fill(ColorMath.mirekToColor(w.1)).frame(width: 34, height: 34)
                                            Text(w.0).font(.caption2).foregroundStyle(.secondary)
                                        }
                                    }
                                    .buttonStyle(PressableStyle())
                                    .frame(maxWidth: .infinity)
                                }
                            }
                        }
                    }
                    .padding(20)
                }
                .background(GlowBackground(colors: light.on ? [light.color] : []))
                .navigationTitle(light.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Done")) { dismiss() } }
                }
                .onAppear {
                    bri = max(1, light.brightness)
                    mode = light.hasColor ? 0 : 1
                }
            }
            .presentationDetents([.large])
            .presentationBackground(.clear)
        }
    }
}

/// Fargehjul: vinkel = fargetone, avstand fra midten = metning. Dra for å velge.
struct ColorWheel: View {
    var current: Color
    var onPick: (String) -> Void
    @State private var knob: CGPoint?

    var body: some View {
        GeometryReader { geo in
            let r = min(geo.size.width, geo.size.height) / 2
            let c = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            ZStack {
                Circle().fill(AngularGradient(colors: (0...12).map { Color(hue: Double($0) / 12, saturation: 1, brightness: 1) },
                                              center: .center))
                Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center, startRadius: 0, endRadius: r))
                Circle()
                    .fill(current)
                    .frame(width: 34, height: 34)
                    .overlay(Circle().stroke(.white, lineWidth: 4))
                    .shadow(radius: 6)
                    .position(knob ?? point(for: current, c, r))
            }
            .shadow(color: current.opacity(0.4), radius: 30)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        var dx = g.location.x - c.x, dy = g.location.y - c.y
                        let d = hypot(dx, dy)
                        if d > r { dx *= r / d; dy *= r / d }
                        if knob == nil { Haptics.prepare(); Haptics.tap() }
                        let seg = Int((atan2(dy, dx) + .pi) / (.pi / 6))          // 12 fargefelt rundt hjulet
                        if let k = knob, Int((atan2(k.y - c.y, k.x - c.x) + .pi) / (.pi / 6)) != seg { Haptics.tick() }
                        knob = CGPoint(x: c.x + dx, y: c.y + dy)
                        var h = atan2(dy, dx) / (2 * .pi)
                        if h < 0 { h += 1 }
                        let sat = min(1, hypot(dx, dy) / r)
                        onPick(Color(hue: h, saturation: sat, brightness: 1).hexString)
                    }
                    .onEnded { _ in knob = nil }
            )
        }
    }

    private func point(for color: Color, _ c: CGPoint, _ r: CGFloat) -> CGPoint {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        let ang = h * 2 * .pi
        return CGPoint(x: c.x + cos(ang) * s * r, y: c.y + sin(ang) * s * r)
    }
}

/// Hvitt lys: dra fra varmt (venstre) til kaldt (høyre).
struct WhiteSlider: View {
    let range: ClosedRange<Double>
    var onPick: (Double) -> Void
    @State private var x: CGFloat = 0.4

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                LinearGradient(colors: [ColorMath.mirekToColor(range.upperBound), ColorMath.mirekToColor((range.lowerBound + range.upperBound) / 2),
                                        ColorMath.mirekToColor(range.lowerBound)], startPoint: .leading, endPoint: .trailing)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                Circle().fill(.white).frame(width: 30, height: 30).shadow(radius: 4)
                    .offset(x: x * (geo.size.width - 40) + 5)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { g in
                    let nx = min(1, max(0, g.location.x / geo.size.width))
                    if Int(nx * 10) != Int(x * 10) { if nx <= 0 || nx >= 1 { Haptics.edge() } else { Haptics.tick() } }
                    x = nx
                    onPick(range.upperBound - Double(x) * (range.upperBound - range.lowerBound))
                }
            )
        }
    }
}
