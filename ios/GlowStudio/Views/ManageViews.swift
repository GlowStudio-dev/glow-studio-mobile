import SwiftUI
import PhotosUI
import Compression

// Funksjonene fra PC-appen som manglet på telefonen: lamper og rom (nytt navn, flytt, soner, nye rom),
// scener (favoritter, dynamisk, rediger lamper, nytt navn, kopier, del som kode, importer) og utseende.

// MARK: - favoritter (lagres på telefonen)
enum Favorites {
    static var ids: [String] { UserDefaults.standard.stringArray(forKey: "GlowFavorites") ?? [] }
    static func has(_ id: String) -> Bool { ids.contains(id) }
    static func toggle(_ id: String) {
        var l = ids
        if let i = l.firstIndex(of: id) { l.remove(at: i) } else { l.append(id) }
        UserDefaults.standard.set(l, forKey: "GlowFavorites")
    }
}

// MARK: - deling av scener (samme kode som PC-appen: GLOW1:…)
enum SceneShare {
    static let prefix = "GLOW1:"

    static func adler32(_ d: Data) -> UInt32 {
        var a: UInt32 = 1, b: UInt32 = 0
        for x in d { a = (a + UInt32(x)) % 65521; b = (b + a) % 65521 }
        return (b << 16) | a
    }

    static func deflate(_ d: Data) -> Data? {
        let cap = d.count + 1024
        var out = Data(count: cap)
        let n = out.withUnsafeMutableBytes { dst in d.withUnsafeBytes { src in
            compression_encode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, cap, src.bindMemory(to: UInt8.self).baseAddress!, d.count, nil, COMPRESSION_ZLIB)
        } }
        guard n > 0 else { return nil }
        var z = Data([0x78, 0xDA]); z.append(out.prefix(n))
        let ad = adler32(d)
        z.append(contentsOf: [UInt8(ad >> 24), UInt8((ad >> 16) & 255), UInt8((ad >> 8) & 255), UInt8(ad & 255)])
        return z
    }

    static func inflate(_ z: Data) -> Data? {
        guard z.count > 6 else { return nil }
        let raw = z.dropFirst(2).dropLast(4)
        let cap = 65536
        var out = Data(count: cap)
        let n = out.withUnsafeMutableBytes { dst in Data(raw).withUnsafeBytes { src in
            compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, cap, src.bindMemory(to: UInt8.self).baseAddress!, raw.count, nil, COMPRESSION_ZLIB)
        } }
        return n > 0 ? out.prefix(n) : nil
    }

    static func code(for raw: [String: Any], name: String) -> String? {
        var lamps: [[String: Any]] = []
        for a in (raw["actions"] as? [[String: Any]] ?? []).prefix(50) {
            let act = a["action"] as? [String: Any] ?? [:]
            var item: [String: Any] = ["on": (act["on"] as? [String: Any])?["on"] as? Bool ?? true,
                                       "bri": Int(((act["dimming"] as? [String: Any])?["brightness"] as? Double ?? 70).rounded())]
            if let xy = (act["color"] as? [String: Any])?["xy"] as? [String: Any], let x = xy["x"] as? Double, let y = xy["y"] as? Double {
                item["hex"] = ColorMath.xyToColor(x: x, y: y).hexString
            } else if let m = (act["color_temperature"] as? [String: Any])?["mirek"] as? Double {
                item["mirek"] = Int(m)
            } else { item["hex"] = "FFD6A0" }
            lamps.append(item)
        }
        guard !lamps.isEmpty else { return nil }
        let obj: [String: Any] = ["format": "glowscene", "version": 1, "name": String(name.prefix(32)), "speed": raw["speed"] as? Double ?? 0.4, "lamps": lamps]
        guard let json = try? JSONSerialization.data(withJSONObject: obj), let z = deflate(json) else { return nil }
        return prefix + z.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// (navn, lamper: (på, lysstyrke, hex eller nil, mirek eller nil))
    static func decode(_ text: String) -> (String, [(Bool, Double, String?, Double?)])? {
        var s = text.filter { !$0.isWhitespace }
        guard s.hasPrefix(prefix) else { return nil }
        s.removeFirst(prefix.count)
        s = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        guard let z = Data(base64Encoded: s), let d = inflate(z),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], o["format"] as? String == "glowscene",
              let lamps = o["lamps"] as? [[String: Any]], !lamps.isEmpty else { return nil }
        let name = String(((o["name"] as? String) ?? "Scene").prefix(32))
        return (name, lamps.prefix(50).map { l in
            (l["on"] as? Bool ?? true, min(100, max(1, (l["bri"] as? Double) ?? Double(l["bri"] as? Int ?? 70))),
             (l["hex"] as? String).map { String($0.prefix(6)).uppercased() }, (l["mirek"] as? Double) ?? (l["mirek"] as? Int).map(Double.init))
        })
    }
}

// MARK: - HueStore: handlinger
extension HueStore {
    func rawScene(_ id: String) async -> [String: Any]? {
        guard let c = client else { return nil }
        return try? await c.get("scene").first { $0["id"] as? String == id }
    }

    func recallDynamic(_ s: HueScene) {
        recall(s)
        guard !demo, let c = client else { return }
        Task { try? await c.put("scene", s.id, ["recall": ["action": "dynamic_palette"]]) }
    }

    func renameScene(_ s: HueScene, to name: String) async throws {
        let clean = String(name.trimmingCharacters(in: .whitespaces).prefix(32))
        guard !clean.isEmpty else { throw HueError.bad(String(localized: "The scene name must be 1–32 characters.")) }
        if let i = scenes.firstIndex(where: { $0.id == s.id }) { scenes[i].name = clean }
        guard !demo, let c = client else { return }
        try await c.put("scene", s.id, ["metadata": ["name": clean]])
    }

    func copySceneEverywhere(_ s: HueScene) async -> Int {
        var n = 0
        let here = Set(scenes.filter { SceneSync.fold($0.name) == SceneSync.fold(s.name) }.map(\.groupId))
        for r in rooms where r.id != s.groupId && !here.contains(r.id) && !r.lightIds.isEmpty {
            if (try? await copyScene(s, to: r)) != nil { n += 1 }
        }
        return n
    }

    func importShared(_ code: String, to room: HueRoom) async throws -> String {
        guard let (name, lamps) = SceneShare.decode(code) else { throw HueError.bad(String(localized: "That doesn't look like a Glow Studio scene code.")) }
        var drafts: [String: Draft] = [:]
        for (i, l) in lightsIn(room).sorted(by: { $0.name < $1.name }).enumerated() {
            let src = lamps[i % lamps.count]
            drafts[l.id] = Draft(hex: src.2 ?? ColorMath.mirekToColor(src.3 ?? 370).hexString, brightness: src.1, on: src.0)
        }
        try await saveScene(name: name, room: room, drafts: drafts, activate: true)
        return name
    }

    /// Lagrer endrede lamper i en scene (fra scene-redigering).
    func saveSceneEdit(_ s: HueScene, name: String, drafts: [String: Draft]) async throws {
        let clean = String(name.trimmingCharacters(in: .whitespaces).prefix(32))
        if let i = scenes.firstIndex(where: { $0.id == s.id }) {
            scenes[i].name = clean.isEmpty ? s.name : clean
            scenes[i].colors = drafts.values.filter(\.on).map { Color(hex: $0.hex) }
        }
        guard !demo, let c = client else { return }
        let acts: [[String: Any]] = drafts.compactMap { id, d in lights[id].map { ["target": ["rid": id, "rtype": "light"], "action": action(for: $0, d)] } }
        var body: [String: Any] = ["actions": acts]
        if !clean.isEmpty { body["metadata"] = ["name": clean] }
        try await c.put("scene", s.id, body)
        Task { await refresh() }      // svar med en gang – oppdater i bakgrunnen
    }

    // rom og soner
    func moveLight(_ id: String, toRoom target: String?) async throws {
        guard let l = lights[id] else { return }
        if demo {
            for i in rooms.indices where !rooms[i].isZone { rooms[i].lightIds.removeAll { $0 == id } }
            if let t = target, let i = rooms.firstIndex(where: { $0.id == t }) { rooms[i].lightIds.append(id) }
            return
        }
        guard let c = client else { throw HueError.notConnected }
        let raw = try await c.get("room")
        let ids: Set<String> = [l.device, id]
        for r in raw {
            guard let rid = r["id"] as? String, rid != target else { continue }
            let kids = r["children"] as? [[String: Any]] ?? []
            if kids.contains(where: { ids.contains($0["rid"] as? String ?? "") }) {
                try await c.put("room", rid, ["children": kids.filter { !ids.contains($0["rid"] as? String ?? "") }.map { ["rid": $0["rid"] ?? "", "rtype": $0["rtype"] ?? ""] }])
            }
        }
        if let t = target, let r = raw.first(where: { $0["id"] as? String == t }) {
            var kids = (r["children"] as? [[String: Any]] ?? []).filter { !ids.contains($0["rid"] as? String ?? "") }.map { ["rid": $0["rid"] ?? "", "rtype": $0["rtype"] ?? ""] as [String: Any] }
            kids.append(l.device.isEmpty ? ["rid": id, "rtype": "light"] : ["rid": l.device, "rtype": "device"])
            try await c.put("room", t, ["children": kids])
        }
        await refresh()
    }

    func setInZone(_ id: String, zone: String, member: Bool) async throws {
        if demo {
            if let i = rooms.firstIndex(where: { $0.id == zone }) {
                rooms[i].lightIds.removeAll { $0 == id }
                if member { rooms[i].lightIds.append(id) }
            }
            return
        }
        guard let c = client, let z = try await c.get("zone").first(where: { $0["id"] as? String == zone }) else { throw HueError.notConnected }
        var kids = (z["children"] as? [[String: Any]] ?? []).filter { $0["rid"] as? String != id }.map { ["rid": $0["rid"] ?? "", "rtype": $0["rtype"] ?? ""] as [String: Any] }
        if member { kids.append(["rid": id, "rtype": "light"]) }
        guard !kids.isEmpty else { throw HueError.bad(String(localized: "A zone needs at least one light. Delete the zone instead.")) }
        try await c.put("zone", zone, ["children": kids])
        await refresh()
    }

    func createGroup(zone: Bool, name: String, archetype: String, lightIds: [String]) async throws {
        let clean = String(name.trimmingCharacters(in: .whitespaces).prefix(32))
        guard !clean.isEmpty else { throw HueError.bad(String(localized: "The name must be 1–32 characters.")) }
        if zone && lightIds.isEmpty { throw HueError.bad(String(localized: "Choose at least one light for the zone.")) }
        if demo {
            rooms.append(HueRoom(id: UUID().uuidString, name: clean, archetype: archetype, groupedLight: nil, lightIds: lightIds, isZone: zone, idV1: nil))
            return
        }
        guard let c = client else { throw HueError.notConnected }
        var kids: [[String: Any]] = []
        for id in lightIds {
            if zone { kids.append(["rid": id, "rtype": "light"]) }
            else if let d = lights[id]?.device, !d.isEmpty, !kids.contains(where: { $0["rid"] as? String == d }) { kids.append(["rid": d, "rtype": "device"]) }
        }
        if !zone {                                    // en lampe kan bare være i ett rom: ta den ut av det gamle først
            for id in lightIds { try? await moveLight(id, toRoom: nil) }
        }
        _ = try await c.post(zone ? "zone" : "room", ["type": zone ? "zone" : "room", "metadata": ["name": clean, "archetype": archetype], "children": kids])
        await refresh()
    }

    func renameGroup(_ r: HueRoom, to name: String, archetype: String? = nil) async throws {
        let clean = String(name.trimmingCharacters(in: .whitespaces).prefix(32))
        guard !clean.isEmpty else { throw HueError.bad(String(localized: "The name must be 1–32 characters.")) }
        if let i = rooms.firstIndex(where: { $0.id == r.id }) { rooms[i].name = clean; if let a = archetype { rooms[i].archetype = a } }
        guard !demo, let c = client else { return }
        try await c.put(r.isZone ? "zone" : "room", r.id, ["metadata": ["name": clean, "archetype": archetype ?? r.archetype]])
    }

    func deleteGroup(_ r: HueRoom) async throws {
        rooms.removeAll { $0.id == r.id }
        scenes.removeAll { $0.groupId == r.id }
        guard !demo, let c = client else { return }
        try await c.delete(r.isZone ? "zone" : "room", r.id)
        await refresh()
    }
}

// MARK: - lamper og rom
struct LightsAndRoomsView: View {
    @EnvironmentObject var hue: HueStore
    @State private var editLight: String?
    @State private var newGroup: Bool?          // false = rom, true = sone
    @State private var editGroup: HueRoom?

    private var rooms: [HueRoom] { hue.rooms.filter { !$0.isZone } }
    private var zones: [HueRoom] { hue.rooms.filter(\.isZone) }
    private var loose: [HueLight] {
        let inRoom = Set(rooms.flatMap(\.lightIds))
        return hue.lights.values.filter { !inRoom.contains($0.id) }.sorted { $0.name < $1.name }
    }

    var body: some View {
        List {
            ForEach(rooms) { r in
                Section {
                    ForEach(hue.lightsIn(r).sorted { $0.name < $1.name }) { l in lightRow(l) }
                } header: { groupHeader(r) }
            }
            if !loose.isEmpty {
                Section(String(localized: "Not in a room")) { ForEach(loose) { lightRow($0) } }
            }
            ForEach(zones) { z in
                Section {
                    ForEach(hue.lightsIn(z).sorted { $0.name < $1.name }) { l in lightRow(l) }
                } header: { groupHeader(z) }
            }
        }
        .navigationTitle(String(localized: "Lights and rooms"))
        .toolbar {
            Menu {
                Button { newGroup = false } label: { Label(String(localized: "New room"), systemImage: "plus.square") }
                Button { newGroup = true } label: { Label(String(localized: "New zone"), systemImage: "square.stack.3d.up") }
            } label: { Image(systemName: "plus") }
        }
        .sheet(item: Binding(get: { editLight.map { IdBox(id: $0) } }, set: { editLight = $0?.id })) { b in LampEditSheet(lightId: b.id) }
        .sheet(item: Binding(get: { newGroup.map { IdBox(id: $0 ? "zone" : "room") } }, set: { newGroup = $0.map { $0.id == "zone" } })) { b in
            GroupEditSheet(group: nil, zone: b.id == "zone")
        }
        .sheet(item: $editGroup) { g in GroupEditSheet(group: g, zone: g.isZone) }
    }

    private func groupHeader(_ r: HueRoom) -> some View {
        HStack {
            Label(r.name, systemImage: Symbols.room(r.archetype, zone: r.isZone))
            Spacer()
            Button(String(localized: "Edit")) { editGroup = r }.font(.caption.weight(.semibold))
        }
    }

    private func lightRow(_ l: HueLight) -> some View {
        Button { editLight = l.id } label: {
            HStack(spacing: 12) {
                Circle().fill(l.on ? l.color : Color.gray.opacity(0.35)).frame(width: 14, height: 14)
                Text(l.name).foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }
}

struct IdBox: Identifiable { let id: String }

/// Én lampe: nytt navn, hvilket rom og hvilke soner, og blink for å finne den.
struct LampEditSheet: View {
    @EnvironmentObject var hue: HueStore
    @Environment(\.dismiss) private var dismiss
    let lightId: String
    @State private var name = ""
    @State private var note: String?
    @State private var roomSel = ""
    @State private var zoneSel = Set<String>()

    var body: some View {
        NavigationStack {
            Form {
                Section(String(localized: "Name")) {
                    TextField(String(localized: "Name"), text: $name)
                    Button(String(localized: "Save the name")) {
                        let n = name
                        Task { do { try await hue.renameLight(lightId, to: n); saved() } catch { note = "⚠︎ " + error.localizedDescription } }
                    }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Section {
                    // vises med en gang (før hoppet valget tilbake til appen hadde hentet fra Bridgen på nytt)
                    Picker(String(localized: "Room"), selection: Binding(get: { roomSel }, set: { v in
                        let old = roomSel; roomSel = v
                        Task {
                            do { try await hue.moveLight(lightId, toRoom: v.isEmpty ? nil : v); saved() }
                            catch { roomSel = old; note = "⚠︎ " + error.localizedDescription }
                        }
                    })) {
                        Text(String(localized: "Not in a room")).tag("")
                        ForEach(hue.rooms.filter { !$0.isZone }) { Text($0.name).tag($0.id) }
                    }
                } header: { Text(String(localized: "Room")) }
                let zones = hue.rooms.filter(\.isZone)
                if !zones.isEmpty {
                    Section {
                        ForEach(zones) { z in
                            Toggle(z.name, isOn: Binding(get: { zoneSel.contains(z.id) }, set: { v in
                                if v { zoneSel.insert(z.id) } else { zoneSel.remove(z.id) }
                                Task {
                                    do { try await hue.setInZone(lightId, zone: z.id, member: v); saved() }
                                    catch { if v { zoneSel.remove(z.id) } else { zoneSel.insert(z.id) }; note = "⚠︎ " + error.localizedDescription }
                                }
                            }))
                        }
                    } header: { Text(String(localized: "Zones")) }
                    footer: { Text(String(localized: "Room and zones are saved as soon as you change them.")) }
                }
                // hva lampen gjør når strømmen kommer tilbake (f.eks. når du slår på veggbryteren) – som i Hue-appen
                if hue.lights[lightId]?.powerup == true {
                    Section {
                        Picker(String(localized: "When the power comes back"), selection: Binding(
                            get: { hue.lights[lightId]?.powerupPreset ?? "" },
                            set: { v in Task { do { try await hue.setPowerup([lightId], preset: v); saved() } catch { note = "⚠︎ " + error.localizedDescription } } })) {
                            if !(Extras.powerupPresets.map(\.0)).contains(hue.lights[lightId]?.powerupPreset ?? "") { Text(String(localized: "Custom")).tag(hue.lights[lightId]?.powerupPreset ?? "") }
                            ForEach(Extras.powerupPresets, id: \.0) { Text($0.1).tag($0.0) }
                        }
                        .pickerStyle(.inline).labelsHidden()
                        Button(String(localized: "Use “As before the power cut” for all lights")) {
                            let all = hue.lights.values.filter(\.powerup).map(\.id)
                            Task { do { try await hue.setPowerup(all, preset: "powerfail"); saved() } catch { note = "⚠︎ " + error.localizedDescription } }
                        }
                    } header: { Text(String(localized: "When the power comes back")) }
                    footer: { Text(String(localized: "What should the light do when the power comes back (or you flip the wall switch)?")) }
                }
                Section { Button(String(localized: "Blink to find")) { hue.identify(lightId) } }
                if let note {
                    Section {
                        if note.hasPrefix("⚠︎ ") { Label(String(note.dropFirst(2)), systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange) }
                        else { Label(note, systemImage: "checkmark.circle.fill").font(.footnote).foregroundStyle(.green) }
                    }
                }
            }
            .navigationTitle(hue.lights[lightId]?.name ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Done")) { dismiss() } } }
            .onAppear {
                name = hue.lights[lightId]?.name ?? ""
                roomSel = hue.roomOf(lightId)?.id ?? ""
                zoneSel = Set(hue.rooms.filter { $0.isZone && $0.lightIds.contains(lightId) }.map(\.id))
            }
        }
    }

    private func saved() { Haptics.success(); note = String(localized: "Saved.") }
}

/// Nytt eller eksisterende rom / sone: navn, type og lamper. Kan slettes.
struct GroupEditSheet: View {
    @EnvironmentObject var hue: HueStore
    @Environment(\.dismiss) private var dismiss
    let group: HueRoom?
    let zone: Bool
    @State private var name = ""
    @State private var archetype = "living_room"
    @State private var chosen: Set<String> = []
    @State private var note: String?
    @State private var confirmDelete = false

    private let types: [(String, String)] = [
        ("living_room", String(localized: "Living room")), ("kitchen", String(localized: "Kitchen")), ("dining", String(localized: "Dining room")),
        ("bedroom", String(localized: "Bedroom")), ("kids_bedroom", String(localized: "Kids' room")), ("bathroom", String(localized: "Bathroom")),
        ("office", String(localized: "Office")), ("hallway", String(localized: "Hallway")), ("garage", String(localized: "Garage")),
        ("terrace", String(localized: "Terrace")), ("garden", String(localized: "Garden")), ("other", String(localized: "Other")),
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section(String(localized: "Name")) { TextField(String(localized: "Name"), text: $name) }
                Section(String(localized: "Type")) {
                    Picker(String(localized: "Type"), selection: $archetype) { ForEach(types, id: \.0) { Text($0.1).tag($0.0) } }
                }
                if group == nil {
                    Section(String(localized: "Lights")) {
                        ForEach(hue.lights.values.sorted { $0.name < $1.name }) { l in
                            Toggle(l.name, isOn: Binding(get: { chosen.contains(l.id) }, set: { v in if v { chosen.insert(l.id) } else { chosen.remove(l.id) } }))
                        }
                    }
                }
                if let g = group {
                    Section { Button(zone ? String(localized: "Delete zone") : String(localized: "Delete room"), role: .destructive) { confirmDelete = true } }
                    .confirmationDialog(String(localized: "Delete «\(g.name)»?"), isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button(String(localized: "Delete"), role: .destructive) {
                            Task { do { try await hue.deleteGroup(g); dismiss() } catch { note = error.localizedDescription } }
                        }
                    } message: { Text(String(localized: "The lights are kept. Scenes in it are deleted.")) }
                }
                if let note { Section { Text(note).font(.footnote) } }
            }
            .navigationTitle(group?.name ?? (zone ? String(localized: "New zone") : String(localized: "New room")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Save")) {
                        Task {
                            do {
                                if let g = group { try await hue.renameGroup(g, to: name, archetype: archetype) }
                                else { try await hue.createGroup(zone: zone, name: name, archetype: archetype, lightIds: Array(chosen)) }
                                Haptics.success(); dismiss()
                            } catch { note = error.localizedDescription }
                        }
                    }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { if let g = group { name = g.name; archetype = g.archetype.isEmpty ? "other" : g.archetype } else { archetype = zone ? "other" : "living_room" } }
        }
    }
}

// MARK: - scener: meny, redigering og import
struct SceneMenuItems: View {
    @EnvironmentObject var hue: HueStore
    @EnvironmentObject var apple: AppleHomeStore
    let scene: HueScene
    @Binding var editing: HueScene?
    @Binding var renaming: HueScene?
    @Binding var note: String?

    var body: some View {
        Button { Favorites.toggle(scene.id); hue.objectWillChange.send() } label: {
            Label(Favorites.has(scene.id) ? String(localized: "Remove from favourites") : String(localized: "Add to favourites"),
                  systemImage: Favorites.has(scene.id) ? "star.slash" : "star")
        }
        Button { Task { await hue.toggleDynamic(scene) } } label: {
            Label(scene.dynamic ? String(localized: "Stop the colours") : String(localized: "Let the colours roll"), systemImage: scene.dynamic ? "pause.fill" : "play.fill")
        }
        Button { SceneDynamicRouter.shared.scene = scene } label: { Label(String(localized: "Colours and speed …"), systemImage: "paintpalette") }
        Button { editing = scene } label: { Label(String(localized: "Edit scene"), systemImage: "slider.horizontal.3") }
        Button { renaming = scene } label: { Label(String(localized: "Rename"), systemImage: "pencil") }
        if let room = hue.rooms.first(where: { $0.id == scene.groupId }) {
            Button {
                Task { do { try await hue.updateScene(scene, room: room); note = String(localized: "Saved «\(scene.name)».") } catch { note = "⚠︎ " + String(localized: "Couldn't save the scene: ") + error.localizedDescription } }
            } label: { Label(String(localized: "Save the lights as they are now"), systemImage: "square.and.arrow.down") }
        }
        Menu {
            ForEach(hue.rooms.filter { $0.id != scene.groupId }) { r in
                Button(r.name) { Task { do { try await hue.copyScene(scene, to: r); note = String(localized: "«\(scene.name)» was added to \(r.name).") } catch { note = "⚠︎ " + String(localized: "Couldn't copy the scene: ") + error.localizedDescription } } }
            }
            Divider()
            Button(String(localized: "All rooms")) { Task { let n = await hue.copySceneEverywhere(scene); note = String(localized: "Added to \(n) rooms.") } }
        } label: { Label(String(localized: "Copy to"), systemImage: "plus.square.on.square") }
        Button {
            Task {
                // før ble koden bare kopiert i det stille – og feilet hentingen, skjedde ingenting.
                // Nå åpnes delingsvinduet (Meldinger, AirDrop, e-post …), og feil vises.
                var raw = await hue.rawScene(scene.id)
                if raw == nil && hue.demo {                                   // demo: lag scenen ut fra fargene
                    var acts: [[String: Any]] = []
                    for c in scene.colors {
                        let p = Generator.xy(c.hexString)
                        let act: [String: Any] = ["on": ["on": true], "dimming": ["brightness": 70.0], "color": ["xy": ["x": p.0, "y": p.1]]]
                        acts.append(["action": act])
                    }
                    raw = ["actions": acts]
                }
                guard let raw, let code = SceneShare.code(for: raw, name: scene.name) else {
                    note = "⚠︎ " + String(localized: "Couldn't share the scene. Check the connection to the Bridge and try again.")
                    return
                }
                UIPasteboard.general.string = code
                ShareRouter.shared.item = SharedText(text: String(localized: "«\(scene.name)» from Glow Studio. In Glow Studio: Scenes → Import scene, and paste this code:") + "\n\n" + code)
            }
        } label: { Label(String(localized: "Share scene"), systemImage: "square.and.arrow.up") }
        // lager en scene i Apple Hjem med samme farger – Hue-lampene må være koblet til Apple Hjem (HomeKit eller Matter)
        Button {
            Task {
                guard let raw = await hue.rawScene(scene.id) else {
                    note = "⚠︎ " + String(localized: "Couldn't share the scene. Check the connection to the Bridge and try again."); return
                }
                var lamps: [AppleHomeStore.SceneLampState] = []
                for a in raw["actions"] as? [[String: Any]] ?? [] {
                    guard let rid = (a["target"] as? [String: Any])?["rid"] as? String, let l = hue.lights[rid] else { continue }
                    let act = a["action"] as? [String: Any] ?? [:]
                    var hex: String? = nil
                    if let xy = (act["color"] as? [String: Any])?["xy"] as? [String: Any], let x = xy["x"] as? Double, let y = xy["y"] as? Double {
                        hex = ColorMath.xyToColor(x: x, y: y).hexString
                    }
                    lamps.append(.init(name: l.name, on: (act["on"] as? [String: Any])?["on"] as? Bool ?? true,
                                       brightness: (act["dimming"] as? [String: Any])?["brightness"] as? Double ?? 100,
                                       hex: hex, mirek: (act["color_temperature"] as? [String: Any])?["mirek"] as? Double))
                }
                let room = hue.rooms.first { $0.id == scene.groupId }?.name
                let title = room.map { "\(scene.name) – \($0)" } ?? scene.name
                do {
                    let (found, total) = try await apple.addSceneToAppleHome(name: String(title.prefix(32)), lamps: lamps)
                    note = found == total ? String(localized: "«\(title)» is now in the Home app.")
                                          : String(localized: "«\(title)» is now in the Home app (\(found) of \(total) lights were found there).")
                    Haptics.success()
                } catch { note = "⚠︎ " + error.localizedDescription }
            }
        } label: { Label(String(localized: "Add to Apple Home"), systemImage: "homekit") }
        if !hue.otherScenes(sameNameAs: scene).isEmpty {
            Button { Task { _ = await hue.makeScenesLike(scene) } } label: {
                Label(String(localized: "Make all «\(scene.name)» scenes like this one"), systemImage: "equal.circle")
            }
        }
        Button(role: .destructive) { Task { await hue.deleteScene(scene) } } label: { Label(String(localized: "Delete scene"), systemImage: "trash") }
    }
}

/// Tekst som skal deles med delingsvinduet (Meldinger, AirDrop, e-post …).
struct SharedText: Identifiable { let id = UUID(); let text: String }

@MainActor final class ShareRouter: ObservableObject {
    static let shared = ShareRouter()
    @Published var item: SharedText?
}

/// iOS sitt vanlige delingsvindu.
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// Ark som henger på en skjerm og håndterer redigering / nytt navn for scenene.
/// Hvilken scene som skal få «Farger og fart»-vinduet (åpnes fra scenemenyen).
@MainActor final class SceneDynamicRouter: ObservableObject {
    static let shared = SceneDynamicRouter()
    @Published var scene: HueScene?
}

struct SceneSheets: ViewModifier {
    @EnvironmentObject var hue: HueStore
    @Binding var editing: HueScene?
    @Binding var renaming: HueScene?
    @Binding var note: String?
    @State private var newName = ""
    @ObservedObject private var router = SceneDynamicRouter.shared
    @ObservedObject private var share = ShareRouter.shared

    func body(content: Content) -> some View {
        content
            .sheet(item: $router.scene) { s in SceneDynamicSheet(scene: s) }
            .sheet(item: $share.item) { t in ActivityView(items: [t.text]).presentationDetents([.medium, .large]) }
            .sheet(item: $editing) { s in SceneEditorView(scene: s) }
            .alert(String(localized: "Rename"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField(String(localized: "Name"), text: $newName)
                Button(String(localized: "Save")) {
                    if let s = renaming { let n = newName; Task { do { try await hue.renameScene(s, to: n) } catch { note = error.localizedDescription } } }
                    renaming = nil
                }
                Button(String(localized: "Cancel"), role: .cancel) { renaming = nil }
            }
            .onChange(of: renaming?.id) { _, _ in newName = renaming?.name ?? "" }
    }
}

extension View {
    func sceneSheets(editing: Binding<HueScene?>, renaming: Binding<HueScene?>, note: Binding<String?>) -> some View {
        modifier(SceneSheets(editing: editing, renaming: renaming, note: note))
    }
}

/// Rediger en scene lampe for lampe (som på PC-en): av/på, lysstyrke og farge.
struct SceneEditorView: View {
    @EnvironmentObject var hue: HueStore
    @Environment(\.dismiss) private var dismiss
    let scene: HueScene
    @State private var name = ""
    @State private var drafts: [String: Draft] = [:]
    @State private var order: [String] = []
    @State private var note: String?
    @State private var live = false

    var body: some View {
        NavigationStack {
            Form {
                Section(String(localized: "Name")) { TextField(String(localized: "Name"), text: $name) }
                // én farge og lysstyrke på alle lampene med ett trykk – endre etterpå den ene som skal skille seg ut
                Section {
                    ColorPicker(String(localized: "Colour for all lights"), selection: Binding(
                        get: { Color(hex: drafts[order.first ?? ""]?.hex ?? "FFD6A0") },
                        set: { c in for id in order { drafts[id]?.hex = c.hexString; drafts[id]?.on = true }; changed() }), supportsOpacity: false)
                    HStack {
                        Text(String(localized: "Brightness for all"))
                        Slider(value: Binding(get: { drafts[order.first ?? ""]?.brightness ?? 70 },
                                              set: { v in for id in order { drafts[id]?.brightness = v } }), in: 1...100,
                               onEditingChanged: { e in if !e { changed() } })
                    }
                } header: { Text(String(localized: "Give all the same colour")) }
                footer: { Text(String(localized: "Then change the one light that should stand out. Hold a light to use its colour on all.")) }
                Section {
                    Toggle(String(localized: "Show on the lights while I adjust"), isOn: $live)
                    ForEach(order, id: \.self) { id in
                        if let l = hue.lights[id] {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(l.name).font(.subheadline.weight(.semibold))
                                    Spacer()
                                    ColorPicker("", selection: Binding(get: { Color(hex: drafts[id]?.hex ?? "FFD6A0") },
                                                                       set: { drafts[id]?.hex = $0.hexString; changed() }), supportsOpacity: false).labelsHidden()
                                    Toggle("", isOn: Binding(get: { drafts[id]?.on ?? true }, set: { drafts[id]?.on = $0; changed() })).labelsHidden()
                                }
                                Slider(value: Binding(get: { drafts[id]?.brightness ?? 70 }, set: { drafts[id]?.brightness = $0 }), in: 1...100, onEditingChanged: { e in if !e { changed() } })
                            }
                            .contextMenu {
                                Button(String(localized: "Use this colour and brightness on all lights"), systemImage: "square.on.square") {
                                    if let d = drafts[id] { for o in order { drafts[o]?.hex = d.hex; drafts[o]?.brightness = d.brightness; drafts[o]?.on = true } }
                                    changed()
                                }
                            }
                        }
                    }
                } header: { Text(String(localized: "Lights")) }
                if let note { Section { Text(note).font(.footnote) } }
            }
            .navigationTitle(String(localized: "Edit scene"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Save")) {
                        Task { do { try await hue.saveSceneEdit(scene, name: name, drafts: drafts); Haptics.success(); dismiss() } catch { note = error.localizedDescription } }
                    }
                }
            }
            .task { await load() }
        }
    }

    private func changed() { if live { hue.preview(drafts) } }

    private func load() async {
        name = scene.name
        var d: [String: Draft] = [:]
        if let raw = await hue.rawScene(scene.id) {
            for a in raw["actions"] as? [[String: Any]] ?? [] {
                guard let id = (a["target"] as? [String: Any])?["rid"] as? String else { continue }
                let act = a["action"] as? [String: Any] ?? [:]
                var hex = "FFD6A0"
                if let xy = (act["color"] as? [String: Any])?["xy"] as? [String: Any], let x = xy["x"] as? Double, let y = xy["y"] as? Double {
                    hex = ColorMath.xyToColor(x: x, y: y).hexString
                } else if let m = (act["color_temperature"] as? [String: Any])?["mirek"] as? Double { hex = ColorMath.mirekToColor(m).hexString }
                d[id] = Draft(hex: hex, brightness: (act["dimming"] as? [String: Any])?["brightness"] as? Double ?? 70,
                              on: (act["on"] as? [String: Any])?["on"] as? Bool ?? true)
            }
        } else if let r = hue.rooms.first(where: { $0.id == scene.groupId }) {          // demo
            for (i, l) in hue.lightsIn(r).enumerated() { d[l.id] = Draft(hex: scene.colors[i % max(1, scene.colors.count)].hexString, brightness: l.brightness) }
        }
        drafts = d
        order = d.keys.sorted { (hue.lights[$0]?.name ?? "") < (hue.lights[$1]?.name ?? "") }
    }
}

/// Lim inn en delt scenekode (fra PC-en eller en annen telefon) og legg den i et rom.
struct ImportSceneSheet: View {
    @EnvironmentObject var hue: HueStore
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var room: String?
    @State private var note: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("GLOW1:…", text: $code, axis: .vertical).lineLimit(3...6).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button(String(localized: "Paste")) { code = UIPasteboard.general.string ?? code }
                } footer: { Text(String(localized: "Paste a scene code someone shared from Glow Studio (PC or phone).")) }
                Picker(String(localized: "Room"), selection: $room) {
                    ForEach(hue.rooms) { Text($0.name).tag(Optional($0.id)) }
                }
                if let note { Section { Text(note).font(.footnote) } }
            }
            .navigationTitle(String(localized: "Import scene"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Add")) {
                        guard let r = hue.rooms.first(where: { $0.id == room }) else { return }
                        Task { do { _ = try await hue.importShared(code, to: r); Haptics.success(); dismiss() } catch { note = error.localizedDescription } }
                    }.disabled(code.isEmpty || room == nil)
                }
            }
            .onAppear { room = hue.rooms.first?.id }
        }
    }
}

// MARK: - utseende: aksentfarge og bakgrunnsbilde på Hjem (som på PC-en)
enum AccentChoice {
    static let options: [(String, String, Color)] = [
        ("violet", String(localized: "Violet"), Color(red: 0.55, green: 0.47, blue: 1.0)),
        ("aurora", String(localized: "Aurora"), Color(red: 0.18, green: 0.85, blue: 0.62)),
        ("fjord", String(localized: "Fjord"), Color(red: 0.24, green: 0.62, blue: 1.0)),
        ("midnight", String(localized: "Midnight sun"), Color(red: 1.0, green: 0.66, blue: 0.22)),
        ("rose", String(localized: "Rose"), Color(red: 1.0, green: 0.36, blue: 0.6)),
    ]
    static var current: Color {
        let k = UserDefaults.standard.string(forKey: "GlowAccent") ?? "violet"
        return options.first { $0.0 == k }?.2 ?? options[0].2
    }
}

enum HomeBackground {
    static var file: URL { HomeStore.docs.appendingPathComponent("home_background.jpg") }
    /// Leses fra disk én gang og huskes – før ble bildet lest og pakket ut ved hver tegning av Hjem (hakking).
    private static var cache: (loaded: Bool, img: UIImage?) = (false, nil)
    static var image: UIImage? {
        // skalert ned til skjermstørrelse: et fullt kamerabilde (12 MP ≈ 48 MB i minnet) bak glasskortene gjorde Hjem tregt
        if !cache.loaded { cache = (true, UIImage(contentsOfFile: file.path).map(downscaled)) }
        return cache.img
    }
    /// Si fra til Hjem at bildet er byttet (Hjem tegnes ikke på nytt av seg selv lenger, så det kom først etter omstart).
    private static func downscaled(_ img: UIImage) -> UIImage {
        let maxSide: CGFloat = 1400
        let w = img.size.width, h = img.size.height, k = min(1, maxSide / max(w, h, 1))
        guard k < 1 else { return img.preparingForDisplay() ?? img }
        let size = CGSize(width: (w * k).rounded(), height: (h * k).rounded())
        let fmt = UIGraphicsImageRendererFormat.default(); fmt.scale = 1
        return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
    }

    static func invalidate() {
        cache = (false, nil)
        UserDefaults.standard.set(UserDefaults.standard.integer(forKey: "GlowBGVersion") + 1, forKey: "GlowBGVersion")
    }
}

struct AppearanceSection: View {
    @AppStorage("GlowAccent") private var accent = "violet"
    @AppStorage("GlowKeepAlike") private var keepAlike = true
    @AppStorage("GlowLook") private var look = "glow"
    @State private var photo: PhotosPickerItem?
    @State private var hasBG = HomeBackground.image != nil

    var body: some View {
        Section {
            Picker(String(localized: "Style"), selection: $look) {
                ForEach(AppLook.allCases) { l in Text(l.title).tag(l.rawValue) }
            }
            .pickerStyle(.segmented)
            HStack(spacing: 14) {
                ForEach(AccentChoice.options, id: \.0) { o in
                    Button { accent = o.0; Haptics.tap() } label: {
                        Circle().fill(o.2).frame(width: 30, height: 30)
                            .overlay(Circle().stroke(.white, lineWidth: accent == o.0 ? 3 : 0))
                    }
                    .buttonStyle(.plain).accessibilityLabel(o.1)
                }
            }
            PhotosPicker(selection: $photo, matching: .images) { Label(String(localized: "Background image on Home"), systemImage: "photo") }
            if hasBG {
                Button(String(localized: "Remove background image"), role: .destructive) {
                    try? FileManager.default.removeItem(at: HomeBackground.file); HomeBackground.invalidate(); hasBG = false
                }
            }
            Toggle(String(localized: "Keep scenes with the same name alike"), isOn: $keepAlike)
        } header: { Text(String(localized: "Appearance")) }
        footer: { Text(String(localized: "If you have “Relax” in both “Ground floor” and “Living room”, the lights they share look the same. Change one – here, on the PC or in the Hue app – and the others follow.")) }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: d), let jpg = img.jpegData(compressionQuality: 0.8) {
                    try? jpg.write(to: HomeBackground.file, options: .atomic); HomeBackground.invalidate(); hasBG = true
                }
                photo = nil
            }
        }
    }
}


// MARK: - fargene ruller (dynamisk scene) – play-knapp og innstillinger
extension HueStore {
    /// Spiller av / stopper at fargene i scenen ruller. Har scenen ingen fargepalett, lages den av fargene i scenen.
    func toggleDynamic(_ s: HueScene) async {
        let play = !s.dynamic
        for i in scenes.indices where scenes[i].groupId == s.groupId { scenes[i].dynamic = false }
        if let i = scenes.firstIndex(where: { $0.id == s.id }) { scenes[i].dynamic = play }
        SceneUsage.mark(s.id)
        if demo { return }
        guard let c = client else { return }
        LiveFx.shared.interrupt()                       // en levende effekt i samme rom ville overskrevet fargene
        do {
            if play, let raw = await rawScene(s.id) {
                // Fargene som ruller (paletten) må finnes på Bridgen. Mangler den, lages den fra scenens egne farger.
                var body: [String: Any] = [:]
                let have = ((raw["palette"] as? [String: Any])?["color"] as? [Any] ?? []).count
                if have < 2 {
                    let pal = Self.palette(fromActions: raw)
                    if pal.count >= 2 {
                        let avg = pal.compactMap { (($0["dimming"] as? [String: Any])?["brightness"] as? Double) }
                        let b = avg.isEmpty ? 70 : avg.reduce(0, +) / Double(avg.count)
                        body["palette"] = ["color": pal, "dimming": [["brightness": max(1, b)]], "color_temperature": []] as [String: Any]
                    }
                }
                // Farten 0 betyr at fargene står stille – da så det ut som play ikke gjorde noe
                if ((raw["speed"] as? Double) ?? 0) < 0.05 { body["speed"] = 0.6 }
                if !body.isEmpty { try await c.put("scene", s.id, body) }
            }
            try await c.put("scene", s.id, ["recall": ["action": play ? "dynamic_palette" : "active"]])
        } catch {
            if let i = scenes.firstIndex(where: { $0.id == s.id }) { scenes[i].dynamic = false }
            self.error = String(localized: "The colours couldn't start rolling: ") + error.localizedDescription
        }
    }

    static func palette(fromActions raw: [String: Any]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        for a in raw["actions"] as? [[String: Any]] ?? [] {
            let act = a["action"] as? [String: Any] ?? [:]
            guard let xy = (act["color"] as? [String: Any])?["xy"] else { continue }
            out.append(["color": ["xy": xy], "dimming": ["brightness": (act["dimming"] as? [String: Any])?["brightness"] ?? 70]])
            if out.count == 9 { break }
        }
        return out
    }

    /// Lagrer fargene som ruller, farten og om de skal rulle av seg selv når scenen velges.
    func saveDynamic(_ s: HueScene, colors: [Color], brightness: Double, speed: Double, auto: Bool) async throws {
        if let i = scenes.firstIndex(where: { $0.id == s.id }), !colors.isEmpty { scenes[i].colors = colors }
        guard !demo, let c = client else { return }
        let pal: [[String: Any]] = colors.prefix(9).map { col in
            let (x, y) = Generator.xy(col.hexString)
            return ["color": ["xy": ["x": x, "y": y]], "dimming": ["brightness": max(1, min(100, brightness))]]
        }
        try await c.put("scene", s.id, ["palette": ["color": pal, "dimming": [], "color_temperature": []],
                                         "speed": max(0, min(1, speed)), "auto_dynamic": auto])
        if s.dynamic { try? await c.put("scene", s.id, ["recall": ["action": "dynamic_palette"]]) }
    }
}

/// Fargene som ruller i en scene: hvilke farger, hvor fort, og om de skal starte av seg selv.
struct SceneDynamicSheet: View {
    @EnvironmentObject var hue: HueStore
    @Environment(\.dismiss) private var dismiss
    let scene: HueScene
    @State private var colors: [Color] = []
    @State private var speed = 0.4
    @State private var bri = 70.0
    @State private var auto = false
    @State private var note: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(colors.indices, id: \.self) { i in
                        HStack {
                            ColorPicker(String(localized: "Colour \(i + 1)"), selection: $colors[i], supportsOpacity: false)
                            if colors.count > 2 {
                                Button { colors.remove(at: i) } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.red) }.buttonStyle(.plain)
                            }
                        }
                    }
                    if colors.count < 9 {
                        Button { colors.append(colors.last ?? .orange) } label: { Label(String(localized: "Add colour"), systemImage: "plus.circle.fill") }
                    }
                } header: { Text(String(localized: "Colours that roll")) }
                Section {
                    VStack(alignment: .leading) {
                        Text(String(localized: "Speed"))
                        HStack { Image(systemName: "tortoise.fill"); Slider(value: $speed, in: 0...1); Image(systemName: "hare.fill") }.foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading) {
                        Text(String(localized: "Brightness"))
                        Slider(value: $bri, in: 1...100)
                    }
                    Toggle(String(localized: "Start rolling when the scene is chosen"), isOn: $auto)
                }
                footer: { Text(String(localized: "The colours glide slowly between the lights, like dynamic scenes in the Hue app. Saved on the Bridge, so it works in every app.")) }
                if let note { Section { Text(note).font(.footnote).foregroundStyle(.red) } }
            }
            .navigationTitle(scene.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Save")) {
                        Task {
                            do { try await hue.saveDynamic(scene, colors: colors, brightness: bri, speed: speed, auto: auto); Haptics.success(); dismiss() }
                            catch { note = error.localizedDescription }
                        }
                    }.disabled(colors.count < 2)
                }
            }
            .task { await load() }
        }
    }

    private func load() async {
        colors = scene.colors
        guard let raw = await hue.rawScene(scene.id) else { if colors.count < 2 { colors.append(.purple) }; return }
        speed = raw["speed"] as? Double ?? 0.4
        auto = raw["auto_dynamic"] as? Bool ?? false
        let pal = (raw["palette"] as? [String: Any])?["color"] as? [[String: Any]] ?? HueStore.palette(fromActions: raw)
        let cols: [Color] = pal.compactMap { p in
            guard let xy = (p["color"] as? [String: Any])?["xy"] as? [String: Any], let x = xy["x"] as? Double, let y = xy["y"] as? Double else { return nil }
            return ColorMath.xyToColor(x: x, y: y)
        }
        if let b = (pal.first?["dimming"] as? [String: Any])?["brightness"] as? Double { bri = b }
        if cols.count >= 2 { colors = cols } else if colors.count < 2 { colors.append(.purple) }
    }
}

/// Liten play/pause-knapp på scener med flere farger.
struct SceneDynamicButton: View {
    @EnvironmentObject var hue: HueStore
    let scene: HueScene
    var body: some View {
        if Set(scene.colors.map(\.hexString)).count > 1 {
            // egen trykk-gest, så den virker selv om scenen selv er en knapp
            Image(systemName: scene.dynamic ? "pause.fill" : "play.fill")
                .font(.system(size: 11, weight: .bold))
                .frame(width: 30, height: 30)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(scene.dynamic ? 0.9 : 0.25)))
                .contentShape(Circle())
                .highPriorityGesture(TapGesture().onEnded { Haptics.tap(); Task { await hue.toggleDynamic(scene) } })
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(scene.dynamic ? String(localized: "Stop the colours") : String(localized: "Let the colours roll"))
        }
    }
}
