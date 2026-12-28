import SwiftUI

/// Ett rom: stor lysstyrke-bryter, scener, effekter og hver lampe som en flis.
struct RoomDetailView: View {
    @EnvironmentObject var hue: HueStore
    let roomId: String
    @State private var bri: Double = 50
    @State private var showMusic = UserDefaults.standard.bool(forKey: "GlowMusic")
    @EnvironmentObject var music: MusicSync
    @ObservedObject private var pro = ProStore.shared
    @State private var showPro = false
    @EnvironmentObject var apple: AppleHomeStore
    @ObservedObject private var stacks = LampStacks.shared
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var setSelected = false
    @State private var dimmerSheet = false
    @State private var askNewScene = false
    @State private var newSceneName = ""
    @State private var sceneNote: String?
    @State private var editingScene: HueScene?
    @State private var renamingScene: HueScene?
    private var room: HueRoom? { hue.rooms.first { $0.id == roomId } }

    var body: some View {
        if let room {
            let lights = hue.lightsIn(room)
            let lit = lights.filter(\.on)
            let on = hue.roomOn(room) || !lit.isEmpty
            let color = Color.blend(lit.map(\.color))
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Toppkort som i Hue: bryter, bred glider – pluss prosent, musikk og hvor mange som er på
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(on ? "\(Int(bri.rounded())) %" : String(localized: "Off"))
                                .font(.system(size: 40, weight: .bold, design: .rounded))
                                .contentTransition(.numericText())
                            Spacer()
                            GlowSwitch(on: on, tint: color) { hue.setRoom(room, on: $0) }
                        }
                        Text(on ? String(localized: "\(lit.count) of \(lights.count) on") : String(localized: "\(lights.count) lights"))
                            .font(.subheadline).foregroundStyle(.secondary)
                        CardSlider(value: bri, on: on, colors: lit.map(\.color)) { v in bri = v; hue.setRoom(room, brightness: v) }
                        Button { dimmerSheet = true } label: {
                            let n = stacks.dimmerIds(room)?.count
                            Label(n.map { String(localized: "Main slider: \($0) lights") } ?? String(localized: "Main slider: all lights"),
                                  systemImage: "slider.horizontal.below.square.filled.and.square")
                                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        .sheet(isPresented: $dimmerSheet) { MainDimmerSheet(room: room) }
                        Button { if pro.isPro { showMusic = true } else { showPro = true } } label: {
                            Label(music.running && music.roomId == room.id ? String(localized: "Music is on") : String(localized: "Music sync"),
                                  systemImage: "music.note")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 16).padding(.vertical, 10)
                                .glassCard(tint: music.running && music.roomId == room.id ? Color.pink.opacity(0.35) : nil, corner: 18)
                        }
                        .buttonStyle(PressableStyle())
                    }
                    .padding(18)
                    .glassCard(tint: on ? color.opacity(0.22) : nil, corner: 24)
                    .padding(.top, 8)

                    let scenes = hue.scenes.filter { $0.groupId == room.id }
                    if !scenes.isEmpty {
                        let last = hue.activeSceneId(in: room)
                        VStack(alignment: .leading, spacing: 10) {
                            SectionTitle(text: String(localized: "My scenes"))
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84, maximum: 130), spacing: 10)], spacing: 10) {
                                ForEach(scenes) { s in
                                    Button { Haptics.success(); withAnimation { hue.recall(s) } } label: { SceneBubble(scene: s, active: on && s.id == last) }
                                        .buttonStyle(PressableStyle())
                                        .contextMenu { SceneMenuItems(scene: s, editing: $editingScene, renaming: $renamingScene, note: $sceneNote) }
                                }
                            }
                            // Endret noen lamper etter at du valgte scenen? Lagre det inn i scenen, eller som en ny.
                            HStack(spacing: 10) {
                                if on, let cur = scenes.first(where: { $0.id == last }) {
                                    Button { save(cur, room) } label: {
                                        Label(String(localized: "Save to «\(cur.name)»"), systemImage: "square.and.arrow.down")
                                            .font(.subheadline.weight(.semibold)).lineLimit(1).frame(maxWidth: .infinity).padding(.vertical, 11)
                                            .glassCard(tint: Theme.accent.opacity(0.3), corner: 16)
                                    }
                                }
                                Button { newSceneName = ""; askNewScene = true } label: {
                                    Label(String(localized: "New scene"), systemImage: "plus")
                                        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 11)
                                        .glassCard(corner: 16)
                                }
                            }
                            .buttonStyle(PressableStyle())
                            if let n = sceneNote { Text(n).font(.caption).foregroundStyle(.secondary) }
                        }
                    }

                    // Ryddig som i Hue-appen: scener, så lampene – verktøyene ligger samlet og kan foldes ut
                    CollapsibleSection(title: String(localized: "Create scenes"), systemImage: "wand.and.stars", key: "GlowRoomCreateOpen") {
                        RoomSceneExtras(room: room)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            SectionTitle(text: String(localized: "Lights"))
                            Spacer()
                            if lights.count > 1 {
                                Button(selecting ? String(localized: "Cancel") : String(localized: "Select")) {
                                    withAnimation { selecting.toggle(); selected = [] }
                                }
                                .font(.subheadline.weight(.semibold))
                            }
                        }
                        let groups = stacks.stacks(in: room.id, existing: Set(lights.map(\.id)))
                        let inStack = Set(groups.flatMap { $0 })
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 320), spacing: 10)], spacing: 10) {
                            if !selecting {
                                ForEach(groups, id: \.self) { g in LampStackTile(ids: g, roomId: room.id) }
                            }
                            ForEach(lights.filter { selecting || !inStack.contains($0.id) }) { l in
                                if selecting {
                                    SelectableLightTile(light: l, selected: selected.contains(l.id)) {
                                        Haptics.tap()
                                        if selected.contains(l.id) { selected.remove(l.id) } else { selected.insert(l.id) }
                                    }
                                } else {
                                    LightTile(light: l, roomId: room.id)
                                }
                            }
                            if apple.enabled && !selecting { ForEach(apple.lights(matching: room)) { HKLightTile(light: $0) } }
                        }
                        if selecting {
                            HStack(spacing: 10) {
                                Button { setSelected = true } label: {
                                    Label(String(localized: "Set \(selected.count) at once"), systemImage: "slider.horizontal.3")
                                        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 11)
                                        .glassCard(tint: Theme.accent.opacity(0.3), corner: 16)
                                }
                                .disabled(selected.isEmpty)
                                Button {
                                    Haptics.success()
                                    stacks.merge(lights.map(\.id).filter(selected.contains), in: room.id)
                                    withAnimation { selecting = false; selected = [] }
                                } label: {
                                    Label(String(localized: "Stack together"), systemImage: "square.stack.3d.up.fill")
                                        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 11)
                                        .glassCard(corner: 16)
                                }
                                .disabled(selected.count < 2)
                            }
                            .buttonStyle(PressableStyle())
                        } else if lights.count > 1 && groups.isEmpty {
                            Text(String(localized: "Tip: hold a lamp and choose «Stack with …», tap Select to stack several – or drag a lamp onto another."))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .sheet(isPresented: $setSelected) { LightControlSheet(lightIds: lights.map(\.id).filter(selected.contains), roomId: room.id) }
                    CollapsibleSection(title: String(localized: "Effects"), systemImage: "sparkles", key: "GlowRoomEffectsOpen") {
                        VStack(alignment: .leading, spacing: 20) {
                            let fx = hue.effectsIn(room)
                            if !fx.isEmpty {
                                VStack(alignment: .leading, spacing: 10) {
                                    SectionTitle(text: String(localized: "Effects in the lights"))
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 8) {
                                            ForEach(["no_effect"] + fx, id: \.self) { e in
                                                Button { hue.setEffect(room: room, e) } label: {
                                                    Label(EffectNames.name(e), systemImage: e == "no_effect" ? "xmark" : "sparkles")
                                                        .font(.subheadline.weight(.medium))
                                                        .padding(.horizontal, 14).padding(.vertical, 9)
                                                        .glassCard(corner: 18)
                                                }
                                                .buttonStyle(PressableStyle())
                                            }
                                        }
                                    }
                                    Text(String(localized: "The effects run inside the lights and keep going even if the phone is off."))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }

                            VStack(alignment: .leading, spacing: 10) {
                                SectionTitle(text: String(localized: "Live effects"))
                                LiveEffectsRow(room: room, isPro: pro.isPro) { showPro = true }
                                Text(String(localized: "Effects run from the phone while the app is open and stop by themselves after 30 minutes. The lights go back to how they were."))
                                    .font(.caption).foregroundStyle(.secondary)
                                Label(String(localized: "Some light effects and music sync change colour and brightness quickly. This can cause discomfort and, in rare cases, trigger seizures in people with photosensitive epilepsy."),
                                      systemImage: "exclamationmark.triangle").font(.caption2).foregroundStyle(.orange)
                            }
                        }
                    }
                    RoomAutomationsSection(room: room)          // som i Hue-appen: automatiseringene som gjelder rommet
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 30)
            }
            .glowPage(lit.map(\.color))
            .navigationTitle(room.name)
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $showMusic) { MusicView(room: room) }
            .sheet(isPresented: $showPro) { ProView() }
            .sceneSheets(editing: $editingScene, renaming: $renamingScene, note: $sceneNote)
            .alert(String(localized: "New scene"), isPresented: $askNewScene) {
                TextField(String(localized: "Name"), text: $newSceneName)
                Button(String(localized: "Save")) {
                    let name = newSceneName
                    Task {
                        do { _ = try await hue.saveCurrentAsScene(name: name, room: room); Haptics.success()
                             sceneNote = String(localized: "Saved «\(name)».")
                        } catch { sceneNote = error.localizedDescription }
                    }
                }
                Button(String(localized: "Cancel"), role: .cancel) {}
            } message: { Text(String(localized: "The lights are saved as they are now.")) }
            .onAppear { bri = max(1, hue.roomBrightness(room)) }
            .onChange(of: hue.roomBrightness(room)) { _, v in bri = max(1, v) }   // endret et annet sted
        }
    }
}

extension RoomDetailView {
    func save(_ s: HueScene, _ room: HueRoom) {
        Task {
            do { try await hue.updateScene(s, room: room); Haptics.success()
                 sceneNote = String(localized: "Saved «\(s.name)».")
            } catch { sceneNote = error.localizedDescription }
        }
    }
}

/// Scene som kort med fargene i scenen.
struct SceneCard: View {
    let scene: HueScene

    var body: some View {
        let cols = scene.colors.isEmpty ? [Theme.warm] : scene.colors
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: cols.count > 1 ? cols : cols + cols, startPoint: .topLeading, endPoint: .bottomTrailing).opacity(0.7)
            Color(white: 0.08).opacity(0.25)
            LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .center, endPoint: .bottom)
            Text(scene.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .padding(12)
        }
        .frame(height: 86)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .overlay(alignment: .topTrailing) { SceneDynamicButton(scene: scene).padding(8) }   // fargene ruller
    }
}

/// Lampe i «velg»-modus: trykk for å velge den.
struct SelectableLightTile: View {
    let light: HueLight
    let selected: Bool
    let tap: () -> Void
    var body: some View {
        Button(action: tap) {
            HStack(spacing: 12) {
                LightGlyph(symbol: Symbols.light(light.archetype), on: light.on, color: light.color, size: 38)
                Text(light.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(selected ? Theme.accent : .secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(tint: selected ? Theme.accent.opacity(0.22) : nil, corner: 18)
        }
        .buttonStyle(PressableStyle())
    }
}

/// Lampe som flis: trykk på ikonet slår av/på, trykk på flisen åpner farge og lysstyrke.
/// Dra den oppå en annen lampe for å stable dem.
struct LightTile: View {
    @EnvironmentObject var hue: HueStore
    let light: HueLight
    var roomId: String? = nil
    @State private var open = false
    @State private var manage = false
    private var autoOpen: Bool { UserDefaults.standard.string(forKey: "GlowLight") == light.id }

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 12) {
                Button {
                    Haptics.toggle(!light.on)
                    withAnimation(.spring(response: 0.3)) { hue.toggleLight(light.id) }
                } label: {
                    LightGlyph(symbol: Symbols.light(light.archetype), on: light.on, color: light.color, size: 38)
                }
                .buttonStyle(.plain)
                VStack(alignment: .leading, spacing: 2) {
                    Text(light.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(!light.reachable ? String(localized: "Unreachable") : light.on ? "\(Int(light.brightness.rounded())) %" : String(localized: "Off"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(tint: light.on ? light.color.opacity(0.16) : nil, corner: 18)
        }
        .buttonStyle(PressableStyle())
        .sheet(isPresented: $open) { LightControlSheet(lightId: light.id, roomId: roomId) }
        .draggable(light.id) {
            LightGlyph(symbol: Symbols.light(light.archetype), on: light.on, color: light.color, size: 44)
        }
        .dropDestination(for: String.self) { ids, _ in
            guard let roomId, !ids.contains(light.id) else { return false }
            Haptics.success()
            withAnimation { LampStacks.shared.merge([light.id] + ids, in: roomId) }
            return true
        }
        .task { if autoOpen { try? await Task.sleep(nanoseconds: 600_000_000); open = true } }
        .sheet(isPresented: $manage) { LampEditSheet(lightId: light.id) }
        .contextMenu {
            Button { manage = true } label: { Label(String(localized: "Rename, room and zones"), systemImage: "pencil") }
            Button { hue.identify(light.id) } label: { Label(String(localized: "Blink"), systemImage: "light.beacon.max") }
            // enklere enn å dra: hold inne en lampe og velg hvem den skal stables med
            if let roomId, let room = hue.rooms.first(where: { $0.id == roomId }) {
                let others = hue.lightsIn(room).filter { $0.id != light.id }
                if !others.isEmpty {
                    Menu {
                        ForEach(others) { o in
                            Button(o.name) { Haptics.success(); withAnimation { LampStacks.shared.merge([light.id, o.id], in: roomId) } }
                        }
                    } label: { Label(String(localized: "Stack with …"), systemImage: "square.stack.3d.up.fill") }
                }
            }
            if !light.effects.isEmpty {
                Menu {
                    ForEach(["no_effect"] + light.effects.filter { $0 != "no_effect" }, id: \.self) { e in
                        Button(EffectNames.name(e)) { hue.setEffect(light.id, e) }
                    }
                } label: { Label(String(localized: "Effects in the lights"), systemImage: "sparkles") }
            }
        }
    }
}
