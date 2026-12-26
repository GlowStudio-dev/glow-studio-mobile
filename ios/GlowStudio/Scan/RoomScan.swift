import SwiftUI
import RoomPlan
import simd
import ARKit
import SceneKit

/// 3D-scanning med RoomPlan (krever LiDAR: iPhone Pro / iPad Pro).
final class RoomScanController: UIViewController, RoomCaptureViewDelegate {
    let arSession = ARSession()          // deles med lampe-utpekingen etterpå, så koordinatene er de samme
    let textures = TextureCapture()      // bilder av vegger og gulv
    private var captureView: RoomCaptureView!
    private(set) var result: CapturedRoom?
    var onResult: ((CapturedRoom?) -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        captureView = RoomCaptureView(frame: view.bounds, arSession: arSession)
        captureView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        captureView.delegate = self
        view.addSubview(captureView)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        captureView.captureSession.run(configuration: RoomCaptureSession.Configuration())
        textures.start(arSession)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        captureView.captureSession.stop()
        arSession.pause()
    }

    func finish() {
        textures.stop()
        captureView.captureSession.stop(pauseARSession: false)
    }

    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool { true }

    func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        result = processedResult
        onResult?(error == nil ? processedResult : nil)
    }
}

struct RoomScanRepresentable: UIViewControllerRepresentable {
    let controller: RoomScanController
    func makeUIViewController(context: Context) -> RoomScanController { controller }
    func updateUIViewController(_ vc: RoomScanController, context: Context) {}
}

/// Gjør om RoomPlan-resultatet til planformatet (meter, sett ovenfra: x mot høyre, z nedover).
enum PlanBuilder {
    static func segment(_ s: CapturedRoom.Surface, kind: String) -> Wall {
        let t = s.transform
        let c = SIMD2<Double>(Double(t.columns.3.x), Double(t.columns.3.z))
        var d = SIMD2<Double>(Double(t.columns.0.x), Double(t.columns.0.z))
        let len = simd_length(d)
        d = len > 0 ? d / len : SIMD2(1, 0)
        let half = Double(s.dimensions.x) / 2
        return Wall(c.x - d.x * half, c.y - d.y * half, c.x + d.x * half, c.y + d.y * half, kind)
    }

    /// Gulvhøyden i scanningen (ARKit-koordinater).
    static func floorY(_ room: CapturedRoom) -> Float {
        if let fl = room.floors.first { return fl.transform.columns.3.y }
        return room.walls.map { $0.transform.columns.3.y - $0.dimensions.y / 2 }.min() ?? 0
    }

    static func convert(_ room: CapturedRoom, name: String, gid: String?, textures: TextureCapture? = nil) -> ScannedRoom {
        let folder = HomeStore.scans
        let stamp = Int(Date().timeIntervalSince1970)
        let up = SIMD3<Float>(0, 1, 0)
        let centers = room.walls.map { SIMD3<Float>($0.transform.columns.3.x, 0, $0.transform.columns.3.z) }
        let roomMid = centers.isEmpty ? SIMD3<Float>(0, 0, 0) : centers.reduce(SIMD3<Float>(repeating: 0), +) / Float(centers.count)
        var walls: [Wall] = []
        for (i, s) in room.walls.enumerated() {
            let t = s.transform
            let c = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
            let d = simd_normalize(SIMD3<Float>(t.columns.0.x, 0, t.columns.0.z))
            let half = s.dimensions.x / 2, hh = s.dimensions.y / 2
            var p1 = c - d * half, p2 = c + d * half
            // innsiden av veggen: siden som vender mot midten av rommet
            var n = simd_cross(d, up)
            if simd_dot(roomMid - SIMD3<Float>(c.x, 0, c.z), n) < 0 { n = -n }
            // sett fra innsiden skal (x1, y1) være til venstre – da vet PC-en og telefonen hvordan bildet skal ligge
            let right = simd_cross(-n, up)
            if simd_dot(right, p2 - p1) < 0 { swap(&p1, &p2) }
            var tex: String?
            if let textures {
                let corners = [SIMD3(p1.x, c.y + hh, p1.z), SIMD3(p2.x, c.y + hh, p2.z), SIMD3(p2.x, c.y - hh, p2.z), SIMD3(p1.x, c.y - hh, p1.z)]
                tex = textures.texture(corners: corners, normal: n, aspect: CGFloat(s.dimensions.x / max(0.1, s.dimensions.y)),
                                       name: "wall-\(stamp)-\(i)", into: folder)
            }
            walls.append(Wall(Double(p1.x), Double(p1.z), Double(p2.x), Double(p2.z), "wall", tex: tex))
        }
        walls += room.windows.map { segment($0, kind: "window") }
        walls += room.doors.map { segment($0, kind: "door") }
        walls += room.openings.map { segment($0, kind: "opening") }
        var b = CGRect.null
        for w in walls {
            b = b.union(CGRect(x: min(w.x1, w.x2), y: min(w.y1, w.y2), width: abs(w.x2 - w.x1), height: abs(w.y2 - w.y1)))
        }
        if b.isNull { b = CGRect(x: 0, y: 0, width: 3, height: 3) }
        var poly: [[Double]]?
        var floorY: Float = room.walls.map { $0.transform.columns.3.y - $0.dimensions.y / 2 }.min() ?? 0
        if let fl = room.floors.first, fl.polygonCorners.count >= 3 {
            poly = fl.polygonCorners.map { p in
                let w = fl.transform * SIMD4<Float>(p.x, p.y, p.z, 1)
                return [Double(w.x), Double(w.z)]
            }
            floorY = fl.transform.columns.3.y
        }
        let height = room.walls.map { Double($0.dimensions.y) }.max()
        var r = PlanRoom(name: name, gid: gid, x: b.minX, y: b.minY, w: max(1, b.width), h: max(1, b.height),
                         outdoor: nil, poly: poly, height: height, model: nil)
        if let textures {
            let x0 = Float(b.minX), x1 = Float(b.maxX), z0 = Float(b.minY), z1 = Float(b.maxY)
            r.floorTex = textures.texture(corners: [SIMD3(x0, floorY, z0), SIMD3(x1, floorY, z0), SIMD3(x1, floorY, z1), SIMD3(x0, floorY, z1)],
                                          normal: up, aspect: CGFloat((x1 - x0) / max(0.1, z1 - z0)), name: "floor-\(stamp)", into: folder)
        }
        let furniture: [Furniture] = room.objects.map { o in
            let t = o.transform
            return Furniture(type: "\(o.category)", x: Double(t.columns.3.x), y: Double(t.columns.3.z),
                             w: Double(o.dimensions.x), d: Double(o.dimensions.z), h: Double(o.dimensions.y),
                             rot: Double(atan2(t.columns.0.z, t.columns.0.x)))
        }
        return ScannedRoom(room: r, walls: walls, bounds: b, furniture: furniture)
    }

    /// Fra hjørner målt opp med AR (iPad/iPhone uten LiDAR).
    static func fromCorners(_ pts: [SIMD2<Double>], name: String, gid: String?, height: Double = 2.5) -> ScannedRoom {
        var walls: [Wall] = []
        for i in pts.indices {
            let a = pts[i], c = pts[(i + 1) % pts.count]
            walls.append(Wall(a.x, a.y, c.x, c.y))
        }
        let xs = pts.map(\.x), ys = pts.map(\.y)
        let b = CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0, width: (xs.max() ?? 1) - (xs.min() ?? 0), height: (ys.max() ?? 1) - (ys.min() ?? 0))
        let r = PlanRoom(name: name, gid: gid, x: b.minX, y: b.minY, w: max(1, b.width), h: max(1, b.height),
                         poly: pts.map { [$0.x, $0.y] }, height: height)
        return ScannedRoom(room: r, walls: walls, bounds: b)
    }
}

/// Fullskjerm: scann rommet, gi det navn og koble det til et Hue-rom.
struct ScanRoomView: View {
    var deep = false                       // grundig scanning: ekte 3D-nett med farger etter den enkle scanningen
    @EnvironmentObject var hue: HueStore
    @EnvironmentObject var home: HomeStore
    @EnvironmentObject var sync: SyncStore
    @Environment(\.dismiss) private var dismiss
    @State private var controller = RoomScanController()
    @State private var captured: CapturedRoom?
    @State private var processing = false
    @State private var name = ""
    @State private var gid: String?
    @State private var pointing = false
    @State private var pointed: [PlanLamp] = []
    @StateObject private var deepScan = DeepScanner()
    @State private var deepStep = false
    @State private var meshFile: String?
    @State private var splatFile: String?
    @State private var photoDir: String?

    var body: some View {
        ZStack(alignment: .bottom) {
            RoomScanRepresentable(controller: controller).ignoresSafeArea()
            if deepStep {
                DeepScanView(session: controller.arSession).ignoresSafeArea()
                deepPanel
            } else if pointing, let gid, let r = hue.rooms.first(where: { $0.id == gid }) {
                LampPointer(session: controller.arSession, lights: hue.lightsIn(r)) { lamps in
                    pointed = lamps
                    pointing = false
                }
                .ignoresSafeArea()
            } else if captured == nil {
                HStack {
                    Button(String(localized: "Cancel")) { dismiss() }.buttonStyle(.bordered)
                    Spacer()
                    Button(processing ? String(localized: "Processing …") : String(localized: "Done")) {
                        processing = true
                        controller.finish()
                    }
                    .buttonStyle(.borderedProminent).disabled(processing)
                }
                .padding()
            } else {
                saveSheet
            }
        }
        .onAppear {
            controller.onResult = { room in
                DispatchQueue.main.async {
                    processing = false
                    captured = room
                    if room == nil { dismiss(); return }
                    if deep && DeepScanner.supported {                 // fortsett rett i den grundige delen
                        deepScan.start(controller.arSession)
                        deepStep = true
                    }
                }
            }
        }
        .keepScreenAwake()
        .onDisappear { deepScan.stopBlinking() }          // lampene tilbake slik de var, også om du avbryter
    }

    /// Steg 2 i grundig scanning: gå sakte rundt og pek på alt – møbler, gardiner, gulv og tak.
    private var deepPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "Thorough scan")).font(.headline)
            Text(String(localized: "Walk slowly around the room once more and point the phone at everything – furniture, curtains, floor and ceiling. The more you cover, the more real the room looks in 3D."))
                .font(.caption).foregroundStyle(.secondary)
            // Har du Hue: lampene blinker etter tur, og appen finner selv hvor hver lampe står
            if !hue.rooms.isEmpty {
                Picker(String(localized: "Hue room"), selection: $gid) {
                    Text(String(localized: "No Hue lights here")).tag(String?.none)
                    ForEach(hue.rooms.filter { !$0.isZone }) { r in Text(r.name).tag(Optional(r.id)) }
                }
                .onChange(of: gid) { _, new in
                    if name.isEmpty, let r = hue.rooms.first(where: { $0.id == new }) { name = r.name }
                    if let r = hue.rooms.first(where: { $0.id == new }) { deepScan.startBlinking(hue.lightsIn(r), hue: hue) } else { deepScan.stopBlinking() }
                }
                if gid != nil {
                    Label(deepScan.blinkIndex != nil ? String(localized: "The lights blink one by one – keep them in view now and then.")
                                                      : String(localized: "The lights blink one by one so Glow Studio finds where each one is."),
                          systemImage: "lightbulb.max").font(.caption)
                }
            }
            HStack(spacing: 14) {
                Label("\(deepScan.shotCount)", systemImage: "camera")
                Label("\(deepScan.faceCount / 1000)k", systemImage: "cube.transparent")
            }
            .font(.subheadline.monospacedDigit())
            HStack {
                Button(String(localized: "Skip")) { deepScan.stop(); deepScan.stopBlinking(); deepStep = false }.buttonStyle(.bordered)
                Spacer()
                Button {
                    guard let room = captured else { return }
                    Task {
                        let fy = PlanBuilder.floorY(room)
                        meshFile = await deepScan.finish(floorY: fy, name: name, into: HomeStore.scans)
                        splatFile = deepScan.splatFile
                        photoDir = deepScan.photoDir
                        // lampene som ble funnet ved blinkingen havner rett i planen (samme koordinater som veggene)
                        if !deepScan.foundLamps.isEmpty {
                            pointed = deepScan.foundLamps.map { lid, p in PlanLamp(lid: lid, x: Double(p.x), y: Double(p.z), z: Double(max(0.02, p.y))) }
                        }
                        deepStep = false
                        Haptics.success()
                    }
                } label: {
                    if deepScan.working { ProgressView(); Text(String(localized: "Making real colours …")) }
                    else { Text(String(localized: "Done")) }
                }
                .buttonStyle(.borderedProminent).disabled(deepScan.working || deepScan.shotCount < 3)
            }
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
        .padding()
    }

    private var saveSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "Save the room")).font(.headline)
            TextField(String(localized: "Room name"), text: $name).textFieldStyle(.roundedBorder)
            Picker(String(localized: "Hue room"), selection: $gid) {
                Text(String(localized: "Not linked")).tag(String?.none)
                ForEach(hue.rooms.filter { !$0.isZone }) { r in Text(r.name).tag(Optional(r.id)) }
            }
            .onChange(of: gid) { _, new in
                if name.isEmpty, let r = hue.rooms.first(where: { $0.id == new }) { name = r.name }
            }
            if gid != nil {
                Button { pointing = true } label: {
                    Label(pointed.isEmpty ? String(localized: "Point at the lights (recommended)")
                                          : String(localized: "\(pointed.count) lights placed"), systemImage: "scope")
                }
                .buttonStyle(.bordered)
            }
            HStack {
                Button(String(localized: "Discard")) { dismiss() }.buttonStyle(.bordered)
                Spacer()
                Button(String(localized: "Add to My home")) { save() }.buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
        .padding()
    }

    private func save() {
        guard let room = captured else { return }
        var scanned = PlanBuilder.convert(room, name: name.isEmpty ? String(localized: "Room") : name, gid: gid,
                                          textures: controller.textures)
        scanned.lamps = pointed
        if let splatFile { scanned.room.splat = splatFile }
        if let photoDir { scanned.room.photoDir = photoDir }
        if let meshFile {
            scanned.room.mesh = meshFile
            scanned.room.meshRef = [scanned.room.x, scanned.room.y]
        }
        let file = "scan-\(Int(Date().timeIntervalSince1970)).usdz"
        if (try? room.export(to: HomeStore.scans.appendingPathComponent(file))) != nil {
            scanned.room.model = file
        }
        home.add(scanned: scanned)
        if let gid, let r = hue.rooms.first(where: { $0.id == gid }) { home.spreadLamps(of: r, inRoom: scanned.room.id) }
        sync.autoSend(home: home)
        dismiss()
    }
}
