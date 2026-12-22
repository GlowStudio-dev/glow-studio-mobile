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

    init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ kind: String = "wall") {
        self.x1 = x1; self.y1 = y1; self.x2 = x2; self.y2 = y2; self.kind = kind
    }

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        x1 = try c.decode(Double.self); y1 = try c.decode(Double.self)
        x2 = try c.decode(Double.self); y2 = try c.decode(Double.self)
        kind = (try? c.decode(String.self)) ?? "wall"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(x1); try c.encode(y1); try c.encode(x2); try c.encode(y2); try c.encode(kind)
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

    static var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    static var scans: URL {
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
        f.walls = (f.walls ?? []) + scanned.walls.map { Wall($0.x1 + dx, $0.y1 + dy, $0.x2 + dx, $0.y2 + dy, $0.kind) }
        let pointed = Set(scanned.lamps.map(\.lid))
        f.lamps.removeAll { pointed.contains($0.lid) }
        f.lamps += scanned.lamps.map { PlanLamp(lid: $0.lid, x: $0.x + dx, y: $0.y + dy, z: $0.z) }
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
}

extension HomeStore {
    /// Plasserer lampene i et Hue-rom jevnt utover i plan-rommet (brukeren drar dem på plass etterpå).
    func spreadLamps(of hueRoom: HueRoom, inRoom roomId: String) {
        guard plan.floors.indices.contains(floorIndex),
              let room = plan.floors[floorIndex].rooms.first(where: { $0.id == roomId }) else { return }
        var f = plan.floors[floorIndex]
        let placed = Set(plan.floors.flatMap { $0.lamps.map(\.lid) })
        let ids = hueRoom.lightIds.filter { !placed.contains($0) }
        guard !ids.isEmpty else { return }
        let cols = max(1, Int(ceil(sqrt(Double(ids.count) * room.w / max(room.h, 0.1)))))
        let rows = Int(ceil(Double(ids.count) / Double(cols)))
        for (i, lid) in ids.enumerated() {
            let c = i % cols, r = i / cols
            f.lamps.append(PlanLamp(lid: lid, x: room.x + room.w * (Double(c) + 0.5) / Double(cols),
                                    y: room.y + room.h * (Double(r) + 0.5) / Double(rows)))
        }
        plan.floors[floorIndex] = f
        save()
    }

    func roomAt(_ p: CGPoint) -> PlanRoom? { floor?.rooms.last { $0.rect.contains(p) } }
}
