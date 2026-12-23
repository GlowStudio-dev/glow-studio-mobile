import SwiftUI

/// Ett rom: stor lysstyrke-bryter, scener, effekter og hver lampe som en flis.
struct RoomDetailView: View {
    @EnvironmentObject var hue: HueStore
    let roomId: String
    @State private var bri: Double = 50
    @State private var showMusic = UserDefaults.standard.bool(forKey: "GlowMusic")
    @EnvironmentObject var music: MusicSync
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
                    // lysstyrke + av/på
                    HStack(alignment: .center, spacing: 22) {
                        BrightnessPill(value: $bri, on: on, color: color) { v in hue.setRoom(room, brightness: v) }
                            .frame(width: 118, height: 250)
                        VStack(alignment: .leading, spacing: 14) {
                            Text(on ? "\(Int(bri.rounded())) %" : String(localized: "Off"))
                                .font(.system(size: 44, weight: .bold, design: .rounded))
                                .contentTransition(.numericText())
                            Text(on ? String(localized: "\(lit.count) of \(lights.count) on") : String(localized: "\(lights.count) lights"))
                                .foregroundStyle(.secondary)
                            Button {
                                Haptics.toggle(!on)
                                withAnimation(.spring(response: 0.3)) { hue.setRoom(room, on: !on) }
                            } label: {
                                Label(on ? String(localized: "Turn off") : String(localized: "Turn on"), systemImage: "power")
                                    .font(.headline)
                                    .padding(.horizontal, 18).padding(.vertical, 12)
                                    .glassCard(tint: on ? nil : Theme.accent.opacity(0.35), corner: 18)
                            }
                            .buttonStyle(PressableStyle())
                            Button { showMusic = true } label: {
                                Label(music.running && music.roomId == room.id ? String(localized: "Music is on") : String(localized: "Music sync"),
                                      systemImage: "music.note")
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 16).padding(.vertical, 10)
                                    .glassCard(tint: music.running && music.roomId == room.id ? Color.pink.opacity(0.35) : nil, corner: 18)
                            }
                            .buttonStyle(PressableStyle())
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 8)

                    let scenes = hue.scenes.filter { $0.groupId == room.id }
                    if !scenes.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionTitle(text: String(localized: "Scenes"))
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 320), spacing: 10)], spacing: 10) {
                                ForEach(scenes) { s in
                                    Button { Haptics.success(); withAnimation { hue.recall(s) } } label: { SceneCard(scene: s) }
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
