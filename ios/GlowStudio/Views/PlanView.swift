import SwiftUI
import RoomPlan

/// «Min bolig»: planløsningen sett ovenfra med lyset i hvert rom – samme plan som på PC-en.
struct PlanView: View {
    @EnvironmentObject var hue: HueStore
    @EnvironmentObject var home: HomeStore
    @EnvironmentObject var sync: SyncStore
    @State private var editing = false
    @State private var scanning = false
    @State private var measuring = false
    @State private var drag: DragTarget?
    @State private var show3D = UserDefaults.standard.bool(forKey: "GlowPlan3D")
    @State private var selected3D: String?
    @State private var walking = UserDefaults.standard.bool(forKey: "GlowWalk")
    @State private var walkInput = WalkInput()

    enum DragTarget { case lamp(String, CGSize), room(String, CGSize) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                if let f = home.floor {
                    if home.plan.floors.count > 1 {
                        Picker("", selection: $home.floorIndex) {
                            ForEach(home.plan.floors.indices, id: \.self) { Text(home.plan.floors[$0].name).tag($0) }
                        }.pickerStyle(.segmented).padding(.horizontal)
                    }
                    Group {
                        if show3D {
                            Plan3DView(floor: f, selected: $selected3D, walking: $walking, input: walkInput)
                                .overlay(alignment: .bottom) {
                                    if walking {
                                        HStack(alignment: .bottom) {
                                            WalkStick(input: walkInput)
                                            Spacer()
                                            Button {
                                                withAnimation { walking = false }
                                            } label: {
                                                Label(String(localized: "Overview"), systemImage: "arrow.up.left.and.arrow.down.right")
                                                    .font(.subheadline.weight(.semibold))
                                                    .padding(.horizontal, 14).padding(.vertical, 10)
                                                    .background(.ultraThinMaterial, in: Capsule())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        .padding(16)
                                    } else {
                                        heightPanel(f)
                                    }
                                }
                                .overlay(alignment: .topTrailing) {
                                    if !walking {
                                        Button { withAnimation { walking = true } } label: {
                                            Label(String(localized: "Walk in"), systemImage: "figure.walk")
                                                .font(.subheadline.weight(.semibold))
                                                .padding(.horizontal, 12).padding(.vertical, 8)
                                                .background(.ultraThinMaterial, in: Capsule())
                                        }
                                        .buttonStyle(.plain)
                                        .padding(.top, 56).padding(.trailing, 12)
                                    }
                                }
                        } else {
                            GeometryReader { geo in
                                let map = PlanMap(bounds: f.bounds, size: geo.size)
                                Canvas { ctx, _ in draw(f, map, &ctx) }
                                    .background(.black.opacity(0.35))
                                    .gesture(gesture(f, map))
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.white.opacity(0.1)))
                    .overlay(alignment: .top) { modeSwitch }
                    .padding(.horizontal)
                    unplaced(f)
                } else {
                    empty
                }
                if let s = sync.status { Text(s).font(.footnote).foregroundStyle(.secondary).padding(.horizontal) }
            }
            .padding(.bottom, 8)
            .background(GlowBackground(colors: hue.glowColors))
            .navigationTitle(String(localized: "My home"))
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if home.floor != nil {
                        if !show3D {
                            Button { editing.toggle() } label: { Image(systemName: editing ? "checkmark.circle.fill" : "pencil") }
                        }
                    }
                    Menu {
                        Button { startScan() } label: { Label(String(localized: "Scan a room"), systemImage: "viewfinder") }
                        Divider()
                        Button { Task { await sync.send(home: home) } } label: { Label(String(localized: "Send to PC"), systemImage: "arrow.up.circle") }
                        Button { Task { await sync.fetch(home: home) } } label: { Label(String(localized: "Fetch from PC"), systemImage: "arrow.down.circle") }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .fullScreenCover(isPresented: $scanning) { ScanRoomView() }
            .fullScreenCover(isPresented: $measuring) { MeasureRoomView() }
        }
    }

    private var hasLiDAR: Bool { RoomCaptureSession.isSupported }

    /// 2D/3D-bryter som flyter øverst på planen.
    private var modeSwitch: some View {
        HStack(spacing: 2) {
            ForEach([false, true], id: \.self) { is3D in
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) { show3D = is3D; if is3D { editing = false } else { walking = false } }
                } label: {
                    HStack(spacing: 6) {
                        Label(is3D ? "3D" : "2D", systemImage: is3D ? "cube.fill" : "square.grid.2x2.fill")
                        if is3D {
                            // 3D-visningen er fortsatt under arbeid
                            Text(verbatim: "BETA").font(.system(size: 9, weight: .heavy)).padding(.horizontal, 5).padding(.vertical, 2)
                                .background(Capsule().fill(Color.orange.opacity(0.9))).foregroundStyle(.black)
                        }
                    }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Capsule().fill(show3D == is3D ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.clear)))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.top, 10)
    }

    /// Hold på en lampe i 3D for å velge den; her justerer du høyden. Dra lampen for å flytte den.
    @ViewBuilder private func heightPanel(_ f: Floor) -> some View {
        if let lid = selected3D, let l = f.lamps.first(where: { $0.lid == lid }) {
            let a = hue.lights[lid]?.archetype ?? ""
            let ceiling = f.rooms.compactMap(\.height).max() ?? 2.5
            let z = l.z ?? LampStyle.height(a, ceiling: ceiling)
            let group = home.siblings(of: lid, hue: hue)
            let setZ: (Double) -> Void = { v in
                let nz = min(ceiling, max(0, v))
                if Int(nz * 10) != Int(z * 10) { if nz <= 0 || nz >= ceiling { Haptics.edge() } else { Haptics.tick() } }
                home.setLampHeight(lid, nz, hue: hue)
            }
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    LightGlyph(symbol: Symbols.light(a), on: hue.lights[lid]?.on ?? false, color: hue.lights[lid]?.color ?? .gray, size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(group.count > 1 ? group.compactMap { hue.lights[$0]?.name }.joined(separator: " + ") : (hue.lights[lid]?.name ?? ""))
                            .font(.subheadline.bold()).lineLimit(1)
                        Text(String(localized: "Drag the light to move it. Lights in the same fixture move together."))
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer()
                    Button { selected3D = nil } label: { Image(systemName: "xmark.circle.fill").font(.title3) }.foregroundStyle(.secondary)
                }
                HStack(spacing: 12) {
                    Button { setZ(z - 0.1) } label: { Image(systemName: "arrow.down").font(.headline).frame(width: 44, height: 44) }
                        .buttonStyle(.bordered).buttonBorderShape(.circle)
                    VStack(spacing: 2) {
                        Text(String(format: "%.2f m", z)).font(.title3.bold().monospacedDigit()).contentTransition(.numericText())
                        Slider(value: Binding(get: { z }, set: { setZ($0) }), in: 0...max(2.5, ceiling))
                    }
                    Button { setZ(z + 0.1) } label: { Image(systemName: "arrow.up").font(.headline).frame(width: 44, height: 44) }
                        .buttonStyle(.bordered).buttonBorderShape(.circle)
                }
                HStack(spacing: 8) {
                    ForEach([(String(localized: "Floor"), 0.05), (String(localized: "Table"), 0.8), (String(localized: "Standing"), 1.5),
                             (String(localized: "Hanging"), ceiling - 0.75), (String(localized: "Ceiling"), ceiling - 0.05)], id: \.0) { p in
                        Button(p.0) { withAnimation { setZ(p.1) } }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.bordered).controlSize(.small)
                    }
                }
            }
            .padding(14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(10)
        } else {
            Text(String(localized: "Tap a light to turn it on or off, drag to move it, hold to set its height. Double-tap the floor to walk in."))
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .padding(.horizontal, 12).padding(.vertical, 8).background(.ultraThinMaterial, in: Capsule()).padding(10)
        }
    }

    private func startScan() {
        if hasLiDAR { scanning = true } else { measuring = true }
    }

    private var empty: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "cube.transparent").font(.system(size: 64, weight: .light)).foregroundStyle(Theme.accent)
                .symbolEffect(.pulse)
                .frame(width: 130, height: 130).glassCard(corner: 36)
            Text(String(localized: "Scan your home")).font(.title.bold())
            Text(hasLiDAR ? String(localized: "Walk around the room with the camera. Glow Studio finds the walls, doors and windows and draws the floor plan.")
                          : String(localized: "Point the camera at each corner of the floor and tap. Glow Studio draws the walls."))
                .multilineTextAlignment(.center).foregroundStyle(.secondary).padding(.horizontal, 30)
            Button { startScan() } label: {
                Label(String(localized: "Scan a room"), systemImage: "viewfinder").font(.headline).padding(.horizontal, 20).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            if sync.peer != nil {
                Button(String(localized: "Fetch the floor plan from the PC")) { Task { await sync.fetch(home: home) } }
            }
            Spacer()
        }
    }

    // MARK: tegning
    private func roomPath(_ r: PlanRoom, _ m: PlanMap) -> Path {
        var p = Path()
        if let poly = r.poly, poly.count >= 3 {
            p.move(to: m.pt(poly[0][0], poly[0][1]))
            for q in poly.dropFirst() { p.addLine(to: m.pt(q[0], q[1])) }
            p.closeSubpath()
        } else {
            p.addRect(CGRect(origin: m.pt(r.x, r.y), size: CGSize(width: CGFloat(r.w) * m.scale, height: CGFloat(r.h) * m.scale)))
        }
        return p
    }

    private func draw(_ f: Floor, _ m: PlanMap, _ ctx: inout GraphicsContext) {
        for r in f.rooms {
            ctx.fill(roomPath(r, m), with: .color(r.outdoor == true ? Color(red: 0.12, green: 0.2, blue: 0.15).opacity(0.7) : Color.white.opacity(0.06)))
        }
        // lys på gulvet
        for l in f.lamps {
            guard let light = hue.lights[l.lid], light.on else { continue }
            let c = m.pt(l.x, l.y)
            let rad = m.scale * CGFloat(2.6 + 1.6 * light.brightness / 100)
            var g = ctx
            if let room = f.rooms.last(where: { $0.rect.contains(CGPoint(x: CGFloat(l.x), y: CGFloat(l.y))) }) { g.clip(to: roomPath(room, m)) }
            g.blendMode = .plusLighter
            g.fill(Path(ellipseIn: CGRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2)),
                   with: .radialGradient(Gradient(colors: [light.color.opacity(0.12 + 0.28 * light.brightness / 100), light.color.opacity(0)]),
                                         center: c, startRadius: 0, endRadius: rad))
        }
        for fu in f.furniture ?? [] {                         // møbler som svake omriss
            let c = cos(fu.rot), sn = sin(fu.rot)
            var p = Path()
            let pts = [(-fu.w / 2, -fu.d / 2), (fu.w / 2, -fu.d / 2), (fu.w / 2, fu.d / 2), (-fu.w / 2, fu.d / 2)].map { dx, dy in
                m.pt(fu.x + dx * c - dy * sn, fu.y + dx * sn + dy * c)
            }
            p.move(to: pts[0]); pts.dropFirst().forEach { p.addLine(to: $0) }; p.closeSubpath()
            ctx.fill(p, with: .color(.white.opacity(0.07)))
            ctx.stroke(p, with: .color(.white.opacity(0.22)), lineWidth: 1)
        }
        for w in f.walls ?? [] {
            var p = Path()
            p.move(to: m.pt(w.x1, w.y1)); p.addLine(to: m.pt(w.x2, w.y2))
            switch w.kind {
            case "window": ctx.stroke(p, with: .color(Color(red: 0.49, green: 0.83, blue: 0.99)), lineWidth: 4)
            case "door": ctx.stroke(p, with: .color(Color(red: 0.65, green: 0.55, blue: 0.98)), style: StrokeStyle(lineWidth: 3, dash: [6, 4]))
            case "opening": ctx.stroke(p, with: .color(.white.opacity(0.25)), style: StrokeStyle(lineWidth: 2, dash: [2, 4]))
            default: ctx.stroke(p, with: .color(Color(white: 0.92)), style: StrokeStyle(lineWidth: 6, lineCap: .square))
            }
        }
        let scanned = !(f.walls ?? []).isEmpty
        for r in f.rooms {
            ctx.stroke(roomPath(r, m), with: .color(scanned ? .white.opacity(0.2) : Color(white: 0.8)),
                       style: StrokeStyle(lineWidth: scanned ? 1 : 3, dash: scanned || r.outdoor == true ? [5, 4] : []))
            ctx.draw(Text(r.name).font(.caption.bold()).foregroundColor(.white), at: m.pt(r.x, r.y) + CGSize(width: 8, height: 8), anchor: .topLeading)
        }
        for l in f.lamps {
            let c = m.pt(l.x, l.y)
            let light = hue.lights[l.lid]
            let on = light?.on ?? false
            let dot = Path(ellipseIn: CGRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18))
            ctx.fill(dot, with: .color(on ? (light?.color ?? .gray) : Color(white: 0.17)))
            ctx.stroke(dot, with: .color(.black.opacity(0.6)), lineWidth: 2)
            if on { ctx.fill(Path(ellipseIn: CGRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6)), with: .color(.white.opacity(0.7))) }
        }
    }

    // MARK: berøring
    private func gesture(_ f: Floor, _ m: PlanMap) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                if drag == nil {
                    let p = m.meters(v.startLocation)
                    if let l = f.lamps.last(where: { hypot(m.pt($0.x, $0.y).x - v.startLocation.x, m.pt($0.x, $0.y).y - v.startLocation.y) < 16 }) {
                        drag = .lamp(l.lid, CGSize(width: Double(p.x) - l.x, height: Double(p.y) - l.y))
                    } else if let r = home.roomAt(p) {
                        drag = .room(r.id, CGSize(width: Double(p.x) - r.x, height: Double(p.y) - r.y))
                    }
                }
                guard editing, let d = drag, hypot(v.translation.width, v.translation.height) > 4 else { return }
                let p = m.meters(v.location)
                move(d, to: p)
            }
            .onEnded { v in
                defer { drag = nil }
                if hypot(v.translation.width, v.translation.height) <= 4, let d = drag {
                    switch d {
                    case .lamp(let lid, _): hue.toggleLight(lid)
                    case .room(let rid, _):
                        if let r = home.floor?.rooms.first(where: { $0.id == rid }), let gid = r.gid,
                           let hr = hue.rooms.first(where: { $0.id == gid }) { hue.setRoom(hr, on: !hue.roomOn(hr)) }
                    }
                } else if editing {
                    home.save()
                }
            }
    }

    private func move(_ d: DragTarget, to p: CGPoint) {
        var f = home.plan.floors[home.floorIndex]
        switch d {
        case .lamp(let lid, let off):
            let group = Set(home.siblings(of: lid, hue: hue))         // Ensis o.l.: opp- og ned-lyset følger hverandre
            for i in f.lamps.indices where group.contains(f.lamps[i].lid) {
                f.lamps[i].x = Double(p.x - off.width)
                f.lamps[i].y = Double(p.y - off.height)
            }
        case .room(let rid, let off):
            guard let i = f.rooms.firstIndex(where: { $0.id == rid }) else { return }
            let nx = Double(p.x - off.width) * 2, ny = Double(p.y - off.height) * 2
            let dx: Double = nx.rounded() / 2 - f.rooms[i].x
            let dy: Double = ny.rounded() / 2 - f.rooms[i].y
            guard dx != 0 || dy != 0 else { return }
            let old = f.rooms[i].rect
            f.rooms[i].x += dx; f.rooms[i].y += dy
            f.rooms[i].poly = f.rooms[i].poly?.map { [$0[0] + dx, $0[1] + dy] }
            for j in f.lamps.indices where old.contains(CGPoint(x: CGFloat(f.lamps[j].x), y: CGFloat(f.lamps[j].y))) {
                f.lamps[j].x += dx; f.lamps[j].y += dy
            }
            if f.rooms[i].model != nil, var walls = f.walls {     // skannede vegger følger rommet sitt
                for k in walls.indices where old.insetBy(dx: -0.3, dy: -0.3).contains(CGPoint(x: CGFloat(walls[k].x1), y: CGFloat(walls[k].y1))) {
                    walls[k].x1 += dx; walls[k].x2 += dx; walls[k].y1 += dy; walls[k].y2 += dy
                }
                f.walls = walls
            }
        }
        home.plan.floors[home.floorIndex] = f
    }

    @ViewBuilder private func unplaced(_ f: Floor) -> some View {
        let placed = Set(home.plan.floors.flatMap { $0.lamps.map(\.lid) })
        let rest = hue.lights.values.filter { !placed.contains($0.id) }.sorted { $0.name < $1.name }
        if editing && !rest.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    Text(String(localized: "Not placed:")).font(.caption).foregroundStyle(.secondary)
                    ForEach(rest) { l in
                        Button(l.name) {
                            let b = f.bounds
                            home.plan.floors[home.floorIndex].lamps.append(PlanLamp(lid: l.id, x: Double(b.midX), y: Double(b.midY)))
                            home.save()
                        }
                        .buttonStyle(.bordered).font(.caption)
                    }
                }.padding(.horizontal)
            }
        }
    }
}

/// Meter ↔ skjermpunkter, med litt luft rundt.
struct PlanMap {
    let origin: CGPoint
    let scale: CGFloat
    let offset: CGSize

    init(bounds: CGRect, size: CGSize) {
        let b = bounds.insetBy(dx: -0.8, dy: -0.8)
        scale = min(size.width / max(b.width, 1), size.height / max(b.height, 1))
        origin = b.origin
        offset = CGSize(width: (size.width - b.width * scale) / 2, height: (size.height - b.height * scale) / 2)
    }

    func pt(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: offset.width + (CGFloat(x) - origin.x) * scale, y: offset.height + (CGFloat(y) - origin.y) * scale)
    }

    func meters(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - offset.width) / scale + origin.x, y: (p.y - offset.height) / scale + origin.y)
    }
}

extension CGPoint {
    static func + (a: CGPoint, b: CGSize) -> CGPoint { CGPoint(x: a.x + b.width, y: a.y + b.height) }
}
