import SwiftUI
import RoomPlan
import simd
import ARKit
import SceneKit

/// 3D-scanning med RoomPlan (krever LiDAR: iPhone Pro / iPad Pro).
final class RoomScanController: UIViewController, RoomCaptureViewDelegate {
    let arSession = ARSession()          // deles med lampe-utpekingen etterpå, så koordinatene er de samme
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
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        captureView.captureSession.stop()
        arSession.pause()
    }

    func finish() { captureView.captureSession.stop(pauseARSession: false) }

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

    static func convert(_ room: CapturedRoom, name: String, gid: String?) -> ScannedRoom {
        var walls = room.walls.map { segment($0, kind: "wall") }
        walls += room.windows.map { segment($0, kind: "window") }
        walls += room.doors.map { segment($0, kind: "door") }
        walls += room.openings.map { segment($0, kind: "opening") }
        var b = CGRect.null
        for w in walls {
            b = b.union(CGRect(x: min(w.x1, w.x2), y: min(w.y1, w.y2), width: abs(w.x2 - w.x1), height: abs(w.y2 - w.y1)))
        }
        if b.isNull { b = CGRect(x: 0, y: 0, width: 3, height: 3) }
        var poly: [[Double]]?
        if #available(iOS 17.0, *), let fl = room.floors.first, fl.polygonCorners.count >= 3 {
            poly = fl.polygonCorners.map { p in
                let w = fl.transform * SIMD4<Float>(p.x, p.y, p.z, 1)
                return [Double(w.x), Double(w.z)]
            }
        }
        let height = room.walls.map { Double($0.dimensions.y) }.max()
        let r = PlanRoom(name: name, gid: gid, x: b.minX, y: b.minY, w: max(1, b.width), h: max(1, b.height),
                         outdoor: nil, poly: poly, height: height, model: nil)
        return ScannedRoom(room: r, walls: walls, bounds: b)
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

    var body: some View {
        ZStack(alignment: .bottom) {
            RoomScanRepresentable(controller: controller).ignoresSafeArea()
            if pointing, let gid, let r = hue.rooms.first(where: { $0.id == gid }) {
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
                    if room == nil { dismiss() }
                }
            }
        }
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
        var scanned = PlanBuilder.convert(room, name: name.isEmpty ? String(localized: "Room") : name, gid: gid)
        scanned.lamps = pointed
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
