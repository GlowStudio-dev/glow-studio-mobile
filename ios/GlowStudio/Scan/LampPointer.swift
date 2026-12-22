import SwiftUI
import ARKit
import SceneKit

/// Etter scanningen: lampene blinker én og én, og du peker ringen på den som blinker.
/// Bruker samme ARSession som scanningen, så posisjonen havner riktig i planen (også høyden).
struct LampPointer: View {
    @EnvironmentObject var hue: HueStore
    let session: ARSession
    let lights: [HueLight]
    var onDone: ([PlanLamp]) -> Void
    @State private var index = 0
    @State private var placed: [PlanLamp] = []
    @State private var controller = PointerController()
    @State private var searching = false
    @State private var note: String?

    var body: some View {
        ZStack {
            PointerRepresentable(controller: controller, session: session).ignoresSafeArea()
            Circle().stroke(.white, lineWidth: 2).frame(width: 26, height: 26)
            VStack {
                if let note {
                    Text(note).font(.footnote).padding(8).background(.ultraThinMaterial, in: Capsule())
                }
                if index < lights.count {
                    Text(String(localized: "Point the ring at “\(lights[index].name)” – it is blinking now – and tap Here."))
                        .font(.callout).multilineTextAlignment(.center).padding(12)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14)).padding()
                }
                Spacer()
                HStack {
                    Button(String(localized: "Done")) { onDone(placed) }.buttonStyle(.bordered)
                    Spacer()
                    if index < lights.count {
                        Button {
                            Task { await auto(all: false) }
                        } label: {
                            if searching { ProgressView() } else { Label(String(localized: "Find"), systemImage: "sparkle.magnifyingglass") }
                        }
                        .buttonStyle(.bordered).disabled(searching)
                        Button(String(localized: "Skip")) { next() }.buttonStyle(.bordered).disabled(searching)
                        Button(String(localized: "Here")) {
                            if let p = controller.hit() {
                                placed.append(PlanLamp(lid: lights[index].id, x: Double(p.x), y: Double(p.z), z: Double(p.y)))
                            }
                            next()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding()
            }
        }
        .onAppear { blink() }
        .keepScreenAwake()
    }

    /// Hold telefonen så lampen er i bildet: appen blinker den og finner den selv.
    private func auto(all: Bool) async {
        guard index < lights.count else { return }
        searching = true
        defer { searching = false }
        let l = lights[index]
        if let p = await controller.find(l, hue: hue) {
            placed.append(PlanLamp(lid: l.id, x: Double(p.x), y: Double(p.z), z: Double(p.y)))
            note = String(localized: "Found “\(l.name)”")
            next()
        } else {
            note = String(localized: "Couldn’t see “\(l.name)”. Point at it and tap Here, or try Find again.")
            blink()
        }
    }

    private func next() {
        index += 1
        if index >= lights.count { onDone(placed) } else { blink() }
    }

    private func blink() { if index < lights.count { hue.identify(lights[index].id) } }
}

final class PointerController {
    let view = ARSCNView()

    /// Lysstyrke-rutenett fra kamerabildet (Y-kanalen), 64 × 48 ruter.
    private func grid() -> [Float]? {
        guard let buf = view.session.currentFrame?.capturedImage else { return nil }
        CVPixelBufferLockBaseAddress(buf, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buf, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buf, 0) else { return nil }
        let w = CVPixelBufferGetWidthOfPlane(buf, 0), h = CVPixelBufferGetHeightOfPlane(buf, 0)
        let row = CVPixelBufferGetBytesPerRowOfPlane(buf, 0)
        let p = base.assumingMemoryBound(to: UInt8.self)
        let gw = 64, gh = 48
        var out = [Float](repeating: 0, count: gw * gh)
        let sx = w / gw, sy = h / gh, step = 4
        for gy in 0..<gh {
            for gx in 0..<gw {
                var sum = 0, n = 0
                var y = gy * sy
                while y < (gy + 1) * sy {
                    var x = gx * sx
                    while x < (gx + 1) * sx { sum += Int(p[y * row + x]); n += 1; x += step }
                    y += step
                }
                out[gy * gw + gx] = Float(sum) / Float(max(1, n))
            }
        }
        return out
    }

    /// Slår lampen på og av og ser hvor i bildet det ble lysere. Returnerer punktet i rommet, eller nil.
    @MainActor
    func find(_ light: HueLight, hue: HueStore) async -> SIMD3<Float>? {
        let wasOn = light.on, bri = light.brightness
        let wait: UInt64 = 450_000_000
        var best: (Int, Float) = (0, 0)
        var acc = [Float](repeating: 0, count: 64 * 48)
        for _ in 0..<2 {                                            // to runder gir sikrere svar
            await hue.flash(light.id, on: true, brightness: 100)
            try? await Task.sleep(nanoseconds: wait)
            guard let lit = grid() else { break }
            await hue.flash(light.id, on: false)
            try? await Task.sleep(nanoseconds: wait)
            guard let dark = grid() else { break }
            for i in acc.indices { acc[i] += max(0, lit[i] - dark[i]) }
        }
        await hue.flash(light.id, on: wasOn, brightness: bri)        // tilbake slik den var
        // jevn ut litt og finn den lyseste flekken
        let gw = 64, gh = 48
        var total: Float = 0
        for gy in 1..<(gh - 1) {
            for gx in 1..<(gw - 1) {
                var s: Float = 0
                for dy in -1...1 { for dx in -1...1 { s += acc[(gy + dy) * gw + gx + dx] } }
                total += acc[gy * gw + gx]
                if s > best.1 { best = (gy * gw + gx, s) }
            }
        }
        let mean = total / Float((gw - 2) * (gh - 2))
        guard best.1 / 9 > 18, best.1 / 9 > mean * 4 else { return nil }   // for svakt eller over hele bildet
        let u = (CGFloat(best.0 % gw) + 0.5) / CGFloat(gw), v = (CGFloat(best.0 / gw) + 0.5) / CGFloat(gh)
        guard let frame = view.session.currentFrame else { return nil }
        let t = frame.displayTransform(for: .portrait, viewportSize: view.bounds.size)
        let n = CGPoint(x: u, y: v).applying(t)
        return hit(at: CGPoint(x: n.x * view.bounds.width, y: n.y * view.bounds.height))
    }

    /// Treffpunktet midt på skjermen i verdenskoordinater (meter). y er høyden.
    func hit() -> SIMD3<Float>? { hit(at: CGPoint(x: view.bounds.midX, y: view.bounds.midY)) }

    func hit(at pt: CGPoint) -> SIMD3<Float>? {
        for target: ARRaycastQuery.Target in [.existingPlaneGeometry, .estimatedPlane] {
            if let q = view.raycastQuery(from: pt, allowing: target, alignment: .any), let r = view.session.raycast(q).first {
                let t = r.worldTransform.columns.3
                return SIMD3(t.x, t.y, t.z)
            }
        }
        return nil
    }
}

struct PointerRepresentable: UIViewRepresentable {
    let controller: PointerController
    let session: ARSession
    func makeUIView(context: Context) -> ARSCNView {
        controller.view.session = session
        controller.view.automaticallyUpdatesLighting = true
        return controller.view
    }
    func updateUIView(_ v: ARSCNView, context: Context) {}
}
