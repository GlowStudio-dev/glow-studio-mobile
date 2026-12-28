import SwiftUI

/// Lamper lagt «oppå hverandre»: en stabel styres som én lampe (av/på, lysstyrke, farge).
/// Dra en lampe oppå en annen for å lage en stabel, eller velg flere og trykk «Legg sammen».
/// Lagres på denne enheten, per rom.
@MainActor
final class LampStacks: ObservableObject {
    static let shared = LampStacks()
    @Published private var data: [String: [[String]]] = (UserDefaults.standard.dictionary(forKey: "GlowLampStacks") as? [String: [[String]]]) ?? [:]

    private func save() { UserDefaults.standard.set(data, forKey: "GlowLampStacks") }

    /// Stablene i rommet (bare lamper som finnes, minst to i hver).
    func stacks(in roomId: String, existing: Set<String>) -> [[String]] {
        (data[roomId] ?? []).map { $0.filter(existing.contains) }.filter { $0.count >= 2 }
    }

    /// Legger lampene sammen (slår sammen med stabler de allerede ligger i).
    func merge(_ ids: [String], in roomId: String) {
        var list = data[roomId] ?? []
        var group: [String] = []
        for id in ids where !group.contains(id) {
            if let i = list.firstIndex(where: { $0.contains(id) }) {
                for x in list[i] where !group.contains(x) { group.append(x) }
                list.remove(at: i)
            } else { group.append(id) }
        }
        guard group.count >= 2 else { return }
        list.append(group)
        data[roomId] = list
        save()
    }

    // MARK: hvilke lamper hovedbryteren i rommet skal dimme (tomt = alle)
    @Published private var dimmer: [String: [String]] = (UserDefaults.standard.dictionary(forKey: "GlowMainDimmer") as? [String: [String]]) ?? [:]

    /// Lampene hovedbryteren dimmer – nil når den dimmer alle.
    func dimmerIds(_ room: HueRoom) -> [String]? {
        let ids = (dimmer[room.id] ?? []).filter(room.lightIds.contains)
        return ids.isEmpty || ids.count == room.lightIds.count ? nil : ids
    }

    func setDimmer(_ ids: [String], in roomId: String) {
        dimmer[roomId] = ids
        UserDefaults.standard.set(dimmer, forKey: "GlowMainDimmer")
    }

    func split(_ ids: [String], in roomId: String) {
        data[roomId]?.removeAll { Set($0) == Set(ids) || !Set($0).isDisjoint(with: ids) && $0.count == ids.count }
        save()
    }

    func remove(_ id: String, in roomId: String) {
        guard var list = data[roomId] else { return }
        for i in list.indices { list[i].removeAll { $0 == id } }
        data[roomId] = list.filter { $0.count >= 2 }
        save()
    }
}

extension HueStore {
    /// Setter alle lampene på eller av (samme for alle).
    func setLights(_ ids: [String], on: Bool) {
        for id in ids where lights[id]?.on != on { toggleLight(id) }
    }
}

/// En stabel med lamper: ser ut som flere kort oppå hverandre.
struct LampStackTile: View {
    @EnvironmentObject var hue: HueStore
    @ObservedObject private var stacks = LampStacks.shared
    let ids: [String]
    let roomId: String
    @State private var open = false
    @State private var expanded = false

    var body: some View {
        let ls = ids.compactMap { hue.lights[$0] }
        let lit = ls.filter(\.on)
        let on = !lit.isEmpty
        let color = Color.blend(lit.map(\.color))
        let bri = lit.isEmpty ? 0 : lit.map(\.brightness).reduce(0, +) / Double(lit.count)
        VStack(spacing: 8) {
            Button { open = true } label: {
                HStack(spacing: 12) {
                    Button {
                        Haptics.toggle(!on)
                        withAnimation(.spring(response: 0.3)) { hue.setLights(ids, on: !on) }
                    } label: {
                        ZStack {
                            ForEach(Array(ls.prefix(3).enumerated()).reversed(), id: \.offset) { i, l in
                                Circle().fill(l.on ? l.color : Color.gray.opacity(0.4)).frame(width: 30, height: 30)
                                    .offset(x: CGFloat(i) * 5, y: CGFloat(i) * -5)
                                    .shadow(color: .black.opacity(0.4), radius: 2)
                            }
                        }
                        .frame(width: 44, height: 40)
                    }
                    .buttonStyle(.plain)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "\(ls.count) lights together")).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(on ? "\(Int(bri.rounded())) % · " + ls.map(\.name).joined(separator: ", ") : ls.map(\.name).joined(separator: ", "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button { withAnimation(.spring(response: 0.3)) { expanded.toggle() } } label: {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down").foregroundStyle(.secondary).padding(6)
                    }
                    .buttonStyle(.plain)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    // kortene «under» – så det ser ut som en stabel
                    ZStack {
                        RoundedRectangle(cornerRadius: 18).fill(Color.white.opacity(0.05)).offset(x: 6, y: 6)
                        RoundedRectangle(cornerRadius: 18).fill(Color.white.opacity(0.07)).offset(x: 3, y: 3)
                    }
                }
                .glassCard(tint: on ? color.opacity(0.18) : nil, corner: 18)
            }
            .buttonStyle(PressableStyle())
            if expanded {
                ForEach(ls) { l in
                    LightTile(light: l, roomId: roomId)
                        .contextMenu { Button { stacks.remove(l.id, in: roomId) } label: { Label(String(localized: "Take out of the stack"), systemImage: "square.on.square.dashed") } }
                }
            }
        }
        .sheet(isPresented: $open) { LightControlSheet(lightIds: ids, roomId: roomId) }
        .dropDestination(for: String.self) { dropped, _ in
            Haptics.success(); stacks.merge(ids + dropped, in: roomId); return true
        }
        .contextMenu {
            Button { open = true } label: { Label(String(localized: "Set all at once"), systemImage: "slider.horizontal.3") }
            Button(role: .destructive) { withAnimation { stacks.split(ids, in: roomId) } } label: { Label(String(localized: "Split the stack"), systemImage: "square.split.2x1") }
        }
    }
}


/// Velg hvilke lamper hovedbryteren i rommet skal endre lysstyrken på.
struct MainDimmerSheet: View {
    @EnvironmentObject var hue: HueStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var stacks = LampStacks.shared
    let room: HueRoom
    @State private var chosen: Set<String> = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { chosen = Set(room.lightIds) } label: {
                        HStack {
                            Text(String(localized: "All lights"))
                            Spacer()
                            if chosen.count == room.lightIds.count { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                        }
                    }
                    ForEach(hue.lightsIn(room)) { l in
                        Button {
                            if chosen.contains(l.id) { if chosen.count > 1 { chosen.remove(l.id) } } else { chosen.insert(l.id) }
                        } label: {
                            HStack {
                                Circle().fill(l.on ? l.color : .gray.opacity(0.4)).frame(width: 18, height: 18)
                                Text(l.name)
                                Spacer()
                                if chosen.contains(l.id) { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                            }
                        }
                    }
                } footer: {
                    Text(String(localized: "Choose which lights change brightness when you drag the room slider. On and off still applies to the whole room."))
                }
            }
            .foregroundStyle(.primary)
            .navigationTitle(String(localized: "Main slider"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done")) {
                        let ids = chosen.count == room.lightIds.count ? [] : Array(chosen)
                        stacks.setDimmer(ids, in: room.id)
                        Task { await hue.saveDimmerToBridge(ids, room: room) }      // samme valg på alle enheter
                        dismiss()
                    }
                }
            }
            .onAppear { chosen = Set(stacks.dimmerIds(room) ?? room.lightIds) }
        }
        .presentationDetents([.medium, .large])
    }
}
