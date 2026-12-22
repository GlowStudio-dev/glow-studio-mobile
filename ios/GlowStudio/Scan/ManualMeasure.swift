import SwiftUI
import ARKit
import SceneKit

/// For enheter uten LiDAR: pek på hjørnene i rommet og trykk, så tegnes veggene på gulvet.
final class MeasureController: UIViewController, ARSCNViewDelegate {
    let scene = ARSCNView()
    private(set) var corners: [SIMD3<Float>] = []
    private var nodes: [SCNNode] = []
    var onChange: ((Int) -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        scene.frame = view.bounds
        scene.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scene.delegate = self
        scene.autoenablesDefaultLighting = true
        view.addSubview(scene)
        scene.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap(_:))))
        let center = UIView(frame: CGRect(x: 0, y: 0, width: 18, height: 18))
        center.layer.borderColor = UIColor.white.cgColor
        center.layer.borderWidth = 2
        center.layer.cornerRadius = 9
        center.isUserInteractionEnabled = false
        center.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(center)
        NSLayoutConstraint.activate([center.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                                     center.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                                     center.widthAnchor.constraint(equalToConstant: 18),
                                     center.heightAnchor.constraint(equalToConstant: 18)])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let c = ARWorldTrackingConfiguration()
        c.planeDetection = [.horizontal]
        scene.session.run(c)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        scene.session.pause()
    }

    @objc private func tap(_ g: UITapGestureRecognizer) { addCorner() }

    /// Legger et hjørne der sikteringen midt på skjermen treffer gulvet.
    func addCorner() {
        let pt = CGPoint(x: scene.bounds.midX, y: scene.bounds.midY)
        guard let q = scene.raycastQuery(from: pt, allowing: .estimatedPlane, alignment: .horizontal),
              let hit = scene.session.raycast(q).first else { return }
        let p = SIMD3<Float>(hit.worldTransform.columns.3.x, hit.worldTransform.columns.3.y, hit.worldTransform.columns.3.z)
        let dot = SCNNode(geometry: SCNSphere(radius: 0.025))
        dot.geometry?.firstMaterial?.diffuse.contents = UIColor.systemPurple
        dot.simdPosition = p
        scene.scene.rootNode.addChildNode(dot)
        nodes.append(dot)
        if let last = corners.last { nodes.append(line(from: last, to: p)) }
        corners.append(p)
        onChange?(corners.count)
    }

    func undo() {
        guard !corners.isEmpty else { return }
        corners.removeLast()
        let n = corners.isEmpty ? 1 : 2
        for _ in 0..<min(n, nodes.count) { nodes.removeLast().removeFromParentNode() }
        onChange?(corners.count)
    }

    private func line(from a: SIMD3<Float>, to b: SIMD3<Float>) -> SCNNode {
        let src = SCNGeometrySource(vertices: [SCNVector3(a), SCNVector3(b)])
        let el = SCNGeometryElement(indices: [Int32(0), Int32(1)], primitiveType: .line)
        let g = SCNGeometry(sources: [src], elements: [el])
        g.firstMaterial?.diffuse.contents = UIColor.white
        let n = SCNNode(geometry: g)
        scene.scene.rootNode.addChildNode(n)
        return n
    }

    /// Hjørnene sett ovenfra (x, z) i meter.
    var floorPoints: [SIMD2<Double>] { corners.map { SIMD2(Double($0.x), Double($0.z)) } }
}

struct MeasureRepresentable: UIViewControllerRepresentable {
    let controller: MeasureController
    func makeUIViewController(context: Context) -> MeasureController { controller }
    func updateUIViewController(_ vc: MeasureController, context: Context) {}
}

struct MeasureRoomView: View {
    @EnvironmentObject var hue: HueStore
    @EnvironmentObject var home: HomeStore
    @EnvironmentObject var sync: SyncStore
    @Environment(\.dismiss) private var dismiss
    @State private var controller = MeasureController()
    @State private var count = 0
    @State private var naming = false
    @State private var name = ""
    @State private var gid: String?

    var body: some View {
        ZStack {
            MeasureRepresentable(controller: controller).ignoresSafeArea()
            VStack {
                Text(count == 0 ? String(localized: "Point the ring at a corner of the floor and tap.")
                                : String(localized: "\(count) corners – go around the room. Tap Done at the last corner."))
                    .font(.callout).padding(10)
                    .background(.ultraThinMaterial, in: Capsule()).padding(.top)
                Spacer()
                if naming {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField(String(localized: "Room name"), text: $name).textFieldStyle(.roundedBorder)
                        Picker(String(localized: "Hue room"), selection: $gid) {
                            Text(String(localized: "Not linked")).tag(String?.none)
                            ForEach(hue.rooms.filter { !$0.isZone }) { r in Text(r.name).tag(Optional(r.id)) }
                        }
                        Button(String(localized: "Add to My home")) { save() }.buttonStyle(.borderedProminent)
                    }
                    .padding().background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20)).padding()
                } else {
                    HStack {
                        Button(String(localized: "Cancel")) { dismiss() }.buttonStyle(.bordered)
                        Button(String(localized: "Undo")) { controller.undo() }.buttonStyle(.bordered).disabled(count == 0)
                        Spacer()
                        Button(String(localized: "Corner")) { controller.addCorner() }.buttonStyle(.bordered)
                        Button(String(localized: "Done")) { naming = true }.buttonStyle(.borderedProminent).disabled(count < 3)
                    }
                    .padding()
                }
            }
        }
        .onAppear { controller.onChange = { n in DispatchQueue.main.async { count = n } } }
        .keepScreenAwake()
    }

    private func save() {
        let scanned = PlanBuilder.fromCorners(controller.floorPoints, name: name.isEmpty ? String(localized: "Room") : name, gid: gid)
        home.add(scanned: scanned)
        if let gid, let r = hue.rooms.first(where: { $0.id == gid }) {
            home.spreadLamps(of: r, inRoom: home.floor?.rooms.last?.id ?? "")
        }
        sync.autoSend(home: home)
        dismiss()
    }
}
