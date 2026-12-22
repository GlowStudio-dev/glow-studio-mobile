import SwiftUI

/// Scener: lag nye i studioet eller fra maler, og bruk de du har – sortert per rom.
struct ScenesView: View {
    @EnvironmentObject var hue: HueStore
    @State private var path: [String] = UserDefaults.standard.string(forKey: "GlowSub").map { [$0] } ?? []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(spacing: 12) {
                        NavigationLink(value: "studio") {
                            CreateCard(symbol: "wand.and.stars", title: String(localized: "Scene studio"),
                                       text: String(localized: "Describe a mood"), colors: [Theme.accent, .pink])
                        }
                        NavigationLink(value: "templates") {
                            CreateCard(symbol: "swatchpalette.fill", title: String(localized: "Scene templates"),
                                       text: String(localized: "\(Moods.all.count) ready-made"), colors: [.orange, .yellow])
                        }
                    }
                    .buttonStyle(PressableStyle())

                    ForEach(hue.rooms) { room in
                        let scenes = hue.scenes.filter { $0.groupId == room.id }
                        if !scenes.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 8) {
                                    Image(systemName: Symbols.room(room.archetype, zone: room.isZone)).foregroundStyle(.secondary)
                                    Text(room.name).font(.title3.bold())
                                }
                                .padding(.horizontal, 4)
                                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                                    ForEach(scenes) { s in
                                        Button { withAnimation { hue.recall(s) } } label: { SceneCard(scene: s) }
                                            .buttonStyle(PressableStyle())
                                            .contextMenu {
                                                Button(role: .destructive) { Task { await hue.deleteScene(s) } } label: {
                                                    Label(String(localized: "Delete scene"), systemImage: "trash")
                                                }
                                            }
                                    }
                                }
                            }
                        }
                    }
                    if hue.scenes.isEmpty {
                        Text(String(localized: "No scenes yet. Make one in the scene studio."))
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 30)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 30)
            }
            .glowPage(hue.glowColors)
            .navigationTitle(String(localized: "Scenes"))
            .navigationDestination(for: String.self) { v in
                if v == "templates" { TemplatesView() } else { StudioView() }
            }
            .refreshable { await hue.refresh() }
        }
    }
}

/// Stort kort for å lage noe nytt.
struct CreateCard: View {
    let symbol: String
    let title: String
    let text: String
    let colors: [Color]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            Spacer(minLength: 4)
            Text(title).font(.headline).foregroundStyle(.white)
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
        .glassCard()
    }
}

/// Liten scenefliser (brukes i widget-lignende rader).
struct SceneTile: View {
    let scene: HueScene
    var body: some View { SceneCard(scene: scene).frame(width: 150) }
}
