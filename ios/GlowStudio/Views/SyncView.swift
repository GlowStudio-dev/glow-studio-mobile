import SwiftUI

/// Egen Synk-fane som i Hue – men med telefonens mikrofon i stedet for å kreve Spotify-konto, og med «hvor» blant alle rommene.
struct SyncView: View {
    @EnvironmentObject var hue: HueStore
    @EnvironmentObject var music: MusicSync
    @State private var roomId: String?
    @State private var panel: String?
    @State private var starting = false

    private var room: HueRoom? { hue.rooms.first { $0.id == (roomId ?? music.roomId) } ?? hue.rooms.first }
    private var running: Bool { music.running }
    private static let styles: [(id: String, name: String, symbol: String)] = [
        ("pulse", String(localized: "Pulse"), "waveform"), ("wave", String(localized: "Wave"), "water.waves"), ("calm", String(localized: "Calm"), "leaf.fill")]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 26) {
                    hero
                    controls
                    if let p = panel { panelView(p).transition(.move(edge: .bottom).combined(with: .opacity)) }
                    bottomBar
                    if let e = music.error { Label(e, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange) }
                    if hue.away {
                        Label(String(localized: "Music sync only works at home, on the same network as the Bridge."), systemImage: "house")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    Text(String(localized: "Glow Studio listens through the microphone while music sync is on. Nothing is recorded, stored or sent. The lights change colour at most about three times a second – no strobe."))
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(20)
            }
            .glowPage(music.palette.map { Color(hex: $0) })
            .navigationTitle(String(localized: "Music"))
            .animation(.spring(response: 0.35), value: panel)
        }
    }

    private var hero: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(LinearGradient(colors: music.palette.map { Color(hex: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing))
                .opacity(running ? 0.55 + 0.45 * music.level : 0.35)
                .blur(radius: running ? 6 : 0)
            VStack(spacing: 10) {
                Image(systemName: running ? "waveform" : "music.note")
                    .font(.system(size: 64, weight: .semibold))
                    .symbolEffect(.variableColor.iterative, isActive: running)
                Text(running ? String(localized: "Listening") : String(localized: "Play music near the phone"))
                    .font(.headline)
                if running { Text(String(localized: "\(music.beatCount) beats")).font(.caption).opacity(0.8) }
            }
            .foregroundStyle(.white)
        }
        .frame(height: 260)
        .scaleEffect(running ? 0.97 + 0.05 * music.level : 1)
        .animation(.easeOut(duration: 0.12), value: music.level)
    }

    /// Fire knapper som i Hue: stil, styrke, farge og lysstyrke.
    private var controls: some View {
        HStack(spacing: 12) {
            control("style", String(localized: "Style"), Self.styles.first { $0.id == music.style }?.symbol ?? "waveform", nil)
            control("intensity", String(localized: "Intensity"), "dial.medium.fill", nil)
            control("colour", String(localized: "Colour"), "paintpalette.fill", LinearGradient(colors: music.palette.map { Color(hex: $0) }, startPoint: .leading, endPoint: .trailing))
            control("brightness", String(localized: "Brightness"), "sun.max.fill", nil)
        }
    }

    private func control(_ id: String, _ title: String, _ symbol: String, _ fill: LinearGradient?) -> some View {
        Button { Haptics.tap(); panel = panel == id ? nil : id } label: {
            VStack(spacing: 8) {
                Text(title.uppercased()).font(.caption2.weight(.semibold)).tracking(1).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                ZStack {
                    Capsule().fill(fill.map { AnyShapeStyle($0) } ?? AnyShapeStyle(Color.white.opacity(panel == id ? 0.3 : 0.14)))
                    Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(.white)
                }
                .frame(height: 54)
                .overlay(Capsule().strokeBorder(.white, lineWidth: panel == id ? 2 : 0))
            }
        }
        .buttonStyle(PressableStyle())
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func panelView(_ p: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            switch p {
            case "style":
                HStack(spacing: 10) {
                    ForEach(Self.styles, id: \.id) { s in
                        Button { Haptics.tap(); music.style = s.id } label: {
                            Label(s.name, systemImage: s.symbol).font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity).padding(.vertical, 12)
                                .glassCard(tint: music.style == s.id ? Theme.accent.opacity(0.45) : nil, corner: 16)
                        }.buttonStyle(PressableStyle())
                    }
                }
            case "intensity":
                Text(String(localized: "How strongly the lights follow the music")).font(.subheadline).foregroundStyle(.secondary)
                Slider(value: $music.intensity, in: 0.3...1)
            case "colour":
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(MusicSync.palettes, id: \.id) { pal in
                            Button { Haptics.tap(); music.paletteId = pal.id } label: {
                                VStack(spacing: 6) {
                                    Circle().fill(AngularGradient(colors: pal.colors.map { Color(hex: $0) } + [Color(hex: pal.colors[0])], center: .center))
                                        .frame(width: 52, height: 52)
                                        .overlay(Circle().strokeBorder(.white, lineWidth: music.paletteId == pal.id ? 3 : 0).padding(-4))
                                    Text(pal.name).font(.caption.weight(.semibold))
                                }.padding(6)
                            }.buttonStyle(PressableStyle())
                        }
                    }
                }
            default:
                Text(String(localized: "Highest brightness")).font(.subheadline).foregroundStyle(.secondary)
                Slider(value: $music.maxBrightness, in: 0.1...1)
            }
        }
        .padding(16).glassCard()
    }

    /// Nederst som i Hue: kilde – stor startknapp – hvor.
    private var bottomBar: some View {
        HStack {
            VStack(spacing: 6) {
                Image(systemName: "mic.fill").font(.title2).frame(width: 58, height: 58).glassCard(corner: 29)
                Text(String(localized: "SOURCE")).font(.caption2.weight(.semibold)).tracking(1).foregroundStyle(.secondary)
                Text(String(localized: "Microphone")).font(.caption)
            }
            .frame(maxWidth: .infinity)

            Button {
                guard let room else { return }
                Task {
                    starting = true; defer { starting = false }
                    Haptics.toggle(!running)
                    if running { await music.stop() } else { await music.start(room: room, hue: hue) }
                }
            } label: {
                ZStack {
                    Circle().fill(running ? Color.red.opacity(0.85) : Theme.accent)
                    Circle().strokeBorder(.white.opacity(0.8), lineWidth: 4).padding(4)
                    Image(systemName: running ? "stop.fill" : "play.fill").font(.system(size: 34, weight: .bold)).foregroundStyle(.white)
                }
                .frame(width: 96, height: 96)
                .shadow(color: (running ? Color.red : Theme.accent).opacity(0.5), radius: 16)
            }
            .buttonStyle(PressableStyle())
            .disabled(starting || room == nil || hue.away)
            .accessibilityLabel(running ? String(localized: "Stop") : String(localized: "Start music sync"))

            Menu {
                ForEach(hue.rooms) { r in
                    Button { roomId = r.id } label: { Label(r.name, systemImage: Symbols.room(r.archetype, zone: r.isZone)) }
                }
            } label: {
                VStack(spacing: 6) {
                    Image(systemName: room.map { Symbols.room($0.archetype, zone: $0.isZone) } ?? "house").font(.title2)
                        .frame(width: 58, height: 58).glassCard(corner: 29)
                    Text(String(localized: "WHERE")).font(.caption2.weight(.semibold)).tracking(1).foregroundStyle(.secondary)
                    Text(room?.name ?? "–").font(.caption).lineLimit(1)
                }
                .foregroundStyle(.white)
            }
            .disabled(running)
            .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 16).glassCard(corner: 30)
    }
}
