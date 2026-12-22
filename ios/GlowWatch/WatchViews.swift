import SwiftUI

extension Color {
    init(hex: String) {
        let v = UInt32(hex.prefix(6), radix: 16) ?? 0xFFFFFF
        self.init(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
}

enum WSymbols {
    static func room(_ a: String, zone: Bool) -> String {
        if zone { return "square.stack.3d.up.fill" }
        switch a {
        case "living_room", "lounge", "tv": return "sofa.fill"
        case "kitchen": return "refrigerator.fill"
        case "dining": return "fork.knife"
        case "bedroom", "kids_bedroom", "guest_room": return "bed.double.fill"
        case "bathroom", "toilet": return "shower.fill"
        case "office", "computer", "studio": return "desktopcomputer"
        case "hallway", "staircase", "front_door": return "door.left.hand.open"
        case "garden", "terrace", "balcony", "porch": return "tree.fill"
        default: return "house.fill"
        }
    }
}

/// Alle rom: trykk på ikonet for av/på, trykk på raden for lysstyrke og scener.
struct RoomsList: View {
    @EnvironmentObject var store: WatchStore

    var body: some View {
        NavigationStack {
            List {
                if let e = store.error {
                    Text(e).font(.footnote).foregroundStyle(.orange)
                }
                ForEach(store.rooms) { r in
                    NavigationLink(value: r.id) { RoomRow(room: r) }
                        .listRowBackground(RoundedRectangle(cornerRadius: 14).fill(r.on ? rowColor(r).opacity(0.35) : Color.white.opacity(0.08)))
                }
                if !store.rooms.isEmpty {
                    Button(role: .destructive) { store.allOff() } label: {
                        Label(String(localized: "Turn everything off"), systemImage: "power")
                    }
                }
                if store.away {
                    Label(String(localized: "Via Hue account"), systemImage: "globe.europe.africa.fill").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Glow Studio")
            .navigationDestination(for: String.self) { RoomDetail(roomId: $0) }
            .overlay { if store.loading && store.rooms.isEmpty { ProgressView() } }
            .refreshable { store.refresh() }
            .onAppear { store.refresh() }
        }
    }

    private func rowColor(_ r: WRoom) -> Color { r.colors.first.map { Color(hex: $0) } ?? .orange }
}

struct RoomRow: View {
    @EnvironmentObject var store: WatchStore
    let room: WRoom

    var body: some View {
        HStack(spacing: 10) {
            Button { store.toggle(room) } label: {
                Image(systemName: WSymbols.room(room.arch, zone: room.zone))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(room.on ? .black.opacity(0.75) : .white)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(room.on ? AnyShapeStyle((room.colors.first.map { Color(hex: $0) } ?? .orange).gradient)
                                                      : AnyShapeStyle(Color.white.opacity(0.15))))
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 1) {
                Text(room.name).font(.headline).lineLimit(1)
                Text(room.on ? "\(Int(room.bri.rounded())) %" : String(localized: "Off")).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Ett rom: drei kronen for lysstyrke, trykk for av/på, og scenene under.
struct RoomDetail: View {
    @EnvironmentObject var store: WatchStore
    let roomId: String
    @State private var crown: Double = 50

    private var room: WRoom? { store.rooms.first { $0.id == roomId } }

    var body: some View {
        if let room {
            let color = room.colors.first.map { Color(hex: $0) } ?? .orange
            ScrollView {
                VStack(spacing: 10) {
                    ZStack {
                        Circle().stroke(.white.opacity(0.15), lineWidth: 8)
                        Circle()
                            .trim(from: 0, to: room.on ? crown / 100 : 0)
                            .stroke(color.gradient, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        VStack(spacing: 0) {
                            Text(room.on ? "\(Int(crown.rounded()))" : String(localized: "Off"))
                                .font(.system(size: 30, weight: .bold, design: .rounded))
                            if room.on { Text("%").font(.caption2).foregroundStyle(.secondary) }
                        }
                    }
                    .frame(width: 96, height: 96)
                    .focusable()
                    .digitalCrownRotation($crown, from: 1, through: 100, by: 1, sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
                    .onChange(of: crown) { _, v in if abs(v - room.bri) >= 1 { store.setBrightness(room.id, v) } }
                    .onTapGesture { store.toggle(room) }

                    Button { store.toggle(room) } label: {
                        Label(room.on ? String(localized: "Turn off") : String(localized: "Turn on"), systemImage: "power")
                    }
                    .tint(room.on ? .gray : color)

                    let scenes = store.scenes.filter { $0.group == room.id }
                    ForEach(scenes) { s in
                        Button { store.recall(s) } label: {
                            Label(s.name, systemImage: "sparkles").frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            .navigationTitle(room.name)
            .onAppear { crown = max(1, room.bri) }
        }
    }
}
