import SwiftUI
import CryptoKit

/// Autogenerator – samme regler som PC-appen (autoscenes.py) og Android: hvite scener for hele døgnet
/// (samme navn som Philips Hue bruker) og fargestemninger som passer rommet, pluss én for årstiden.
enum AutoScenes {
    struct Item: Identifiable, Hashable {
        let id: String           // engelsk nøkkel / stemnings-id
        let name: String
        let white: Bool
        var mirek = 366.0
        var bri = 100.0
        var mood: String? = nil
    }

    static let whites: [(String, Double, Double)] = [("Bright", 366, 100), ("Concentrate", 233, 100), ("Read", 346, 100),
                                                     ("Relax", 447, 56), ("Dimmed", 366, 30), ("Nightlight", 500, 1)]

    static let roomMoods: [String: [String]] = [
        "living": ["Solnedgang", "Peiskos", "Nordlys", "Rolig kveld"],
        "bedroom": ["Rolig kveld", "Romantisk", "Hav", "Midnattssol"],
        "kids": ["Kirsebærblomst", "Under vann", "Galakse", "8-bit eventyr"],
        "kitchen": ["God morgen", "Fokus", "Tropisk", "Skog"],
        "office": ["Fokus", "Skog", "Hav", "Gaming"],
        "bathroom": ["Hav", "Under vann", "Midnattssol"],
        "outdoor": ["Solnedgang", "Tropisk", "Fest"],
        "other": ["Solnedgang", "Nordlys", "Rolig kveld", "Fest"],
    ]

    static func kind(_ a: String) -> String {
        switch a {
        case "living_room", "lounge", "tv", "dining", "man_cave", "recreation", "reading", "music", "home", "downstairs", "upstairs", "top_floor", "attic": return "living"
        case "bedroom", "guest_room": return "bedroom"
        case "kids_bedroom", "nursery": return "kids"
        case "kitchen": return "kitchen"
        case "office", "studio", "computer", "gym": return "office"
        case "bathroom", "toilet": return "bathroom"
        case "terrace", "garden", "balcony", "porch", "driveway", "carport", "pool", "barbecue", "front_door", "garage": return "outdoor"
        default: return "other"
        }
    }

    static func seasonMood(_ month: Int) -> String? {
        switch month {
        case 12: return "Juletre"
        case 10: return "Halloween"
        case 3, 4: return "Påskemorgen"
        case 9, 11: return "Høstløv"
        case 6, 7: return "Midnattssol"
        default: return nil
        }
    }

    static func plan(archetype: String, month: Int, existing: [String]) -> [Item] {
        let have = Set(existing.map(SceneSync.fold))
        var out: [Item] = whites.map { Item(id: $0.0, name: String(localized: String.LocalizationValue($0.0)), white: true, mirek: $0.1, bri: $0.2) }
        var moods = roomMoods[kind(archetype)] ?? roomMoods["other"]!
        if let s = seasonMood(month), !moods.contains(s) { moods.append(s) }
        for id in moods {
            guard let m = Moods.all.first(where: { $0.id == id }) else { continue }
            out.append(Item(id: id, name: m.name, white: false, mood: id))
        }
        return out.filter { it in
            let names = it.white ? [it.id, it.name] : [it.id, it.name, Moods.all.first { $0.id == it.id }?.en ?? ""]
            return names.allSatisfy { !have.contains(SceneSync.fold($0)) }
        }
    }

    static func seed(_ group: String, _ key: String) -> UInt64 {
        SHA256.hash(data: Data("\(group):\(key)".utf8)).prefix(8).reduce(0) { ($0 << 8) | UInt64($1) }
    }

    static func preview(_ it: Item) -> [Color] {
        if it.white { return [ColorMath.mirekToColor(it.mirek)] }
        return (Moods.all.first { $0.id == it.mood }?.colors ?? []).prefix(5).map { Color(hex: $0) }
    }

    /// Scenehandlinger per lampe. Hvite scener bruker ekte hvittone der lampen kan det.
    @MainActor static func actions(_ it: Item, lights: [HueLight], group: String, store: HueStore) -> [[String: Any]] {
        if it.white {
            return lights.map { l in
                var a: [String: Any] = ["on": ["on": true], "dimming": ["brightness": it.bri]]
                if l.hasCT { a["color_temperature"] = ["mirek": Int(min(l.mirek.upperBound, max(l.mirek.lowerBound, it.mirek)))] }
                else if l.hasColor { let (x, y) = Generator.xy(ColorMath.mirekToColor(it.mirek).hexString); a["color"] = ["xy": ["x": x, "y": y]] }
                return ["target": ["rid": l.id, "rtype": "light"], "action": a]
            }
        }
        guard let m = Moods.all.first(where: { $0.id == it.mood }) else { return [] }
        let d = Generator.generate(lights: lights, harmony: .style, mood: m, brightness: 60, variation: 35, seed: seed(group, it.id))
        return d.compactMap { id, dr in lights.first { $0.id == id }.map { ["target": ["rid": id, "rtype": "light"], "action": store.action(for: $0, dr)] } }
    }
}

extension HueStore {
    func createAutoScenes(_ items: [AutoScenes.Item], room: HueRoom) async throws -> Int {
        let ls = lightsIn(room)
        guard !ls.isEmpty else { throw HueError.bad(String(localized: "The room has no lights.")) }
        if demo {
            for it in items { scenes.append(HueScene(id: UUID().uuidString, name: it.name, groupId: room.id, colors: AutoScenes.preview(it))) }
            return items.count
        }
        guard let c = client else { throw HueError.notConnected }
        var n = 0
        for it in items {
            let body: [String: Any] = ["type": "scene", "metadata": ["name": String(it.name.prefix(32))],
                                       "group": ["rid": room.id, "rtype": room.isZone ? "zone" : "room"],
                                       "actions": AutoScenes.actions(it, lights: ls, group: room.id, store: self)]
            _ = try await c.post("scene", body); n += 1
        }
        await refresh()
        return n
    }
}

struct AutoScenesSheet: View {
    @EnvironmentObject var hue: HueStore
    @Environment(\.dismiss) private var dismiss
    let room: HueRoom
    @State private var items: [AutoScenes.Item] = []
    @State private var chosen: Set<String> = []
    @State private var busy = false
    @State private var note: String?
    var done: (String) -> Void = { _ in }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(String(localized: "Glow Studio creates scenes that suit \(room.name): white light for the whole day and colour moods. They are saved on the Bridge, so they also appear in the Hue app and on the PC."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if items.isEmpty {
                    Text(String(localized: "The room already has all the suggestions.")).foregroundStyle(.secondary)
                }
                ForEach(items) { it in
                    Button {
                        if chosen.contains(it.id) { chosen.remove(it.id) } else { chosen.insert(it.id) }
                    } label: {
                        HStack(spacing: 12) {
                            let cols = AutoScenes.preview(it)
                            RoundedRectangle(cornerRadius: 6).fill(LinearGradient(colors: cols.count > 1 ? cols : cols + cols, startPoint: .leading, endPoint: .trailing))
                                .frame(width: 40, height: 22)
                            Text(it.name).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: chosen.contains(it.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(chosen.contains(it.id) ? Theme.accent : .secondary)
                        }
                    }
                }
                if let note { Text(note).font(.footnote).foregroundStyle(.red) }
            }
            .navigationTitle(String(localized: "Create scenes automatically"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Create the scenes")) {
                        busy = true
                        let pick = items.filter { chosen.contains($0.id) }
                        Task {
                            do {
                                let n = try await hue.createAutoScenes(pick, room: room)
                                Haptics.success(); done(String(localized: "\(n) scenes created in \(room.name)."))
                                dismiss()
                            } catch { note = error.localizedDescription; busy = false }
                        }
                    }.disabled(busy || chosen.isEmpty)
                }
            }
            .onAppear {
                items = AutoScenes.plan(archetype: room.archetype, month: Calendar.current.component(.month, from: Date()),
                                        existing: hue.scenes.filter { $0.groupId == room.id }.map(\.name))
                chosen = Set(items.map(\.id))
            }
        }
    }
}
