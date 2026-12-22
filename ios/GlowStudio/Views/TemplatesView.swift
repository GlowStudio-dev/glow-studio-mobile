import SwiftUI

/// Scenemaler: fargepaletter du kan bruke på et rom med én gang eller lagre som scene.
struct TemplatesView: View {
    @EnvironmentObject var hue: HueStore
    @State private var roomId: String?
    @State private var message: String?
    private var room: HueRoom? { hue.rooms.first { $0.id == roomId } ?? hue.rooms.first }

    var body: some View {
        List {
            Picker(String(localized: "Room"), selection: Binding(get: { room?.id }, set: { roomId = $0 })) {
                ForEach(hue.rooms) { r in Text(r.name).tag(Optional(r.id)) }
            }
            if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            ForEach(Moods.all) { m in
                VStack(alignment: .leading, spacing: 8) {
                    LinearGradient(colors: m.colors.map { Color(hex: $0) }, startPoint: .leading, endPoint: .trailing)
                        .frame(height: 54).clipShape(RoundedRectangle(cornerRadius: 12))
                    Text(m.name).font(.headline)
                    Text(m.desc).font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button(String(localized: "Use now")) { apply(m, save: false) }.buttonStyle(.borderedProminent)
                        Button(String(localized: "Save as scene")) { apply(m, save: true) }.buttonStyle(.bordered)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func apply(_ m: Mood, save: Bool) {
        guard let room else { return }
        let drafts = Generator.generate(lights: hue.lightsIn(room), harmony: .style, mood: m, brightness: 60, variation: 30,
                                        seed: UInt64(abs(m.id.hashValue)))
        if save {
            Task {
                do {
                    try await hue.saveScene(name: m.name, room: room, drafts: drafts, activate: true)
                    message = String(localized: "Saved to the Bridge. The scene also shows up in the Hue app.")
                } catch { message = error.localizedDescription }
            }
        } else {
            hue.preview(drafts)
        }
    }
}
