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
    var x: Double
    var y: Double
    var w: Double
    var h: Double
    var outdoor: Bool?
    var poly: [[Double]]?
    var height: Double?
    var model: String?
    var floorTex: String?         // bilde av gulvet (tekstur)

    enum CodingKeys: String, CodingKey {
        case id, name, gid, x, y, w, h, outdoor, poly, height, model
        case floorTex = "floor_tex"
    }

    var rect: CGRect { CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(w), height: CGFloat(h)) }
}

struct PlanLamp: Codable, Equatable, Identifiable {
    var lid: String
    var x: Double
    var y: Double
    var z: Double?                // høyde over gulvet (fra AR), valgfritt
    var id: String { lid }
}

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
    }

    var floor: Floor? { plan.floors.indices.contains(floorIndex) ? plan.floors[floorIndex] : nil }

    func save() {
        plan.updated = Int(Date().timeIntervalSince1970)
        if let d = try? JSONEncoder().encode(plan) { try? d.write(to: file, options: .atomic) }
    }

    /// Eksempelbolig for demomodus (lagres ikke).
    func loadDemoIfEmpty() {
        guard plan.floors.isEmpty else { return }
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

    func roomAt(_ p: CGPoint) -> PlanRoom? { floor?.rooms.last { $0.rect.contains(p) } }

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
        let dz = (z ?? old.z ?? 0) - (old.z ?? z ?? 0)
        let group = Set(siblings(of: lid, hue: hue))
        for j in f.lamps.indices where group.contains(f.lamps[j].lid) {
            f.lamps[j].x = x
            f.lamps[j].y = y
            if f.lamps[j].lid == lid { f.lamps[j].z = z ?? old.z }
            else if let oz = f.lamps[j].z { f.lamps[j].z = oz + dz }
        }
        // en armatur-søster som ikke er plassert ennå, havner på samme sted
        for sid in group where !f.lamps.contains(where: { $0.lid == sid }) {
            f.lamps.append(PlanLamp(lid: sid, x: x, y: y, z: nil))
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
