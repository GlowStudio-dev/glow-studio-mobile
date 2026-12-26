import SwiftUI

// Hue-inspirerte byggeklosser – brede romkort, bryter, glider og scenebobler – i Glow Studio-stil.

/// Av/på-bryter som i Hue-appen, med tydelig klikk.
struct GlowSwitch: View {
    var on: Bool
    var tint: Color = Theme.accent
    var action: (Bool) -> Void

    var body: some View {
        Button {
            Haptics.toggle(!on)
            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) { action(!on) }
        } label: {
            // Glow-bryter: mørk «glassrenne» der knotten selv lyser i lysets farge når den er på
            ZStack(alignment: on ? .trailing : .leading) {
                Capsule().fill(Color.black.opacity(0.35))
                    .overlay(Capsule().strokeBorder(on ? tint.opacity(0.9) : Color.white.opacity(0.18), lineWidth: 1.5))
                Circle().fill(on ? tint : Color.white.opacity(0.55))
                    .overlay(Circle().fill(RadialGradient(colors: [.white.opacity(on ? 0.8 : 0.3), .clear], center: .topLeading, startRadius: 1, endRadius: 14)))
                    .shadow(color: on ? tint.opacity(0.9) : .clear, radius: 8)
                    .padding(5)
            }
            .frame(width: 58, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? String(localized: "On") : String(localized: "Off"))
        .accessibilityAddTraits(.isButton)
    }
}

/// Bred lysstyrkeglider med knott. Bare sidelengs dra endrer verdien – opp/ned ruller siden.
struct CardSlider: View {
    var value: Double
    var on: Bool
    var dark: Bool = false
    var colors: [Color] = []
    var onChange: (Double) -> Void
    @State private var dragging: Double?
    @State private var axis: Axis?
    @State private var steps = StepHaptics()

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let v = dragging ?? (on ? value : 0)
            let x = max(14, min(w - 14, CGFloat(v / 100) * w))
            let fill = colors.isEmpty ? [Theme.warm, Theme.warm] : (colors.count == 1 ? colors + colors : colors)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0.35)).frame(height: 12)
                    .overlay(Capsule().strokeBorder(.white.opacity(0.1)))
                Capsule().fill(LinearGradient(colors: fill, startPoint: .leading, endPoint: .trailing))
                    .frame(width: x, height: 12).opacity(on ? 1 : 0)
                    .shadow(color: (fill.last ?? .clear).opacity(on ? 0.6 : 0), radius: 6)
                // ring-knott (ikke en hvit kule)
                Circle().strokeBorder(.white, lineWidth: 3).background(Circle().fill(fill.last ?? .white))
                    .frame(width: 24, height: 24)
                    .offset(x: x - 12)
                    .opacity(on || dragging != nil ? 1 : 0.0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { g in
                        if axis == nil {
                            axis = abs(g.translation.width) > abs(g.translation.height) * 1.3 ? .horizontal : .vertical
                            if axis == .horizontal { steps.begin(v) }
                        }
                        guard axis == .horizontal else { return }
                        let nv = max(1, min(100, Double(g.location.x / w) * 100))
                        dragging = nv; steps.update(nv); onChange(nv)
                    }
                    .onEnded { _ in dragging = nil; axis = nil; steps.end() }
            )
            .onTapGesture(coordinateSpace: .local) { p in
                Haptics.tap(); onChange(max(1, min(100, Double(p.x / w) * 100)))
            }
        }
        .frame(height: 30)
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Brightness"))
        .accessibilityValue("\(Int(value)) %")
        .accessibilityAdjustableAction { d in onChange(d == .increment ? min(100, value + 10) : max(1, value - 10)) }
    }
}

extension Color {
    /// Omtrentlig lyshet (0–1), for å velge mørk eller lys tekst på kortet.
    var luminance: Double {
        let c = UIColor(self); var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299 * r + 0.587 * g + 0.114 * b
    }
}

/// Bredt romkort: hele kortet i lysets farger (alle fargene, ikke bare én), bryter, glider, prosent og sist brukte scene.
struct RoomCard: View {
    @EnvironmentObject var hue: HueStore
    let room: HueRoom

    var body: some View {
        let lights = hue.lightsIn(room)
        let lit = lights.filter(\.on)
        let on = hue.roomOn(room) || !lit.isEmpty
        let cols = Array(lit.map(\.color).prefix(4))
        let blend = Color.blend(cols)
        let bri = hue.roomBrightness(room)
        let lastScene = hue.currentScene(for: room)

        NavigationLink(value: room.id) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    LightGlyph(symbol: Symbols.room(room.archetype, zone: room.isZone), on: on, color: blend, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(room.name).font(.title3.weight(.semibold)).lineLimit(1)
                        Group {
                            // som i Hue-appen: strømmen er slått av på bryteren → «Kan ikke nås»
                            let gone = lights.filter { !$0.reachable }.count
                            if !lights.isEmpty && gone == lights.count {
                                Text(String(localized: "Unreachable"))
                            } else if on {
                                Text(lastScene.map { "\($0.name) · " } ?? "") + Text("\(Int(bri.rounded())) %")
                                    + Text(lit.count < lights.count ? " · " + String(localized: "\(lit.count) of \(lights.count) on") : "")
                                    + Text(gone > 0 ? " · " + String(localized: "\(gone) unreachable") : "")
                            } else {
                                Text(lights.isEmpty ? String(localized: "No lights")
                                     : gone > 0 ? String(localized: "Off") + " · " + String(localized: "\(gone) unreachable")
                                     : String(localized: "Off"))
                            }
                        }
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    GlowSwitch(on: on, tint: blend) { hue.setRoom(room, on: $0) }
                }
                CardSlider(value: bri, on: on, colors: cols) { hue.setRoom(room, brightness: $0) }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18).padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                // Glow-kort: mørkt glass, med lyset som en myk glød fra hjørnet – fargene «lekker» inn i kortet
                ZStack {
                    Color(white: 0.11).opacity(0.82)   // fast glass – ingen levende uskarphet, jevn scrolling
                    if on {
                        RadialGradient(colors: [(cols.first ?? blend).opacity(0.55), .clear], center: .topLeading, startRadius: 4, endRadius: 260)
                        RadialGradient(colors: [(cols.last ?? blend).opacity(0.35), .clear], center: .bottomTrailing, startRadius: 4, endRadius: 220)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(on ? AnyShapeStyle(LinearGradient(colors: (cols.count > 1 ? cols : [blend, blend.opacity(0.3)]).map { $0.opacity(0.85) },
                                                                    startPoint: .topLeading, endPoint: .bottomTrailing))
                                     : AnyShapeStyle(Color.white.opacity(0.1)), lineWidth: on ? 1.5 : 1)
            )
            .animation(.easeInOut(duration: 0.35), value: on)
        }
        .buttonStyle(PressableStyle())
        .contextMenu {
            Button { hue.setRoom(room, on: !on) } label: { Label(on ? String(localized: "Turn off") : String(localized: "Turn on"), systemImage: "power") }
            ForEach(hue.scenes.filter { $0.groupId == room.id }.prefix(8)) { s in
                Button { Haptics.success(); hue.recall(s) } label: { Label(s.name, systemImage: "sparkles") }
            }
        }
    }
}

/// Scene som rund «boble» med fargene sine, som i Hue – sist brukte får en ring.
struct SceneBubble: View {
    let scene: HueScene
    var active: Bool = false

    var body: some View {
        let cols = scene.colors.isEmpty ? [Theme.warm] : scene.colors
        VStack(spacing: 10) {
            Circle()
                .fill(AngularGradient(colors: cols + [cols[0]], center: .center))
                .overlay(Circle().fill(RadialGradient(colors: [.white.opacity(0.25), .clear], center: .topLeading, startRadius: 2, endRadius: 40)))
                .frame(width: 58, height: 58)
                .overlay(Circle().strokeBorder(.white, lineWidth: active ? 3 : 0).padding(-5))

            Text(scene.name)
                .font(.footnote.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.85)
                .frame(height: 34, alignment: .top)
        }
        .padding(.vertical, 14).padding(.horizontal, 6)
        .frame(maxWidth: .infinity)
        .glassCard(tint: active ? (cols.first ?? .clear).opacity(0.18) : nil, corner: 20)
        .overlay(alignment: .topTrailing) { SceneDynamicButton(scene: scene).padding(6) }   // fargene ruller
    }
}
