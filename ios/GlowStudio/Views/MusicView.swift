import SwiftUI

/// Musikk-synk for ett rom: start/stopp, fargesett og styrke. Pulserer med musikken.
struct MusicView: View {
    @EnvironmentObject var hue: HueStore
    @EnvironmentObject var music: MusicSync
    @Environment(\.dismiss) private var dismiss
    let room: HueRoom
    @State private var starting = false

    private var activeHere: Bool { music.running && music.roomId == room.id }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    // pulserende sirkel i fargene
                    ZStack {
                        Circle()
                            .fill(AngularGradient(colors: music.palette.map { Color(hex: $0) } + [Color(hex: music.palette[0])], center: .center))
                            .blur(radius: 30)
                            .opacity(activeHere ? 0.55 + 0.45 * music.level : 0.35)
                            .scaleEffect(activeHere ? 0.85 + 0.25 * music.level : 0.85)
                            .rotationEffect(.degrees(Double(music.beatCount) * 37))
                        Image(systemName: activeHere ? "waveform" : "music.note")
                            .font(.system(size: 54, weight: .semibold))
                            .foregroundStyle(.white)
                            .symbolEffect(.variableColor.iterative, isActive: activeHere)
                    }
                    .frame(width: 230, height: 230)
                    .animation(.easeOut(duration: 0.12), value: music.level)
                    .animation(.spring(response: 0.4), value: music.beatCount)

                    if activeHere {
                        Label(music.fast ? String(localized: "Fast mode (Entertainment)") : String(localized: "Normal mode"),
                              systemImage: music.fast ? "bolt.fill" : "tortoise.fill")
                            .font(.footnote).foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        SectionTitle(text: String(localized: "Colours"))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(MusicSync.palettes, id: \.id) { p in
                                    Button { music.paletteId = p.id } label: {
                                        VStack(alignment: .leading, spacing: 8) {
                                            LinearGradient(colors: p.colors.map { Color(hex: $0) }, startPoint: .leading, endPoint: .trailing)
                                                .frame(height: 30).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                            Text(p.name).font(.caption.weight(.semibold))
                                        }
                                        .padding(8).frame(width: 104, alignment: .leading)
                                        .glassCard(tint: music.paletteId == p.id ? Theme.accent.opacity(0.4) : nil, corner: 16)
                                    }
                                    .buttonStyle(PressableStyle())
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Label(String(localized: "Intensity"), systemImage: "sun.max.fill").font(.subheadline).foregroundStyle(.secondary)
                        Slider(value: $music.intensity, in: 0.3...1)
                    }
                    .padding(16).glassCard()

                    Button {
                        Task {
                            starting = true
                            defer { starting = false }
                            if activeHere { await music.stop() } else { await music.start(room: room, hue: hue) }
                        }
                    } label: {
                        Label(activeHere ? String(localized: "Stop") : String(localized: "Start music sync"),
                              systemImage: activeHere ? "stop.fill" : "play.fill")
                            .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .tint(activeHere ? .red : Theme.accent)
                    .disabled(starting)
                    .sensoryFeedback(.impact(weight: .medium), trigger: activeHere)

                    if let e = music.error {
                        Label(e, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange)
                    }
                    Text(String(localized: "Glow Studio listens through the microphone while music sync is on. Nothing is recorded, stored or sent. The lights change colour at most about three times a second – no strobe."))
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(20)
            }
            .background(GlowBackground(colors: music.palette.map { Color(hex: $0) }))
            .navigationTitle(String(localized: "Music sync") + " · " + room.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Done")) { dismiss() } } }
        }
    }
}
