import SwiftUI
import SceneKit

/// Min bolig i 3D: vegger (med bilder fra scanningen), gulv, møbler og lampene med ekte lys.
/// Dra i bakgrunnen for å snu, knip for å zoome. Trykk på en lampe for å slå den av og på,
/// dra en lampe for å flytte den, og hold på en lampe for å justere høyden.
struct Plan3DView: UIViewRepresentable {
    @EnvironmentObject var hue: HueStore
    @EnvironmentObject var home: HomeStore
    let floor: Floor
    @Binding var selected: String?

    func makeCoordinator() -> Coordinator { Coordinator(hue: hue, home: home, selected: $selected) }

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView()
        v.backgroundColor = UIColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 1)
        v.allowsCameraControl = true
        v.antialiasingMode = .multisampling4X
        v.defaultCameraController.interactionMode = .orbitTurntable
        v.defaultCameraController.inertiaEnabled = true
        let c = context.coordinator
        v.addGestureRecognizer(UITapGestureRecognizer(target: c, action: #selector(Coordinator.tap(_:))))
        let pan = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.pan(_:)))
        pan.delegate = c
        pan.maximumNumberOfTouches = 1
        v.addGestureRecognizer(pan)
        let hold = UILongPressGestureRecognizer(target: c, action: #selector(Coordinator.hold(_:)))
        hold.minimumPressDuration = 0.45
        v.addGestureRecognizer(hold)
        // kameraets egne dra-bevegelser venter til vi har sjekket om fingeren traff en lampe
        for g in v.gestureRecognizers ?? [] where g !== pan && g is UIPanGestureRecognizer { g.require(toFail: pan) }
        c.view = v
        c.build(floor)
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        let c = context.coordinator
        c.hue = hue
        c.home = home
        if c.floor?.rooms != floor.rooms || c.floor?.walls != floor.walls || c.floor?.furniture != floor.furniture {
            c.build(floor)
        } else if c.floor?.lamps != floor.lamps {
            c.floor = floor
            c.placeLamps()
        }
        c.updateLights()
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var hue: HueStore
        var home: HomeStore
        var selected: Binding<String?>
        weak var view: SCNView?
        var floor: Floor?
        private var root = SCNNode()
        private var lampNodes: [String: SCNNode] = [:]
        private var dragging: (lid: String, height: Float)?
        private var ceiling: Double = 2.5

        init(hue: HueStore, home: HomeStore, selected: Binding<String?>) {
            self.hue = hue; self.home = home; self.selected = selected
        }

        // MARK: bygging
        func build(_ f: Floor) {
            floor = f
            let scene = SCNScene()
            root = scene.rootNode
            ceiling = f.rooms.compactMap(\.height).max() ?? 2.5
            let b = f.bounds
            let cx = Float(b.midX), cz = Float(b.midY)
            let span = Float(max(b.width, b.height, 4))
            for r in f.rooms { root.addChildNode(floorNode(r)) }
            for w in wallSegments(f) { if let n = wallNode(w) { root.addChildNode(n) } }
            for m in f.furniture ?? [] { root.addChildNode(furnitureNode(m)) }
            placeLamps()
            let amb = SCNNode()
            amb.light = SCNLight()
            amb.light?.type = .ambient
            amb.light?.intensity = 320
            amb.light?.color = UIColor(red: 0.75, green: 0.8, blue: 1.0, alpha: 1)
            root.addChildNode(amb)
            let cam = SCNNode()
            cam.camera = SCNCamera()
            cam.camera?.fieldOfView = 50
            cam.position = SCNVector3(cx + span * 0.3, span * 1.45, cz + span * 1.05)
            cam.look(at: SCNVector3(cx, 0, cz))
            root.addChildNode(cam)
            view?.scene = scene
            view?.pointOfView = cam
            updateLights()
        }

        private func material(_ color: UIColor, rough: CGFloat = 0.85) -> SCNMaterial {
            let m = SCNMaterial()
            m.lightingModel = .physicallyBased
            m.diffuse.contents = color
            m.roughness.contents = rough
            return m
        }

        private func image(_ file: String?) -> UIImage? {
            guard let file else { return nil }
            return UIImage(contentsOfFile: HomeStore.scans.appendingPathComponent(file).path)
        }

        private func floorNode(_ r: PlanRoom) -> SCNNode {
            if let tex = image(r.floorTex) {                         // bilde av gulvet over hele rommet
                let p = SCNPlane(width: CGFloat(r.w), height: CGFloat(r.h))
                let m = material(.white)
                m.diffuse.contents = tex
                p.materials = [m]
                let n = SCNNode(geometry: p)
                n.eulerAngles.x = -.pi / 2
                n.position = SCNVector3(Float(r.x + r.w / 2), 0.005, Float(r.y + r.h / 2))
                return n
            }
            let path = UIBezierPath()
            let pts: [[Double]] = r.poly ?? [[r.x, r.y], [r.x + r.w, r.y], [r.x + r.w, r.y + r.h], [r.x, r.y + r.h]]
            path.move(to: CGPoint(x: pts[0][0], y: pts[0][1]))
            for p in pts.dropFirst() { path.addLine(to: CGPoint(x: p[0], y: p[1])) }
            path.close()
            let shape = SCNShape(path: path, extrusionDepth: 0.02)
            shape.materials = [material(r.outdoor == true ? UIColor(red: 0.09, green: 0.16, blue: 0.11, alpha: 1) : UIColor(white: 0.24, alpha: 1))]
            let n = SCNNode(geometry: shape)
            n.eulerAngles.x = .pi / 2                                 // plan (x, y) -> verden (x, z)
            return n
        }

        private func wallNode(_ w: WallSeg) -> SCNNode? {
            let dx = Float(w.x2 - w.x1), dz = Float(w.y2 - w.y1)
            let len = sqrt(dx * dx + dz * dz)
            guard len > 0.05 else { return nil }
            let (lo, hi): (Float, Float) = w.kind == "window" ? (0.9, 2.1) : w.kind == "door" ? (0, 2.05) : (0, Float(w.h))
            let box = SCNBox(width: CGFloat(len), height: CGFloat(hi - lo), length: w.kind == "wall" ? 0.08 : 0.1, chamferRadius: 0)
            switch w.kind {
            case "window":
                let m = material(UIColor(red: 0.49, green: 0.83, blue: 0.99, alpha: 1)); m.transparency = 0.45
                box.materials = [m]
            case "door":
                let m = material(UIColor(red: 0.65, green: 0.55, blue: 0.98, alpha: 1)); m.transparency = 0.35
                box.materials = [m]
            default:
                let plain = material(UIColor(white: 0.62, alpha: 1), rough: 0.95)
                if let tex = image(w.tex) {
                    // bildet er tatt fra innsiden; (x1, y1) er til venstre sett derfra = boksens forside (+Z)
                    let front = material(.white, rough: 0.9)
                    front.diffuse.contents = tex
                    box.materials = [front, plain, plain, plain, plain, plain]
                } else {
                    box.materials = [plain]
                }
            }
            let n = SCNNode(geometry: box)
            n.position = SCNVector3(Float(w.x1) + dx / 2, lo + (hi - lo) / 2, Float(w.y1) + dz / 2)
            n.eulerAngles.y = -atan2(dz, dx)
            return n
        }

        private func furnitureNode(_ m: Furniture) -> SCNNode {
            let colors: [String: UIColor] = ["sofa": UIColor(red: 0.42, green: 0.45, blue: 0.55, alpha: 1),
                                             "bed": UIColor(red: 0.85, green: 0.82, blue: 0.76, alpha: 1),
                                             "table": UIColor(red: 0.55, green: 0.42, blue: 0.3, alpha: 1),
                                             "chair": UIColor(red: 0.5, green: 0.4, blue: 0.32, alpha: 1),
                                             "television": UIColor(white: 0.08, alpha: 1),
                                             "storage": UIColor(red: 0.7, green: 0.66, blue: 0.6, alpha: 1)]
            let box = SCNBox(width: CGFloat(max(0.05, m.w)), height: CGFloat(max(0.05, m.h)), length: CGFloat(max(0.05, m.d)), chamferRadius: 0.03)
            box.materials = [material(colors[m.type] ?? UIColor(white: 0.6, alpha: 1), rough: 0.8)]
            let n = SCNNode(geometry: box)
            n.position = SCNVector3(Float(m.x), Float(m.h / 2), Float(m.y))
            n.eulerAngles.y = -Float(m.rot)
            return n
        }

        // MARK: lamper
        func placeLamps() {
            for n in lampNodes.values { n.removeFromParentNode() }
            lampNodes = [:]
            for l in floor?.lamps ?? [] {
                let a = hue.lights[l.lid]?.archetype ?? ""
                let n = lampNode(archetype: a)
                n.name = l.lid
                var h = Float(l.z ?? LampStyle.height(a, ceiling: ceiling))
                if LampStyle.beam(a) == .up && a.hasPrefix("up_and_down") { h += 0.04 }   // Ensis: opp-lyset på oversiden
                n.position = SCNVector3(Float(l.x), h, Float(l.y))
                root.addChildNode(n)
                lampNodes[l.lid] = n
            }
            updateLights()
        }

        /// Lampa: et lysende hode (navn "glow") + evt. stang/ledning, og et lys som peker riktig vei.
        private func lampNode(archetype a: String) -> SCNNode {
            let n = SCNNode()
            let glow: SCNGeometry
            switch LampStyle.shape(a) {
            case .ceiling: glow = SCNCylinder(radius: 0.18, height: 0.05)
            case .pendant:
                glow = a.hasPrefix("up_and_down") || a == "pendant_long" ? SCNCapsule(capRadius: 0.05, height: 0.9) : SCNSphere(radius: 0.15)
                let cord = SCNNode(geometry: SCNCylinder(radius: 0.006, height: 0.75))
                cord.position.y = 0.375
                cord.geometry?.materials = [material(UIColor(white: 0.1, alpha: 1))]
                n.addChildNode(cord)
            case .floor:
                glow = SCNCone(topRadius: 0.1, bottomRadius: 0.18, height: 0.25)
                let pole = SCNNode(geometry: SCNCylinder(radius: 0.012, height: 1.5))
                pole.position.y = -0.75
                pole.geometry?.materials = [material(UIColor(white: 0.15, alpha: 1))]
                n.addChildNode(pole)
            case .table: glow = SCNCone(topRadius: 0.07, bottomRadius: 0.13, height: 0.18)
            case .wall: glow = SCNBox(width: 0.12, height: 0.18, length: 0.08, chamferRadius: 0.02)
            case .strip: glow = SCNBox(width: 0.6, height: 0.02, length: 0.02, chamferRadius: 0.01)
            case .bar: glow = SCNBox(width: 0.07, height: 0.28, length: 0.07, chamferRadius: 0.01)
            case .orb: glow = SCNSphere(radius: 0.12)
            case .spot: glow = SCNCone(topRadius: 0.03, bottomRadius: 0.06, height: 0.1)
            case .ground: glow = SCNCylinder(radius: 0.08, height: 0.02)
            }
            let head = SCNNode(geometry: glow)
            head.name = "glow"
            if glow is SCNCapsule { head.eulerAngles.z = .pi / 2 }        // liggende pendel (Ensis)
            n.addChildNode(head)
            let light = SCNLight()
            light.attenuationStartDistance = 0.2
            light.attenuationEndDistance = 4.5
            light.attenuationFalloffExponent = 2
            switch LampStyle.beam(a) {
            case .omni: light.type = .omni
            case .down:
                light.type = .spot; light.spotInnerAngle = 50; light.spotOuterAngle = 120
            case .up:
                light.type = .spot; light.spotInnerAngle = 60; light.spotOuterAngle = 140
            }
            let ln = SCNNode()
            ln.name = "light"
            ln.light = light
            switch LampStyle.beam(a) {
            case .down: ln.eulerAngles.x = -.pi / 2                       // spot peker langs -Z; snu ned
            case .up: ln.eulerAngles.x = .pi / 2
            case .omni: break
            }
            n.addChildNode(ln)
            return n
        }

        func updateLights() {
            for (lid, n) in lampNodes {
                let info = hue.lights[lid]
                let on = info?.on ?? false
                let col = UIColor(info?.color ?? .gray)
                let head = n.childNode(withName: "glow", recursively: false)
                head?.geometry?.materials = [{
                    let m = SCNMaterial()
                    m.diffuse.contents = on ? col : UIColor(white: 0.25, alpha: 1)
                    m.emission.contents = on ? col : UIColor.black
                    return m
                }()]
                let l = n.childNode(withName: "light", recursively: false)?.light
                l?.color = col
                l?.intensity = on ? CGFloat(70 + 330 * (info?.brightness ?? 50) / 100) : 0
                head?.opacity = selected.wrappedValue == lid ? 0.6 : 1
            }
        }

        private func lamp(at p: CGPoint) -> String? {
            guard let v = view else { return nil }
            let hits = v.hitTest(p, options: [.searchMode: SCNHitTestSearchMode.all.rawValue])
            for h in hits {
                var node: SCNNode? = h.node
                while let cur = node { if let name = cur.name, lampNodes[name] != nil { return name }; node = cur.parent }
            }
            return nil
        }

        // MARK: berøring
        @objc func tap(_ g: UITapGestureRecognizer) {
            guard let v = view, let lid = lamp(at: g.location(in: v)) else { selected.wrappedValue = nil; updateLights(); return }
            hue.toggleLight(lid)
            updateLights()
        }

        @objc func hold(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let v = view else { return }
            selected.wrappedValue = lamp(at: g.location(in: v))
            updateLights()
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let v = view, g is UIPanGestureRecognizer else { return true }
            return lamp(at: g.location(in: v)) != nil                // bare når du drar i en lampe
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { false }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            guard let v = view else { return }
            switch g.state {
            case .began:
                guard let lid = lamp(at: g.location(in: v)), let n = lampNodes[lid] else { return }
                dragging = (lid, n.position.y)
                v.allowsCameraControl = false
            case .changed:
                guard let d = dragging, let n = lampNodes[d.lid] else { return }
                let p = g.location(in: v)
                let a = v.unprojectPoint(SCNVector3(Float(p.x), Float(p.y), 0))
                let b = v.unprojectPoint(SCNVector3(Float(p.x), Float(p.y), 1))
                let dy = b.y - a.y
                guard abs(dy) > 0.0001 else { return }
                let t = (d.height - a.y) / dy                       // der strålen treffer høyden lampa henger i
                guard t > 0 else { return }
                let nx = a.x + (b.x - a.x) * t, nz = a.z + (b.z - a.z) * t
                for sid in home.siblings(of: d.lid, hue: hue) {
                    if let s = lampNodes[sid] { s.position = SCNVector3(nx, s.position.y, nz) }
                }
                n.position = SCNVector3(nx, d.height, nz)
            default:
                if let d = dragging, let n = lampNodes[d.lid] {
                    home.moveLamp(d.lid, x: Double(n.position.x), y: Double(n.position.z), hue: hue)
                }
                dragging = nil
                v.allowsCameraControl = true
            }
        }
    }
}

/// Vegger fra scanningen, ellers fra kantene på rommene (samme regel som PC-appen).
struct WallSeg { let x1, y1, x2, y2: Double; let kind: String; let h: Double; let tex: String? }

func wallSegments(_ f: Floor) -> [WallSeg] {
    let hmax = f.rooms.compactMap(\.height).max() ?? 2.5
    if let walls = f.walls, !walls.isEmpty {
        return walls.filter { $0.kind != "opening" }.map { WallSeg(x1: $0.x1, y1: $0.y1, x2: $0.x2, y2: $0.y2, kind: $0.kind, h: hmax, tex: $0.tex) }
    }
    var out: [WallSeg] = []
    var seen = Set<String>()
    for r in f.rooms where r.outdoor != true {
        let pts: [[Double]] = r.poly ?? [[r.x, r.y], [r.x + r.w, r.y], [r.x + r.w, r.y + r.h], [r.x, r.y + r.h]]
        for i in pts.indices {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            let k1 = String(format: "%.2f,%.2f", a[0], a[1]), k2 = String(format: "%.2f,%.2f", b[0], b[1])
            let key = k1 < k2 ? k1 + "|" + k2 : k2 + "|" + k1
            if seen.insert(key).inserted { out.append(WallSeg(x1: a[0], y1: a[1], x2: b[0], y2: b[1], kind: "wall", h: r.height ?? 2.5, tex: nil)) }
        }
    }
    return out
}
