import SwiftUI

struct ConnectBridgeView: View {
    @EnvironmentObject var hue: HueStore
    @State private var found: [FoundBridge] = []
    @State private var searching = false
    @State private var ip = ""
    @State private var message: String?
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
                            .shadow(color: Theme.accent.opacity(0.6), radius: 30)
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
                            Image(systemName: "button.programmable").font(.system(size: 54)).foregroundStyle(Theme.accent)
                                .symbolEffect(.pulse, isActive: true)
                            Text(String(localized: "Press the button on the Bridge …")).font(.headline).multilineTextAlignment(.center)
                            ProgressView()
                            Button(String(localized: "Cancel")) { pairing = false }.buttonStyle(.bordered)
                        }
                        .padding(28)
                        .glassCard(corner: 28)
                        .padding(40)
                    }
                }
            }
            .task { await search() }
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
