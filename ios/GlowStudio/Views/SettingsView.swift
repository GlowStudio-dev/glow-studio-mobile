import SwiftUI
import VisionKit

struct SettingsView: View {
    @EnvironmentObject var hue: HueStore
    @EnvironmentObject var sync: SyncStore
    @State private var scanningQR = false
    @State private var remoteBusy = false
    @State private var remoteMessage: String?
    @State private var showPro = false
    @ObservedObject private var pro = ProStore.shared

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    var body: some View {
        NavigationStack {
            List {
                // toppkort: app og Bridge
                Section {
                    HStack(spacing: 14) {
                        Image("AppIcon-Display")
                            .resizable().scaledToFit()
                            .frame(width: 58, height: 58)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.accent.gradient))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Glow Studio").font(.title3.bold())
                            Text(String(localized: "for Philips Hue")).font(.subheadline).foregroundStyle(.secondary)
                            Text(String(localized: "Version \(version)")).font(.caption).foregroundStyle(.tertiary)
                            Text("Glow Studio™ · © 2026 Hildrehyn").font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.vertical, 6)
                }

                Section {
                    Button { showPro = true } label: {
                        row("sparkles", .yellow, "Glow Studio Pro",
                            pro.isPro ? (pro.planName ?? String(localized: "Active")) : String(localized: "Unlock everything"), chevron: true)
                    }
                }

                AppearanceSection()

                Section(String(localized: "Hue Bridge")) {
                    if hue.demo {
                        row("play.circle.fill", .orange, String(localized: "Demo mode"), String(localized: "Simulated Bridge"))
                        NavigationLink { DevicesView() } label: { row("lightbulb.2.fill", .yellow, String(localized: "Devices"), "\(hue.lights.count)") }
                        NavigationLink { EntertainmentAreasView() } label: { row("tv.and.mediabox", .purple, String(localized: "Entertainment areas"), nil) }
                        NavigationLink { LightsAndRoomsView() } label: { row("square.grid.2x2.fill", .indigo, String(localized: "Lights and rooms"), nil) }
                        NavigationLink { LampWizardView() } label: { row("wand.and.stars", .teal, String(localized: "Light settings"), nil) }
                        Button { hue.forget() } label: { row("arrow.right.circle.fill", .blue, String(localized: "End demo mode"), nil) }
                    } else if let b = hue.bridge {
                        row("checkmark.circle.fill", .green, String(localized: "Connected"), ((b.name ?? "").isEmpty ? "" : b.name! + " · ") + b.ip)
                        NavigationLink { DevicesView() } label: {
                            row("lightbulb.2.fill", .yellow, String(localized: "Devices"), "\(hue.lights.count)")
                        }
                        row("square.grid.2x2.fill", .indigo, String(localized: "Rooms"), "\(hue.rooms.filter { !$0.isZone }.count)")
                        NavigationLink { EntertainmentAreasView() } label: {
                            row("tv.and.mediabox", .purple, String(localized: "Entertainment areas"), nil)
                        }
                        NavigationLink { LightsAndRoomsView() } label: { row("square.grid.2x2.fill", .indigo, String(localized: "Lights and rooms"), nil) }
                        NavigationLink { LampWizardView() } label: { row("wand.and.stars", .teal, String(localized: "Light settings"), nil) }
                        Button(role: .destructive) { hue.forget() } label: { row("xmark.circle.fill", .red, String(localized: "Forget the connection"), nil) }
                    }
                }

                if !hue.demo && hue.bridge != nil {
                    Section {
                        ForEach(hue.savedBridges.filter { $0.info.ip != hue.bridge?.ip }) { b in
                            HStack {
                                row("rectangle.connected.to.line.below", .teal, b.title, b.info.ip)
                                Spacer()
                                Button(String(localized: "Switch to")) { Haptics.tap(); hue.switchTo(b) }.buttonStyle(.bordered)
                            }
                            .swipeActions { Button(String(localized: "Forget"), role: .destructive) { hue.forgetSaved(b) } }
                        }
                        if hue.savedBridges.count < maxBridges {
                            Button { hue.addBridge() } label: { row("plus.circle.fill", Theme.accent, String(localized: "Add another Bridge"), nil) }
                        }
                    } header: { Text(String(localized: "Your Bridges (\(hue.savedBridges.count) of \(maxBridges))")) }
                    footer: { Text(hue.savedBridges.count < maxBridges
                        ? String(localized: "For example at the cabin. The Bridge you use now is remembered, and you can switch with one tap.")
                        : String(localized: "You already have \(maxBridges) Bridges. Forget one in Settings before you add a new one.")) }
                }

                if !hue.demo && hue.bridge != nil {
                    Section {
                        if hue.remoteLinked {
                            row(hue.away ? "globe.europe.africa.fill" : "house.fill", hue.away ? .blue : .green,
                                String(localized: "Control from away"),
                                hue.away ? String(localized: "Via your Hue account") : String(localized: "At home now"))
                            Button(role: .destructive) { hue.unlinkRemote() } label: {
                                row("xmark.circle.fill", .red, String(localized: "Turn off control from away"), nil)
                            }
                        } else {
                            Button {
                                guard pro.isPro else { showPro = true; return }
                                Task {
                                    remoteBusy = true
                                    defer { remoteBusy = false }
                                    do { try await hue.linkRemote(); remoteMessage = nil } catch { remoteMessage = error.localizedDescription }
                                }
                            } label: {
                                HStack {
                                    row("globe.europe.africa.fill", .blue, String(localized: "Control from away"), nil, chevron: !remoteBusy)
                                    if remoteBusy { ProgressView() }
                                }
                            }
                            .disabled(remoteBusy || !HueRemote.isConfigured)
                        }
                        if let m = remoteMessage { Text(m).font(.footnote).foregroundStyle(.orange) }
                    } header: {
                        Text(String(localized: "Away from home"))
                    } footer: {
                        Text(String(localized: "Off by default. When you turn it on, you sign in with your own Hue account on Philips’ page, and Glow Studio can control your lights when you’re not home. At home, Glow Studio still talks directly to the Bridge. Music and screen sync only work at home."))
                    }
                }

                Section {
                    AppleHomeSettings()
                } header: {
                    Text(String(localized: "Other lights"))
                }

                Section {
                    if let p = sync.peer {
                        row("desktopcomputer", .teal, String(localized: "PC"), p.name)
                        Button(role: .destructive) { sync.forget() } label: { row("minus.circle.fill", .red, String(localized: "Forget the PC"), nil) }
                    } else {
                        Button { scanningQR = true } label: { row("qrcode.viewfinder", .teal, String(localized: "Connect to PC"), nil, chevron: true) }
                            .disabled(!DataScannerViewController.isSupported)
                    }
                    if let s = sync.status { Text(s).font(.footnote).foregroundStyle(.secondary) }
                } header: {
                    Text(String(localized: "Glow Studio on your PC"))
                } footer: {
                    Text(String(localized: "On the PC: Settings → Mobile app → Connect a phone. Scans and the floor plan are sent straight to the PC over your home network, encrypted. Nothing goes via the internet."))
                }

                Section {
                    Button { Feedback.send(bug: false, demo: hue.demo) } label: { row("lightbulb.fill", .cyan, String(localized: "Suggest a feature"), nil, chevron: true) }
                    Button { Feedback.send(bug: true, demo: hue.demo) } label: { row("ladybug.fill", .pink, String(localized: "Report a bug"), nil, chevron: true) }
                } header: {
                    Text(String(localized: "Feedback"))
                } footer: {
                    Text(String(localized: "Opens an email to the developer with the app version and phone filled in. Nothing is sent until you press Send."))
                }

                Section {
                    NavigationLink {
                        InfoPage(title: String(localized: "Privacy"), symbol: "lock.shield.fill", color: .gray, paragraphs: InfoPage.privacy(remote: hue.remoteLinked))
                    } label: {
                        row("lock.shield.fill", .gray, String(localized: "Privacy"), nil)
                    }
                    NavigationLink {
                        InfoPage(title: String(localized: "Health warning"), symbol: "exclamationmark.triangle.fill", color: .orange, paragraphs: InfoPage.health)
                    } label: {
                        row("exclamationmark.triangle.fill", .orange, String(localized: "Health warning"), nil)
                    }
                } footer: {
                    Text(String(localized: "Glow Studio is made by Hildrehyn and is not an app, product or service from Signify. Philips Hue is a trademark of Signify.")
                         + " " + String(localized: "Hildrehyn alone is responsible for Glow Studio."))
                }
            }
            .glowPage()
            .navigationTitle(String(localized: "Settings"))
            .sheet(isPresented: $showPro) { ProView() }
            .sheet(isPresented: $scanningQR) {
                QRScanner { text in
                    scanningQR = false
                    Task { _ = await sync.pair(with: text) }
                }
                .ignoresSafeArea()
            }
        }
    }

    private func row(_ symbol: String, _ color: Color, _ title: String, _ value: String?, chevron: Bool = false) -> some View {
        HStack(spacing: 12) {
            IconBadge(symbol: symbol, color: color)
            Text(title).foregroundStyle(.primary)
            Spacer()
            if let value { Text(value).foregroundStyle(.secondary).lineLimit(1) }
            if chevron { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
        }
    }
}

/// Leser QR-koden fra PC-appen med VisionKit.
struct QRScanner: UIViewControllerRepresentable {
    var prefix = "glowstudio://"          // «HUE:» for QR-koden på Hue-produkter
    var onFound: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
                                           isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        try? vc.startScanning()
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(prefix, onFound) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onFound: (String) -> Void
        let prefix: String
        private var done = false
        init(_ p: String, _ f: @escaping (String) -> Void) { prefix = p; onFound = f }

        func dataScanner(_ s: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in items {
                if case let .barcode(code) = item, let text = code.payloadStringValue, text.uppercased().hasPrefix(prefix.uppercased()), !done {
                    done = true
                    s.stopScanning()
                    onFound(text)
                }
            }
        }
    }
}

/// Hel tekst for personvern og helseadvarsel (åpnes fra Innstillinger).
struct InfoPage: View {
    let title: String
    let symbol: String
    let color: Color
    let paragraphs: [(String, String)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                IconBadge(symbol: symbol, color: color).scaleEffect(1.4).padding(.leading, 6).padding(.top, 8)
                ForEach(paragraphs.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(paragraphs[i].0).font(.headline)
                        Text(paragraphs[i].1).font(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).glassCard(corner: 18)
                }
            }
            .padding(16)
        }
        .glowPage()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    static func privacy(remote: Bool) -> [(String, String)] {
        [
            (String(localized: "No account, no cloud"),
             String(localized: "Glow Studio talks directly to your Hue Bridge on your home network. You don’t need an account, and nothing about you or your home is sent to us or anyone else. There are no ads and no tracking.")),
            (String(localized: "Control from away"),
             remote ? String(localized: "You have turned on control from away. When you are not home, commands go through Philips Hue’s own servers with your Hue account, exactly as in the Hue app. You can turn it off at any time under Settings.")
                    : String(localized: "Off. If you turn it on, commands go through Philips Hue’s own servers with your Hue account only when you are away from home.")),
            (String(localized: "Microphone"),
             String(localized: "Only used while music sync is on. The sound is analysed in memory a few milliseconds at a time – nothing is recorded, stored or sent.")),
            (String(localized: "Camera and 3D scans"),
             String(localized: "Room scans and photos of walls and floors stay on your phone. They are only sent to Glow Studio on your PC if you connect it yourself, directly over your home network and encrypted.")),
            (String(localized: "Apple Home"),
             String(localized: "If you turn on lights from Apple Home, Glow Studio reads and controls them on your phone. Nothing leaves your phone.")),
            (String(localized: "Stored on the phone"),
             String(localized: "The Bridge key and the Hue account login are kept in the iPhone keychain. Your floor plan and settings are stored in the app and are deleted if you delete the app.")),
        ]
    }

    static var health: [(String, String)] {
        [
            (String(localized: "Flashing light"),
             String(localized: "Some light effects and music sync change colour and brightness quickly. This can cause discomfort and, in rare cases, trigger seizures in people with photosensitive epilepsy.")),
            (String(localized: "What Glow Studio does"),
             String(localized: "Music sync never uses strobe: colours change at most about three times a second, and the brightness moves in small steps.")),
            (String(localized: "Take care"),
             String(localized: "Stop the effect at once if you or anyone in the room feels unwell, dizzy or gets a headache. Do not use flashing effects if someone in the room has epilepsy or is sensitive to light, and be careful with children present.")),
        ]
    }
}

/// Alle lamper, rom for rom – med av/på og «blink», som Enheter i Hue-appen.
struct DevicesView: View {
    @EnvironmentObject var hue: HueStore

    var body: some View {
        List {
            ForEach(hue.rooms.filter { !$0.isZone }) { r in
                Section(r.name) {
                    ForEach(hue.lightsIn(r)) { l in
                        HStack(spacing: 12) {
                            LightGlyph(symbol: Symbols.light(l.archetype), on: l.on, color: l.color, size: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l.name)
                                Text(l.on ? "\(Int(l.brightness.rounded())) %" : String(localized: "Off")).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button { Haptics.tap(); hue.identify(l.id) } label: { Image(systemName: "dot.radiowaves.left.and.right") }
                                .buttonStyle(.bordered).accessibilityLabel(String(localized: "Blink to find"))
                            GlowSwitch(on: l.on) { _ in hue.toggleLight(l.id) }
                        }
                    }
                }
            }
        }
        .glowPage()
        .navigationTitle(String(localized: "Devices"))
    }
}

/// Underholdningsområdene på Bridgen (brukes av musikksynk, Hue Sync og spill).
struct EntertainmentAreasView: View {
    @EnvironmentObject var hue: HueStore
    @State private var areas: [(id: String, name: String, lights: Int, active: Bool)] = []
    @State private var loading = true

    var body: some View {
        List {
            if loading { ProgressView() }
            else if areas.isEmpty {
                Text(String(localized: "No entertainment areas yet. Glow Studio makes one by itself the first time you start music sync in a room."))
                    .foregroundStyle(.secondary)
            }
            ForEach(areas, id: \.id) { a in
                HStack(spacing: 12) {
                    IconBadge(symbol: "tv.and.mediabox", color: a.active ? .green : .purple, size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.name)
                        Text(String(localized: "\(a.lights) lights") + (a.active ? " · " + String(localized: "In use") : ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .swipeActions {
                    if a.name.hasPrefix("Glow") {
                        Button(role: .destructive) {
                            Task { try? await hue.client?.delete("entertainment_configuration", a.id); await load() }
                        } label: { Label(String(localized: "Delete"), systemImage: "trash") }
                    }
                }
            }
        }
        .glowPage()
        .navigationTitle(String(localized: "Entertainment areas"))
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        loading = true; defer { loading = false }
        guard let c = hue.client, !hue.demo else {
            areas = hue.demo ? [("e1", "Glow · " + (hue.rooms.first?.name ?? "Living room"), 4, false)] : []
            return
        }
        let list = (try? await c.get("entertainment_configuration")) ?? []
        areas = list.map { o in
            let name = (o["metadata"] as? [String: Any])?["name"] as? String ?? "?"
            let n = (o["light_services"] as? [Any])?.count ?? (o["channels"] as? [Any])?.count ?? 0
            return (o["id"] as? String ?? "", name, n, (o["status"] as? String) == "active")
        }
    }
}


/// Ferdig utfylt e-post til utvikleren – ingenting sendes før brukeren selv trykker Send.
@MainActor
enum Feedback {
    static let email = "hildrehyn@gmail.com"

    static func send(bug: Bool, demo: Bool) {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let subject = (bug ? String(localized: "Bug in Glow Studio") : String(localized: "Idea for Glow Studio")) + " \(ver) (iOS)"
        let intro = bug ? String(localized: "What happened, and what did you expect? Steps to reproduce help a lot.")
                        : String(localized: "What would you like to see in Glow Studio?")
        var sys = utsname(); uname(&sys)
        let model = withUnsafePointer(to: &sys.machine) { $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) } }
        let plan = (ProStore.shared.isPro ? "Pro" : String(localized: "Free")) + (demo ? " (demo)" : "")
        let body = intro + "\n\n\n\n---\n" + [
            "Glow Studio \(ver) (\(build)) · \(plan)",
            "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion) · \(model)",
            String(localized: "Language") + ": " + (Locale.preferredLanguages.first ?? "?"),
        ].joined(separator: "\n")
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = email
        c.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: body)]
        guard let url = c.url else { return }
        UIApplication.shared.open(url) { ok in
            if !ok { UIPasteboard.general.string = email }
        }
    }
}
