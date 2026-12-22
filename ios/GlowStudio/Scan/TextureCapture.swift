import ARKit
import CoreImage
import UIKit
import simd

/// Tar bilder under scanningen og lager rette «tapet-bilder» av hver vegg og hvert gulv.
/// Bildene tas fra samme ARSession som RoomPlan, så vi vet nøyaktig hvor kameraet stod.
final class TextureCapture {
    struct Shot {
        let image: CGImage            // liggende, slik kamerasensoren ser det
        let transform: simd_float4x4  // kameraets plassering i rommet
        let fx, fy, cx, cy: Float     // linsedata i bildets piksler
        var width: Float { Float(image.width) }
        var height: Float { Float(image.height) }
    }

    private(set) var shots: [Shot] = []
    private let ci = CIContext(options: [.useSoftwareRenderer: false])
    private var timer: Timer?
    private let maxShots = 60

    func start(_ session: ARSession) {
        stop()
        timer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            guard let self, let frame = session.currentFrame else { return }
            if case .normal = frame.camera.trackingState { self.add(frame) }
        }
    }

    func stop() { timer?.invalidate(); timer = nil }

    private func add(_ frame: ARFrame) {
        let full = CIImage(cvPixelBuffer: frame.capturedImage)
        let scale: CGFloat = 1280 / full.extent.width
        let small = full.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = ci.createCGImage(small, from: small.extent) else { return }
        let k = frame.camera.intrinsics
        let s = Float(scale)
        let shot = Shot(image: cg, transform: frame.camera.transform, fx: k[0][0] * s, fy: k[1][1] * s, cx: k[2][0] * s, cy: k[2][1] * s)
        // Ta bare vare på bilder som er tatt et annet sted eller i en annen retning enn de vi har
        if let last = shots.last {
            let moved = simd_distance(last.transform.columns.3, shot.transform.columns.3)
            let turned = simd_dot(simd_normalize(last.transform.columns.2), simd_normalize(shot.transform.columns.2))
            if moved < 0.25 && turned > 0.97 { return }
        }
        shots.append(shot)
        if shots.count > maxShots { shots.remove(at: shots.count / 2) }
    }

    /// Punkt i rommet -> piksel i bildet (origo oppe til venstre). nil hvis bak kameraet.
    private func project(_ p: SIMD3<Float>, _ s: Shot) -> CGPoint? {
        let c = simd_inverse(s.transform) * SIMD4<Float>(p.x, p.y, p.z, 1)
        guard c.z < -0.05 else { return nil }
        let u = s.cx + s.fx * c.x / -c.z
        let v = s.cy - s.fy * c.y / -c.z
        return CGPoint(x: CGFloat(u), y: CGFloat(v))
    }

    /// Lager et rett bilde av en flate med fire hjørner (øverst venstre, øverst høyre, nederst høyre, nederst venstre).
    /// normal: retningen flaten vender mot (inn i rommet). Lagres som JPEG i mappen og returnerer filnavnet.
    func texture(corners: [SIMD3<Float>], normal: SIMD3<Float>, aspect: CGFloat, name: String, into folder: URL) -> String? {
        guard corners.count == 4 else { return nil }
        let mid = corners.reduce(SIMD3<Float>(repeating: 0), +) / 4
        var best: (Shot, [CGPoint], Float)?
        for s in shots {
            let cam = SIMD3<Float>(s.transform.columns.3.x, s.transform.columns.3.y, s.transform.columns.3.z)
            let toCam = simd_normalize(cam - mid)
            let facing = simd_dot(toCam, simd_normalize(normal))
            guard facing > 0.35 else { continue }                       // må se flaten forfra
            let pts = corners.compactMap { project($0, s) }
            guard pts.count == 4 else { continue }
            let margin: CGFloat = -0.04 * CGFloat(s.width)              // litt utenfor bildet er greit
            guard pts.allSatisfy({ $0.x >= margin && $0.y >= margin && $0.x <= CGFloat(s.width) - margin && $0.y <= CGFloat(s.height) - margin }) else { continue }
            // areal av firkanten i bildet × hvor rett på vi ser den
            var area: CGFloat = 0
            for i in 0..<4 { let a = pts[i], b = pts[(i + 1) % 4]; area += a.x * b.y - b.x * a.y }
            let score = Float(abs(area) / 2) * facing
            if score > (best?.2 ?? 0) { best = (s, pts, score) }
        }
        guard let (shot, pts, _) = best else { return nil }
        let img = CIImage(cgImage: shot.image)
        let h = CGFloat(shot.height)
        func ci(_ p: CGPoint) -> CIVector { CIVector(x: p.x, y: h - p.y) }      // Core Image har origo nede til venstre
        guard let f = CIFilter(name: "CIPerspectiveCorrection") else { return nil }
        f.setValue(img, forKey: kCIInputImageKey)
        f.setValue(ci(pts[0]), forKey: "inputTopLeft")
        f.setValue(ci(pts[1]), forKey: "inputTopRight")
        f.setValue(ci(pts[2]), forKey: "inputBottomRight")
        f.setValue(ci(pts[3]), forKey: "inputBottomLeft")
        guard var out = f.outputImage else { return nil }
        // fast størrelse med riktig forhold mellom bredde og høyde
        let w: CGFloat = min(1024, 512 * max(0.5, aspect)), hh = w / max(0.2, aspect)
        out = out.transformed(by: CGAffineTransform(scaleX: w / out.extent.width, y: hh / out.extent.height))
        guard let cg = self.ci.createCGImage(out, from: out.extent),
              let data = UIImage(cgImage: cg).jpegData(compressionQuality: 0.72) else { return nil }
        let file = "\(name).jpg"
        do { try data.write(to: folder.appendingPathComponent(file), options: .atomic) } catch { return nil }
        return file
    }
}
