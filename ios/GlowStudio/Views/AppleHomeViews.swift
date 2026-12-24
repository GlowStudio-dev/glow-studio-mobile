import SwiftUI

/// Lys fra Apple Home som flis – samme utseende som Hue-lampene.
struct HKLightTile: View {
    @EnvironmentObject var apple: AppleHomeStore
    let light: HKLight
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 12) {
                Button {
                    Haptics.toggle(!light.on)
                    withAnimation(.spring(response: 0.3)) { apple.setOn(light.id, !light.on) }
                } label: {
                    LightGlyph(symbol: "lightbulb.fill", on: light.on, color: light.color, size: 38)
                }
                .buttonStyle(.plain)
                VStack(alignment: .leading, spacing: 2) {
                    Text(light.name).font(.subheadline.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.85)
                    HStack(spacing: 4) {
                        Image(systemName: "house.fill").font(.system(size: 9))
                        Text(!light.reachable ? String(localized: "Not responding") : light.on ? "\(Int(light.brightness.rounded())) %" : String(localized: "Off"))
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(tint: light.on ? light.color.opacity(0.16) : nil, corner: 18)
            .opacity(light.reachable ? 1 : 0.55)
        }
        .buttonStyle(PressableStyle())
        .sheet(isPresented: $open) { HKLightSheet(lightId: light.id) }
    }
}

/// Lysstyrke, farge og hvitt lys for et Apple Home-lys.
struct HKLightSheet: View {
    @EnvironmentObject var apple: AppleHomeStore
    let lightId: String
    @State private var bri: Double = 50
    @State private var mode = 0
    private let presets = ["FF2D55", "FF9500", "FFCC00", "34C759", "5AC8FA", "007AFF", "AF52DE", "FF4FA3"]

    var body: some View {
        if let l = apple.lights[lightId] {
            NavigationStack {
                ScrollView {
                    VStack(spacing: 22) {
                        HStack(spacing: 18) {
                            BrightnessPill(value: $bri, on: l.on, color: l.color) { apple.setBrightness(lightId, $0) }
                                .frame(width: 110, height: 230)
                            VStack(alignment: .leading, spacing: 12) {
                                Text(l.maker).font(.caption).foregroundStyle(.secondary)
                                Button {
                                    Haptics.toggle(!l.on)
                                    withAnimation { apple.setOn(lightId, !l.on) }
                                } label: {
                                    Label(l.on ? String(localized: "Turn off") : String(localized: "Turn on"), systemImage: "power")
                                        .font(.headline).padding(.horizontal, 16).padding(.vertical, 11).glassCard(corner: 18)
                                }
                                .buttonStyle(PressableStyle())
                                Label(String(localized: "From Apple Home"), systemImage: "house.fill").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        if l.hasColor && l.hasCT {
                            Picker("", selection: $mode) {
                                Text(String(localized: "Colour")).tag(0)
                                Text(String(localized: "White")).tag(1)
                            }.pickerStyle(.segmented)
                        }
                        if l.hasColor && (mode == 0 || !l.hasCT) {
                            ColorWheel(current: l.color) { apple.setColor(lightId, hex: $0) }.frame(width: 270, height: 270)
                            HStack(spacing: 10) {
                                ForEach(presets, id: \.self) { h in
                                    Button { Haptics.tap(); apple.setColor(lightId, hex: h) } label: {
                                        Circle().fill(Color(hex: h)).frame(width: 32, height: 32).overlay(Circle().stroke(.white.opacity(0.5), lineWidth: 1.5))
                                    }
                                }
                            }
                        } else if l.hasCT {
                            WhiteSlider(range: 140...500) { apple.setMirek(lightId, $0) }.frame(height: 56)
                        }
                    }
                    .padding(20)
                }
                .glowPage(l.on ? [l.color] : [])
                .navigationTitle(l.name)
                .navigationBarTitleDisplayMode(.inline)
                .onAppear { bri = l.brightness }
            }
            .presentationDetents([.large])
        }
    }
}

/// Et Apple Home-rom uten Hue-lys med samme navn.
struct HKRoomDetail: View {
    @EnvironmentObject var apple: AppleHomeStore
    let roomId: String
    @State private var bri: Double = 50

    var body: some View {
        let ls = apple.lights(inRoom: roomId)
        let name = apple.rooms.first { $0.id == roomId }?.name ?? ""
        let on = ls.contains(where: \.on)
        let col = Color.blend(ls.filter(\.on).map(\.color))
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 18) {
                    BrightnessPill(value: $bri, on: on, color: col) { b in apple.setRoom(ls, brightness: b) }
                        .frame(width: 110, height: 230)
                    VStack(alignment: .leading, spacing: 12) {
                        Button {
                            Haptics.toggle(!on)
                            withAnimation { apple.setRoom(ls, on: !on) }
                        } label: {
                            Label(on ? String(localized: "Turn off") : String(localized: "Turn on"), systemImage: "power")
                                .font(.headline).padding(.horizontal, 18).padding(.vertical, 12).glassCard(corner: 18)
                        }
                        .buttonStyle(PressableStyle())
                        Label(String(localized: "From Apple Home"), systemImage: "house.fill").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 8)
                SectionTitle(text: String(localized: "Lights"))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 320), spacing: 10)], spacing: 10) {
                    ForEach(ls) { HKLightTile(light: $0) }
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 30)
        }
        .glowPage(ls.filter(\.on).map(\.color))
        .navigationTitle(name)
        .onAppear { bri = ls.filter(\.on).map(\.brightness).max() ?? 50 }
    }
}

/// Flis på Hjem for et Apple Home-rom.
struct HKRoomTile: View {
    @EnvironmentObject var apple: AppleHomeStore
    let room: HKRoomInfo

    var body: some View {
        let ls = apple.lights(inRoom: room.id)
        let on = ls.contains(where: \.on)
        let col = Color.blend(ls.filter(\.on).map(\.color))
        NavigationLink(value: "hk:" + room.id) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    Button {
                        Haptics.toggle(!on)
                        withAnimation(.spring(response: 0.3)) { apple.setRoom(ls, on: !on) }
                    } label: {
                        LightGlyph(symbol: "house.fill", on: on, color: col, size: 42)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
                Spacer(minLength: 14)
                Text(room.name).font(.headline).lineLimit(1)
                Text(on ? String(localized: "\(ls.filter(\.on).count) on") : String(localized: "Off"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 130, alignment: .leading)
            .glassCard(tint: on ? col.opacity(0.18) : nil)
        }
        .buttonStyle(PressableStyle())
    }
}

/// Innstillinger: slå på Apple Home-lys.
struct AppleHomeSettings: View {
    @EnvironmentObject var apple: AppleHomeStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { apple.enabled }, set: { apple.setEnabled($0) })) {
                Label(String(localized: "Lights from Apple Home"), systemImage: "house.fill")
            }
            Text(String(localized: "Shows lights from the Home app next to your Hue lights – for example Plejd (with Plejd Gateway), IKEA, Nanoleaf, LIFX and Eve. Rooms with the same name are joined, and the lights can be placed in My home. Hue lamps are still controlled directly through the Bridge."))
                .font(.caption).foregroundStyle(.secondary)
            if apple.enabled && !apple.demo {
                Text(String(localized: "\(apple.lights.count) lights found")).font(.caption).foregroundStyle(.secondary)
                if apple.lights.isEmpty {
                    if apple.homeCount == 0 {
                        Text(String(localized: "No homes found in Apple Home. Test versions installed with Sideloadly can lack permission to use Apple Home – the version from the App Store has it. Also check Settings → Privacy & Security → HomeKit."))
                            .font(.caption).foregroundStyle(.orange)
                    } else if apple.hiddenHue > 0 {
                        Text(String(localized: "Found \(apple.hiddenHue) Hue lights in Apple Home – they are already controlled through the Bridge, so they are not shown twice. Lights of other brands appear here when you add them to the Home app."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let s = apple.status { Text(s).font(.caption).foregroundStyle(.orange) }
        }
    }
}
