import SwiftUI
import SceneKit

/// Min bolig i 3D: vegger (med bilder fra scanningen), gulv, møbler og lampene med ekte lys.
/// Dra i bakgrunnen for å snu, knip for å zoome. Trykk på en lampe for å slå den av og på,
/// dra en lampe for å flytte den, og hold på en lampe for å justere høyden.
/// «Gå inn»: dobbelttrykk på gulvet (eller knappen) for å stå inne i boligen i øyehøyde. Dra for å se deg rundt,
/// bruk styrespaken for å gå.
struct Plan3DView: UIViewRepresentable {
    @EnvironmentObject var hue: HueStore
    @EnvironmentObject var home: HomeStore
    let floor: Floor
    @Binding var selected: String?
    @Binding var walking: Bool
    let input: WalkInput
    /// Forhåndsvisning av en scene: slik lampene ville sett ut (farge, lysstyrke, på) – lyset endres ikke.
    var preview: [String: (Color, Double, Bool)]? = nil
    /// Holdt fingeren på en vegg eller et gulv (for å legge på et bilde).
    var onSurface: ((PlanSurface) -> Void)? = nil

    private var previewKey: String {
        guard let p = preview else { return "" }
        return p.keys.sorted().map { k in let v = p[k]!; return "\(k):\(v.0.description):\(Int(v.1)):\(v.2)" }.joined(separator: ",")
    }

    func makeCoordinator() -> Coordinator { Coordinator(hue: hue, home: home, selected: $selected, walking: $walking, input: input) }

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView()
        v.backgroundColor = UIColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 1)
        v.allowsCameraControl = true
        v.antialiasingMode = .multisampling4X
        v.defaultCameraController.interactionMode = .orbitTurntable
        v.defaultCameraController.inertiaEnabled = true
        let c = context.coordinator
        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tap(_:)))
        let double = UITapGestureRecognizer(target: c, action: #selector(Coordinator.doubleTap(_:)))
        double.numberOfTapsRequired = 2
        tap.require(toFail: double)
        v.addGestureRecognizer(double)
        v.addGestureRecognizer(tap)
        let look = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.look(_:)))
        look.delegate = c
        look.maximumNumberOfTouches = 1
        v.addGestureRecognizer(look)
        c.lookPan = look
        let pan = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.pan(_:)))
        pan.delegate = c
        pan.maximumNumberOfTouches = 1
        v.addGestureRecognizer(pan)
        let hold = UILongPressGestureRecognizer(target: c, action: #selector(Coordinator.hold(_:)))
        hold.minimumPressDuration = 0.45
        v.addGestureRecognizer(hold)
        // kameraets egne dra-bevegelser venter til vi har sjekket om fingeren traff en lampe
        for g in v.gestureRecognizers ?? [] where g !== pan && g !== look && g is UIPanGestureRecognizer { g.require(toFail: pan) }
        look.require(toFail: pan)
        for g in v.gestureRecognizers ?? [] where g is UITapGestureRecognizer && g !== tap && g !== double { g.require(toFail: double) }
        c.view = v
        v.delegate = c
        v.isPlaying = true                          // tegner hver gang kameraet flyttes, så veggene følger med
        c.build(floor)
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        let c = context.coordinator
        c.hue = hue
        c.home = home
        c.onSurface = onSurface
        if c.previewKey != previewKey { c.preview = preview; c.previewKey = previewKey; c.forceLights() }
        if c.floor?.rooms != floor.rooms || c.floor?.walls != floor.walls || c.floor?.furniture != floor.furniture {
            c.build(floor)
        } else if c.floor?.lamps != floor.lamps {
            c.floor = floor
            c.placeLamps()
        }
        c.updateLights()
        if c.isWalking != walking { c.setWalk(walking, at: nil) }
    }

    /// Når 3D-visningen lukkes mens du «går inne»: stopp gange-takten, ellers går den videre i bakgrunnen og bruker batteri.
    static func dismantleUIView(_ v: SCNView, coordinator: Coordinator) {
        coordinator.stopWalking()
        v.isPlaying = false
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate, SCNSceneRendererDelegate {
        /// Veggene og hvilken side som er inne – vegger mellom kameraet og rommet blir nesten borte (dukkehus, som PC og Android).
        private struct WallFade { let node: SCNNode; let nx: Float; let nz: Float; let mx: Float; let mz: Float; let side: Float }
        private var fades: [WallFade] = []
        var hue: HueStore
        var home: HomeStore
        var selected: Binding<String?>
        weak var view: SCNView?
        var floor: Floor?
        private var root = SCNNode()
        private var lampNodes: [String: SCNNode] = [:]
        private var dragging: (lid: String, height: Float)?
        private var ceiling: Double = 2.5
        var preview: [String: (Color, Double, Bool)]?
        var previewKey = ""
        var onSurface: ((PlanSurface) -> Void)?
        private var surfaces: [String: PlanSurface] = [:]
        func forceLights() { lastLook = [:]; updateLights() }

        var walking: Binding<Bool>
        let input: WalkInput
        weak var lookPan: UIPanGestureRecognizer?
        private(set) var isWalking = false
        private var orbitCam: SCNNode?
        private let walkCam: SCNNode = {
            let n = SCNNode()
            n.camera = SCNCamera()
            n.camera?.fieldOfView = 70
            n.camera?.zNear = 0.05
            // tonekart som i et kamera, så lyset nær deg ikke blir helt hvitt
            n.camera?.wantsHDR = true
            n.camera?.wantsExposureAdaptation = false
            n.camera?.exposureOffset = -1.6
            n.camera?.whitePoint = 1.6
            n.camera?.bloomIntensity = 0.25
            n.camera?.bloomThreshold = 0.9
            return n
        }()
        private var yaw: Float = 0, pitch: Float = -0.1
        private var link: CADisplayLink?
        private var lastTime: CFTimeInterval = 0

        init(hue: HueStore, home: HomeStore, selected: Binding<String?>, walking: Binding<Bool>, input: WalkInput) {
            self.hue = hue; self.home = home; self.selected = selected; self.walking = walking; self.input = input
        }

        // MARK: gå inn i boligen
        /// Slår «gå inn» av eller på. Står du ingen sted ennå, starter du midt i det største rommet.
        func setWalk(_ on: Bool, at point: SCNVector3?) {
            guard let v = view else { return }
            isWalking = on
            if on {
                var p = point
                if p == nil, let f = floor {
                    let r = f.rooms.filter { $0.outdoor != true }.max { $0.w * $0.h < $1.w * $1.h } ?? f.rooms.first
                    if let r { p = SCNVector3(Float(r.x + r.w / 2), 0, Float(r.y + r.h * 0.75)) }
                }
                let at = p ?? SCNVector3(0, 0, 0)
                walkCam.position = SCNVector3(at.x, 1.6, at.z)
                pitch = -0.12
                applyLook()
                if walkCam.parent == nil { root.addChildNode(walkCam) }
                v.allowsCameraControl = false
                SCNTransaction.begin()
                SCNTransaction.animationDuration = 0.6
                v.pointOfView = walkCam
                SCNTransaction.commit()
                lastTime = 0
                let l = CADisplayLink(target: self, selector: #selector(step(_:)))
                l.add(to: .main, forMode: .common)
                link = l
            } else {
                link?.invalidate(); link = nil
                input.x = 0; input.y = 0
                if let oc = orbitCam { v.pointOfView = oc }
                v.allowsCameraControl = true
            }
        }

        func stopWalking() {
            link?.invalidate(); link = nil
            input.x = 0; input.y = 0
        }

        private func applyLook() {
            walkCam.eulerAngles = SCNVector3(pitch, yaw, 0)
        }

        /// Går i den retningen du ser, med farten fra styrespaken.
        @objc private func step(_ l: CADisplayLink) {
            let t = l.timestamp
            defer { lastTime = t }
            guard lastTime > 0 else { return }
            let dt = Float(min(0.05, t - lastTime))
            let x = input.x, y = input.y
            guard abs(x) > 0.02 || abs(y) > 0.02 else { return }
            let speed: Float = 1.5
            let fwd = SIMD2<Float>(-sin(yaw), -cos(yaw)), right = SIMD2<Float>(cos(yaw), -sin(yaw))
            let move = (fwd * -y + right * x) * speed * dt
            var p = walkCam.position
            p.x += move.x; p.z += move.y
            if let f = floor {                                       // hold deg innenfor boligen
                let b = f.bounds.insetBy(dx: -0.5, dy: -0.5)
                p.x = min(Float(b.maxX), max(Float(b.minX), p.x))
                p.z = min(Float(b.maxY), max(Float(b.minY), p.z))
            }
            walkCam.position = p
        }

        @objc func look(_ g: UIPanGestureRecognizer) {
            guard isWalking, let v = view else { return }
            let d = g.translation(in: v)
            g.setTranslation(.zero, in: v)
            yaw -= Float(d.x) * 0.006
            pitch = max(-1.3, min(1.3, pitch - Float(d.y) * 0.006))
            applyLook()
        }

        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            guard let v = view else { return }
            if isWalking {                                           // dobbelttrykk igjen: ut til oversikten
                walking.wrappedValue = false
                setWalk(false, at: nil)
                return
            }
            let hits = v.hitTest(g.location(in: v), options: [.searchMode: SCNHitTestSearchMode.closest.rawValue])
            guard let h = hits.first else { return }
            let w = h.worldCoordinates
            if let oc = v.pointOfView {                              // se innover fra der kameraet stod
                let dx = w.x - oc.worldPosition.x, dz = w.z - oc.worldPosition.z
                yaw = atan2(-dx, -dz)
            }
            setWalk(true, at: SCNVector3(w.x, 0, w.z))
            walking.wrappedValue = true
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
            surfaces = [:]
            // Rom med grundig scanning vises som ekte 3D-nett med farger (kan slås av: «Ekte rom»)
            let real = UserDefaults.standard.object(forKey: "GlowRealRooms") as? Bool ?? true
            var meshRects: [CGRect] = []
            var meshIds = Set<String>()
            if real {
                for r in f.rooms {
                    // Apples fotogrammetri (ekte bildeteksturer) går foran det fargelagte nettet
                    if let pf = r.photo3d, let ref = r.meshRef, ref.count >= 2,
                       let sc = try? SCNScene(url: HomeStore.scans.appendingPathComponent(pf)) {
                        let holder = SCNNode()
                        for c in sc.rootNode.childNodes { holder.addChildNode(c) }
                        if let x = r.photoXform, x.count == 16 {
                            holder.simdTransform = simd_float4x4(SIMD4(x[0], x[1], x[2], x[3]), SIMD4(x[4], x[5], x[6], x[7]),
                                                                  SIMD4(x[8], x[9], x[10], x[11]), SIMD4(x[12], x[13], x[14], x[15]))
                        } else {
                            // ikke justert: midt i rommet med gulvet på 0
                            let (lo, hi) = holder.boundingBox
                            holder.position = SCNVector3(Float(ref[0] + r.w / 2) - (lo.x + hi.x) / 2, -lo.y, Float(ref[1] + r.h / 2) - (lo.z + hi.z) / 2)
                        }
                        let n = SCNNode()
                        n.addChildNode(holder)
                        n.position = SCNVector3(Float(r.x - ref[0]), 0, Float(r.y - ref[1]))
                        n.name = "surface:floor:\(r.id)"
                        surfaces[n.name!] = .floor(r.id)
                        root.addChildNode(n)
                        meshRects.append(r.rect.insetBy(dx: -0.3, dy: -0.3))
                        meshIds.insert(r.id)
                        continue
                    }
                    guard let file = r.mesh, let ref = r.meshRef, ref.count >= 2,
                          let g = DeepScanner.geometry(HomeStore.scans.appendingPathComponent(file)) else { continue }
                    let n = SCNNode(geometry: g)
                    n.position = SCNVector3(Float(r.x - ref[0]), 0, Float(r.y - ref[1]))
                    n.name = "surface:floor:\(r.id)"
                    surfaces[n.name!] = .floor(r.id)
                    root.addChildNode(n)
                    meshRects.append(r.rect.insetBy(dx: -0.3, dy: -0.3))
                    meshIds.insert(r.id)
                }
            }
            func inMesh(_ x: Double, _ y: Double) -> Bool { meshRects.contains { $0.contains(CGPoint(x: x, y: y)) } }
            for r in f.rooms where !meshIds.contains(r.id) {
                let fn = floorNode(r)
                fn.name = "surface:floor:\(r.id)"
                surfaces[fn.name!] = .floor(r.id)
                root.addChildNode(fn)
                if r.outdoor != true { root.addChildNode(ceilingNode(r)) }
            }
            fades = []
            for w in wallSegments(f) where !inMesh((w.x1 + w.x2) / 2, (w.y1 + w.y2) / 2) {
                guard let n = wallNode(w) else { continue }
                let ln = Float(hypot(w.x2 - w.x1, w.y2 - w.y1))
                if ln > 0.05 {
                    let mx = Float(w.x1 + w.x2) / 2, mz = Float(w.y1 + w.y2) / 2
                    let nx = -Float(w.y2 - w.y1) / ln, nz = Float(w.x2 - w.x1) / ln
                    let side: Float = ((cx - mx) * nx + (cz - mz) * nz) > 0 ? 1 : -1
                    fades.append(WallFade(node: n, nx: nx, nz: nz, mx: mx, mz: mz, side: side))
                }
                if w.kind == "wall" {
                    n.name = "surface:wall:\(w.x1),\(w.y1),\(w.x2),\(w.y2)"
                    surfaces[n.name!] = .wall(w.x1, w.y1, w.x2, w.y2)
                }
                root.addChildNode(n)
            }
            for m in f.furniture ?? [] where !inMesh(m.x, m.y) { root.addChildNode(furnitureNode(m)) }   // ekte møbler i nettet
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
            cam.camera?.wantsHDR = true                              // lyset gløder litt, som på ekte
            cam.camera?.wantsExposureAdaptation = false
            cam.camera?.bloomIntensity = 0.35
            cam.camera?.bloomThreshold = 0.85
            cam.position = SCNVector3(cx + span * 0.3, span * 1.45, cz + span * 1.05)
            cam.look(at: SCNVector3(cx, 0, cz))
            root.addChildNode(cam)
            view?.scene = scene
            orbitCam = cam
            if isWalking {
                root.addChildNode(walkCam)
                view?.pointOfView = walkCam
            } else {
                view?.pointOfView = cam
            }
            updateLights()
        }

        func renderer(_ r: SCNSceneRenderer, updateAtTime time: TimeInterval) {
            guard let pov = r.pointOfView else { return }
            let e = pov.presentation.worldPosition
            let walk = isWalking
            for w in fades {
                let tx = e.x - w.mx, tz = e.z - w.mz
                let l = max(0.01, (tx * tx + tz * tz).squareRoot())
                let facing = (w.nx * tx + w.nz * tz) / l
                let target: CGFloat = !walk && abs(facing) > 0.3 && facing * w.side < 0 ? 0.08 : 1
                if abs(w.node.opacity - target) > 0.01 { w.node.opacity = target }
            }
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

        /// Tak som bare synes nedenfra: usynlig i oversikten, men lyser opp når du står inne (Ensis o.l. lyser mot taket).
        private func ceilingNode(_ r: PlanRoom) -> SCNNode {
            let path = UIBezierPath()
            let pts: [[Double]] = r.poly ?? [[r.x, r.y], [r.x + r.w, r.y], [r.x + r.w, r.y + r.h], [r.x, r.y + r.h]]
            path.move(to: CGPoint(x: pts[0][0], y: pts[0][1]))
            for p in pts.dropFirst() { path.addLine(to: CGPoint(x: p[0], y: p[1])) }
            path.close()
            let shape = SCNShape(path: path, extrusionDepth: 0)
            let m = material(UIColor(white: 0.78, alpha: 1), rough: 1)
            m.isDoubleSided = false
            m.cullMode = .back
            shape.materials = [m]
            let n = SCNNode(geometry: shape)
            n.eulerAngles.x = .pi / 2                       // samme vending som gulvet: forsiden peker ned
            n.position.y = Float(r.height ?? 2.5)
            n.name = "ceiling"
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

        /// Møbler som ligner på ekte (sofa med sete, rygg og armlener, seng med madrass og puter, bord med ben …),
        /// i målene RoomPlan fant. Ukjente ting blir en enkel boks.
        private func furnitureNode(_ m: Furniture) -> SCNNode {
            let W = Float(max(0.05, m.w)), D = Float(max(0.05, m.d)), H = Float(max(0.05, m.h))
            let n = SCNNode()
            n.position = SCNVector3(Float(m.x), 0, Float(m.y))
            n.eulerAngles.y = -Float(m.rot)
            func part(_ w: Float, _ h: Float, _ d: Float, _ x: Float, _ y: Float, _ z: Float, _ c: UIColor, rough: CGFloat = 0.8, r: CGFloat = 0.02) {
                let g = SCNBox(width: CGFloat(max(0.01, w)), height: CGFloat(max(0.01, h)), length: CGFloat(max(0.01, d)), chamferRadius: min(r, CGFloat(min(w, h, d)) / 2))
                g.materials = [material(c, rough: rough)]
                let p = SCNNode(geometry: g)
                p.position = SCNVector3(x, y, z)
                p.castsShadow = true
                n.addChildNode(p)
            }
            func legs(_ w: Float, _ d: Float, _ h: Float, _ c: UIColor, t: Float = 0.04) {
                for sx: Float in [-1, 1] { for sz: Float in [-1, 1] { part(t, h, t, sx * (w / 2 - t), h / 2, sz * (d / 2 - t), c) } }
            }
            let wood = UIColor(red: 0.55, green: 0.42, blue: 0.3, alpha: 1)
            let fabric = UIColor(red: 0.42, green: 0.45, blue: 0.55, alpha: 1)
            let white = UIColor(white: 0.9, alpha: 1)
            let steel = UIColor(white: 0.75, alpha: 1)
            switch m.type {
            case "sofa":
                let seatH = min(0.45, H * 0.55)
                part(W, seatH * 0.6, D, 0, seatH * 0.3, 0, fabric, rough: 0.95, r: 0.04)                     // underdel
                part(W - 0.3, seatH * 0.4, D * 0.75, 0, seatH * 0.8, D * 0.1, fabric.withAlphaComponent(1), rough: 0.95, r: 0.06)   // sete
                part(W, H - seatH * 0.6, 0.2, 0, seatH * 0.6 + (H - seatH * 0.6) / 2, -D / 2 + 0.1, fabric, rough: 0.95, r: 0.06)   // rygg
                for sx: Float in [-1, 1] { part(0.16, seatH + 0.15, D, sx * (W / 2 - 0.08), (seatH + 0.15) / 2, 0, fabric, rough: 0.95, r: 0.06) }
            case "bed":
                part(W, 0.3, D, 0, 0.15, 0, wood)                                                                   // ramme
                part(W - 0.06, 0.22, D - 0.06, 0, 0.41, 0, white, rough: 0.95, r: 0.06)                             // madrass
                part(W - 0.04, 0.05, D * 0.6, 0, 0.53, D * 0.18, UIColor(red: 0.78, green: 0.8, blue: 0.86, alpha: 1), rough: 0.95, r: 0.03)  // dyne
                let pillows = W > 1.2 ? 2 : 1
                for i in 0..<pillows {
                    let px = pillows == 1 ? 0 : (Float(i) - 0.5) * W / 2
                    part(min(0.6, W / Float(pillows) - 0.1), 0.12, 0.35, px, 0.58, -D / 2 + 0.3, white, rough: 0.95, r: 0.05)
                }
                part(W, max(0.5, H - 0.3), 0.06, 0, max(0.5, H - 0.3) / 2 + 0.3, -D / 2 + 0.03, wood)                 // hodegavl
            case "table":
                part(W, 0.04, D, 0, H - 0.02, 0, wood, rough: 0.6)
                legs(W, D, H - 0.04, wood)
            case "chair":
                let seat = min(0.46, H * 0.55)
                part(W, 0.05, D, 0, seat, 0, wood, rough: 0.6)
                legs(W, D, seat, wood, t: 0.035)
                part(W, H - seat, 0.04, 0, seat + (H - seat) / 2, -D / 2 + 0.02, wood, rough: 0.6)
            case "television":
                part(W, H, max(0.03, min(0.06, D)), 0, H / 2 + 0.0, 0, UIColor(white: 0.05, alpha: 1), rough: 0.25)
                part(W - 0.04, H - 0.04, 0.005, 0, H / 2, min(0.03, D / 2) + 0.003, UIColor(red: 0.05, green: 0.07, blue: 0.12, alpha: 1), rough: 0.1)
            case "storage":
                part(W, H, D, 0, H / 2, 0, UIColor(red: 0.7, green: 0.66, blue: 0.6, alpha: 1))
                let doors = max(1, Int((W / 0.5).rounded()))
                for i in 1..<doors { part(0.006, H - 0.04, 0.006, -W / 2 + W * Float(i) / Float(doors), H / 2, D / 2 + 0.003, UIColor(white: 0.35, alpha: 1)) }
            case "refrigerator":
                part(W, H, D, 0, H / 2, 0, steel, rough: 0.3)
                part(0.03, 0.35, 0.03, W / 2 - 0.08, H * 0.6, D / 2 + 0.02, UIColor(white: 0.4, alpha: 1))
            case "stove", "oven", "dishwasher", "washerDryer":
                part(W, H, D, 0, H / 2, 0, m.type == "washerDryer" ? white : steel, rough: 0.35)
                if m.type == "stove" { for i in 0..<4 { part(0.18, 0.01, 0.18, (Float(i % 2) - 0.5) * W / 2, H + 0.005, (Float(i / 2) - 0.5) * D / 2, UIColor(white: 0.1, alpha: 1)) } }
                if m.type == "washerDryer" {
                    let door = SCNCylinder(radius: CGFloat(min(W, H) * 0.3), height: 0.02)
                    door.materials = [material(UIColor(white: 0.2, alpha: 1), rough: 0.2)]
                    let dn = SCNNode(geometry: door); dn.eulerAngles.x = .pi / 2; dn.position = SCNVector3(0, H * 0.45, D / 2 + 0.01); n.addChildNode(dn)
                }
            case "sink":
                part(W, H, D, 0, H / 2, 0, white)
                part(W * 0.7, 0.02, D * 0.6, 0, H + 0.001, 0, steel, rough: 0.25)
            case "toilet":
                part(W * 0.8, 0.4, D * 0.6, 0, 0.2, D * 0.15, white, rough: 0.2, r: 0.08)
                part(W, max(0.3, H - 0.4), 0.18, 0, 0.4 + max(0.3, H - 0.4) / 2, -D / 2 + 0.09, white, rough: 0.2, r: 0.04)
            case "bathtub":
                part(W, H, D, 0, H / 2, 0, white, rough: 0.2, r: 0.08)
                part(W - 0.12, 0.01, D - 0.12, 0, H + 0.001, 0, UIColor(red: 0.75, green: 0.85, blue: 0.95, alpha: 1), rough: 0.1)
            case "fireplace":
                part(W, H, D, 0, H / 2, 0, UIColor(white: 0.3, alpha: 1), rough: 0.9)
                part(W * 0.6, H * 0.45, 0.02, 0, H * 0.3, D / 2 + 0.005, UIColor(red: 0.08, green: 0.04, blue: 0.02, alpha: 1))
            case "stairs":
                let steps = max(3, Int((H / 0.18).rounded()))
                for i in 0..<steps {
                    let sh = H * Float(i + 1) / Float(steps)
                    part(W, sh, D / Float(steps), 0, sh / 2, -D / 2 + D * (Float(i) + 0.5) / Float(steps), wood)
                }
            default:
                part(W, H, D, 0, H / 2, 0, UIColor(white: 0.6, alpha: 1))
            }
            return n
        }

        // MARK: lamper
        func placeLamps() {
            for n in lampNodes.values { n.removeFromParentNode() }
            lampNodes = [:]
            for l in floor?.lamps ?? [] {
                let info = hue.planLight(l.lid)
                let a = LampStyle.resolve(info?.archetype ?? "", name: info?.name ?? "")
                let n = lampNode(archetype: a)
                n.name = l.lid
                var h = Float(l.z ?? LampStyle.height(a, ceiling: ceiling))
                if LampStyle.beam(a) == .up && a.hasPrefix("up_and_down") { h += 0.055 }  // Ensis: opp-lyset på oversiden
                n.position = SCNVector3(Float(l.x), h, Float(l.y))
                root.addChildNode(n)
                lampNodes[l.lid] = n
            }
            // skygger er tunge å regne ut: bare når det er få lamper, så visningen holder seg rask
            if lampNodes.count > 10 { for n in lampNodes.values { n.childNode(withName: "light", recursively: false)?.light?.castsShadow = false } }
            addLabels()
            lastLook = [:]
            updateLights()
        }

        /// Navnet over hver lampe (én lapp per armatur), alltid vendt mot kameraet.
        private func addLabels() {
            var seen = Set<String>()
            for l in floor?.lamps ?? [] {
                guard let n = lampNodes[l.lid], let info = hue.planLight(l.lid) else { continue }
                let key = info.device.isEmpty ? l.lid : info.device
                guard seen.insert(key).inserted else { continue }
                let names = info.device.isEmpty ? [info.name] :
                    (floor?.lamps ?? []).compactMap { x in hue.planLight(x.lid).flatMap { $0.device == info.device ? $0.name : nil } }
                let text = Array(Set(names)).sorted().joined(separator: " + ")
                guard !text.isEmpty, let img = Self.labelImage(text) else { continue }
                let w = CGFloat(img.size.width / img.size.height) * 0.11
                let plane = SCNPlane(width: w, height: 0.11)
                let m = SCNMaterial()
                m.diffuse.contents = img
                m.lightingModel = .constant
                m.isDoubleSided = true
                m.readsFromDepthBuffer = false            // lappen synes også gjennom vegger og tak
                plane.materials = [m]
                let ln = SCNNode(geometry: plane)
                ln.name = "label"
                ln.position = SCNVector3(0, 0.32, 0)
                ln.renderingOrder = 100
                let bb = SCNBillboardConstraint()
                bb.freeAxes = .all
                ln.constraints = [bb]
                n.addChildNode(ln)
            }
        }

        static func labelImage(_ text: String) -> UIImage? {
            let font = UIFont.systemFont(ofSize: 34, weight: .semibold)
            let size = (text as NSString).size(withAttributes: [.font: font])
            let pad: CGFloat = 18
            let r = UIGraphicsImageRenderer(size: CGSize(width: size.width + pad * 2, height: size.height + 14))
            return r.image { ctx in
                let rect = CGRect(origin: .zero, size: r.format.bounds.size)
                UIColor(white: 0, alpha: 0.62).setFill()
                UIBezierPath(roundedRect: rect, cornerRadius: rect.height / 2).fill()
                (text as NSString).draw(at: CGPoint(x: pad, y: 7), withAttributes: [.font: font, .foregroundColor: UIColor.white])
            }
        }

        /// Lampa: et lysende hode (navn "glow") + evt. stang/ledning, og et lys som peker riktig vei.
        private func lampNode(archetype a: String) -> SCNNode {
            let n = SCNNode()
            let glow: SCNGeometry
            switch LampStyle.shape(a) {
            case .ceiling: glow = SCNCylinder(radius: 0.18, height: 0.05)
            case .pendant:
                // Ensis: opp-lyset er en lysende stripe på oversiden, ned-lyset er selve armaturen under –
                // så rosa opp og rødt ned syns hver for seg, som på ekte
                glow = a == "up_and_down_up" ? SCNBox(width: 0.92, height: 0.025, length: 0.06, chamferRadius: 0.012)
                    : a.hasPrefix("up_and_down") || a == "pendant_long" ? SCNCapsule(capRadius: 0.05, height: 0.9) : SCNSphere(radius: 0.15)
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
            light.castsShadow = LampStyle.beam(a) != .omni           // myke skygger fra møbler, som på ekte
            light.shadowMode = .deferred
            light.shadowRadius = 6
            light.shadowSampleCount = 8
            light.shadowColor = UIColor(white: 0, alpha: 0.55)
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

        private var lastLook: [String: String] = [:]

        /// Oppdaterer bare lamper som faktisk har endret seg (ellers ble 3D-visningen treg når lyset endret seg ofte).
        func updateLights() {
            for (lid, n) in lampNodes {
                let info = hue.planLight(lid)
                let pv = preview?[lid]
                let on = pv?.2 ?? (preview != nil ? false : (info?.on ?? false))
                let bri = pv?.1 ?? info?.brightness ?? 50
                let col = UIColor(pv?.0 ?? info?.color ?? .gray)
                // gradient-lamper (Play-lysstripe, Festavia …) viser alle fargene sine, slik de gjør på ekte
                let grad = pv == nil ? (info?.gradient ?? []) : []
                let look = "\(on)|\(col.description)|\(Int(bri))|\(selected.wrappedValue == lid)|\(grad.map(\.description).joined())"
                if lastLook[lid] == look { continue }
                lastLook[lid] = look
                let head = n.childNode(withName: "glow", recursively: false)
                let surface: Any = on ? (grad.count > 1 ? (Self.gradientImage(grad.map { UIColor($0) }) as Any) : col) : UIColor(white: 0.25, alpha: 1)
                if let m = head?.geometry?.firstMaterial, m.name == "glowmat" {
                    m.diffuse.contents = surface
                    m.emission.contents = on ? surface : UIColor.black
                } else {
                    let m = SCNMaterial()
                    m.name = "glowmat"
                    m.diffuse.contents = surface
                    m.emission.contents = on ? surface : UIColor.black
                    head?.geometry?.materials = [m]
                }
                let l = n.childNode(withName: "light", recursively: false)?.light
                l?.color = grad.count > 1 && on ? UIColor(Color.blend(grad)) : col
                l?.intensity = on ? CGFloat(70 + 330 * bri / 100) : 0
                head?.opacity = selected.wrappedValue == lid ? 0.6 : 1
            }
        }

        static func gradientImage(_ cols: [UIColor]) -> UIImage {
            let r = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 8))
            return r.image { ctx in
                let cg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cols.map(\.cgColor) as CFArray, locations: nil)!
                ctx.cgContext.drawLinearGradient(cg, start: .zero, end: CGPoint(x: 128, y: 0), options: [])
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
            hue.togglePlanLight(lid)
            updateLights()
        }

        @objc func hold(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let v = view else { return }
            let lid = lamp(at: g.location(in: v))
            if lid == nil, let s = surface(at: g.location(in: v)) {
                Haptics.tap()
                onSurface?(s)
                return
            }
            selected.wrappedValue = lid
            updateLights()
        }

        private func surface(at p: CGPoint) -> PlanSurface? {
            guard let v = view else { return nil }
            for h in v.hitTest(p, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue]) {
                var node: SCNNode? = h.node
                while let cur = node { if let n = cur.name, let s = surfaces[n] { return s }; node = cur.parent }
            }
            return nil
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let v = view, g is UIPanGestureRecognizer else { return true }
            if g === lookPan { return isWalking }                     // se deg rundt når du står inne
            if isWalking { return false }                            // ikke flytt lamper mens du går – det låste blikket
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
/// En flate i 3D du kan legge et bilde på.
enum PlanSurface: Equatable {
    case wall(Double, Double, Double, Double)
    case floor(String)
}

struct WallSeg { let x1, y1, x2, y2: Double; let kind: String; let h: Double; let tex: String? }

func wallSegments(_ f: Floor) -> [WallSeg] {
    let hmax = f.rooms.compactMap(\.height).max() ?? 2.5
    if let walls = f.walls, !walls.isEmpty {
        return walls.filter { $0.kind != "opening" }.map { WallSeg(x1: $0.x1, y1: $0.y1, x2: $0.x2, y2: $0.y2, kind: $0.kind, h: hmax, tex: $0.tex) }
    }
    // Kanter på samme linje deles ved alle hjørner, og hver bit tegnes én gang – også når to rom bare deler en del
    // av en vegg (ellers flimrer den i 3D). Samme regel som på PC-en.
    struct Seg { let t1: Double; let t2: Double; let h: Double }
    var lines: [String: (ux: Double, uy: Double, off: Double, segs: [Seg])] = [:]
    for r in f.rooms where r.outdoor != true {
        let pts: [[Double]] = r.poly ?? [[r.x, r.y], [r.x + r.w, r.y], [r.x + r.w, r.y + r.h], [r.x, r.y + r.h]]
        for i in pts.indices {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            let dx = b[0] - a[0], dy = b[1] - a[1], ln = hypot(dx, dy)
            if ln < 1e-6 { continue }
            var ux = dx / ln, uy = dy / ln
            if ux < -1e-9 || (abs(ux) <= 1e-9 && uy < 0) { ux = -ux; uy = -uy }
            let off = -uy * a[0] + ux * a[1]
            let key = String(format: "%.3f,%.3f,%.2f", ux, uy, off)
            let ta = a[0] * ux + a[1] * uy, tb = b[0] * ux + b[1] * uy
            var e = lines[key] ?? (ux, uy, off, [])
            e.segs.append(Seg(t1: min(ta, tb), t2: max(ta, tb), h: r.height ?? 2.5))
            lines[key] = e
        }
    }
    var out: [WallSeg] = []
    for (_, e) in lines.sorted(by: { $0.key < $1.key }) {
        let cuts = Array(Set(e.segs.flatMap { [($0.t1 * 1000).rounded() / 1000, ($0.t2 * 1000).rounded() / 1000] })).sorted()
        for (t1, t2) in zip(cuts, cuts.dropFirst()) where t2 - t1 >= 0.01 {
            let mid = (t1 + t2) / 2
            let hs = e.segs.filter { $0.t1 - 1e-3 <= mid && mid <= $0.t2 + 1e-3 }.map(\.h)
            guard let h = hs.max() else { continue }
            out.append(WallSeg(x1: t1 * e.ux - e.off * e.uy, y1: t1 * e.uy + e.off * e.ux,
                               x2: t2 * e.ux - e.off * e.uy, y2: t2 * e.uy + e.off * e.ux, kind: "wall", h: h, tex: nil))
        }
    }
    return out
}

/// Styrespaken sender retning hit (-1…1); 3D-visningen leser den hvert bilde.
final class WalkInput {
    var x: Float = 0
    var y: Float = 0
}

/// Styrespak for å gå i 3D.
struct WalkStick: View {
    let input: WalkInput
    @GestureState private var drag: CGSize = .zero
    private let radius: CGFloat = 48

    private var knob: CGSize {
        let len = hypot(drag.width, drag.height)
        return len > radius ? CGSize(width: drag.width * radius / len, height: drag.height * radius / len) : drag
    }

    var body: some View {
        ZStack {
            Circle().fill(.ultraThinMaterial).frame(width: radius * 2, height: radius * 2)
                .overlay(Circle().strokeBorder(.white.opacity(0.15)))
            Image(systemName: "figure.walk").font(.caption).foregroundStyle(.secondary).offset(y: -radius + 14)
            Circle().fill(.white.opacity(0.85)).frame(width: 40, height: 40).shadow(radius: 4).offset(knob)
        }
        .animation(.spring(response: 0.25), value: drag == .zero)
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($drag) { g, state, _ in state = g.translation }
        )
        .onChange(of: drag) { old, _ in
            if old == .zero && drag != .zero { Haptics.tap() }
            let k = knob
            input.x = Float(k.width / radius)
            input.y = Float(k.height / radius)
        }
        .onDisappear { input.x = 0; input.y = 0 }
    }
}
