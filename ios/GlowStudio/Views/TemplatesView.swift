import SwiftUI

/// Scenemaler: fargepaletter du kan bruke på et rom med én gang eller lagre som scene.
struct TemplatesView: View {
    @EnvironmentObject var hue: HueStore
    @State private var roomId: String?
    @State private var message: String?
    private var room: HueRoom? { hue.rooms.first { $0.id == roomId } ?? hue.rooms.first }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(hue.rooms) { r in
                            Button { roomId = r.id } label: {
                                Label(r.name, systemImage: Symbols.room(r.archetype, zone: r.isZone))
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 14).padding(.vertical, 9)
                                    .glassCard(tint: r.id == room?.id ? Theme.accent.opacity(0.45) : nil, corner: 18)
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                }
                if let message {
                    Label(message, systemImage: "checkmark.circle.fill").font(.footnote).foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(Moods.all) { m in
                        VStack(alignment: .leading, spacing: 0) {
                            LinearGradient(colors: m.colors.map { Color(hex: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing)
                                .frame(height: 92)
                                .overlay(alignment: .bottomLeading) {
                                    Text(m.name).font(.headline).foregroundStyle(.white).shadow(radius: 4).padding(10)
                                }
                            VStack(alignment: .leading, spacing: 10) {
                                Text(m.desc).font(.caption).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
                                HStack(spacing: 8) {
                                    Button { apply(m, save: false) } label: {
                                        Image(systemName: "play.fill").frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    Button { apply(m, save: true) } label: {
                                        Image(systemName: "square.and.arrow.down").frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.bordered)
                                }
                                .controlSize(.small)
                            }
                            .padding(10)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .glassCard(corner: 20)
                    }
                }
                Text(String(localized: "▶ uses the template now · ↓ saves it as a scene on the Bridge"))
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 30)
        }
        .glowPage(hue.glowColors)
        .navigationTitle(String(localized: "Scene templates"))
        .navigationBarTitleDisplayMode(.inline)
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
