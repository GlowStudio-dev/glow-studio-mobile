import SwiftUI

struct ConnectBridgeView: View {
    @EnvironmentObject var hue: HueStore
    @State private var found: [FoundBridge] = []
    @State private var searching = false
    @State private var ip = ""
    @State private var message: String?
    @State private var pairing = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Glow Studio").font(.largeTitle.bold())
                        Text(String(localized: "for Philips Hue")).foregroundStyle(Theme.accent)
                        Text(String(localized: "Glow Studio talks only to your Hue Bridge on your home network. No account, no cloud."))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
                Section(String(localized: "Hue Bridges on your network")) {
                    if searching { ProgressView() }
                    ForEach(found, id: \.ip) { b in
                        Button { Task { await pair(b.ip) } } label: {
                            LabeledContent(b.name, value: b.ip)
                        }
                    }
                    if !searching && found.isEmpty {
                        Text(String(localized: "No Bridge found. Check that Glow Studio may use the local network: Settings → Privacy & Security → Local Network. You can also type the IP address below – Glow Studio on your PC shows it under Settings."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button(String(localized: "Search again")) { Task { await search() } }.disabled(searching)
                }
                Section(String(localized: "Or enter the IP address")) {
                    TextField("192.168.1.20", text: $ip)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: ip) { _, v in
                            let clean = v.replacingOccurrences(of: ",", with: ".").filter { "0123456789.".contains($0) }
                            if clean != v { ip = clean }
                        }
                    Button(String(localized: "Connect")) { Task { await pair(ip) } }.disabled(ip.isEmpty)
                }
                if let message { Section { Text(message).foregroundStyle(.orange) } }
                Section {
                    Button(String(localized: "Try demo mode")) { hue.startDemo() }
                }
                Section {
                    Text(String(localized: "Glow Studio is made by Hildrehyn and is not an app, product or service from Signify. Philips Hue is a trademark of Signify."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .overlay { if pairing { ProgressView(String(localized: "Press the button on the Bridge …")).padding().background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16)) } }
            .task { await search() }
        }
    }

    private func search() async {
        searching = true
        found = await BridgeDiscovery().scan()
        searching = false
    }

    private func pair(_ ip: String) async {
        pairing = true
        defer { pairing = false }
        // Prøv i 30 sekunder – brukeren trykker på knappen på Bridge i mellomtiden.
        for _ in 0..<15 {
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
