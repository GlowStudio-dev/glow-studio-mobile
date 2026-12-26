import Foundation
import RealityKit
import CoreVideo
import UIKit
import simd

/// Apples fotogrammetri (Object Capture) på telefonen: lager en ekte 3D-modell med bildeteksturer av bildene
/// fra en grundig scanning. Modellen plasseres riktig i rommet ved å sammenligne kameraplasseringene
/// fotogrammetrien regner ut med dem ARKit målte under scanningen.
enum PhotoCapture3D {
    static var supported: Bool { PhotogrammetrySession.isSupported }

    enum Failure: LocalizedError {
        case notSupported, noImages, noModel
        var errorDescription: String? {
            switch self {
            case .notSupported: return String(localized: "This iPhone can’t make photo 3D (needs LiDAR and iOS 17).")
            case .noImages: return String(localized: "The photos from the scan are missing. Scan the room thoroughly again.")
            case .noModel: return String(localized: "Couldn’t make a 3D model from the photos. Try scanning slower, with more angles.")
            }
        }
    }

    /// Lager modellen. Returnerer filnavnet (i scans-mappen) og 4×4-matrisen (kolonnevis) inn i scanningens koordinater.
    static func make(photoDir: String, progress: @escaping @Sendable (Double) -> Void) async throws -> (file: String, xform: [Float]?) {
        guard supported else { throw Failure.notSupported }
        let dir = HomeStore.scans.appendingPathComponent(photoDir)
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("transforms.json")),
              let meta = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let frames = meta["frames"] as? [[String: Any]], frames.count >= 10 else { throw Failure.noImages }
        let floorY = (meta["glow_floor_y"] as? Double).map(Float.init) ?? 0

        // ARKit-kameraets plassering for hvert bilde (transform_matrix er lagret radvis)
        var arPos: [Int: SIMD3<Float>] = [:]
        for (i, f) in frames.enumerated() {
            if let m = f["transform_matrix"] as? [[Double]], m.count >= 3, m[0].count >= 4 {
                arPos[i] = SIMD3(Float(m[0][3]), Float(m[1][3]), Float(m[2][3]))
            }
        }

        // bildene leses ett og ett når fotogrammetrien ber om dem (sparer minne)
        let files = frames.map { $0["file_path"] as? String ?? "" }
        let samples = files.indices.lazy.compactMap { i -> PhotogrammetrySample? in
            guard let img = UIImage(contentsOfFile: dir.appendingPathComponent(files[i]).path)?.cgImage,
                  let buf = pixelBuffer(img) else { return nil }
            var s = PhotogrammetrySample(id: i, image: buf)
            let dpath = dir.appendingPathComponent(String(format: "depth/frame_%03d.bin", i))
            if let d = try? Data(contentsOf: dpath), let db = depthBuffer(d) { s.depthDataMap = db }
            return s
        }

        var cfg = PhotogrammetrySession.Configuration()
        cfg.sampleOrdering = .sequential
        cfg.featureSensitivity = .high
        let session = try PhotogrammetrySession(input: samples, configuration: cfg)
        let file = "photo3d-\(Int(Date().timeIntervalSince1970)).usdz"
        let out = HomeStore.scans.appendingPathComponent(file)
        try session.process(requests: [.modelFile(url: out, detail: .reduced), .poses])

        var pgPos: [Int: SIMD3<Float>] = [:]
        var gotModel = false
        for try await o in session.outputs {
            switch o {
            case .requestProgress(_, let fraction):
                progress(fraction)
            case .requestComplete(_, let result):
                switch result {
                case .poses(let p):
                    for (id, pose) in p.posesBySample { pgPos[id] = pose.translation }
                case .modelFile:
                    gotModel = true
                default: break
                }
            case .requestError(_, let e):
                throw e
            case .processingComplete:
                break
            default:
                break
            }
        }
        guard gotModel, FileManager.default.fileExists(atPath: out.path) else { throw Failure.noModel }

        // sammenlign kameraplasseringene → skala, rotasjon og flytting inn i scanningens koordinater
        let ids = pgPos.keys.filter { arPos[$0] != nil }.sorted()
        var xform: [Float]? = nil
        if ids.count >= 4, let sim = similarity(from: ids.map { pgPos[$0]! }, to: ids.map { arPos[$0]! }) {
            var m = sim
            m.columns.3.y -= floorY                       // gulvet på 0, som 3D-nettet
            xform = (0..<4).flatMap { c in (0..<4).map { r in m[c][r] } }
        }
        return (file, xform)
    }

    // MARK: hjelpere

    private static func pixelBuffer(_ img: CGImage) -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        let attrs: [CFString: Any] = [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true,
                                      kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
        guard CVPixelBufferCreate(kCFAllocatorDefault, img.width, img.height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb) == kCVReturnSuccess,
              let buf = pb else { return nil }
        CVPixelBufferLockBaseAddress(buf, [])
        defer { CVPixelBufferUnlockBaseAddress(buf, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buf), width: img.width, height: img.height, bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(buf), space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return buf
    }

    private static func depthBuffer(_ d: Data) -> CVPixelBuffer? {
        guard d.count > 8 else { return nil }
        let w = Int(d.withUnsafeBytes { $0.load(fromByteOffset: 0, as: Int32.self) })
        let h = Int(d.withUnsafeBytes { $0.load(fromByteOffset: 4, as: Int32.self) })
        guard w > 0, h > 0, d.count >= 8 + w * h * 4 else { return nil }
        var pb: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_DepthFloat32, nil, &pb) == kCVReturnSuccess,
              let buf = pb else { return nil }
        CVPixelBufferLockBaseAddress(buf, [])
        defer { CVPixelBufferUnlockBaseAddress(buf, []) }
        guard let base = CVPixelBufferGetBaseAddress(buf) else { return nil }
        let rb = CVPixelBufferGetBytesPerRow(buf)
        d.withUnsafeBytes { raw in
            for y in 0..<h { memcpy(base.advanced(by: y * rb), raw.baseAddress!.advanced(by: 8 + y * w * 4), w * 4) }
        }
        return buf
    }

    /// Beste likedannethet (skala, rotasjon, flytting) fra a til b – Horns metode med kvaternioner.
    static func similarity(from a: [SIMD3<Float>], to b: [SIMD3<Float>]) -> simd_float4x4? {
        let n = Float(a.count)
        guard a.count == b.count, a.count >= 3 else { return nil }
        let ca = a.reduce(SIMD3<Float>(), +) / n, cb = b.reduce(SIMD3<Float>(), +) / n
        var S = simd_float3x3()                 // S[i][j] = sum a_i * b_j
        var va: Float = 0, vb: Float = 0
        for k in a.indices {
            let p = a[k] - ca, q = b[k] - cb
            va += simd_length_squared(p); vb += simd_length_squared(q)
            for i in 0..<3 { for j in 0..<3 { S[j][i] += p[i] * q[j] } }
        }
        guard va > 1e-6, vb > 1e-6 else { return nil }
        func s(_ i: Int, _ j: Int) -> Float { S[j][i] }
        // Horns symmetriske 4×4-matrise; største egenvektor = rotasjonen
        let N: [[Float]] = [
            [s(0,0) + s(1,1) + s(2,2), s(1,2) - s(2,1), s(2,0) - s(0,2), s(0,1) - s(1,0)],
            [s(1,2) - s(2,1), s(0,0) - s(1,1) - s(2,2), s(0,1) + s(1,0), s(2,0) + s(0,2)],
            [s(2,0) - s(0,2), s(0,1) + s(1,0), -s(0,0) + s(1,1) - s(2,2), s(1,2) + s(2,1)],
            [s(0,1) - s(1,0), s(2,0) + s(0,2), s(1,2) + s(2,1), -s(0,0) - s(1,1) + s(2,2)],
        ]
        let shift = N.flatMap { $0 }.map(abs).reduce(0, +)      // gjør alle egenverdier positive for potensmetoden
        var v: [Float] = [1, 0.1, 0.1, 0.1]
        for _ in 0..<200 {
            var w = [Float](repeating: 0, count: 4)
            for i in 0..<4 { for j in 0..<4 { w[i] += (N[i][j] + (i == j ? shift : 0)) * v[j] } }
            let len = sqrt(w.map { $0 * $0 }.reduce(0, +))
            guard len > 0 else { return nil }
            v = w.map { $0 / len }
        }
        let q = simd_quatf(ix: v[1], iy: v[2], iz: v[3], r: v[0])
        let R = simd_float3x3(q)
        let scale = sqrt(vb / va)
        let t = cb - scale * (R * ca)
        var m = simd_float4x4(1)
        m.columns.0 = SIMD4(R.columns.0 * scale, 0)
        m.columns.1 = SIMD4(R.columns.1 * scale, 0)
        m.columns.2 = SIMD4(R.columns.2 * scale, 0)
        m.columns.3 = SIMD4(t, 1)
        return m
    }
}
