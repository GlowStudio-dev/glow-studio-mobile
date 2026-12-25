import SwiftUI

/// «Legg til lamper» og «Legg til tilbehør» – som pluss-knappen i Hue-appen.
/// Bridge søker i ca. ett minutt; nye enheter dukker opp i listen mens den leter, og du kan gi dem navn og rom med en gang.
struct AddDevicesView: View {
    enum Kind: String, Identifiable { case lights, accessory; var id: String { rawValue } }
    @EnvironmentObject var hue: HueStore
    @Environment(\.dismiss) private var dismiss
    let kind: Kind

    @State private var serial = ""
    @State private var searching = false
    @State private var secondsLeft = 0
    @State private var baseline: Set<String>? = nil
    @State private var found: [Extras.NewDevice] = []
    @State private var note: String?
    @State private var confirmTouch = false
    @State private var poll: Task<Void, Never>?
    @State private var scanned: [Extras.HueQR] = []
    @State private var scanning = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, t in
                        HStack(alignment: .top, spacing: 12) {
                            Text("\(i + 1)").font(.footnote.bold()).frame(width: 24, height: 24)
                                .background(Theme.accent.opacity(0.25), in: Circle())
                            Text(t).font(.subheadline)
                        }
                    }
                } header: { Text(String(localized: "How to")) }

                // QR-koden på produktet (eller i batterirommet på brytere) – som i Hue-appen. Skann gjerne flere.
                Section {
                    Button { scanning = true } label: {
                        Label(String(localized: "Scan QR code"), systemImage: "qrcode.viewfinder").font(.headline)
                    }
                    ForEach(scanned) { q in
                        HStack {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            Text(q.serial.map { String(localized: "Serial number") + " " + $0 } ?? String(localized: "QR code read"))
                            Spacer()
                            Button { scanned.removeAll { $0.id == q.id } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                                .buttonStyle(.plain)
                        }
                        .font(.subheadline)
                    }
                } footer: { Text(String(localized: "The QR code is on the product, on the box or inside the battery compartment. Scan all the products you want to add, then start the search.")) }

                if kind == .lights {
                    Section {
                        TextField(String(localized: "Serial number (optional), e.g. A1B2C3"), text: $serial)
                            .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    } footer: { Text(String(localized: "Only needed if the Bridge doesn’t find the light by itself: 6 characters on the light or the box.")) }
                }

                Section {
                    Button { start() } label: {
                        HStack {
                            if searching { ProgressView().padding(.trailing, 6) }
                            Text(searching ? String(localized: "Searching … \(secondsLeft) s") : String(localized: "Start search"))
                                .font(.headline)
                            Spacer()
                            Image(systemName: "dot.radiowaves.left.and.right")
                        }
                    }
                    .disabled(searching)
                }

                Section {
                    if found.isEmpty {
                        Text(searching ? String(localized: "Nothing found yet – keep the device close to the Bridge.")
                                       : String(localized: "New devices show up here."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(found) { d in NewDeviceRow(device: d) }
                } header: { Text(String(localized: "Found")) }

                if kind == .lights {
                    Section {
                        Button("Touchlink") { confirmTouch = true }
                    } footer: { Text(String(localized: "Bridge can’t find a light? Search for new lights – you can type the serial number (6 characters on the light or box). Touchlink resets a light standing right next to the Bridge, e.g. a used light or one that belonged to another system.")) }
                }
                if let note { Section { Text(note).font(.footnote) } }
            }
            .glowPage()
            .navigationTitle(kind == .lights ? String(localized: "Add lights") : String(localized: "Add accessories"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Done")) { dismiss() } } }
            .confirmationDialog("Touchlink", isPresented: $confirmTouch, titleVisibility: .visible) {
                Button(String(localized: "Start Touchlink")) {
                    Task {
                        do { try await hue.touchlink(); note = String(localized: "Touchlink sent. When the light has blinked, search for new lights.") }
                        catch { note = error.localizedDescription }
                    }
                }
            } message: { Text(String(localized: "Hold the light right next to the Bridge (under 30 cm) and switch it on. The light blinks and is reset. Continue?")) }
            .onDisappear { poll?.cancel() }
            .sheet(isPresented: $scanning) {
                NavigationStack {
                    QRScanner(prefix: "HUE:") { text in
                        if let q = Extras.parseHueQR(text), !scanned.contains(where: { $0.id == q.id }) { scanned.append(q); Haptics.success() }
                        scanning = false
                    }
                    .ignoresSafeArea()
                    .navigationTitle(String(localized: "Scan QR code")).navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel")) { scanning = false } } }
                }
            }
        }
    }

    private var steps: [String] {
        kind == .lights ? [
            String(localized: "Screw in or plug in the light and switch the power on (wall switch on)."),
            String(localized: "Keep it within a few metres of the Bridge or another Hue light."),
            String(localized: "Tap Start search. The Bridge looks for about a minute."),
        ] : [
            String(localized: "Remove the battery tab, or put in batteries."),
            String(localized: "Press and hold the setup button (on the back, or the On button on a dimmer switch) until the light blinks orange."),
            String(localized: "Tap Start search and keep the accessory close to the Bridge."),
        ]
    }

    private func start() {
        note = nil
        searching = true
        secondsLeft = 60
        poll?.cancel()
        poll = Task {
            if baseline == nil { baseline = await hue.deviceIds() }
            do { try await hue.searchLights(serials: kind == .lights ? Extras.serials(serial) : [], qr: scanned) }
            catch { note = error.localizedDescription; searching = false; return }
            while secondsLeft > 0 && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                secondsLeft = max(0, secondsLeft - 3)
                let now = await hue.newDevices(since: baseline ?? [])
                if now.map(\.id) != found.map(\.id) { withAnimation { found = now } ; Haptics.success() }
            }
            searching = false
            if found.isEmpty {
                note = kind == .lights
                    ? String(localized: "No new lights found. Check that the power is on, try the serial number, or Touchlink.")
                    : String(localized: "No new accessories found. Hold the setup button until it blinks orange, and search again.")
            }
            await hue.refresh()
        }
    }
}

/// En nyfunnet enhet: gi navn, og (for lamper) velg rom.
private struct NewDeviceRow: View {
    @EnvironmentObject var hue: HueStore
    let device: Extras.NewDevice
    @State private var name = ""
    @State private var roomId = ""
    @State private var saved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: device.isLight ? "lightbulb.fill" : "switch.2").foregroundStyle(Theme.accent)
                Text(device.product).font(.subheadline.weight(.semibold))
                Spacer()
                if saved { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
            }
            TextField(String(localized: "Name"), text: $name).textFieldStyle(.roundedBorder)
            if device.isLight {
                Picker(String(localized: "Room"), selection: $roomId) {
                    Text("–").tag("")
                    ForEach(hue.rooms.filter { !$0.isZone }) { Text($0.name).tag($0.id) }
                }
            }
            Button(String(localized: "Save")) {
                Task {
                    await hue.setupNewDevice(device, name: name, roomId: roomId.isEmpty ? nil : roomId)
                    saved = true; Haptics.success()
                }
            }
            .buttonStyle(.borderedProminent).tint(Theme.accent)
            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.vertical, 4)
        .onAppear { if name.isEmpty { name = device.name } }
    }
}
