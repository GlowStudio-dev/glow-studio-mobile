import SwiftUI

struct ScenesView: View {
    @EnvironmentObject var hue: HueStore

    var body: some View {
        NavigationStack {
            List {
                ForEach(hue.rooms) { room in
                    let scenes = hue.scenes.filter { $0.groupId == room.id }
                    if !scenes.isEmpty {
                        Section(room.name) {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    ForEach(scenes) { s in
                                        Button { hue.recall(s) } label: {
                                            Text(s.name).font(.subheadline.bold()).foregroundStyle(.white)
                                                .frame(width: 130, height: 72, alignment: .bottomLeading).padding(10)
                                                .background(LinearGradient(colors: s.colors, startPoint: .leading, endPoint: .trailing),
                                                            in: RoundedRectangle(cornerRadius: 14))
                                        }
                                    }
                                }
                            }
                            .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                        }
                    }
                }
            }
            .navigationTitle(String(localized: "Scenes"))
            .refreshable { await hue.refresh() }
        }
    }
}
