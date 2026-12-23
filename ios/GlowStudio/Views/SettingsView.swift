import SwiftUI
import VisionKit

struct SettingsView: View {
    @EnvironmentObject var hue: HueStore
    @EnvironmentObject var sync: SyncStore
    @State private var scanningQR = false
    @State private var remoteBusy = false
    @State private var remoteMessage: String?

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
                        }
                    }
                    .padding(.vertical, 6)
                }

                Section(String(localized: "Hue Bridge")) {
                    if hue.demo {
                        row("play.circle.fill", .orange, String(localized: "Demo mode"), String(localized: "Simulated Bridge"))
                        Button { hue.forget() } label: { row("arrow.right.circle.fill", .blue, String(localized: "End demo mode"), nil) }
                    } else if let b = hue.bridge {
                        row("checkmark.circle.fill", .green, String(localized: "Connected"), b.ip)
                        row("lightbulb.2.fill", .yellow, String(localized: "Lights"), "\(hue.lights.count)")
                        row("square.grid.2x2.fill", .indigo, String(localized: "Rooms"), "\(hue.rooms.filter { !$0.isZone }.count)")
                        Button(role: .destructive) { hue.forget() } label: { row("xmark.circle.fill", .red, String(localized: "Forget the connection"), nil) }
                    }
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
                    row("lock.shield.fill", .gray, String(localized: "Privacy"),
                        hue.remoteLinked ? String(localized: "Hue account only when away") : String(localized: "No account, no cloud"))
                    row("exclamationmark.triangle.fill", .orange, String(localized: "Health warning"), nil)
                    Text(String(localized: "Health warning: some light effects can cause discomfort and, in rare cases, trigger seizures in people with photosensitive epilepsy."))
                        .font(.footnote).foregroundStyle(.secondary)
                } footer: {
                    Text(String(localized: "Glow Studio is made by Hildrehyn and is not an app, product or service from Signify. Philips Hue is a trademark of Signify."))
                }
            }
            .glowPage()
            .navigationTitle(String(localized: "Settings"))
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
    var onFound: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
                                           isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        try? vc.startScanning()
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFound) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onFound: (String) -> Void
        private var done = false
        init(_ f: @escaping (String) -> Void) { onFound = f }

        func dataScanner(_ s: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in items {
                if case let .barcode(code) = item, let text = code.payloadStringValue, text.hasPrefix("glowstudio://"), !done {
                    done = true
                    s.stopScanning()
                    onFound(text)
                }
            }
        }
    }
}
