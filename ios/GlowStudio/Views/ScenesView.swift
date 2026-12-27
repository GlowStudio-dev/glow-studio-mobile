import SwiftUI

/// Scener: lag nye i studioet eller fra maler, og bruk de du har – sortert per rom.
struct ScenesView: View {
    @EnvironmentObject var hue: HueStore
    @State private var path: [String] = UserDefaults.standard.string(forKey: "GlowSub").map { [$0] } ?? []
    @State private var fixing: String?
    @State private var fixedMessage: String?
    @State private var query = ""
    @State private var editing: HueScene?
    @State private var renaming: HueScene?
    @State private var importing = false
    @AppStorage("GlowKeepAlike") private var keepAlike = true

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

                    if !keepAlike && !hue.sceneConflicts.isEmpty { conflicts }
                    if let m = fixedMessage {
                        // feil vises som feil (oransje), ikke med grønn hake
                        if m.hasPrefix("⚠︎ ") { Label(String(m.dropFirst(2)), systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange) }
                        else { Label(m, systemImage: "checkmark.circle.fill").font(.footnote).foregroundStyle(.green) }
                    }

                    ForEach(hue.rooms) { room in
                        let q = query.trimmingCharacters(in: .whitespaces)
                        let scenes = hue.scenes.filter { $0.groupId == room.id && (q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) || room.name.localizedCaseInsensitiveContains(q)) }
                        if !scenes.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 8) {
                                    Image(systemName: Symbols.room(room.archetype, zone: room.isZone)).foregroundStyle(.secondary)
                                    Text(room.name).font(.title3.bold())
                                }
                                .padding(.horizontal, 4)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 320), spacing: 10)], spacing: 10) {
                                    ForEach(scenes) { s in
                                        Button { withAnimation { hue.recall(s) } } label: { SceneCard(scene: s) }
                                            .buttonStyle(PressableStyle())
                                            .contextMenu { SceneMenuItems(scene: s, editing: $editing, renaming: $renaming, note: $fixedMessage) }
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
            .searchable(text: $query, prompt: String(localized: "Search scenes …"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { importing = true } label: { Image(systemName: "square.and.arrow.down") }
                        .accessibilityLabel(String(localized: "Import scene"))
                }
            }
            .sheet(isPresented: $importing) { ImportSceneSheet() }
            .sceneSheets(editing: $editing, renaming: $renaming, note: $fixedMessage)
        }
    }
}

extension ScenesView {
    private func roomName(_ s: HueScene) -> String { hue.rooms.first { $0.id == s.groupId }?.name ?? "" }

    func makeLike(_ s: HueScene) async {
        fixing = s.name
        let n = await hue.makeScenesLike(s)
        fixing = nil
        Haptics.success()
        fixedMessage = String(localized: "\(n) scenes updated on the Bridge – they are now the same in every app.")
    }

    /// Scener med samme navn som er ulike: foreslå å gjøre dem like (lagres på Bridgen, gjelder alle apper).
    var conflicts: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(String(localized: "Scenes with the same name are different"), systemImage: "exclamationmark.circle.fill")
                .font(.headline).foregroundStyle(.orange)
            ForEach(hue.sceneConflicts) { c in
                VStack(alignment: .leading, spacing: 8) {
                    Text("«\(c.name)»").font(.subheadline.weight(.semibold))
                    Text(String(localized: "Different in: \(c.scenes.map(roomName).joined(separator: ", "))"))
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button {
                            Task { await makeLike(c.suggested) }
                        } label: {
                            Label(String(localized: "Use the one in \(roomName(c.suggested))"), systemImage: "equal.circle.fill")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent).tint(Theme.accent)
                        .disabled(fixing != nil)
                        Menu {
                            ForEach(c.scenes) { s in
                                Button(String(localized: "Use the one in \(roomName(s))")) { Task { await makeLike(s) } }
                            }
                        } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                        if fixing == c.name { ProgressView().padding(.leading, 6) }
                    }
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading).glassCard(corner: 18)
            }
            Text(String(localized: "The lamps that the scenes share get the same colour and brightness. It is saved on the Hue Bridge, so the Hue app, the PC and the phone show the same."))
                .font(.caption).foregroundStyle(.secondary)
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
