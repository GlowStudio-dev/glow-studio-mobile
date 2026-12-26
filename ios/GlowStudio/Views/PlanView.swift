import SwiftUI
import RoomPlan
import PhotosUI

/// «Min bolig»: planløsningen sett ovenfra med lyset i hvert rom – samme plan som på PC-en.
struct PlanView: View {
    @EnvironmentObject var hue: HueStore
    @EnvironmentObject var home: HomeStore
    @EnvironmentObject var sync: SyncStore
    @EnvironmentObject var apple: AppleHomeStore          // Apple Hjem-lys (f.eks. Plejd) kan også stå i planen
    @State private var showSyncBanner = false
    @State private var photoWork: Double?           // Apples fotogrammetri: 0…1 mens den jobber
    @State private var photoNote: String?
    @State private var editing = false
    @State private var confirmDeleteHome = false
    @State private var confirmDeleteRoom: String?
    @State private var scanning = false
    @State private var scanDeep = false               // grundig scanning (ekte 3D-nett med farger)
    @State private var scanChoice = false
    @State private var virtualSheet = false
    @AppStorage("GlowRealRooms") private var realRooms = true
    @State private var measuring = false
    @State private var drag: DragTarget?
    @State private var show3D = UserDefaults.standard.bool(forKey: "GlowPlan3D")
    @State private var selected3D: String?
    @State private var previewScene: HueScene?           // scenen som forhåndsvises i 3D (lyset endres ikke)
    @State private var photoTarget: PlanSurface?         // veggen/gulvet som skal få et bilde
    @State private var photoItem: PhotosPickerItem?
    @State private var pickPhoto = false
    @State private var surfaceMenu = false
    @State private var walking = UserDefaults.standard.bool(forKey: "GlowWalk")
    @State private var walkInput = WalkInput()
    @State private var selectedRoom: String?          // rommet som viser hjørnene i redigering
    @State private var lastCorner: Int?
    @State private var linking: String?               // rom som kobles til Hue-rom
    @State private var addingRoom = false

    enum DragTarget { case lamp(String, CGSize), room(String, CGSize), corner(String, Int) }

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
                            Plan3DView(floor: f, selected: $selected3D, walking: $walking, input: walkInput,
                                       preview: previewScene.map { hue.sceneLook($0) },
                                       onSurface: { s in photoTarget = s; surfaceMenu = true })
                                .id(realRooms)
                                .overlay(alignment: .topLeading) { if !walking { scenePreviewControl } }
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
                    if show3D && !walking {
                        Text(String(localized: "Tip: hold your finger on a wall or floor to put your own photo on it."))
                            .font(.caption2).foregroundStyle(.secondary).padding(.horizontal)
                    }
                    if editing && !show3D { roomTools(f) }
                    else if !show3D {
                        Text(String(localized: "Tap a lamp to turn it on or off, and drag it to move it. Tap a room to turn the whole room on or off."))
                            .font(.caption2).foregroundStyle(.secondary).padding(.horizontal)
                    }
                    unplaced(f)
                } else {
                    empty
                }
            }
            // sending til PC vises tydelig øverst (fremdrift, ferdig eller feil) – før sto det nederst og syntes ikke
            .overlay(alignment: .top) {
                if let s = sync.status, sync.busy || showSyncBanner {
                    HStack(spacing: 10) {
                        if sync.busy { ProgressView() } else if sync.failed { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                        else { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                        Text(s).font(.subheadline.weight(.semibold)).lineLimit(3)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 6).padding(.horizontal)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .overlay(alignment: .bottom) {
                if let w = photoWork {
                    VStack(spacing: 6) {
                        Text(String(localized: "Making photo 3D … \(Int(w * 100)) %")).font(.subheadline.weight(.semibold))
                        ProgressView(value: w)
                        Text(String(localized: "Takes a few minutes. Keep the app open.")).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(14).frame(maxWidth: 360)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                    .padding(.bottom, 12)
                } else if let n = photoNote {
                    Text(n).font(.subheadline).padding(12).background(.ultraThinMaterial, in: Capsule()).padding(.bottom, 12)
                        .onTapGesture { photoNote = nil }
                }
            }
            .onChange(of: sync.busy) { _, busy in
                if busy { showSyncBanner = true }
                else { Task { try? await Task.sleep(nanoseconds: 6_000_000_000); withAnimation { showSyncBanner = false } } }
            }
            .padding(.bottom, 8)
            .background(GlowBackground(colors: hue.glowColors))
            .navigationTitle(String(localized: "My home"))
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if home.floor != nil {
                        if !show3D {
                            Button { editing.toggle(); if !editing { selectedRoom = nil } } label: { Image(systemName: editing ? "checkmark.circle.fill" : "pencil") }
                        }
                    }
                    Menu {
                        Button { startScan() } label: { Label(String(localized: "Scan a room"), systemImage: "viewfinder") }
                        Button { addingRoom = true } label: { Label(String(localized: "Draw a room"), systemImage: "square.dashed") }
                        // planlagte lamper: for deg uten Hue (ennå), eller for å prøve nye lamper i boligen
                        Menu {
                            ForEach(VirtualLamp.kinds, id: \.0) { k in
                                Button(k.1) { Haptics.tap(); home.addVirtual(kind: k.0, name: k.1, inRoom: selectedRoom) }
                            }
                        } label: { Label(String(localized: "Add a planned light"), systemImage: "lightbulb.badge.exclamationmark") }
                        if home.plan.floors.contains(where: { $0.lamps.contains { $0.virtual != nil } }) {
                            Button { virtualSheet = true } label: { Label(String(localized: "Planned lights …"), systemImage: "lightbulb.2") }
                        }
                        // Apples fotogrammetri: ekte 3D med bildeteksturer av bildene fra en grundig scanning
                        let photoRooms = home.plan.floors.flatMap(\.rooms).filter { $0.photoDir != nil }
                        if !photoRooms.isEmpty && PhotoCapture3D.supported && photoWork == nil {
                            Menu {
                                ForEach(photoRooms) { r in Button(r.name) { makePhoto3D(r) } }
                            } label: { Label(String(localized: "Make photo 3D (Apple)"), systemImage: "cube.transparent") }
                        }
                        if home.plan.floors.contains(where: { $0.rooms.contains { $0.mesh != nil } }) {
                            Toggle(isOn: $realRooms) { Label(String(localized: "Real rooms (thorough scan)"), systemImage: "camera.metering.matrix") }
                        }
                        Divider()
                        Button { Task { await sync.send(home: home) } } label: { Label(String(localized: "Send to PC"), systemImage: "arrow.up.circle") }
                        Button { Task { await sync.fetch(home: home) } } label: { Label(String(localized: "Fetch from PC"), systemImage: "arrow.down.circle") }
                        if !home.plan.floors.isEmpty {
                            Divider()
                            Button(role: .destructive) { confirmDeleteHome = true } label: { Label(String(localized: "Delete my home"), systemImage: "trash") }
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .confirmationDialog(String(localized: "Delete my home?"), isPresented: $confirmDeleteHome, titleVisibility: .visible) {
                Button(String(localized: "Delete my home"), role: .destructive) {
                    Haptics.success(); editing = false; selectedRoom = nil; home.deleteAll()
                }
                Button(String(localized: "Cancel"), role: .cancel) {}
            } message: {
                Text(String(localized: "All floors, rooms, lamp positions, scans and photos in My home are deleted from this device. Your lights, rooms and scenes on the Hue Bridge are not affected."))
            }
            .confirmationDialog(String(localized: "Delete room?"), isPresented: Binding(get: { confirmDeleteRoom != nil }, set: { if !$0 { confirmDeleteRoom = nil } }), titleVisibility: .visible) {
                Button(String(localized: "Delete room"), role: .destructive) {
                    if let id = confirmDeleteRoom { home.removeRoom(id); selectedRoom = nil; lastCorner = nil }
                    confirmDeleteRoom = nil
                }
                Button(String(localized: "Cancel"), role: .cancel) { confirmDeleteRoom = nil }
            }
            .fullScreenCover(isPresented: $scanning) { ScanRoomView(deep: scanDeep) }
            .sheet(isPresented: $virtualSheet) { VirtualLampsSheet().environmentObject(home) }
            .confirmationDialog(String(localized: "How do you want to scan?"), isPresented: $scanChoice, titleVisibility: .visible) {
                Button(String(localized: "Quick scan – walls, doors and furniture (about 1 min)")) { scanDeep = false; scanning = true }
                if DeepScanner.supported {
                    Button(String(localized: "Thorough scan – the real room with real colours (3–5 min)")) { scanDeep = true; scanning = true }
                }
                Button(String(localized: "Cancel"), role: .cancel) {}
            } message: {
                Text(String(localized: "The thorough scan first does the quick scan, then you walk around once more so the 3D view shows your actual furniture, curtains and colours."))
            }
            .confirmationDialog(photoTargetTitle, isPresented: $surfaceMenu, titleVisibility: .visible) {
                Button(String(localized: "Choose photo …")) { pickPhoto = true }
                Button(String(localized: "Remove photo"), role: .destructive) {
                    switch photoTarget {
                    case .wall(let a, let b, let c, let d): home.removeSurfacePhoto(wall: (a, b, c, d), roomId: nil)
                    case .floor(let rid): home.removeSurfacePhoto(wall: nil, roomId: rid)
                    case nil: break
                    }
                    photoTarget = nil
                }
                Button(String(localized: "Cancel"), role: .cancel) { photoTarget = nil }
            } message: { Text(String(localized: "Use a photo you took with the camera, so the 3D view looks like your home.")) }
            .photosPicker(isPresented: $pickPhoto, selection: $photoItem, matching: .images)
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let d = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: d) { applyPhoto(img) }
                    photoItem = nil
                }
            }
            .sheet(isPresented: $addingRoom) {
                RoomLinkSheet(title: String(localized: "Draw a room"), name: String(localized: "Room"), selected: []) { name, gids in
                    home.addRoom(name: name, gids: gids, hue: hue)
                    editing = true
                    selectedRoom = home.floor?.rooms.last?.id
                }
            }
            .sheet(item: Binding(get: { linking.map { IDBox(id: $0) } }, set: { linking = $0?.id })) { box in
                if let r = home.floor?.rooms.first(where: { $0.id == box.id }) {
                    RoomLinkSheet(title: r.name, name: r.name, selected: r.allGids) { name, gids in
                        updateRoom(r.id) { $0.name = name; $0.setGids(gids) }
                        home.keepLampsInRooms(hue: hue)
                    }
                }
            }
            .onAppear { home.clean(hue: hue); home.keepLampsInRooms(hue: hue) }
            .onChange(of: hue.lights.count) { _, _ in home.clean(hue: hue) }
            .fullScreenCover(isPresented: $measuring) { MeasureRoomView() }
        }
    }

    private var hasLiDAR: Bool { RoomCaptureSession.isSupported }

    /// 2D/3D-bryter som flyter øverst på planen.
    /// Forhåndsvis en scene i 3D før du velger den – lampene i 3D viser scenen, de ekte lampene endres ikke.
    private var photoTargetTitle: String {
        if case .floor = photoTarget { return String(localized: "Photo on the floor") }
        return String(localized: "Photo on the wall")
    }

    @ViewBuilder private var scenePreviewControl: some View {
        if let s = previewScene {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(String(localized: "Preview")).font(.caption2).foregroundStyle(.secondary)
                    Text(s.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                }
                Button(String(localized: "Use")) { hue.recall(s); Haptics.success(); previewScene = nil }
                    .buttonStyle(.borderedProminent).controlSize(.small)
                Button { previewScene = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(.top, 56).padding(.leading, 12)
        } else {
            Menu {
                ForEach(hue.rooms) { r in
                    let list = hue.scenes.filter { $0.groupId == r.id }
                    if !list.isEmpty {
                        Section(r.name) { ForEach(list) { sc in Button(sc.name) { previewScene = sc } } }
                    }
                }
            } label: {
                Label(String(localized: "Preview scene"), systemImage: "eye")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            .padding(.top, 56).padding(.leading, 12)
        }
    }

    private func applyPhoto(_ img: UIImage) {
        switch photoTarget {
        case .wall(let x1, let y1, let x2, let y2): home.setWallPhoto(x1: x1, y1: y1, x2: x2, y2: y2, image: img)
        case .floor(let rid): home.setFloorPhoto(roomId: rid, image: img)
        case nil: break
        }
        Haptics.success()
        photoTarget = nil
    }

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
            let a = hue.planLight(lid)?.archetype ?? ""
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
                    LightGlyph(symbol: Symbols.light(a), on: hue.planLight(lid)?.on ?? false, color: hue.planLight(lid)?.color ?? .gray, size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(group.count > 1 ? group.compactMap { hue.lights[$0]?.name }.joined(separator: " + ") : (hue.planLight(lid)?.name ?? ""))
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

    private func makePhoto3D(_ r: PlanRoom) {
        guard let dir = r.photoDir else { return }
        photoWork = 0; photoNote = nil
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            defer { UIApplication.shared.isIdleTimerDisabled = false }
            do {
                let res = try await PhotoCapture3D.make(photoDir: dir) { f in Task { @MainActor in photoWork = f } }
                home.updateRoom(r.id) { $0.photo3d = res.file; $0.photoXform = res.xform }
                photoWork = nil
                photoNote = res.xform == nil ? String(localized: "Photo 3D made – placed roughly in the room.")
                                             : String(localized: "Photo 3D made! Turn on 3D to see it.")
                Haptics.success()
            } catch {
                photoWork = nil
                photoNote = error.localizedDescription
            }
        }
    }

    private func startScan() {
        if hasLiDAR { scanChoice = true } else { measuring = true }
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
            guard let light = hue.planLight(l.lid), light.on else { continue }
            let c = m.pt(l.x, l.y)
            let rad = m.scale * CGFloat(2.6 + 1.6 * light.brightness / 100)
            var g = ctx
            if let room = f.rooms.last(where: { $0.contains(l.x, l.y) }) { g.clip(to: roomPath(room, m)) }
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
        if editing, let sr = f.rooms.first(where: { $0.id == selectedRoom }) {     // valgt rom: hjørner og «+» på veggene
            let pts = sr.points.map { m.pt($0[0], $0[1]) }
            ctx.stroke(roomPath(sr, m), with: .color(Theme.accent), lineWidth: 2.5)
            for i in pts.indices {
                let a = pts[i], b = pts[(i + 1) % pts.count]
                guard hypot(b.x - a.x, b.y - a.y) > 48 else { continue }
                let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                let c = Path(ellipseIn: CGRect(x: mid.x - 10, y: mid.y - 10, width: 20, height: 20))
                ctx.fill(c, with: .color(Color(white: 0.1).opacity(0.9)))
                ctx.stroke(c, with: .color(Theme.accent), lineWidth: 1.5)
                var plus = Path()
                plus.move(to: CGPoint(x: mid.x - 5, y: mid.y)); plus.addLine(to: CGPoint(x: mid.x + 5, y: mid.y))
                plus.move(to: CGPoint(x: mid.x, y: mid.y - 5)); plus.addLine(to: CGPoint(x: mid.x, y: mid.y + 5))
                ctx.stroke(plus, with: .color(.white), lineWidth: 2)
            }
            for (i, c) in pts.enumerated() {
                let r: CGFloat = lastCorner == i ? 11 : 9
                let dot = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                ctx.fill(dot, with: .color(Theme.accent))
                ctx.stroke(dot, with: .color(.white), lineWidth: 2)
            }
        }
        for l in f.lamps {
            let c = m.pt(l.x, l.y)
            let light = hue.planLight(l.lid)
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
                    if editing, let sr = f.rooms.first(where: { $0.id == selectedRoom }) {
                        let pts = sr.points.map { m.pt($0[0], $0[1]) }
                        if let i = pts.firstIndex(where: { hypot($0.x - v.startLocation.x, $0.y - v.startLocation.y) < 22 }) {
                            drag = .corner(sr.id, i); lastCorner = i
                        } else if let i = pts.indices.first(where: { i in
                            let a = pts[i], b = pts[(i + 1) % pts.count]
                            return hypot(b.x - a.x, b.y - a.y) > 48 && hypot((a.x + b.x) / 2 - v.startLocation.x, (a.y + b.y) / 2 - v.startLocation.y) < 20
                        }) {
                            var pp = sr.points
                            let a = pp[i], b = pp[(i + 1) % pp.count]
                            pp.insert([((a[0] + b[0]) / 2 * 10).rounded() / 10, ((a[1] + b[1]) / 2 * 10).rounded() / 10], at: i + 1)
                            updateRoom(sr.id) { $0.setPoints(pp) }
                            drag = .corner(sr.id, i + 1); lastCorner = i + 1
                            Haptics.tap()
                        }
                    }
                    if drag != nil {
                    } else if let l = f.lamps.last(where: { hypot(m.pt($0.x, $0.y).x - v.startLocation.x, m.pt($0.x, $0.y).y - v.startLocation.y) < 16 }) {
                        drag = .lamp(l.lid, CGSize(width: Double(p.x) - l.x, height: Double(p.y) - l.y))
                    } else if let r = home.roomAt(p) {
                        drag = .room(r.id, CGSize(width: Double(p.x) - r.x, height: Double(p.y) - r.y))
                    }
                }
                guard let d = drag, hypot(v.translation.width, v.translation.height) > 4 else { return }
                var isLamp = false
                if case .lamp = d { isLamp = true }
                guard editing || isLamp else { return }                          // lamper kan alltid dras; rom og hjørner i redigering
                let p = m.meters(v.location)
                move(d, to: p)
            }
            .onEnded { v in
                var draggedLamp = false
                if case .lamp? = drag { draggedLamp = true }
                defer { drag = nil }
                if hypot(v.translation.width, v.translation.height) <= 4, let d = drag {
                    switch d {
                    case .lamp(let lid, _): hue.togglePlanLight(lid)
                    case .room(let rid, _):
                        if editing {                                   // velg rommet for å vise hjørnene
                            selectedRoom = selectedRoom == rid ? nil : rid
                            lastCorner = nil
                        } else if let r = home.floor?.rooms.first(where: { $0.id == rid }) {
                            let hrs = r.allGids.compactMap { g in hue.rooms.first { $0.id == g } }
                            let on = hrs.contains { hue.roomOn($0) }           // stue + kjøkken i samme rom: av og på sammen
                            for hr in hrs { hue.setRoom(hr, on: !on) }
                        }
                    case .corner: home.save()
                    }
                } else if drag == nil {
                    if editing { selectedRoom = nil; lastCorner = nil }     // trykk utenfor rommene
                } else if editing || draggedLamp {
                    home.save()
                    home.keepLampsInRooms(hue: hue)
                }
            }
    }

    private func move(_ d: DragTarget, to p: CGPoint) {
        var f = home.plan.floors[home.floorIndex]
        switch d {
        case .lamp(let lid, let off):
            let group = Set(home.siblings(of: lid, hue: hue))         // Ensis o.l.: opp- og ned-lyset følger hverandre
            var nx = Double(p.x - off.width), ny = Double(p.y - off.height)
            if let k = HomeStore.keepInRoom(f, x: nx, y: ny, gids: HomeStore.lampGids(hue)[lid] ?? []) { nx = k.0; ny = k.1 }   // stue-lamper blir i stua
            for i in f.lamps.indices where group.contains(f.lamps[i].lid) {
                f.lamps[i].x = nx
                f.lamps[i].y = ny
            }
        case .corner(let rid, let ci):
            guard let i = f.rooms.firstIndex(where: { $0.id == rid }) else { return }
            var pts = f.rooms[i].points
            guard pts.indices.contains(ci) else { return }
            pts[ci] = [(Double(p.x) * 10).rounded() / 10, (Double(p.y) * 10).rounded() / 10]
            f.rooms[i].setPoints(pts)
        case .room(let rid, let off):
            guard let i = f.rooms.firstIndex(where: { $0.id == rid }) else { return }
            let nx = Double(p.x - off.width) * 2, ny = Double(p.y - off.height) * 2
            let dx: Double = nx.rounded() / 2 - f.rooms[i].x
            let dy: Double = ny.rounded() / 2 - f.rooms[i].y
            guard dx != 0 || dy != 0 else { return }
            let old = f.rooms[i].rect
            f.rooms[i].x += dx; f.rooms[i].y += dy
            f.rooms[i].poly = f.rooms[i].poly?.map { [$0[0] + dx, $0[1] + dy] }
            let oldRoom = f.rooms[i]
            for j in f.lamps.indices where old.contains(CGPoint(x: CGFloat(f.lamps[j].x), y: CGFloat(f.lamps[j].y)))
                && (oldRoom.poly == nil || PlanRoom(name: "", x: oldRoom.x - dx, y: oldRoom.y - dy, w: oldRoom.w, h: oldRoom.h,
                                                    poly: oldRoom.poly?.map { [$0[0] - dx, $0[1] - dy] }).contains(f.lamps[j].x, f.lamps[j].y)) {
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

    private func updateRoom(_ rid: String, _ change: (inout PlanRoom) -> Void) {
        guard home.plan.floors.indices.contains(home.floorIndex),
              let i = home.plan.floors[home.floorIndex].rooms.firstIndex(where: { $0.id == rid }) else { return }
        change(&home.plan.floors[home.floorIndex].rooms[i])
        home.save()
    }

    /// Verktøy for rommet som er valgt i redigering: hjørner, form og hvilke Hue-rom det er.
    @ViewBuilder private func roomTools(_ f: Floor) -> some View {
        if let r = f.rooms.first(where: { $0.id == selectedRoom }) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button { linking = r.id } label: {
                        Label(r.allGids.isEmpty ? String(localized: "Hue rooms") :
                              r.allGids.compactMap { g in hue.rooms.first { $0.id == g }?.name }.joined(separator: " + "), systemImage: "link")
                    }
                    Button { updateRoom(r.id) { $0.makeL() }; lastCorner = nil } label: { Label(String(localized: "L shape"), systemImage: "square.split.bottomrightquarter") }
                    if r.poly != nil {
                        Button { updateRoom(r.id) { $0.poly = nil }; lastCorner = nil } label: { Label(String(localized: "Rectangle"), systemImage: "rectangle") }
                    }
                    if let c = lastCorner, r.points.count > 3 {
                        Button(role: .destructive) {
                            var pts = r.points; pts.remove(at: min(c, pts.count - 1))
                            updateRoom(r.id) { $0.setPoints(pts) }; lastCorner = nil
                            home.keepLampsInRooms(hue: hue)
                        } label: { Label(String(localized: "Remove corner"), systemImage: "minus.circle") }
                    }
                    Button(role: .destructive) { confirmDeleteRoom = r.id } label: { Label(String(localized: "Delete room"), systemImage: "trash") }
                }
                .buttonStyle(.bordered).font(.caption).padding(.horizontal)
            }
            Text(String(localized: "Drag a corner, or press + in the middle of a wall to add a corner."))
                .font(.caption2).foregroundStyle(.secondary).padding(.horizontal)
        } else {
            Text(String(localized: "Tap a room to change its shape or which Hue rooms it is."))
                .font(.caption2).foregroundStyle(.secondary).padding(.horizontal)
        }
    }

    @ViewBuilder private func unplaced(_ f: Floor) -> some View {
        let placed = Set(home.plan.floors.flatMap { $0.lamps.map(\.lid) })
        let rest = hue.planLights.filter { !placed.contains($0.id) }.sorted { $0.name < $1.name }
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


struct IDBox: Identifiable { let id: String }

/// Navn og hvilke Hue-rom et tegnet rom er – flere kan velges (f.eks. stue og kjøkken i samme rom).
struct RoomLinkSheet: View {
    @EnvironmentObject var hue: HueStore
    @Environment(\.dismiss) private var dismiss
    let title: String
    @State var name: String
    @State var selected: [String]
    var onSave: (String, [String]) -> Void
    @State private var autoName = ""

    init(title: String, name: String, selected: [String], onSave: @escaping (String, [String]) -> Void) {
        self.title = title
        _name = State(initialValue: name)
        _selected = State(initialValue: selected)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField(String(localized: "Name"), text: $name)
                Section {
                    ForEach(hue.rooms.filter { !$0.isZone }) { r in
                        Button {
                            let auto = selected.compactMap { g in hue.rooms.first { $0.id == g }?.name }.joined(separator: " / ")
                            if let i = selected.firstIndex(of: r.id) { selected.remove(at: i) } else { selected.append(r.id) }
                            if name.isEmpty || name == auto || name == String(localized: "Room") || name == title && auto.isEmpty {
                                name = selected.compactMap { g in hue.rooms.first { $0.id == g }?.name }.joined(separator: " / ")
                            }
                        } label: {
                            HStack {
                                Text(r.name).foregroundStyle(.primary)
                                Spacer()
                                if selected.contains(r.id) { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                            }
                        }
                    }
                } header: { Text(String(localized: "Hue rooms")) }
                footer: { Text(String(localized: "Choose several if e.g. the living room and kitchen share a room. The lights in these Hue rooms stay inside this room on the plan.")) }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Save")) { onSave(String(name.prefix(32)).isEmpty ? String(localized: "Room") : String(name.prefix(32)), selected); dismiss() }
                }
            }
        }
    }
}


/// Planlagte lamper: slå av og på, farge, lysstyrke, navn og fjern – de lyser som ekte i 2D og 3D.
struct VirtualLampsSheet: View {
    @EnvironmentObject var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    private var lamps: [PlanLamp] { home.plan.floors.flatMap { $0.lamps.filter { $0.virtual != nil } } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(lamps) { l in
                        if let v = l.virtual {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    TextField(String(localized: "Name"), text: Binding(get: { v.name }, set: { n in home.updateVirtual(l.lid) { $0.name = String(n.prefix(32)) } }))
                                        .font(.headline)
                                    ColorPicker("", selection: Binding(get: { Color(hex: v.color) }, set: { c in home.updateVirtual(l.lid) { $0.color = c.hexString; $0.on = true } }),
                                                supportsOpacity: false).labelsHidden()
                                    Toggle("", isOn: Binding(get: { v.on }, set: { o in home.updateVirtual(l.lid) { $0.on = o } })).labelsHidden()
                                }
                                Slider(value: Binding(get: { v.bri }, set: { b in home.updateVirtual(l.lid) { $0.bri = b } }), in: 1...100)
                            }
                            .swipeActions {
                                Button(role: .destructive) { removeLamp(l.lid) } label: { Label(String(localized: "Delete"), systemImage: "trash") }
                            }
                        }
                    }
                } footer: {
                    Text(String(localized: "Planned lights don't exist on the Bridge. Use them to see how new lights would look in your home – or if you don't have Hue yet."))
                }
            }
            .navigationTitle(String(localized: "Planned lights"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Done")) { dismiss() } } }
        }
    }

    private func removeLamp(_ lid: String) {
        for fi in home.plan.floors.indices { home.plan.floors[fi].lamps.removeAll { $0.lid == lid } }
        home.save()
    }
}
