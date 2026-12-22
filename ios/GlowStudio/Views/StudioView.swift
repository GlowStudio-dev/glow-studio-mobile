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
        Form {
            Section {
                Picker(String(localized: "Room"), selection: Binding(get: { room?.id }, set: { roomId = $0; regenerate() })) {
                    ForEach(hue.rooms) { r in Text(r.name).tag(Optional(r.id)) }
                }
                HStack {
                    TextField(String(localized: "e.g. cozy movie night, Christmas, gaming …"), text: $text)
                        .onSubmit(describe)
                    Button(String(localized: "Create"), action: describe).disabled(text.isEmpty)
                }
            } footer: { Text(String(localized: "Describe a mood or pick a style, and Glow Studio creates a scene for the room.")) }

            Section(String(localized: "Style")) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Moods.all) { m in
                            Button { mood = m; harmony = .style; regenerate() } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 3) { ForEach(m.colors.prefix(4), id: \.self) { Circle().fill(Color(hex: $0)).frame(width: 10, height: 10) } }
                                    Text(m.name).font(.caption.bold()).lineLimit(1)
                                }
                                .padding(10).frame(width: 110, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 12).fill(m.id == mood.id ? Theme.accent.opacity(0.35) : Theme.panel))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Picker(String(localized: "Colour harmony"), selection: $harmony) {
                    ForEach(Harmony.allCases) { Text($0.name).tag($0) }
                }
                .onChange(of: harmony) { _, _ in regenerate() }
                if harmony != .style && harmony != .surprise {
                    ColorPicker(String(localized: "Base colour"), selection: $base, supportsOpacity: false)
                        .onChange(of: base) { _, _ in regenerate() }
                }
                LabeledContent(String(localized: "Brightness")) { Slider(value: $brightness, in: 5...100, onEditingChanged: { if !$0 { regenerate() } }) }
                LabeledContent(String(localized: "Variation between lights")) { Slider(value: $variation, in: 0...100, onEditingChanged: { if !$0 { regenerate() } }) }
                Button { seed = UInt64.random(in: 1...UInt64.max / 2); regenerate() } label: { Label(String(localized: "New variant"), systemImage: "dice") }
            }

            if let room {
                Section(String(localized: "Lights")) {
                    LinearGradient(colors: hue.lightsIn(room).compactMap { drafts[$0.id] }.filter(\.on).map { Color(hex: $0.hex) } + [Theme.panel],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(height: 70).clipShape(RoundedRectangle(cornerRadius: 14))
                    ForEach(hue.lightsIn(room)) { l in
                        HStack {
                            Toggle("", isOn: Binding(get: { drafts[l.id]?.on ?? true }, set: { drafts[l.id]?.on = $0; push() })).labelsHidden()
                            ColorPicker(l.name, selection: Binding(get: { Color(hex: drafts[l.id]?.hex ?? "FFFFFF") },
                                                                   set: { drafts[l.id]?.hex = $0.hexString; push() }), supportsOpacity: false)
                        }
                    }
                    Toggle(String(localized: "Show on the lights while I adjust"), isOn: $live)
                        .onChange(of: live) { _, on in if on { hue.preview(drafts) } }
                }
                Section {
                    TextField(String(localized: "Scene name"), text: $name)
                    Button {
                        Task { await save(room) }
                    } label: { Label(saving ? String(localized: "Saving …") : String(localized: "Save scene to Bridge"), systemImage: "square.and.arrow.down") }
                    .disabled(saving || drafts.isEmpty)
                    if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                }
            }
        }
        .onAppear { if drafts.isEmpty { regenerate() } }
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

extension Color {
    var hexString: String {
        let c = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02X%02X%02X", Int(max(0, min(1, r)) * 255), Int(max(0, min(1, g)) * 255), Int(max(0, min(1, b)) * 255))
    }
}
