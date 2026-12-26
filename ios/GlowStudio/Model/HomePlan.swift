import Foundation
import SwiftUI

/// Samme format som «Min bolig» i PC-appen (homeplan.py), så planen kan sendes fram og tilbake.
struct HomePlan: Codable, Equatable {
    var type: String = "apartment"
    var floors: [Floor] = []
    var version: Int = 1
    var updated: Int?
    var source: String?
}

struct Floor: Codable, Equatable, Identifiable {
    var id: String = PlanID.new()
    var name: String
    var rooms: [PlanRoom] = []
    var lamps: [PlanLamp] = []
    var walls: [Wall]?
    var model: String?            // filnavn på 3D-modellen (USDZ) fra RoomPlan
    var furniture: [Furniture]?   // møbler RoomPlan kjente igjen
}

/// Et møbel fra scanningen: midtpunkt (x, y) sett ovenfra, bredde w, dybde d, høyde h (meter), rot i radianer.
struct Furniture: Codable, Equatable {
    var type: String
    var x, y, w, d, h: Double
    var rot: Double = 0
}

struct PlanRoom: Codable, Equatable, Identifiable {
    var id: String = PlanID.new()
    var name: String
    var gid: String?
    var gids: [String]?           // flere Hue-rom i samme rom (f.eks. stue og kjøkken); gid er alltid det første
    var x: Double
    var y: Double
    var w: Double
    var h: Double
    var outdoor: Bool?
    var poly: [[Double]]?
    var height: Double?
    var model: String?
    var floorTex: String?         // bilde av gulvet (tekstur)
    var mesh: String?             // grundig scanning: ekte 3D-nett med farger (fil i scans-mappen)
    var meshRef: [Double]?        // rommets x/y da det ble scannet – nettet flyttes like mye som rommet
    var splat: String?            // bilder og kameraplassering til foto-modus (KI-3D som lages på PC-en)
    var photoDir: String?         // bildene fra grundig scanning (til Apples fotogrammetri på telefonen)
    var photo3d: String?          // ekte 3D-modell med bildeteksturer laget av Apples fotogrammetri (usdz)
    var photoXform: [Float]?      // 4×4 (kolonnevis) fra modellen til scanningens koordinater, gulvet på 0

    enum CodingKeys: String, CodingKey {
        case id, name, gid, gids, x, y, w, h, outdoor, poly, height, model, mesh, splat, photo3d
        case photoDir = "photo_dir"
        case photoXform = "photo_xform"
        case floorTex = "floor_tex"
        case meshRef = "mesh_ref"
    }

    var rect: CGRect { CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(w), height: CGFloat(h)) }

    /// Hue-rommene rommet hører til.
    var allGids: [String] {
        let g = (gids ?? []).filter { !$0.isEmpty }
        if !g.isEmpty { return g }
        return gid.map { [$0] } ?? []
    }

    mutating func setGids(_ list: [String]) {
        var out: [String] = []
        for g in list where !g.isEmpty && !out.contains(g) { out.append(g) }
        gid = out.first
        gids = out.count > 1 ? out : nil
    }

    /// Hjørnene: egen form (poly) eller rektangelet.
    var points: [[Double]] {
        if let p = poly, p.count >= 3 { return p }
        return [[x, y], [x + w, y], [x + w, y + h], [x, y + h]]
    }

    /// Gir rommet en egen form og oppdaterer rammen rundt den.
    mutating func setPoints(_ pts: [[Double]]) {
        let r = pts.map { [($0[0] * 1000).rounded() / 1000, ($0[1] * 1000).rounded() / 1000] }
        poly = r
        let xs = r.map { $0[0] }, ys = r.map { $0[1] }
        x = xs.min() ?? x; y = ys.min() ?? y
        w = max(0.5, (xs.max() ?? x) - x); h = max(0.5, (ys.max() ?? y) - y)
    }

    func contains(_ px: Double, _ py: Double) -> Bool {
        guard px >= x, px <= x + w, py >= y, py <= y + h else { return false }
        guard let p = poly, p.count >= 3 else { return true }
        var inside = false
        var j = p.count - 1
        for i in p.indices {
            let (xi, yi, xj, yj) = (p[i][0], p[i][1], p[j][0], p[j][1])
            if (yi > py) != (yj > py) && px < (xj - xi) * (py - yi) / ((yj - yi) == 0 ? 1e-9 : (yj - yi)) + xi { inside.toggle() }
            j = i
        }
        return inside
    }

    /// Gjør rommet om til en L (et hjørne skjæres bort).
    mutating func makeL() {
        let cw = max(0.5, (w / 3 * 10).rounded() / 10), ch = max(0.5, (h / 3 * 10).rounded() / 10)
        setPoints([[x, y], [x + w - cw, y], [x + w - cw, y + ch], [x + w, y + ch], [x + w, y + h], [x, y + h]])
    }
}

struct PlanLamp: Codable, Equatable, Identifiable {
    var lid: String
    var x: Double
    var y: Double
    var z: Double?                // høyde over gulvet (fra AR), valgfritt
    var virtual: VirtualLamp?     // planlagt lampe (finnes ikke på Bridgen) – lid starter med «virt-»
    var id: String { lid }
}

/// Planlagt lampe: for deg uten Hue (ennå), eller for å prøve nye lamper. Lyser som ekte i 2D og 3D.
struct VirtualLamp: Codable, Equatable {
    var name: String
    var archetype: String
    var color: String = "FFC68A"
    var bri: Double = 80
    var on: Bool = true

    static let kinds: [(String, String)] = [
        ("ceiling_round", String(localized: "Ceiling light")), ("pendant_round", String(localized: "Pendant")),
        ("floor_shade", String(localized: "Floor lamp")), ("table_shade", String(localized: "Table lamp")),
        ("wall_lantern", String(localized: "Wall light")), ("single_spot", String(localized: "Spotlight")),
        ("hue_lightstrip", String(localized: "Light strip")), ("hue_play", String(localized: "Light bar")),
        ("hue_go", String(localized: "Portable lamp"))]
}

@MainActor enum HomeRef { static weak var store: HomeStore? }

/// En vegg-strek fra scanningen: [x1, y1, x2, y2, type] der type er wall/window/door/opening.
struct Wall: Codable, Equatable {
    var x1, y1, x2, y2: Double
    var kind: String
    var tex: String?              // bilde av veggen (tekstur), filnavn

    init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ kind: String = "wall", tex: String? = nil) {
        self.x1 = x1; self.y1 = y1; self.x2 = x2; self.y2 = y2; self.kind = kind; self.tex = tex
    }

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        x1 = try c.decode(Double.self); y1 = try c.decode(Double.self)
        x2 = try c.decode(Double.self); y2 = try c.decode(Double.self)
        kind = (try? c.decode(String.self)) ?? "wall"
        tex = c.isAtEnd ? nil : try? c.decode(String.self)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(x1); try c.encode(y1); try c.encode(x2); try c.encode(y2); try c.encode(kind)
        if let tex { try c.encode(tex) }
    }
}

enum PlanID {
    static func new() -> String { String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(10)).lowercased() }
}

extension Floor {
    /// Ytterkantene til alt på etasjen (meter).
    var bounds: CGRect {
        var r = CGRect.null
        for room in rooms { r = r.union(room.rect) }
        for w in walls ?? [] { r = r.union(CGRect(x: min(w.x1, w.x2), y: min(w.y1, w.y2), width: abs(w.x2 - w.x1), height: abs(w.y2 - w.y1))) }
        for l in lamps { r = r.union(CGRect(x: l.x, y: l.y, width: 0.01, height: 0.01)) }
        return r.isNull ? CGRect(x: 0, y: 0, width: 8, height: 6) : r
    }
}

@MainActor
final class HomeStore: ObservableObject {
    @Published var plan: HomePlan
    @Published var floorIndex = 0

    nonisolated static var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    nonisolated static var scans: URL {
        let u = docs.appendingPathComponent("scans", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    private var file: URL { Self.docs.appendingPathComponent("home_plan.json") }

    init() {
        let f = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("home_plan.json")
        plan = (try? JSONDecoder().decode(HomePlan.self, from: Data(contentsOf: f))) ?? HomePlan()
        HomeRef.store = self
    }

    // MARK: planlagte lamper
    func virtualLamp(_ lid: String) -> PlanLamp? {
        for f in plan.floors { if let l = f.lamps.first(where: { $0.lid == lid && $0.virtual != nil }) { return l } }
        return nil
    }

    func updateVirtual(_ lid: String, _ change: (inout VirtualLamp) -> Void) {
        for fi in plan.floors.indices {
            if let li = plan.floors[fi].lamps.firstIndex(where: { $0.lid == lid }), var v = plan.floors[fi].lamps[li].virtual {
                change(&v); plan.floors[fi].lamps[li].virtual = v
            }
        }
        save()
    }

    /// Legger til en planlagt lampe midt i rommet (eller midt i etasjen).
    @discardableResult
    func addVirtual(kind: String, name: String, inRoom roomId: String?) -> String {
        ensureFloor()
        var f = plan.floors[floorIndex]
        let r = f.rooms.first { $0.id == roomId } ?? f.rooms.first
        let x = r.map { $0.x + $0.w / 2 } ?? 2, y = r.map { $0.y + $0.h / 2 } ?? 2
        let lid = "virt-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(10).lowercased()
        f.lamps.append(PlanLamp(lid: lid, x: x, y: y, z: nil, virtual: VirtualLamp(name: name, archetype: kind)))
        plan.floors[floorIndex] = f
        save()
        return lid
    }

    var floor: Floor? { plan.floors.indices.contains(floorIndex) ? plan.floors[floorIndex] : nil }

    private(set) var isDemo = false

    /// Endrer ett rom (finnes på alle etasjer) og lagrer.
    func updateRoom(_ id: String, _ change: (inout PlanRoom) -> Void) {
        for f in plan.floors.indices {
            if let i = plan.floors[f].rooms.firstIndex(where: { $0.id == id }) { change(&plan.floors[f].rooms[i]); save(); return }
        }
    }

    func save() {
        if isDemo { return }                                   // eksempelboligen skal aldri lagres over den ekte planen
        plan.updated = Int(Date().timeIntervalSince1970)
        if let d = try? JSONEncoder().encode(plan) { try? d.write(to: file, options: .atomic) }
    }

    /// Sletter hele boligen (alle etasjer, rom, lampeplasser, skanninger og bilder) på denne enheten.
    func deleteAll() {
        plan = HomePlan()
        floorIndex = 0
        if let files = try? FileManager.default.contentsOfDirectory(at: Self.scans, includingPropertiesForKeys: nil) {
            for f in files { try? FileManager.default.removeItem(at: f) }
        }
        if isDemo { return }
        try? FileManager.default.removeItem(at: file)
    }

    /// Legger et bilde (fra kamerarullen) på en vegg i 3D. Veggene lages fra rommene først hvis boligen ikke er scannet.
    func setWallPhoto(x1: Double, y1: Double, x2: Double, y2: Double, image: UIImage) {
        guard plan.floors.indices.contains(floorIndex), let file = Self.savePhoto(image, prefix: "wall") else { return }
        var f = plan.floors[floorIndex]
        if (f.walls ?? []).isEmpty { f.walls = wallSegments(f).map { Wall($0.x1, $0.y1, $0.x2, $0.y2, $0.kind) } }
        func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.02 }
        if let i = f.walls?.firstIndex(where: { (near($0.x1, x1) && near($0.y1, y1) && near($0.x2, x2) && near($0.y2, y2)) ||
                                                 (near($0.x1, x2) && near($0.y1, y2) && near($0.x2, x1) && near($0.y2, y1)) }) {
            f.walls?[i].tex = file
        }
        plan.floors[floorIndex] = f
        save()
    }

    /// Legger et bilde (fra kamerarullen) på gulvet i et rom.
    func setFloorPhoto(roomId: String, image: UIImage) {
        guard plan.floors.indices.contains(floorIndex), let file = Self.savePhoto(image, prefix: "floor"),
              let i = plan.floors[floorIndex].rooms.firstIndex(where: { $0.id == roomId }) else { return }
        plan.floors[floorIndex].rooms[i].floorTex = file
        save()
    }

    func removeSurfacePhoto(wall: (Double, Double, Double, Double)?, roomId: String?) {
        guard plan.floors.indices.contains(floorIndex) else { return }
        if let rid = roomId, let i = plan.floors[floorIndex].rooms.firstIndex(where: { $0.id == rid }) { plan.floors[floorIndex].rooms[i].floorTex = nil }
        if let w = wall, let i = plan.floors[floorIndex].walls?.firstIndex(where: { abs($0.x1 - w.0) < 0.02 && abs($0.y1 - w.1) < 0.02 && abs($0.x2 - w.2) < 0.02 && abs($0.y2 - w.3) < 0.02 }) {
            plan.floors[floorIndex].walls?[i].tex = nil
        }
        save()
    }

    /// Lagrer bildet nedskalert (maks 1600 px) som JPEG i scan-mappen og gir filnavnet.
    nonisolated static func savePhoto(_ img: UIImage, prefix: String) -> String? {
        let scale = min(1, 1600 / max(img.size.width, img.size.height))
        let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
        let small = UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        guard let d = small.jpegData(compressionQuality: 0.82) else { return nil }
        let name = "\(prefix)-photo-\(PlanID.new()).jpg"
        do { try d.write(to: scans.appendingPathComponent(name), options: .atomic) } catch { return nil }
        return name
    }

    /// Sletter ett rom fra etasjen som vises.
    func removeRoom(_ id: String) {
        guard plan.floors.indices.contains(floorIndex) else { return }
        plan.floors[floorIndex].rooms.removeAll { $0.id == id }
        save()
    }

    /// Eksempelbolig for demomodus (lagres ikke).
    func loadDemoIfEmpty() {
        guard plan.floors.isEmpty else { return }
        isDemo = true
        var f = Floor(name: String(localized: "Apartment"))
        f.rooms = [PlanRoom(name: String(localized: "Living room"), gid: "r1", x: 0, y: 0, w: 5.2, h: 4.2, height: 2.5),
                   PlanRoom(name: String(localized: "Kitchen"), gid: "r2", x: 5.2, y: 0, w: 3.2, h: 3.0, height: 2.5),
                   PlanRoom(name: String(localized: "Bedroom"), gid: "r3", x: 5.2, y: 3.0, w: 3.2, h: 3.4, height: 2.5),
                   PlanRoom(name: String(localized: "Balcony"), x: 0, y: 4.2, w: 5.2, h: 1.4, outdoor: true)]
        f.walls = [Wall(0, 0, 8.4, 0, "wall"), Wall(8.4, 0, 8.4, 6.4, "wall"), Wall(8.4, 6.4, 5.2, 6.4, "wall"),
                   Wall(5.2, 6.4, 5.2, 4.2, "wall"), Wall(5.2, 4.2, 0, 4.2, "wall"), Wall(0, 4.2, 0, 0, "wall"),
                   Wall(5.2, 0, 5.2, 4.2, "wall"), Wall(5.2, 3.0, 8.4, 3.0, "wall"),
                   Wall(1.2, 0, 3.4, 0, "window"), Wall(1.0, 4.2, 2.4, 4.2, "door"), Wall(5.2, 1.0, 5.2, 2.0, "opening"),
                   Wall(6.0, 3.0, 6.9, 3.0, "door"), Wall(8.4, 4.0, 8.4, 5.4, "window")]
        f.furniture = [Furniture(type: "sofa", x: 1.6, y: 3.4, w: 2.4, d: 0.9, h: 0.8),
                       Furniture(type: "table", x: 1.7, y: 2.2, w: 1.2, d: 0.7, h: 0.45),
                       Furniture(type: "television", x: 4.9, y: 2.2, w: 0.1, d: 1.3, h: 0.7, rot: 0),
                       Furniture(type: "bed", x: 6.8, y: 5.0, w: 1.6, d: 2.0, h: 0.5),
                       Furniture(type: "storage", x: 6.8, y: 0.4, w: 3.0, d: 0.6, h: 0.9)]
        f.lamps = [PlanLamp(lid: "l1", x: 2.6, y: 2.0), PlanLamp(lid: "l2", x: 0.5, y: 3.6),
                   PlanLamp(lid: "l3", x: 1.7, y: 2.2, z: 1.8), PlanLamp(lid: "l4", x: 1.7, y: 2.2, z: 1.8),
                   PlanLamp(lid: "l5", x: 6.8, y: 1.6), PlanLamp(lid: "l6", x: 6.8, y: 0.7), PlanLamp(lid: "l7", x: 4.8, y: 1.6),
                   PlanLamp(lid: "l8", x: 5.7, y: 4.0), PlanLamp(lid: "l9", x: 7.9, y: 4.0)]
        plan.floors = [f]
        floorIndex = 0
    }

    func ensureFloor() {
        if plan.floors.isEmpty { plan.floors.append(Floor(name: String(localized: "Apartment"))) }
        floorIndex = min(floorIndex, plan.floors.count - 1)
    }

    /// Legger et skannet rom inn ved siden av det som finnes fra før.
    func add(scanned: ScannedRoom) {
        ensureFloor()
        var f = plan.floors[floorIndex]
        let b = f.rooms.isEmpty && (f.walls ?? []).isEmpty ? CGRect(x: 0, y: 0, width: 0, height: 0) : f.bounds
        let dx: Double = Double(f.rooms.isEmpty ? 0.5 - scanned.bounds.minX : b.maxX + 0.5 - scanned.bounds.minX)
        let dy: Double = Double((f.rooms.isEmpty ? 0.5 : b.minY) - scanned.bounds.minY)
        var room = scanned.room
        room.x += dx; room.y += dy
        room.poly = room.poly?.map { [$0[0] + dx, $0[1] + dy] }
        f.rooms.append(room)
        f.walls = (f.walls ?? []) + scanned.walls.map { Wall($0.x1 + dx, $0.y1 + dy, $0.x2 + dx, $0.y2 + dy, $0.kind, tex: $0.tex) }
        if !scanned.furniture.isEmpty {
            f.furniture = (f.furniture ?? []) + scanned.furniture.map { var m = $0; m.x += dx; m.y += dy; return m }
        }
        let pointed = Set(scanned.lamps.map(\.lid))
        f.lamps.removeAll { pointed.contains($0.lid) }
        f.lamps += scanned.lamps.map { PlanLamp(lid: $0.lid, x: $0.x + dx, y: $0.y + dy, z: $0.z) }
        for l in scanned.lamps {                                   // armatur-søsken (Ensis) på samme sted
            for sid in HueStoreRef.siblings(l.lid) where !f.lamps.contains(where: { $0.lid == sid }) {
                f.lamps.append(PlanLamp(lid: sid, x: l.x + dx, y: l.y + dy, z: l.z))
            }
        }
        plan.floors[floorIndex] = f
        save()
    }

    func replace(with incoming: HomePlan) {
        plan = incoming
        floorIndex = 0
        save()
    }
}

/// Resultatet av én scanning, i meter med y nedover (sett ovenfra) – klart til å legges i planen.
struct ScannedRoom {
    var room: PlanRoom
    var walls: [Wall]
    var bounds: CGRect
    var lamps: [PlanLamp] = []          // lamper pekt ut i AR (samme koordinater som veggene)
    var furniture: [Furniture] = []
}

extension HomeStore {
    /// Plasserer lampene i et Hue-rom jevnt utover i plan-rommet (brukeren drar dem på plass etterpå).
    func spreadLamps(of hueRoom: HueRoom, inRoom roomId: String) {
        guard plan.floors.indices.contains(floorIndex),
              let room = plan.floors[floorIndex].rooms.first(where: { $0.id == roomId }) else { return }
        var f = plan.floors[floorIndex]
        let placed = Set(plan.floors.flatMap { $0.lamps.map(\.lid) })
        var ids: [String] = []
        var seenDev = Set<String>()
        for lid in hueRoom.lightIds where !placed.contains(lid) {
            let dev = HueStoreRef.device(lid)
            if !dev.isEmpty && !seenDev.insert(dev).inserted { continue }   // én plass per armatur
            ids.append(lid)
        }
        guard !ids.isEmpty else { return }
        let cols = max(1, Int(ceil(sqrt(Double(ids.count) * room.w / max(room.h, 0.1)))))
        let rows = Int(ceil(Double(ids.count) / Double(cols)))
        for (i, lid) in ids.enumerated() {
            let c = i % cols, r = i / cols
            let x = room.x + room.w * (Double(c) + 0.5) / Double(cols), y = room.y + room.h * (Double(r) + 0.5) / Double(rows)
            for sid in HueStoreRef.siblings(lid) where !placed.contains(sid) {
                f.lamps.append(PlanLamp(lid: sid, x: x, y: y))
            }
        }
        plan.floors[floorIndex] = f
        save()
    }

    func roomAt(_ p: CGPoint) -> PlanRoom? { floor?.rooms.last { $0.contains(Double(p.x), Double(p.y)) } }

    /// Holder en lampe inne i et tegnet rom som hører til Hue-rommet lampen er i (stue-lamper i stua osv.).
    /// Er ingen tegnede rom koblet til Hue-rommet, får lampen stå fritt.
    static func keepInRoom(_ f: Floor, x: Double, y: Double, gids: [String]) -> (Double, Double)? {
        let rooms = f.rooms.filter { !Set($0.allGids).isDisjoint(with: gids) }
        guard !rooms.isEmpty, !rooms.contains(where: { $0.contains(x, y) }) else { return nil }
        var best: (Double, Double, Double)?
        for r in rooms {
            let m = min(0.25, r.w / 4, r.h / 4)
            var nx = min(max(x, r.x + m), r.x + r.w - m), ny = min(max(y, r.y + m), r.y + r.h - m)
            if !r.contains(nx, ny) {
                let pts = r.points
                let cx = pts.map { $0[0] }.reduce(0, +) / Double(pts.count), cy = pts.map { $0[1] }.reduce(0, +) / Double(pts.count)
                var found = false
                for k in 1...20 {
                    let t = Double(k) / 20
                    let px = nx + (cx - nx) * t, py = ny + (cy - ny) * t
                    if r.contains(px, py) { nx = px; ny = py; found = true; break }
                }
                if !found { nx = cx; ny = cy }
            }
            let d = (nx - x) * (nx - x) + (ny - y) * (ny - y)
            if best == nil || d < best!.0 { best = (d, nx, ny) }
        }
        return best.map { ($0.1, $0.2) }
    }

    /// Rydder bort lamper og rom-koblinger som ikke finnes på Bridgen (f.eks. fra eksempelboligen eller en annen Bridge),
    /// ellers ser lampene ut til å virke i planen uten at noe skjer i virkeligheten. Returnerer antall lamper som ble fjernet.
    @discardableResult
    func clean(hue: HueStore) -> Int {
        guard !isDemo, !hue.demo, !hue.lights.isEmpty, !hue.rooms.isEmpty else { return 0 }
        let ids = Set(hue.lights.keys), rooms = Set(hue.rooms.map(\.id))
        var removed = 0, changed = false
        for fi in plan.floors.indices {
            let before = plan.floors[fi].lamps.count
            plan.floors[fi].lamps.removeAll { !$0.lid.hasPrefix("hk:") && !$0.lid.hasPrefix("virt-") && !ids.contains($0.lid) }
            removed += before - plan.floors[fi].lamps.count
            for ri in plan.floors[fi].rooms.indices {
                let g = plan.floors[fi].rooms[ri].allGids
                let ok = g.filter { rooms.contains($0) }
                if ok != g { plan.floors[fi].rooms[ri].setGids(ok); changed = true }
            }
        }
        if removed > 0 || changed { save() }
        return removed
    }

    /// {lampe: Hue-rom} – bare ekte rom, ikke soner.
    static func lampGids(_ hue: HueStore) -> [String: [String]] {
        var out: [String: [String]] = [:]
        for r in hue.rooms where !r.isZone { for l in r.lightIds { out[l, default: []].append(r.id) } }
        if let a = AppleHomeRef.store, a.enabled {               // Apple Hjem-lys (f.eks. Plejd) hører til Hue-rommet med samme navn
            func norm(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
            for l in a.lights.values {
                if let r = hue.rooms.first(where: { !$0.isZone && norm($0.name) == norm(l.room) }) { out["hk:" + l.id] = [r.id] }
            }
        }
        return out
    }

    /// Flytter lamper som står utenfor rommet sitt inn igjen (alle etasjer). Returnerer antall flyttet.
    @discardableResult
    func keepLampsInRooms(hue: HueStore) -> Int {
        let lg = Self.lampGids(hue)
        guard !lg.isEmpty else { return 0 }
        var n = 0
        for fi in plan.floors.indices {
            for li in plan.floors[fi].lamps.indices {
                let l = plan.floors[fi].lamps[li]
                if let (nx, ny) = Self.keepInRoom(plan.floors[fi], x: l.x, y: l.y, gids: lg[l.lid] ?? []) {
                    plan.floors[fi].lamps[li].x = nx; plan.floors[fi].lamps[li].y = ny; n += 1
                }
            }
        }
        if n > 0 { save() }
        return n
    }

    /// Nytt rom tegnet for hånd, koblet til ett eller flere Hue-rom; lampene deres som ikke er plassert, legges inn.
    func addRoom(name: String, gids: [String], hue: HueStore) {
        ensureFloor()
        var f = plan.floors[floorIndex]
        let b = f.rooms.isEmpty && (f.walls ?? []).isEmpty ? CGRect(x: 0, y: 0, width: 0, height: 0) : f.bounds
        var r = PlanRoom(name: name, x: f.rooms.isEmpty ? 0 : Double(b.maxX) + 0.5, y: f.rooms.isEmpty ? 0 : Double(b.minY), w: 4, h: 3, height: 2.5)
        r.setGids(gids)
        f.rooms.append(r)
        plan.floors[floorIndex] = f
        save()
        for g in gids { if let hr = hue.rooms.first(where: { $0.id == g }) { spreadLamps(of: hr, inRoom: r.id) } }
    }

    /// Lamper som sitter i samme armatur (f.eks. Ensis: ett lys opp og ett ned) flyttes sammen.
    func siblings(of lid: String, hue: HueStore) -> [String] {
        guard let dev = hue.lights[lid]?.device, !dev.isEmpty else { return [lid] }
        return hue.lights.values.filter { $0.device == dev }.map(\.id)
    }

    /// Flytter en lampe (meter; z = høyde over gulvet). Lamper i samme armatur følger med.
    func moveLamp(_ lid: String, x: Double, y: Double, z: Double? = nil, hue: HueStore) {
        guard plan.floors.indices.contains(floorIndex) else { return }
        var f = plan.floors[floorIndex]
        guard let i = f.lamps.firstIndex(where: { $0.lid == lid }) else { return }
        let old = f.lamps[i]
        let newZ = z ?? old.z
        let group = Set(siblings(of: lid, hue: hue))
        // lys i samme armatur (Ensis: opp og ned) sitter i samme lampe – samme sted og samme høyde
        for j in f.lamps.indices where group.contains(f.lamps[j].lid) {
            f.lamps[j].x = x
            f.lamps[j].y = y
            if let newZ { f.lamps[j].z = newZ }
        }
        for sid in group where !f.lamps.contains(where: { $0.lid == sid }) {
            f.lamps.append(PlanLamp(lid: sid, x: x, y: y, z: newZ))
        }
        plan.floors[floorIndex] = f
        save()
    }

    func setLampHeight(_ lid: String, _ z: Double, hue: HueStore) {
        guard let l = floor?.lamps.first(where: { $0.lid == lid }) else { return }
        moveLamp(lid, x: l.x, y: l.y, z: z, hue: hue)
    }
}

/// Liten bro så planen kan spørre hvilke lamper som hører til samme armatur uten å eie HueStore.
@MainActor
enum HueStoreRef {
    static weak var store: HueStore?
    static func device(_ lid: String) -> String { store?.lights[lid]?.device ?? "" }
    static func siblings(_ lid: String) -> [String] {
        let d = device(lid)
        guard !d.isEmpty, let s = store else { return [lid] }
        return [lid] + s.lights.values.filter { $0.device == d && $0.id != lid }.map(\.id).sorted()
    }
}
