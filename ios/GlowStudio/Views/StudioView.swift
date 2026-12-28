import SwiftUI

/// Scenestudio: beskriv en stemning eller velg en stil – appen lager en scene du kan justere og lagre på Bridge.
struct StudioView: View {
    @EnvironmentObject var hue: HueStore
    @State private var roomId: String?
    @State private var text = ""
    @State private var mood = Moods.all[0]
    @State private var harmony: Harmony = .style
    @State private var base = Color(hex: "7C6CFF")
    @State private var brightness = 60.0
    @State private var variation = 40.0
    @State private var seed = UInt64.random(in: 1...UInt64.max / 2)
    @State private var drafts: [String: Draft] = [:]
    @State private var live = false
    @State private var name = ""
    @State private var saving = false
    @State private var message: String?

    private var room: HueRoom? { hue.rooms.first { $0.id == roomId } ?? hue.rooms.first }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                preview
                roomChips
                // beskriv stemningen
                HStack(spacing: 10) {
                    Image(systemName: "text.bubble").foregroundStyle(.secondary)
                    TextField(String(localized: "e.g. cozy movie night, Christmas, gaming …"), text: $text)
                        .onSubmit(describe)
                        .submitLabel(.go)
                    Button(action: describe) {
                        Image(systemName: "arrow.up.circle.fill").font(.title2)
                    }
                    .disabled(text.isEmpty)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .glassCard(corner: 18)

                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle(text: String(localized: "Style"))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Moods.all) { m in
                                Button { mood = m; harmony = .style; regenerate() } label: { MoodChip(mood: m, selected: m.id == mood.id && harmony == .style) }
                                    .buttonStyle(PressableStyle())
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                VStack(spacing: 14) {
                    Picker(String(localized: "Colour harmony"), selection: $harmony) {
                        ForEach(Harmony.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onChange(of: harmony) { _, _ in regenerate() }
                    if harmony != .style && harmony != .surprise {
                        ColorPicker(String(localized: "Base colour"), selection: $base, supportsOpacity: false)
                            .onChange(of: base) { _, _ in regenerate() }
                    }
                    sliderRow(String(localized: "Brightness"), "sun.max.fill", $brightness, 5...100)
                    sliderRow(String(localized: "Variation between lights"), "circle.hexagongrid.fill", $variation, 0...100)
                    Button { seed = UInt64.random(in: 1...UInt64.max / 2); regenerate() } label: {
                        Label(String(localized: "New variant"), systemImage: "dice.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(16)
                .glassCard()

                if let room {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionTitle(text: String(localized: "Lights"))
                        VStack(spacing: 0) {
                            ForEach(hue.lightsIn(room)) { l in
                                HStack(spacing: 12) {
                                    ColorPicker("", selection: Binding(get: { Color(hex: drafts[l.id]?.hex ?? "FFFFFF") },
                                                                       set: { drafts[l.id]?.hex = $0.hexString; push() }), supportsOpacity: false)
                                        .labelsHidden()
                                    Text(l.name).lineLimit(1)
                                    Spacer()
                                    Toggle("", isOn: Binding(get: { drafts[l.id]?.on ?? true }, set: { drafts[l.id]?.on = $0; push() })).labelsHidden()
                                }
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                if l.id != hue.lightsIn(room).last?.id { Divider().padding(.leading, 56) }
                            }
                        }
                        .glassCard()
                    }

                    VStack(spacing: 12) {
                        TextField(String(localized: "Scene name"), text: $name)
                            .font(.headline)
                            .padding(.horizontal, 14).padding(.vertical, 12)
                            .glassCard(corner: 16)
                        Button {
                            Task { await save(room) }
                        } label: {
                            Label(saving ? String(localized: "Saving …") : String(localized: "Save scene to Bridge"), systemImage: "square.and.arrow.down.fill")
                                .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(saving || drafts.isEmpty)
                        if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 30)
        }
        .glowPage(previewColors)
        .navigationTitle(String(localized: "Scene studio"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if drafts.isEmpty { regenerate() } }
    }

    private var previewColors: [Color] {
        guard let room else { return [] }
        return hue.lightsIn(room).compactMap { drafts[$0.id] }.filter(\.on).map { Color(hex: $0.hex) }
    }

    /// Stor forhåndsvisning av scenen, med navn og «vis på lampene».
    private var preview: some View {
        let cols = previewColors.isEmpty ? [Theme.accent, .pink] : previewColors
        return ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: cols.count > 1 ? cols : cols + cols, startPoint: .topLeading, endPoint: .bottomTrailing)
            HStack(spacing: -10) {
                ForEach(Array(cols.prefix(7).enumerated()), id: \.offset) { _, c in
                    Circle().fill(c).frame(width: 34, height: 34).overlay(Circle().stroke(.white.opacity(0.6), lineWidth: 2)).shadow(radius: 4)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(14)
            LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 8) {
                Text(name.isEmpty ? mood.name : name).font(.title2.bold()).foregroundStyle(.white).lineLimit(1)
                Toggle(isOn: $live) {
                    Label(String(localized: "Show on the lights"), systemImage: "lightbulb.led.fill").font(.subheadline.weight(.medium))
                }
                .toggleStyle(.button)
                .tint(.white)
                .onChange(of: live) { _, on in if on { hue.preview(drafts) } }
            }
            .padding(16)
        }
        .frame(height: 190)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.white.opacity(0.15)))
        .shadow(color: cols[0].opacity(0.35), radius: 24, y: 8)
        .animation(.easeInOut(duration: 0.4), value: cols.map(\.description))
    }

    private var roomChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(hue.rooms) { r in
                    Button { roomId = r.id; regenerate() } label: {
                        Label(r.name, systemImage: Symbols.room(r.archetype, zone: r.isZone))
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .glassCard(tint: r.id == room?.id ? Theme.accent.opacity(0.45) : nil, corner: 18)
                    }
                    .buttonStyle(PressableStyle())
                }
            }
        }
    }

    private func sliderRow(_ title: String, _ symbol: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol).font(.subheadline).foregroundStyle(.secondary)
            Slider(value: value, in: range, onEditingChanged: { if !$0 { regenerate() } })
        }
    }

    private func describe() {
        if let m = Generator.moodFromText(text) { mood = m; harmony = .style }
        seed = UInt64.random(in: 1...UInt64.max / 2)
        regenerate()
        if !text.isEmpty { name = String(text.prefix(32)).capitalized }
    }

    private func regenerate() {
        guard let room else { return }
        drafts = Generator.generate(lights: hue.lightsIn(room), harmony: harmony, mood: mood, base: base.hexString,
                                    brightness: brightness, variation: variation, seed: seed)
        if text.isEmpty { name = Generator.suggestName(drafts, seed: seed) }
        push()
    }

    private func push() { if live { hue.preview(drafts) } }

    private func save(_ room: HueRoom) async {
        saving = true
        defer { saving = false }
        do {
            try await hue.saveScene(name: name, room: room, drafts: drafts, activate: true)
            message = String(localized: "Saved to the Bridge. The scene also shows up in the Hue app.")
        } catch { message = error.localizedDescription }
    }
}

/// Stil-brikke med fargene i stemningen.
struct MoodChip: View {
    let mood: Mood
    var selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LinearGradient(colors: mood.colors.map { Color(hex: $0) }, startPoint: .leading, endPoint: .trailing)
                .frame(height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(mood.name).font(.caption.weight(.semibold)).lineLimit(1)
        }
        .padding(8)
        .frame(width: 112, alignment: .leading)
        .glassCard(tint: selected ? Theme.accent.opacity(0.4) : nil, corner: 16)
    }
}

extension Color {
    var hexString: String {
        let c = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02X%02X%02X", Int(max(0, min(1, r)) * 255), Int(max(0, min(1, g)) * 255), Int(max(0, min(1, b)) * 255))
    }
}
