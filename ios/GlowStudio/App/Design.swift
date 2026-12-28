import SwiftUI
import UIKit

/// Felles utseende for hele appen, i samme ånd som Apple Hjem: mørk bakgrunn med myke farger fra lyset,
/// glassfliser, avrundede hjørner og tydelige ikoner.
enum Theme {
    /// Aksentfargen du har valgt under Innstillinger → Utseende (som på PC-en).
    static var accent: Color { AccentChoice.current }
    static let warm = Color(red: 1.0, green: 0.78, blue: 0.45)
    static let panel = Color(white: 1, opacity: 0.07)
    static let panelStrong = Color(white: 1, opacity: 0.12)
    static let background = Color(red: 0.035, green: 0.04, blue: 0.06)
    static let corner: CGFloat = 22
}

// MARK: bakgrunn

/// Mørk bakgrunn med myke fargeskyer. Fargene kommer fra lampene som lyser, så appen «gløder» med hjemmet ditt.
struct GlowBackground: View {
    var colors: [Color] = []

    var body: some View {
        // Bare de tre første fargene teller – da tegnes ikke den tunge uskarpe bakgrunnen på nytt ved hver liten endring.
        GlowBackgroundLayer(colors: Array(colors.prefix(3))).equatable()
    }
}

private struct GlowBackgroundLayer: View, Equatable {
    var colors: [Color]
    /// Grov fargenøkkel: små endringer (dynamiske scener som glir sakte) tegner ikke den tunge uskarpe bakgrunnen på nytt.
    static func key(_ c: [Color]) -> [Int] {
        c.map { col in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(col).getRed(&r, green: &g, blue: &b, alpha: &a)
            return Int((r * 5).rounded()) * 100 + Int((g * 5).rounded()) * 10 + Int((b * 5).rounded())
        }
    }
    static func == (a: Self, b: Self) -> Bool { key(a.colors) == key(b.colors) }

    var body: some View {
        let c = colors.isEmpty ? [Theme.accent, Color(red: 0.2, green: 0.45, blue: 0.9)] : colors
        ZStack {
            Theme.background
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                let k = AppLook.current == .glow ? 1.0 : AppLook.current == .muted ? 0.5 : 0.25
                ZStack {
                    Circle().fill(c[0].opacity(0.32 * k)).frame(width: w * 1.1).offset(x: -w * 0.35, y: -h * 0.38)
                    Circle().fill(c[min(1, c.count - 1)].opacity(0.24 * k)).frame(width: w * 0.95).offset(x: w * 0.42, y: -h * 0.12)
                    if c.count > 2 && k == 1 { Circle().fill(c[2].opacity(0.16)).frame(width: w).offset(x: -w * 0.1, y: h * 0.42) }
                }
                .blur(radius: 90)
                .frame(width: w, height: h)
                .drawingGroup()                 // tegnes på skjermkortet i ett lag – mye raskere
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.8), value: Self.key(colors))
    }
}

/// Utseende: Glød (mye farge og lys), Dempet (rolig, fargen som et skjær) eller Ren (flatt og enkelt).
enum AppLook: String, CaseIterable, Identifiable {
    case glow, muted, clean
    var id: String { rawValue }
    static var current: AppLook { AppLook(rawValue: UserDefaults.standard.string(forKey: "GlowLook") ?? "") ?? .glow }
    var title: String {
        switch self {
        case .glow: String(localized: "Glow")
        case .muted: String(localized: "Muted")
        case .clean: String(localized: "Clean")
        }
    }
    /// Hvor sterkt fargeskjær vanlige kort får.
    var tintStrength: Double { self == .glow ? 1 : self == .muted ? 0.6 : 0.4 }
    /// Farget glød bak glidere, fargehjul o.l. bare i Glød – ellers en vanlig, svak skygge.
    func glowShadow(_ c: Color, _ a: Double, _ r: CGFloat) -> (Color, CGFloat, CGFloat) {
        self == .glow ? (c.opacity(a), r, 0) : (.black.opacity(0.25), 10, 4)
    }
}

extension View {
    /// Farget glød i stilen Glød, vanlig svak skygge i de andre.
    func lookGlow(_ c: Color, opacity a: Double, radius r: CGFloat) -> some View {
        let s = AppLook.current.glowShadow(c, a, r)
        return shadow(color: s.0, radius: s.1, y: s.2)
    }
}

extension HueStore {
    /// Fargene til lampene som lyser, til bakgrunnen.
    var glowColors: [Color] {
        lights.values.filter(\.on).sorted { $0.id < $1.id }.map(\.color)
    }
}

// MARK: fliser og kort

struct GlassCard: ViewModifier {
    var tint: Color? = nil
    var corner: CGFloat = Theme.corner

    func body(content: Content) -> some View {
        content
            .background {
                // Fast, halvgjennomsiktig glass i stedet for levende uskarphet: ser nesten likt ut over den
                // uskarpe bakgrunnen, men koster nesten ingenting når man scroller (120 Hz).
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(Color(white: 0.16).opacity(0.62))
                    .overlay {
                        if let tint {
                            RoundedRectangle(cornerRadius: corner, style: .continuous).fill(tint).opacity(AppLook.current.tintStrength)
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(.white.opacity(0.08)))
            }
    }
}

extension View {
    func glassCard(tint: Color? = nil, corner: CGFloat = Theme.corner) -> some View { modifier(GlassCard(tint: tint, corner: corner)) }

    /// Standard sidebakgrunn med glød.
    func glowPage(_ colors: [Color] = []) -> some View {
        self.scrollContentBackground(.hidden).background(GlowBackground(colors: colors))
    }
}

/// Liten overskrift over en gruppe, som i Hjem-appen.
struct SectionTitle: View {
    let text: String
    var action: (String, () -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text).font(.title3.bold())
            Spacer()
            if let action { Button(action.0, action: action.1).font(.subheadline) }
        }
        .padding(.horizontal, 4)
    }
}

/// Fargerik firkant med symbol – brukes i innstillinger og lister, som i iOS.
struct IconBadge: View {
    let symbol: String
    var color: Color = Theme.accent
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
    }
}

/// Rundt ikon som lyser når noe er på – som lyspærene i Hjem-appen.
struct LightGlyph: View {
    let symbol: String
    let on: Bool
    var color: Color = Theme.warm
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(on ? Color.black.opacity(0.75) : .white.opacity(0.85))
            .frame(width: size, height: size)
            .background(Circle().fill(on ? (AppLook.current == .glow ? AnyShapeStyle(color.gradient) : AnyShapeStyle(color))
                                         : AnyShapeStyle(Color.white.opacity(AppLook.current == .glow ? 0.14 : 0.10))))
            .background(Circle().fill(RadialGradient(colors: [color.opacity(on && AppLook.current == .glow ? 0.5 : 0), .clear], center: .center, startRadius: size * 0.3, endRadius: size * 0.75)).padding(-size * 0.25))
    }
}

// MARK: symboler

enum Symbols {
    static func room(_ archetype: String, zone: Bool = false) -> String {
        if zone { return "square.stack.3d.up.fill" }
        switch archetype {
        case "living_room", "lounge", "tv": return "sofa.fill"
        case "kitchen": return "refrigerator.fill"
        case "dining": return "fork.knife"
        case "bedroom", "kids_bedroom", "guest_room": return "bed.double.fill"
        case "bathroom", "toilet": return "shower.fill"
        case "office", "computer", "studio": return "desktopcomputer"
        case "hallway", "staircase", "front_door", "upstairs", "downstairs": return "door.left.hand.open"
        case "garage", "carport": return "car.fill"
        case "garden", "terrace", "balcony", "porch", "driveway", "pool": return "tree.fill"
        case "gym": return "dumbbell.fill"
        case "laundry_room": return "washer.fill"
        case "nursery": return "teddybear.fill"
        case "music": return "music.note"
        case "reading": return "book.fill"
        default: return "house.fill"
        }
    }

    static func light(_ archetype: String) -> String {
        switch LampStyle.shape(archetype) {
        case .ceiling: return "light.recessed.fill"
        case .pendant: return archetype.hasPrefix("up_and_down") ? "light.panel.fill" : "light.cylindrical.ceiling.fill"
        case .floor: return "lamp.floor.fill"
        case .table: return "lamp.table.fill"
        case .wall: return "lamp.desk.fill"
        case .strip: return "light.strip.2.fill"
        case .bar: return "rectangle.portrait.fill"
        case .orb: return "circle.circle.fill"
        case .spot: return "light.beacon.max.fill"
        case .ground: return "light.recessed.inverse"
        }
    }
}

// MARK: haptikk

/// Tydelig, kontrollert vibrasjon: bare når DU gjør noe (ikke når Bridge eller andre endrer lyset).
@MainActor
enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let note = UINotificationFeedbackGenerator()
    private static var lastTick = Date.distantPast

    /// Rett før en dra-bevegelse starter: gjør motoren klar, så første tikk kommer uten forsinkelse.
    static func prepare() { soft.prepare(); rigid.prepare(); light.prepare() }
    /// Av/på-bryter.
    static func toggle(_ on: Bool) { (on ? medium : light).impactOccurred(intensity: on ? 0.9 : 0.7) }
    /// Vanlig trykk.
    static func tap() { light.impactOccurred(intensity: 0.8) }
    /// Hvert tiende prosent mens du drar (maks ca. 25 i sekundet).
    static func tick() {
        let now = Date(); guard now.timeIntervalSince(lastTick) > 0.04 else { return }
        lastTick = now; soft.impactOccurred(intensity: 0.75); soft.prepare()
    }
    /// Kanten (1 % eller 100 %).
    static func edge() { rigid.impactOccurred(intensity: 1); rigid.prepare() }
    /// Scene valgt / noe ferdig.
    static func success() { note.notificationOccurred(.success) }
    static func heavy() { UIImpactFeedbackGenerator(style: .heavy).impactOccurred() }
}

/// Holder styr på 10 %-trinn under en dra-bevegelse og vibrerer når et nytt trinn nås.
@MainActor
struct StepHaptics {
    private var last: Int?
    mutating func begin(_ v: Double) { last = v <= 1 ? -1 : Int(v / 10); Haptics.prepare() }
    mutating func update(_ v: Double) {
        let step = v <= 1 ? -1 : Int(v / 10)        // 1 % (bunnen) er sitt eget trinn
        guard let l = last else { last = step; return }
        guard step != l else { return }
        last = step
        if v <= 1 || v >= 100 { Haptics.edge() } else { Haptics.tick() }
    }
    mutating func end() { last = nil }
}

// MARK: lysstyrke

/// Stor, myk lysstyrke-bryter (som i Kontrollsenter): dra opp og ned. Fyllfargen er lysets farge.
struct BrightnessPill: View {
    @Binding var value: Double          // 0–100
    var on: Bool
    var color: Color
    var onChange: (Double) -> Void

    @State private var start: Double?
    @State private var steps = StepHaptics()

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            ZStack(alignment: .bottom) {
                Rectangle().fill(.ultraThinMaterial)
                Rectangle().fill(.black.opacity(0.35))
                Rectangle()
                    .fill(LinearGradient(colors: [color, color.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                    .frame(height: on ? max(18, h * value / 100) : 0)
                Image(systemName: on ? "sun.max.fill" : "sun.min")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(on ? Color.black.opacity(0.55) : .white.opacity(0.7))
                    .padding(.bottom, 22)
            }
            .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
            .lookGlow(on ? color : .clear, opacity: 0.45, radius: 24)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if start == nil { start = on ? value : 0; steps.begin(start ?? 0) }
                        let v = max(1, min(100, (start ?? 0) - Double(g.translation.height / h) * 100))
                        value = v
                        steps.update(v)
                        onChange(v)
                    }
                    .onEnded { _ in start = nil; steps.end() }
            )
        }
    }
}

/// Avrundet knapp med symbol og tekst under, som snarveiene i Hjem-appen.
struct RoundAction: View {
    let symbol: String
    let title: String
    var active = false
    var color: Color = Theme.accent
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(active ? .white : .primary)
                    .frame(width: 56, height: 56)
                    .background(Circle().fill(active ? AnyShapeStyle(color.gradient) : AnyShapeStyle(.ultraThinMaterial)))
                Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }
}

/// Lett trykk-animasjon for fliser.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

extension Color {
    /// Gjennomsnittsfargen av flere farger (til flisene).
    static func blend(_ colors: [Color]) -> Color {
        guard !colors.isEmpty else { return Theme.warm }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        for c in colors {
            var cr: CGFloat = 0, cg: CGFloat = 0, cb: CGFloat = 0, a: CGFloat = 0
            UIColor(c).getRed(&cr, green: &cg, blue: &cb, alpha: &a)
            r += cr; g += cg; b += cb
        }
        let n = CGFloat(colors.count)
        return Color(red: r / n, green: g / n, blue: b / n)
    }
}

/// Holder skjermen våken så lenge visningen vises (scanning og utpeking av lamper).
struct KeepAwake: ViewModifier {
    func body(content: Content) -> some View {
        content
            .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}

extension View {
    func keepScreenAwake() -> some View { modifier(KeepAwake()) }
}


/// Seksjon som kan foldes inn/ut (husker valget). Holder sidene rene, men alt er fortsatt der.
struct CollapsibleSection<Content: View>: View {
    let title: String
    var systemImage: String? = nil
    @AppStorage private var open: Bool
    @ViewBuilder var content: () -> Content

    init(title: String, systemImage: String? = nil, key: String, startOpen: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.title = title; self.systemImage = systemImage; self.content = content
        _open = AppStorage(wrappedValue: startOpen, key)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { withAnimation(.snappy) { open.toggle() } } label: {
                HStack(spacing: 10) {
                    if let systemImage { Image(systemName: systemImage).foregroundStyle(Theme.accent) }
                    Text(title).font(.headline)
                    Spacer()
                    Image(systemName: "chevron.down").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 0 : -90))
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .contentShape(Rectangle())
                .glassCard(corner: 16)
            }
            .buttonStyle(.plain)
            if open { content().transition(.opacity.combined(with: .move(edge: .top))) }
        }
    }
}
