import SwiftUI
import SceneKit

/// Min bolig i 3D: vegger, vinduer og dører fra scanningen, gulv i hvert rom og lampene med ekte lys.
/// Dra for å snu, knip for å zoome. Trykk på en lampe for å slå den av og på.
struct Plan3DView: UIViewRepresentable {
    @EnvironmentObject var hue: HueStore
    let floor: Floor

    func makeCoordinator() -> Coordinator { Coordinator(hue: hue) }

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView()
        v.backgroundColor = UIColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 1)
        v.allowsCameraControl = true
        v.antialiasingMode = .multisampling4X
        v.defaultCameraController.interactionMode = .orbitTurntable
        v.defaultCameraController.inertiaEnabled = true
        v.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:))))
        context.coordinator.view = v
        context.coordinator.build(floor)
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        context.coordinator.hue = hue
        if context.coordinator.floor != floor { context.coordinator.build(floor) }
        context.coordinator.updateLights()
    }

    @MainActor
    final class Coordinator: NSObject {
        var hue: HueStore
        weak var view: SCNView?
        var floor: Floor?
        private var lampNodes: [String: SCNNode] = [:]

        init(hue: HueStore) { self.hue = hue }

        func build(_ f: Floor) {
            floor = f
            let scene = SCNScene()
            let root = scene.rootNode
            let b = f.bounds
            let cx = Float(b.midX), cz = Float(b.midY)
            let span = Float(max(b.width, b.height, 4))
            // gulv
            for r in f.rooms {
                let path = UIBezierPath()
                let pts: [[Double]] = r.poly ?? [[r.x, r.y], [r.x + r.w, r.y], [r.x + r.w, r.y + r.h], [r.x, r.y + r.h]]
                path.move(to: CGPoint(x: pts[0][0], y: pts[0][1]))
                for p in pts.dropFirst() { path.addLine(to: CGPoint(x: p[0], y: p[1])) }
                path.close()
                let shape = SCNShape(path: path, extrusionDepth: 0.02)
                let m = SCNMaterial()
                m.diffuse.contents = r.outdoor == true ? UIColor(red: 0.09, green: 0.16, blue: 0.11, alpha: 1) : UIColor(white: 0.16, alpha: 1)
                m.lightingModel = .physicallyBased
                m.roughness.contents = 0.85
                shape.materials = [m]
                let n = SCNNode(geometry: shape)
                n.eulerAngles.x = .pi / 2                         // plan (x, y) -> verden (x, z)
                root.addChildNode(n)
            }
            // vegger
            let walls = wallSegments(f)
            for w in walls {
                let dx = Float(w.x2 - w.x1), dz = Float(w.y2 - w.y1)
                let len = sqrt(dx * dx + dz * dz)
                guard len > 0.05 else { continue }
                let (lo, hi): (Float, Float) = w.kind == "window" ? (0.9, 2.1) : w.kind == "door" ? (0, 2.05) : (0, Float(w.h))
                let box = SCNBox(width: CGFloat(len), height: CGFloat(hi - lo), length: w.kind == "wall" ? 0.08 : 0.1, chamferRadius: 0)
                let m = SCNMaterial()
                m.lightingModel = .physicallyBased
                switch w.kind {
                case "window": m.diffuse.contents = UIColor(red: 0.49, green: 0.83, blue: 0.99, alpha: 0.35); m.transparency = 0.5
                case "door": m.diffuse.contents = UIColor(red: 0.65, green: 0.55, blue: 0.98, alpha: 0.3); m.transparency = 0.4
                default: m.diffuse.contents = UIColor(white: 0.82, alpha: 1); m.roughness.contents = 0.9
                }
                box.materials = [m]
                let n = SCNNode(geometry: box)
                n.position = SCNVector3(Float(w.x1) + dx / 2, lo + (hi - lo) / 2, Float(w.y1) + dz / 2)
                n.eulerAngles.y = -atan2(dz, dx)
                root.addChildNode(n)
            }
            // lamper
            lampNodes = [:]
            for l in f.lamps {
                let sphere = SCNSphere(radius: 0.09)
                let n = SCNNode(geometry: sphere)
                n.name = l.lid
                n.position = SCNVector3(Float(l.x), Float(l.z ?? 1.2), Float(l.y))
                let light = SCNLight()
                light.type = .omni
                light.attenuationStartDistance = 0.2
                light.attenuationEndDistance = 4.5
                light.attenuationFalloffExponent = 2
                n.light = light
                root.addChildNode(n)
                lampNodes[l.lid] = n
            }
            // litt dempet grunnlys
            let amb = SCNNode()
            amb.light = SCNLight()
            amb.light?.type = .ambient
            amb.light?.intensity = 120
            root.addChildNode(amb)
            // kamera
            let cam = SCNNode()
            cam.camera = SCNCamera()
            cam.camera?.fieldOfView = 50
            cam.position = SCNVector3(cx + span * 0.35, span * 1.05, cz + span * 0.95)
            cam.look(at: SCNVector3(cx, 0, cz))
            root.addChildNode(cam)
            view?.scene = scene
            view?.pointOfView = cam
            updateLights()
        }

        func updateLights() {
            for (lid, n) in lampNodes {
                let info = hue.lights[lid]
                let on = info?.on ?? false
                let col = UIColor(info?.color ?? .gray)
                n.geometry?.firstMaterial?.diffuse.contents = on ? col : UIColor(white: 0.25, alpha: 1)
                n.geometry?.firstMaterial?.emission.contents = on ? col : UIColor.black
                n.light?.color = col
                n.light?.intensity = on ? CGFloat(250 + 900 * (info?.brightness ?? 50) / 100) : 0
            }
        }

        @objc func tap(_ g: UITapGestureRecognizer) {
            guard let v = view else { return }
            let hits = v.hitTest(g.location(in: v), options: [.searchMode: SCNHitTestSearchMode.all.rawValue])
            if let lid = hits.compactMap({ $0.node.name }).first(where: { lampNodes[$0] != nil }) {
                hue.toggleLight(lid)
                updateLights()
            }
        }
    }
}

/// Vegger fra scanningen, ellers fra kantene på rommene (samme regel som PC-appen).
struct WallSeg { let x1, y1, x2, y2: Double; let kind: String; let h: Double }

func wallSegments(_ f: Floor) -> [WallSeg] {
    let hmax = f.rooms.compactMap(\.height).max() ?? 2.5
    if let walls = f.walls, !walls.isEmpty {
        return walls.filter { $0.kind != "opening" }.map { WallSeg(x1: $0.x1, y1: $0.y1, x2: $0.x2, y2: $0.y2, kind: $0.kind, h: hmax) }
    }
    var out: [WallSeg] = []
    var seen = Set<String>()
    for r in f.rooms where r.outdoor != true {
        let pts: [[Double]] = r.poly ?? [[r.x, r.y], [r.x + r.w, r.y], [r.x + r.w, r.y + r.h], [r.x, r.y + r.h]]
        for i in pts.indices {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            let k1 = String(format: "%.2f,%.2f", a[0], a[1]), k2 = String(format: "%.2f,%.2f", b[0], b[1])
            let key = k1 < k2 ? k1 + "|" + k2 : k2 + "|" + k1
            if seen.insert(key).inserted { out.append(WallSeg(x1: a[0], y1: a[1], x2: b[0], y2: b[1], kind: "wall", h: r.height ?? 2.5)) }
        }
    }
    return out
}
