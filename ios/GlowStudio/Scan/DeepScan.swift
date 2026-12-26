import ARKit
import CoreImage
import SceneKit
import SwiftUI
import simd

/// Grundig scanning: etter den enkle RoomPlan-scanningen går du rundt i rommet en gang til, sakte.
/// LiDAR lager da et ekte 3D-nett av alt i rommet (møbler, gardiner, planter …), og bildene fra kameraet
/// gir hver bit sin ekte farge. Bruker samme ARSession som RoomPlan, så nettet havner på samme sted som veggene.
final class DeepScanner: ObservableObject {
    struct Shot {
        let rgba: [UInt8]; let w: Int; let h: Int          // fargebilde, liggende slik sensoren ser det
        let depth: [Float]; let dw: Int; let dh: Int       // LiDAR-dybde i meter (for å se om noe står foran)
        let view: simd_float4x4                            // rom -> kamera
        let pos: SIMD3<Float>
        let fx, fy, cx, cy: Float
    }

    @Published private(set) var shotCount = 0
    @Published private(set) var faceCount = 0
    @Published private(set) var working = false
    @Published private(set) var lampsFound = 0
    private var shots: [Shot] = []

    // MARK: foto-modus (KI-3D på PC-en): bilder + kameraplassering i Nerfstudio-format
    private var dsDir: URL?
    private var dsFrames: [[String: Any]] = []
    private var dsIntr: (fx: Float, fy: Float, cx: Float, cy: Float, w: Int, h: Int)?
    private var dsLast: simd_float4x4?
    private let dsMax = 90

    // MARK: lampene blinker etter tur mens du scanner, så appen finner hvor hver lampe er
    private var blinkLights: [HueLight] = []
    private weak var blinkHue: HueStore?
    private var blinkTask: Task<Void, Never>?
    @Published private(set) var blinkIndex: Int?        // lampen som lyser sterkt akkurat nå (nil = alle på grunnlys)
    private var votes: [String: [SIMD3<Int32>: Float]] = [:]
    private var base: [SIMD3<Int32>: Float] = [:]
    private var highFrames: [String: Int] = [:]
    private var baseFrames = 0
    private weak var session: ARSession?
    private var timer: Timer?
    private let ci = CIContext(options: [.useSoftwareRenderer: false])
    private let maxShots = 90
    private var lastT: simd_float4x4?

    static var supported: Bool { ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) }

    func start(_ s: ARSession) {
        session = s
        let c = ARWorldTrackingConfiguration()
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) { c.sceneReconstruction = .mesh }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) { c.frameSemantics.insert(.smoothedSceneDepth) }
        else if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) { c.frameSemantics.insert(.sceneDepth) }
        s.run(c)            // uten nullstilling: samme koordinater som RoomPlan-scanningen og lampene
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("splat-\(Int(Date().timeIntervalSince1970))")
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("images"), withIntermediateDirectories: true)
        dsDir = dir; dsFrames = []; dsLast = nil
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
    }

    func stop() { timer?.invalidate(); timer = nil }

    private func tick() {
        guard let f = session?.currentFrame else { return }
        faceCount = f.anchors.reduce(0) { $0 + (($1 as? ARMeshAnchor)?.geometry.faces.count ?? 0) }
        guard case .normal = f.camera.trackingState else { return }
        let t = f.camera.transform
        if let l = lastT {
            let moved = simd_distance(l.columns.3, t.columns.3)
            let a = simd_normalize(SIMD3(l.columns.2.x, l.columns.2.y, l.columns.2.z))
            let b = simd_normalize(SIMD3(t.columns.2.x, t.columns.2.y, t.columns.2.z))
            if moved < 0.2 && simd_dot(a, b) > 0.96 { return }      // samme sted og retning – trenger ikke nytt bilde
        }
        observeLamps(f)
        saveTrainingFrame(f)
        guard blinkIndex == nil, let shot = makeShot(f) else { return }     // fargene tas bare når lampene står stille
        lastT = t
        shots.append(shot)
        if shots.count > maxShots { shots.remove(at: Int.random(in: 0..<(shots.count - 1))) }   // behold spredningen
        shotCount = shots.count
    }

    /// Lagrer et skarpt bilde med kameraets plassering til KI-treningen (foto-modus), med jevne mellomrom.
    private func saveTrainingFrame(_ f: ARFrame) {
        guard let dir = dsDir, dsFrames.count < dsMax, blinkIndex == nil else { return }
        let t = f.camera.transform
        if let l = dsLast {
            let moved = simd_distance(l.columns.3, t.columns.3)
            let a = simd_normalize(SIMD3(l.columns.2.x, l.columns.2.y, l.columns.2.z)), b = simd_normalize(SIMD3(t.columns.2.x, t.columns.2.y, t.columns.2.z))
            if moved < 0.25 && simd_dot(a, b) > 0.95 { return }
        }
        let full = CIImage(cvPixelBuffer: f.capturedImage)
        let scale = CGFloat(1280) / full.extent.width
        let small = full.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = ci.createCGImage(small, from: small.extent),
              let jpg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.82) else { return }
        let name = String(format: "images/frame_%03d.jpg", dsFrames.count)
        guard (try? jpg.write(to: dir.appendingPathComponent(name))) != nil else { return }
        // dybden (LiDAR) til samme bilde: gir Apples fotogrammetri riktig målestokk
        if let dm = (f.smoothedSceneDepth ?? f.sceneDepth)?.depthMap {
            CVPixelBufferLockBaseAddress(dm, .readOnly)
            let w = CVPixelBufferGetWidth(dm), h = CVPixelBufferGetHeight(dm), rb = CVPixelBufferGetBytesPerRow(dm)
            if let base = CVPixelBufferGetBaseAddress(dm) {
                var d = Data()
                var dims = [Int32(w), Int32(h)]
                d.append(Data(bytes: &dims, count: 8))
                for y in 0..<h { d.append(Data(bytes: base.advanced(by: y * rb), count: w * 4)) }
                try? FileManager.default.createDirectory(at: dir.appendingPathComponent("depth"), withIntermediateDirectories: true)
                try? d.write(to: dir.appendingPathComponent(String(format: "depth/frame_%03d.bin", dsFrames.count)))
            }
            CVPixelBufferUnlockBaseAddress(dm, .readOnly)
        }
        let k = f.camera.intrinsics, sc = Float(scale)
        if dsIntr == nil { dsIntr = (k[0][0] * sc, k[1][1] * sc, k[2][0] * sc, k[2][1] * sc, cg.width, cg.height) }
        // ARKit-kameraet: x høyre, y opp, ser langs -z – samme som Nerfstudio/OpenGL
        let m = (0..<4).map { r in (0..<4).map { c in Double(t[c][r]) } }
        dsFrames.append(["file_path": name, "transform_matrix": m])
        dsLast = t
    }

    /// Start blinking: lampene i rommet lyser sterkt én og én (resten svakt), mens du scanner.
    @MainActor
    func startBlinking(_ lights: [HueLight], hue: HueStore) {
        stopBlinking()
        guard !lights.isEmpty, !hue.demo else { return }
        blinkLights = lights; blinkHue = hue
        votes = [:]; base = [:]; highFrames = [:]; baseFrames = 0
        blinkTask = Task { @MainActor [weak self] in
            for l in lights { await hue.flash(l.id, on: true, brightness: 25) }
            var i = 0
            while !Task.isCancelled {
                guard let self else { return }
                let l = lights[i % lights.count]
                self.blinkIndex = i % lights.count
                await hue.flash(l.id, on: true, brightness: 100)
                try? await Task.sleep(nanoseconds: 700_000_000)
                await hue.flash(l.id, on: true, brightness: 25)
                self.blinkIndex = nil
                try? await Task.sleep(nanoseconds: 700_000_000)
                i += 1
            }
        }
    }

    @MainActor
    func stopBlinking() {
        blinkTask?.cancel(); blinkTask = nil; blinkIndex = nil
        guard let hue = blinkHue else { return }
        let ls = blinkLights
        Task { @MainActor in for l in ls { await hue.flash(l.id, on: l.on, brightness: l.brightness) } }   // tilbake slik de var
        blinkHue = nil
    }

    /// Lyse flekker i bildet -> punkter i rommet (med LiDAR-dybden), talt opp for lampen som lyser sterkt nå.
    private func observeLamps(_ f: ARFrame) {
        guard !blinkLights.isEmpty, let d = (f.smoothedSceneDepth ?? f.sceneDepth)?.depthMap else { return }
        let buf = f.capturedImage
        CVPixelBufferLockBaseAddress(buf, .readOnly); CVPixelBufferLockBaseAddress(d, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buf, .readOnly); CVPixelBufferUnlockBaseAddress(d, .readOnly) }
        guard let yb = CVPixelBufferGetBaseAddressOfPlane(buf, 0), let db = CVPixelBufferGetBaseAddress(d) else { return }
        let w = CVPixelBufferGetWidthOfPlane(buf, 0), h = CVPixelBufferGetHeightOfPlane(buf, 0), row = CVPixelBufferGetBytesPerRowOfPlane(buf, 0)
        let dw = CVPixelBufferGetWidth(d), dh = CVPixelBufferGetHeight(d), drow = CVPixelBufferGetBytesPerRow(d)
        let y = yb.assumingMemoryBound(to: UInt8.self)
        let k = f.camera.intrinsics, t = f.camera.transform
        let key = blinkIndex.map { blinkLights[$0].id }
        if let key { highFrames[key, default: 0] += 1 } else { baseFrames += 1 }
        let step = 8
        var py = 0
        while py < h {
            var px = 0
            while px < w {
                if y[py * row + px] > 235 {
                    let dx = min(dw - 1, px * dw / w), dy = min(dh - 1, py * dh / h)
                    let z = db.advanced(by: dy * drow).assumingMemoryBound(to: Float32.self)[dx]
                    if z > 0.2 && z < 8 {
                        // piksel + dybde -> kamera -> rom (kameraet ser langs -z, bildets y går nedover)
                        let cxp = (Float(px) - k[2][0]) / k[0][0] * z, cyp = -(Float(py) - k[2][1]) / k[1][1] * z
                        let wp = t * SIMD4<Float>(cxp, cyp, -z, 1)
                        let v = SIMD3<Int32>(Int32((wp.x / 0.15).rounded()), Int32((wp.y / 0.15).rounded()), Int32((wp.z / 0.15).rounded()))
                        if let key { votes[key, default: [:]][v, default: 0] += 1 } else { base[v, default: 0] += 1 }
                    }
                }
                px += step
            }
            py += step
        }
    }

    /// Hvor hver lampe er: stedet som ble mye lysere akkurat når den lampen lyste sterkt. lid -> punkt (y = høyde over gulvet).
    func lampPositions(floorY: Float) -> [String: SIMD3<Float>] {
        var out: [String: SIMD3<Float>] = [:]
        let nb = Float(max(1, baseFrames))
        for l in blinkLights {
            guard let vs = votes[l.id], let n = highFrames[l.id], n > 0 else { continue }
            var best: (SIMD3<Int32>, Float)?
            for (v, c) in vs {
                let score = c / Float(n) - (base[v] ?? 0) / nb
                if score > (best?.1 ?? 0.3) { best = (v, score) }
            }
            if let (v, _) = best { out[l.id] = SIMD3(Float(v.x) * 0.15, Float(v.y) * 0.15 - floorY, Float(v.z) * 0.15) }
        }
        return out
    }

    private func makeShot(_ f: ARFrame) -> Shot? {
        let full = CIImage(cvPixelBuffer: f.capturedImage)
        let scale = CGFloat(512) / full.extent.width
        let small = full.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = ci.createCGImage(small, from: small.extent) else { return nil }
        let w = cg.width, h = cg.height
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let ok = rgba.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        var depth: [Float] = [], dw = 0, dh = 0
        if let d = (f.smoothedSceneDepth ?? f.sceneDepth)?.depthMap {
            CVPixelBufferLockBaseAddress(d, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(d, .readOnly) }
            dw = CVPixelBufferGetWidth(d); dh = CVPixelBufferGetHeight(d)
            let rb = CVPixelBufferGetBytesPerRow(d)
            if let base = CVPixelBufferGetBaseAddress(d) {
                depth = [Float](repeating: 0, count: dw * dh)
                for y in 0..<dh {
                    let row = base.advanced(by: y * rb).assumingMemoryBound(to: Float32.self)
                    for x in 0..<dw { depth[y * dw + x] = row[x] }
                }
            }
        }
        let k = f.camera.intrinsics, s = Float(scale), t = f.camera.transform
        return Shot(rgba: rgba, w: w, h: h, depth: depth, dw: dw, dh: dh, view: simd_inverse(t),
                    pos: SIMD3(t.columns.3.x, t.columns.3.y, t.columns.3.z),
                    fx: k[0][0] * s, fy: k[1][1] * s, cx: k[2][0] * s, cy: k[2][1] * s)
    }

    /// Lager det fargelagte 3D-nettet og lagrer det. floorY: gulvhøyden i scanningen (nettet lagres med gulvet på 0).
    @MainActor
    func finish(floorY: Float, name: String, into folder: URL) async -> String? {
        stop()
        let found = lampPositions(floorY: floorY)
        lampsFound = found.count
        foundLamps = found
        stopBlinking()
        guard let frame = session?.currentFrame else { return nil }
        working = true
        defer { working = false }
        var pos: [SIMD3<Float>] = [], nrm: [SIMD3<Float>] = [], idx: [UInt32] = []
        for a in frame.anchors.compactMap({ $0 as? ARMeshAnchor }) {
            let g = a.geometry, t = a.transform, base = UInt32(pos.count)
            let rot = simd_float3x3(SIMD3(t.columns.0.x, t.columns.0.y, t.columns.0.z),
                                    SIMD3(t.columns.1.x, t.columns.1.y, t.columns.1.z),
                                    SIMD3(t.columns.2.x, t.columns.2.y, t.columns.2.z))
            let vb = g.vertices.buffer.contents(), nb = g.normals.buffer.contents()
            for i in 0..<g.vertices.count {
                let p = vb.advanced(by: g.vertices.offset + g.vertices.stride * i).assumingMemoryBound(to: Float.self)
                let w = t * SIMD4<Float>(p[0], p[1], p[2], 1)
                pos.append(SIMD3(w.x, w.y, w.z))
                let n = nb.advanced(by: g.normals.offset + g.normals.stride * i).assumingMemoryBound(to: Float.self)
                let rn = rot * SIMD3<Float>(n[0], n[1], n[2])
                nrm.append(simd_length(rn) > 0 ? simd_normalize(rn) : SIMD3(0, 1, 0))
            }
            let fb = g.faces.buffer.contents(), bpi = g.faces.bytesPerIndex
            for i in 0..<(g.faces.count * g.faces.indexCountPerPrimitive) {
                let v: UInt32 = bpi == 4 ? fb.advanced(by: i * 4).assumingMemoryBound(to: UInt32.self).pointee
                                         : UInt32(fb.advanced(by: i * 2).assumingMemoryBound(to: UInt16.self).pointee)
                idx.append(base + v)
            }
        }
        guard !pos.isEmpty, idx.count >= 3 else { return nil }
        let shots = self.shots
        let P = pos, N = nrm, I = idx
        let file = "mesh-\(Int(Date().timeIntervalSince1970))-\(abs(name.hashValue) % 10000).glm"
        let url = folder.appendingPathComponent(file)
        let ok = await Task.detached(priority: .userInitiated) { () -> Bool in
            let cols = DeepScanner.colorize(pos: P, nrm: N, shots: shots)
            let faces = DeepScanner.fixWinding(pos: P, nrm: N, idx: I)
            return DeepScanner.write(url: url, pos: P, nrm: N, cols: cols, idx: faces, floorY: floorY)
        }.value
        self.shots = []
        shotCount = 0
        if ok { splatFile = await packDataset(points: P, floorY: floorY) }
        return ok ? file : nil
    }

    /// Lampene appen fant ved blinkingen: lid -> punkt (x, høyde, z i scanningens koordinater).
    private(set) var foundLamps: [String: SIMD3<Float>] = [:]

    /// Navnet på pakken med bilder til foto-modus (KI-3D) – sendes til PC-en sammen med planen.
    private(set) var splatFile: String?
    /// Mappen med bildene som ble beholdt på telefonen (til Apples fotogrammetri).
    private(set) var photoDir: String?

    /// Pakker bildene, kameraplasseringene og et punktsky-utgangspunkt som én zip-fil i scans-mappen.
    private func packDataset(points: [SIMD3<Float>], floorY: Float) async -> String? {
        guard let dir = dsDir, let ii = dsIntr, dsFrames.count >= 12 else { return nil }
        let meta: [String: Any] = ["fl_x": ii.fx, "fl_y": ii.fy, "cx": ii.cx, "cy": ii.cy, "w": ii.w, "h": ii.h,
                                   "camera_model": "OPENCV", "ply_file_path": "points3d.ply", "frames": dsFrames,
                                   "glow_floor_y": floorY]
        guard let json = try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted]) else { return nil }
        try? json.write(to: dir.appendingPathComponent("transforms.json"))
        // punktsky fra LiDAR-nettet (hvert 4. punkt) – gir KI-en et godt utgangspunkt
        var ply = "ply\nformat ascii 1.0\nelement vertex \(points.count / 4)\nproperty float x\nproperty float y\nproperty float z\nend_header\n"
        for i in stride(from: 0, to: points.count - 3, by: 4) { let p = points[i]; ply += "\(p.x) \(p.y) \(p.z)\n" }
        try? ply.write(to: dir.appendingPathComponent("points3d.ply"), atomically: true, encoding: .utf8)
        let name = dir.lastPathComponent + ".zip"
        let dest = HomeStore.scans.appendingPathComponent(name)
        // behold bildene på telefonen til Apples fotogrammetri («Lag foto-3D»)
        let keep = "photo-" + dir.lastPathComponent.replacingOccurrences(of: "splat-", with: "")
        let keepURL = HomeStore.scans.appendingPathComponent(keep)
        try? FileManager.default.removeItem(at: keepURL)
        photoDir = (try? FileManager.default.copyItem(at: dir, to: keepURL)) != nil ? keep : nil
        var ok = false
        var err: NSError?
        NSFileCoordinator().coordinate(readingItemAt: dir, options: [.forUploading], error: &err) { zip in
            try? FileManager.default.removeItem(at: dest)
            ok = (try? FileManager.default.copyItem(at: zip, to: dest)) != nil
        }
        try? FileManager.default.removeItem(at: dir)
        dsDir = nil
        return ok ? name : nil
    }

    /// Farge per punkt: snitt av bildene som ser punktet best (rett forfra, nært, ikke skjult bak noe).
    static func colorize(pos: [SIMD3<Float>], nrm: [SIMD3<Float>], shots: [Shot]) -> [UInt8] {
        var out = [UInt8](repeating: 160, count: pos.count * 3)
        guard !shots.isEmpty else { return out }
        for i in pos.indices {
            let p = pos[i], n = nrm[i]
            var acc = SIMD3<Float>(0, 0, 0), wsum: Float = 0
            for s in shots {
                let c = s.view * SIMD4<Float>(p.x, p.y, p.z, 1)
                let z = -c.z
                if z < 0.15 || z > 8 { continue }
                let facing = simd_dot(n, simd_normalize(s.pos - p))
                if facing < 0.25 { continue }
                let u = s.cx + s.fx * c.x / z, v = s.cy - s.fy * c.y / z
                if u < 1 || v < 1 || u >= Float(s.w - 2) || v >= Float(s.h - 2) { continue }
                if !s.depth.isEmpty {
                    let dx = min(s.dw - 1, Int(u * Float(s.dw) / Float(s.w))), dy = min(s.dh - 1, Int(v * Float(s.dh) / Float(s.h)))
                    let d = s.depth[dy * s.dw + dx]
                    if d > 0 && z - d > 0.06 + 0.02 * z { continue }        // noe står foran punktet i dette bildet
                }
                let k = (Int(v) * s.w + Int(u)) * 4
                let col = SIMD3<Float>(Float(s.rgba[k]), Float(s.rgba[k + 1]), Float(s.rgba[k + 2]))
                let edge = min(min(u, Float(s.w) - u) / Float(s.w), min(v, Float(s.h) - v) / Float(s.h))
                let q = facing * min(1, edge * 6 + 0.15) / max(0.3, z)
                let wgt = q * q * q                                            // de beste bildene teller mest – skarpere farger
                acc += col * wgt
                wsum += wgt
            }
            if wsum > 0 {
                let c = acc / wsum
                out[i * 3] = UInt8(max(0, min(255, c.x))); out[i * 3 + 1] = UInt8(max(0, min(255, c.y))); out[i * 3 + 2] = UInt8(max(0, min(255, c.z)))
            }
        }
        return out
    }

    /// Trekantene skal vende samme vei som flaten (inn mot rommet), så vegger og tak blir usynlige sett utenfra.
    static func fixWinding(pos: [SIMD3<Float>], nrm: [SIMD3<Float>], idx: [UInt32]) -> [UInt32] {
        var out = idx
        var i = 0
        while i + 2 < out.count {
            let a = Int(out[i]), b = Int(out[i + 1]), c = Int(out[i + 2])
            let g = simd_cross(pos[b] - pos[a], pos[c] - pos[a])
            if simd_dot(g, nrm[a] + nrm[b] + nrm[c]) < 0 { out.swapAt(i + 1, i + 2) }
            i += 3
        }
        return out
    }

    /// Filformat «GLM1»: antall punkter, antall indekser, gulvhøyde, posisjoner, normaler, farger (RGB), indekser.
    static func write(url: URL, pos: [SIMD3<Float>], nrm: [SIMD3<Float>], cols: [UInt8], idx: [UInt32], floorY: Float) -> Bool {
        var d = Data("GLM1".utf8)
        func put<T>(_ arr: [T]) { arr.withUnsafeBufferPointer { d.append(UnsafeBufferPointer(start: UnsafeRawPointer($0.baseAddress!).assumingMemoryBound(to: UInt8.self), count: $0.count * MemoryLayout<T>.stride)) } }
        put([UInt32(pos.count), UInt32(idx.count)])
        put([Float(0)])                                       // gulvet er flyttet til 0
        put(pos.flatMap { [$0.x, $0.y - floorY, $0.z] })
        put(nrm.flatMap { [$0.x, $0.y, $0.z] })
        put(cols)
        put(idx)
        return (try? d.write(to: url, options: .atomic)) != nil
    }

    /// Leser et lagret 3D-nett til SceneKit. Holdes i minnet, så 3D-visningen ikke leser filen på nytt hver gang.
    private static var cache: [String: SCNGeometry] = [:]
    static func geometry(_ url: URL) -> SCNGeometry? {
        if let g = cache[url.lastPathComponent] { return g }
        guard let d = try? Data(contentsOf: url), d.count > 16, String(data: d.prefix(4), encoding: .ascii) == "GLM1" else { return nil }
        let nv = Int(d.subdata(in: 4..<8).withUnsafeBytes { $0.load(as: UInt32.self) })
        let ni = Int(d.subdata(in: 8..<12).withUnsafeBytes { $0.load(as: UInt32.self) })
        var o = 16
        let posLen = nv * 12, colLen = nv * 3, idxLen = ni * 4
        guard d.count >= o + posLen * 2 + colLen + idxLen else { return nil }
        let posData = d.subdata(in: o..<(o + posLen)); o += posLen
        let nrmData = d.subdata(in: o..<(o + posLen)); o += posLen
        let rgb = [UInt8](d.subdata(in: o..<(o + colLen))); o += colLen
        let idxData = d.subdata(in: o..<(o + idxLen))
        let colF = rgb.map { Float($0) / 255 }
        let colData = colF.withUnsafeBufferPointer { Data(buffer: $0) }
        let vs = SCNGeometrySource(data: posData, semantic: .vertex, vectorCount: nv, usesFloatComponents: true,
                                   componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
        let ns = SCNGeometrySource(data: nrmData, semantic: .normal, vectorCount: nv, usesFloatComponents: true,
                                   componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
        let cs = SCNGeometrySource(data: colData, semantic: .color, vectorCount: nv, usesFloatComponents: true,
                                   componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
        let el = SCNGeometryElement(data: idxData, primitiveType: .triangles, primitiveCount: ni / 3, bytesPerIndex: 4)
        let g = SCNGeometry(sources: [vs, ns, cs], elements: [el])
        let m = SCNMaterial()
        m.lightingModel = .lambert           // ekte farger fra bildene, lyset fra lampene legges oppå
        m.diffuse.contents = UIColor.white
        m.isDoubleSided = false
        m.cullMode = .back                   // sett utenfra (ovenfra) blir tak og yttervegger borte – som et dukkehus
        g.materials = [m]
        cache[url.lastPathComponent] = g
        return g
    }
}

/// Kameravisning under den grundige scanningen: viser nettet som bygges, og hvor mange bilder som er tatt.
struct DeepScanView: UIViewRepresentable {
    let session: ARSession
    func makeUIView(context: Context) -> ARSCNView {
        let v = ARSCNView(frame: .zero)
        v.session = session
        v.delegate = context.coordinator
        v.automaticallyUpdatesLighting = false
        v.debugOptions = []
        return v
    }
    func updateUIView(_ v: ARSCNView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, ARSCNViewDelegate {
        func renderer(_ r: SCNSceneRenderer, nodeFor anchor: ARAnchor) -> SCNNode? {
            guard let m = anchor as? ARMeshAnchor else { return nil }
            return SCNNode(geometry: Self.wire(m.geometry))
        }
        func renderer(_ r: SCNSceneRenderer, didUpdate node: SCNNode, for anchor: ARAnchor) {
            guard let m = anchor as? ARMeshAnchor else { return }
            node.geometry = Self.wire(m.geometry)
        }
        /// Tynt, lysende nett over det som er scannet – så du ser hva som mangler.
        static func wire(_ g: ARMeshGeometry) -> SCNGeometry {
            let vs = SCNGeometrySource(buffer: g.vertices.buffer, vertexFormat: g.vertices.format, semantic: .vertex,
                                       vertexCount: g.vertices.count, dataOffset: g.vertices.offset, dataStride: g.vertices.stride)
            let data = Data(bytes: g.faces.buffer.contents(), count: g.faces.count * g.faces.indexCountPerPrimitive * g.faces.bytesPerIndex)
            let el = SCNGeometryElement(data: data, primitiveType: .triangles, primitiveCount: g.faces.count, bytesPerIndex: g.faces.bytesPerIndex)
            let geo = SCNGeometry(sources: [vs], elements: [el])
            let m = SCNMaterial()
            m.fillMode = .lines
            m.diffuse.contents = UIColor(red: 0.55, green: 0.75, blue: 1, alpha: 0.55)
            m.lightingModel = .constant
            geo.materials = [m]
            return geo
        }
    }
}
