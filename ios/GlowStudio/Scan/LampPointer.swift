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

    var body: some View {
        ZStack {
            PointerRepresentable(controller: controller, session: session).ignoresSafeArea()
            Circle().stroke(.white, lineWidth: 2).frame(width: 26, height: 26)
            VStack {
                if index < lights.count {
                    Text(String(localized: "Point the ring at “\\(lights[index].name)” – it is blinking now – and tap Here."))
                        .font(.callout).multilineTextAlignment(.center).padding(12)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14)).padding()
                }
                Spacer()
                HStack {
                    Button(String(localized: "Done")) { onDone(placed) }.buttonStyle(.bordered)
                    Spacer()
                    if index < lights.count {
                        Button(String(localized: "Skip")) { next() }.buttonStyle(.bordered)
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
    }

    private func next() {
        index += 1
        if index >= lights.count { onDone(placed) } else { blink() }
    }

    private func blink() { if index < lights.count { hue.identify(lights[index].id) } }
}

final class PointerController {
    let view = ARSCNView()

    /// Treffpunktet midt på skjermen i verdenskoordinater (meter). y er høyden.
    func hit() -> SIMD3<Float>? {
        let pt = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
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
