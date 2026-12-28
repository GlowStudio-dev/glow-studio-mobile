import SwiftUI

struct ConnectBridgeView: View {
    @EnvironmentObject var hue: HueStore
    @State private var found: [FoundBridge] = []
    @State private var searching = false
    @State private var ip = ""
    @State private var message: String?
    @Environment(\.scenePhase) private var scenePhase
    @State private var pairing = false

    @State private var showManual = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    // logo og velkomst
                    VStack(spacing: 12) {
                        Image("AppIcon-Display")
                            .resizable().scaledToFit()
                            .frame(width: 96, height: 96)
                            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                        Text("Glow Studio").font(.largeTitle.bold())
                        Text(String(localized: "for Philips Hue")).font(.headline).foregroundStyle(Theme.accent)
                        Text(String(localized: "Glow Studio talks only to your Hue Bridge on your home network. No account, no cloud."))
                            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            .padding(.horizontal, 20)
                    }
                    .padding(.top, 40)

                    // Lagrede Bridger: trykk for å bruke en du har koblet til før (opptil fem)
                    if !hue.savedBridges.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(String(localized: "Your Bridges (\(hue.savedBridges.count) of \(maxBridges))")).font(.headline)
                            ForEach(hue.savedBridges) { b in
                                Button { hue.switchTo(b) } label: {
                                    HStack(spacing: 14) {
                                        IconBadge(symbol: "rectangle.connected.to.line.below", color: .green, size: 40)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(b.title).font(.headline).foregroundStyle(.primary)
                                            Text(b.info.ip).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                    }
                                    .padding(12).glassCard(corner: 18)
                                }
                                .buttonStyle(PressableStyle())
                            }
                            if hue.savedBridges.count >= maxBridges {
                                Text(String(localized: "You already have \(maxBridges) Bridges. Forget one in Settings before you add a new one."))
                                    .font(.footnote).foregroundStyle(.orange)
                            }
                            if hue.adding {
                                Button(String(localized: "Cancel")) { hue.adding = false }.frame(maxWidth: .infinity)
                            }
                        }
                        .padding(16)
                        .glassCard()
                    }

                    // Bridger som er funnet
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(String(localized: "Hue Bridges on your network")).font(.headline)
                            Spacer()
                            if searching { ProgressView() }
                            else {
                                Button { Task { await search() } } label: { Image(systemName: "arrow.clockwise") }
                            }
                        }
                        if searching && found.isEmpty {
                            HStack(spacing: 12) {
                                Image(systemName: "wifi").symbolEffect(.variableColor.iterative, isActive: true).font(.title2).foregroundStyle(Theme.accent)
                                Text(String(localized: "Looking for your Bridge …")).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 8)
                        }
                        ForEach(found, id: \.ip) { b in
                            Button { Task { await pair(b.ip) } } label: {
                                HStack(spacing: 14) {
                                    IconBadge(symbol: "rectangle.connected.to.line.below", color: Theme.accent, size: 44)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(b.name).font(.headline).foregroundStyle(.primary)
                                        Text(b.ip).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(String(localized: "Connect")).font(.subheadline.bold())
                                        .padding(.horizontal, 14).padding(.vertical, 8)
                                        .background(Theme.accent, in: Capsule()).foregroundStyle(.white)
                                }
                                .padding(12)
                                .glassCard(corner: 18)
                            }
                            .buttonStyle(PressableStyle())
                        }
                        if !searching && found.isEmpty {
                            Text(String(localized: "No Bridge found. Check that Glow Studio may use the local network: Settings → Privacy & Security → Local Network."))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .padding(16)
                    .glassCard()

                    if let message {
                        Label(message, systemImage: "info.circle.fill").font(.footnote).foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(14).glassCard(corner: 16)
                    }

                    // andre valg
                    VStack(spacing: 12) {
                        Button { hue.startDemo() } label: {
                            Label(String(localized: "Try demo mode"), systemImage: "play.circle.fill").frame(maxWidth: .infinity).padding(.vertical, 6)
                        }
                        .buttonStyle(.bordered).controlSize(.large)
                        DisclosureGroup(isExpanded: $showManual) {
                            HStack {
                                TextField("192.168.1.20", text: $ip)
                                    .keyboardType(.numbersAndPunctuation)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .onChange(of: ip) { _, v in
                                        let clean = v.replacingOccurrences(of: ",", with: ".").filter { "0123456789.".contains($0) }
                                        if clean != v { ip = clean }
                                    }
                                    .padding(10).glassCard(corner: 12)
                                Button(String(localized: "Connect")) { Task { await pair(ip) } }.disabled(ip.isEmpty)
                            }
                            .padding(.top, 8)
                        } label: {
                            Text(String(localized: "Or enter the IP address")).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 4)
                    }

                    // Krav fra Signify: helseadvarsel før bruk, og tydelig at appen ikke er deres
                    Label(String(localized: "Health warning: some light effects can cause discomfort and, in rare cases, trigger seizures in people with photosensitive epilepsy."),
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange).padding(.top, 10)
                    Text(String(localized: "Glow Studio is made by Hildrehyn and is not an app, product or service from Signify. Philips Hue is a trademark of Signify.")
                         + " " + String(localized: "Hildrehyn alone is responsible for Glow Studio."))
                        .font(.caption2).foregroundStyle(.tertiary).multilineTextAlignment(.center).padding(.top, 4)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 30)
            }
            .background(GlowBackground())
            .overlay {
                if pairing {
                    ZStack {
                        Color.black.opacity(0.5).ignoresSafeArea()
                        VStack(spacing: 18) {
                            BridgePulse()            // samme Bridge-tegning som i Windows-appen
                            Text(String(localized: "Press the button on the Bridge …")).font(.headline).multilineTextAlignment(.center)
                            Button(String(localized: "Cancel")) { pairing = false }.buttonStyle(.bordered)
                        }
                        .padding(28)
                        .glassCard(corner: 28)
                        .padding(40)
                    }
                }
            }
            .task { await search() }
            // tilbake fra Innstillinger (f.eks. etter å ha slått på Lokalt nettverk): let på nytt av seg selv
            .onChange(of: scenePhase) { _, p in if p == .active, found.isEmpty, !searching { Task { await search() } } }
        }
    }

    private func search() async {
        searching = true
        found = await BridgeDiscovery().scan()
        searching = false
    }

    private func pair(_ ip: String) async {
        guard hue.canAddBridge(ip: ip.trimmingCharacters(in: .whitespaces)) else {
            message = String(localized: "You already have \(maxBridges) Bridges. Forget one in Settings before you add a new one.")
            return
        }
        pairing = true
        defer { pairing = false }
        // Prøv i 30 sekunder – brukeren trykker på knappen på Bridge i mellomtiden.
        for _ in 0..<15 {
            if !pairing { return }
            do {
                let info = try await HueClient.pair(ip: ip.trimmingCharacters(in: .whitespaces), device: UIDeviceName.current)
                hue.connect(info)
                return
            } catch HueError.linkButton {
                message = HueError.linkButton.localizedDescription
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            } catch {
                message = error.localizedDescription
                return
            }
        }
    }
}

/// Hue Bridge sett ovenfra med pulserende ringer rundt knappen – samme tegning som i Windows-appen.
struct BridgePulse: View {
    enum State { case wait, ok, fail }
    var state: State = .wait
    var body: some View {
        TimelineView(.animation) { tl in
            Canvas { ctx, size in
                let t = tl.date.timeIntervalSinceReferenceDate
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let col: Color = state == .ok ? Color(red: 0.24, green: 0.86, blue: 0.59) : state == .fail ? Color(red: 1, green: 0.35, blue: 0.43) : Theme.accent
                func circle(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)) }
                if state == .wait {
                    for k in 0..<3 {
                        let ph = (t * 0.55 * 1.1 + Double(k) / 3).truncatingRemainder(dividingBy: 1)
                        ctx.stroke(circle(34 + ph * 52), with: .color(col.opacity(0.67 * (1 - ph))), lineWidth: 2.2)
                    }
                }
                ctx.fill(circle(80), with: .radialGradient(Gradient(colors: [col.opacity(0.28), .clear]), center: c, startRadius: 0, endRadius: 80))
                let body = CGRect(x: c.x - 46, y: c.y - 46, width: 92, height: 92)
                ctx.fill(Path(roundedRect: body.offsetBy(dx: 0, dy: 5), cornerRadius: 22), with: .color(.black.opacity(0.35)))
                ctx.fill(Path(roundedRect: body, cornerRadius: 22),
                         with: .linearGradient(Gradient(colors: [Color(red: 0.96, green: 0.96, blue: 0.97), Color(red: 0.79, green: 0.80, blue: 0.83)]),
                                               startPoint: body.origin, endPoint: CGPoint(x: body.maxX, y: body.maxY)))
                ctx.fill(circle(21), with: .color(Color(red: 0.89, green: 0.90, blue: 0.92)))
                ctx.stroke(circle(21), with: .color(Color(red: 0.68, green: 0.70, blue: 0.74)), lineWidth: 1.2)
                let br: CGFloat = state == .wait ? 19 - 1.5 * (0.5 + 0.5 * sin(t * 9 * 1.1)) : 19
                ctx.fill(circle(br), with: .radialGradient(Gradient(colors: [col.opacity(0.75), col]), center: c, startRadius: 0, endRadius: br))
                switch state {
                case .wait: ctx.fill(circle(4), with: .color(.white.opacity(0.9)))
                case .ok:
                    var p = Path(); p.move(to: CGPoint(x: c.x - 8, y: c.y)); p.addLine(to: CGPoint(x: c.x - 2, y: c.y + 6)); p.addLine(to: CGPoint(x: c.x + 9, y: c.y - 6))
                    ctx.stroke(p, with: .color(.white), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                case .fail:
                    var p = Path(); p.move(to: CGPoint(x: c.x - 6, y: c.y - 6)); p.addLine(to: CGPoint(x: c.x + 6, y: c.y + 6))
                    p.move(to: CGPoint(x: c.x + 6, y: c.y - 6)); p.addLine(to: CGPoint(x: c.x - 6, y: c.y + 6))
                    ctx.stroke(p, with: .color(.white), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                }
            }
        }
        .frame(width: 220, height: 170)
        .accessibilityHidden(true)
    }
}
