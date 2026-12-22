import SwiftUI

struct ScenesView: View {
    @EnvironmentObject var hue: HueStore
    @State private var part = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $part) {
                    Text(String(localized: "Scenes")).tag(0)
                    Text(String(localized: "Scene studio")).tag(1)
                    Text(String(localized: "Scene templates")).tag(2)
                }
                .pickerStyle(.segmented).padding(.horizontal).padding(.bottom, 8)
                switch part {
                case 1: StudioView()
                case 2: TemplatesView()
                default: sceneList
                }
            }
            .navigationTitle(String(localized: "Scenes"))
        }
    }

    private var sceneList: some View {
        List {
            ForEach(hue.rooms) { room in
                let scenes = hue.scenes.filter { $0.groupId == room.id }
                if !scenes.isEmpty {
                    Section(room.name) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(scenes) { s in
                                    Button { hue.recall(s) } label: { SceneTile(scene: s) }
                                        .contextMenu {
                                            Button(role: .destructive) { Task { await hue.deleteScene(s) } } label: {
                                                Label(String(localized: "Delete scene"), systemImage: "trash")
                                            }
                                        }
                                }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                    }
                }
            }
        }
        .refreshable { await hue.refresh() }
    }
}

struct SceneTile: View {
    let scene: HueScene
    var body: some View {
        Text(scene.name).font(.subheadline.bold()).foregroundStyle(.white).shadow(radius: 3)
            .frame(width: 130, height: 72, alignment: .bottomLeading).padding(10)
            .background(LinearGradient(colors: scene.colors.count > 1 ? scene.colors : scene.colors + scene.colors,
                                       startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 14))
    }
}
