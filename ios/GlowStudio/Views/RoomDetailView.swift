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
                                        .contextMenu {
                                            if !hue.otherScenes(sameNameAs: s).isEmpty {
                                                Button { Task { _ = await hue.makeScenesLike(s); Haptics.success() } } label: {
                                                    Label(String(localized: "Make all «\(s.name)» scenes like this one"), systemImage: "equal.circle")
                                                }
                                            }
                                        }
                                }
                            }
                        }
                    }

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
                        Text(String(localized: "Calm, flowing effects run from the phone while the app is open and stop by themselves after 30 minutes. The lights go back to how they were."))
                            .font(.caption).foregroundStyle(.secondary)
                        Label(String(localized: "Some light effects and music sync change colour and brightness quickly. This can cause discomfort and, in rare cases, trigger seizures in people with photosensitive epilepsy."),
                              systemImage: "exclamationmark.triangle").font(.caption2).foregroundStyle(.orange)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        SectionTitle(text: String(localized: "Lights"))
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 320), spacing: 10)], spacing: 10) {
                            ForEach(lights) { l in LightTile(light: l) }
                            if apple.enabled { ForEach(apple.lights(matching: room)) { HKLightTile(light: $0) } }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 30)
            }
            .glowPage(lit.map(\.color))
            .navigationTitle(room.name)
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $showMusic) { MusicView(room: room) }
            .sheet(isPresented: $showPro) { ProView() }
            .onAppear { bri = max(1, hue.roomBrightness(room)) }
            .onChange(of: hue.roomBrightness(room)) { _, v in bri = max(1, v) }   // endret et annet sted
        }
    }
}

/// Scene som kort med fargene i scenen.
struct SceneCard: View {
    let scene: HueScene

    var body: some View {
        let cols = scene.colors.isEmpty ? [Theme.warm] : scene.colors
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: cols.count > 1 ? cols : cols + cols, startPoint: .topLeading, endPoint: .bottomTrailing)
            LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: .center, endPoint: .bottom)
            Text(scene.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .padding(12)
        }
        .frame(height: 86)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.12)))
    }
}

/// Lampe som flis: trykk på ikonet slår av/på, trykk på flisen åpner farge og lysstyrke.
struct LightTile: View {
    @EnvironmentObject var hue: HueStore
    let light: HueLight
    @State private var open = false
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
                    Text(light.on ? "\(Int(light.brightness.rounded())) %" : String(localized: "Off"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(tint: light.on ? light.color.opacity(0.16) : nil, corner: 18)
        }
        .buttonStyle(PressableStyle())
        .sheet(isPresented: $open) { LightControlSheet(lightId: light.id) }
        .task { if autoOpen { try? await Task.sleep(nanoseconds: 600_000_000); open = true } }
        .contextMenu {
            Button { hue.identify(light.id) } label: { Label(String(localized: "Blink"), systemImage: "light.beacon.max") }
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
