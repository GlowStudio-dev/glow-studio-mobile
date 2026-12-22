import SwiftUI
import VisionKit

struct SettingsView: View {
    @EnvironmentObject var hue: HueStore
    @EnvironmentObject var sync: SyncStore
    @State private var scanningQR = false

    var body: some View {
        NavigationStack {
            Form {
                Section(String(localized: "Hue Bridge")) {
                    if hue.demo {
                        LabeledContent(String(localized: "Demo mode"), value: String(localized: "Simulated Bridge"))
                        Button(String(localized: "End demo mode")) { hue.forget() }
                    } else if let b = hue.bridge {
                        LabeledContent(String(localized: "Connected"), value: b.ip)
                        Button(String(localized: "Forget the connection"), role: .destructive) { hue.forget() }
                    }
                }
                Section {
                    if let p = sync.peer {
                        LabeledContent(String(localized: "PC"), value: p.name)
                        Button(String(localized: "Forget the PC"), role: .destructive) { sync.forget() }
                    } else {
                        Button { scanningQR = true } label: { Label(String(localized: "Connect to PC"), systemImage: "qrcode.viewfinder") }
                            .disabled(!DataScannerViewController.isSupported)
                    }
                    if let s = sync.status { Text(s).font(.footnote).foregroundStyle(.secondary) }
                } header: {
                    Text(String(localized: "Glow Studio on your PC"))
                } footer: {
                    Text(String(localized: "On the PC: Settings → Mobile app → Connect a phone. Scans and the floor plan are sent straight to the PC over your home network, encrypted. Nothing goes via the internet."))
                }
                Section {
                    Text(String(localized: "Glow Studio is made by Hildrehyn and is not an app, product or service from Signify. Philips Hue is a trademark of Signify."))
                        .font(.footnote).foregroundStyle(.secondary)
                    Text(String(localized: "Health warning: some light effects can cause discomfort and, in rare cases, trigger seizures in people with photosensitive epilepsy."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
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
