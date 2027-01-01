import SwiftUI
import HomeKit

/// Et lys fra Apple Home (Matter, HomeKit: IKEA, Nanoleaf, LIFX, Eve …). Hue-lamper hoppes over – de styres rett via Bridgen.
struct HKLight: Identifiable, Hashable {
    let id: String                  // tjenestens UUID
    var name: String
    var room: String
    var roomId: String
    var maker: String
    var on: Bool
    var brightness: Double          // 0–100
    var hue: Double?                // 0–360
    var saturation: Double?         // 0–100
    var mirek: Double?              // 140–500
    var reachable = true

    var hasColor: Bool { hue != nil && saturation != nil }
    var hasCT: Bool { mirek != nil }
    var color: Color {
        if let h = hue, let s = saturation, s > 2 { return Color(hue: h / 360, saturation: s / 100, brightness: 1) }
        if let m = mirek { return ColorMath.mirekToColor(m) }
        return Color(red: 1, green: 0.82, blue: 0.6)
    }
}

struct HKRoomInfo: Identifiable, Hashable {
    let id: String
    var name: String
}

/// Apple Home: viser og styrer lys som ligger i Hjem-appen, side om side med Hue-lampene.
/// Rom med samme navn som et Hue-rom slås sammen; resten vises for seg under «Apple Home».
@MainActor
final class AppleHomeStore: NSObject, ObservableObject, HMHomeManagerDelegate, HMAccessoryDelegate {
    static let enabledKey = "appleHomeEnabled"
    @Published var enabled = UserDefaults.standard.bool(forKey: AppleHomeStore.enabledKey)
    @Published private(set) var lights: [String: HKLight] = [:]
    @Published private(set) var rooms: [HKRoomInfo] = []
    @Published var status: String?
    @Published private(set) var demo = false
    /// Til forklaring når ingen lys vises: hvor mange hjem og Hue-lys vi så (Hue-lys skjules fordi de styres via Bridgen).
    @Published private(set) var homeCount = 0
    @Published private(set) var hiddenHue = 0
    @Published private(set) var otherAccessories = 0

    private var manager: HMHomeManager?
    private var services: [String: HMService] = [:]
    private var touched: [String: Date] = [:]

    override init() {
        super.init()
        if enabled { start() }
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if on { start() } else { manager = nil; lights = [:]; rooms = []; services = [:]; status = nil }
    }

    private func start() {
        guard manager == nil, !demo else { return }
        let m = HMHomeManager()
        m.delegate = self
        manager = m
    }

    // MARK: lesing
    nonisolated func homeManagerDidUpdateHomes(_ manager: HMHomeManager) { Task { @MainActor in self.reload() } }
    nonisolated func homeManager(_ manager: HMHomeManager, didUpdate status: HMHomeManagerAuthorizationStatus) {
        Task { @MainActor in
            if !status.contains(.authorized) && status.contains(.determined) {
                self.status = String(localized: "Glow Studio doesn’t have access to Apple Home. Turn it on in Settings → Privacy → HomeKit.")
            }
            self.reload()
        }
    }

    static func isHue(_ a: HMAccessory) -> Bool {
        let m = (a.manufacturer ?? "").lowercased()
        return m.contains("signify") || m.contains("philips")
    }

    private func reload() {
        guard let m = manager else { return }
        var ls: [String: HKLight] = [:]
        var rs: [String: HKRoomInfo] = [:]
        var sv: [String: HMService] = [:]
        var hue = 0, other = 0
        for home in m.homes {
            for acc in home.accessories {
                let isLight = acc.services.contains { $0.serviceType == HMServiceTypeLightbulb }
                if Self.isHue(acc) { if isLight { hue += 1 }; continue }
                if !isLight { other += 1 }
                acc.delegate = self
                for s in acc.services where s.serviceType == HMServiceTypeLightbulb {
                    let id = s.uniqueIdentifier.uuidString
                    let room = acc.room ?? home.roomForEntireHome()
                    sv[id] = s
                    rs[room.uniqueIdentifier.uuidString] = HKRoomInfo(id: room.uniqueIdentifier.uuidString, name: room.name)
                    var l = HKLight(id: id, name: s.name.isEmpty ? acc.name : s.name, room: room.name, roomId: room.uniqueIdentifier.uuidString,
                                    maker: acc.manufacturer ?? "", on: false, brightness: 100, reachable: acc.isReachable)
                    for c in s.characteristics {
                        switch c.characteristicType {
                        case HMCharacteristicTypePowerState: l.on = (c.value as? Bool) ?? ((c.value as? Int) == 1)
                        case HMCharacteristicTypeBrightness: l.brightness = (c.value as? NSNumber)?.doubleValue ?? 100
                        case HMCharacteristicTypeHue: l.hue = (c.value as? NSNumber)?.doubleValue ?? 0
                        case HMCharacteristicTypeSaturation: l.saturation = (c.value as? NSNumber)?.doubleValue ?? 0
                        case HMCharacteristicTypeColorTemperature: l.mirek = (c.value as? NSNumber)?.doubleValue ?? 300
                        default: break
                        }
                        if [HMCharacteristicTypePowerState, HMCharacteristicTypeBrightness, HMCharacteristicTypeHue,
                            HMCharacteristicTypeSaturation, HMCharacteristicTypeColorTemperature].contains(c.characteristicType) {
                            c.enableNotification(true) { _ in }
                            c.readValue { _ in }
                        }
                    }
                    ls[id] = l
                }
            }
        }
        homeCount = m.homes.count
        hiddenHue = hue
        otherAccessories = other
        services = sv
        lights = ls
        rooms = rs.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if !ls.isEmpty || m.homes.isEmpty == false { status = nil }
    }

    nonisolated func accessory(_ accessory: HMAccessory, service: HMService, didUpdateValueFor c: HMCharacteristic) {
        let id = service.uniqueIdentifier.uuidString
        let type = c.characteristicType
        let value = c.value
        Task { @MainActor in
            guard var l = self.lights[id] else { return }
            if let t = self.touched[id], Date().timeIntervalSince(t) < 2 { return }
            switch type {
            case HMCharacteristicTypePowerState: l.on = (value as? Bool) ?? ((value as? Int) == 1)
            case HMCharacteristicTypeBrightness: l.brightness = (value as? NSNumber)?.doubleValue ?? l.brightness
            case HMCharacteristicTypeHue: l.hue = (value as? NSNumber)?.doubleValue ?? l.hue
            case HMCharacteristicTypeSaturation: l.saturation = (value as? NSNumber)?.doubleValue ?? l.saturation
            case HMCharacteristicTypeColorTemperature: l.mirek = (value as? NSNumber)?.doubleValue ?? l.mirek
            default: return
            }
            self.lights[id] = l
        }
    }

    nonisolated func accessoryDidUpdateReachability(_ accessory: HMAccessory) { Task { @MainActor in self.reload() } }

    // MARK: rom
    func lights(inRoom roomId: String) -> [HKLight] {
        lights.values.filter { $0.roomId == roomId }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Apple Home-lys i et Hue-rom: samme romnavn (store/små bokstaver spiller ingen rolle).
    func lights(matching hueRoom: HueRoom) -> [HKLight] {
        let n = hueRoom.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return lights.values.filter { $0.room.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) == n }
            .sorted { $0.name < $1.name }
    }

    /// Apple Home-rom som ikke finnes som Hue-rom (vises for seg).
    func extraRooms(hueRooms: [HueRoom]) -> [HKRoomInfo] {
        let names = Set(hueRooms.map { $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) })
        return rooms.filter { !names.contains($0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)) && !lights(inRoom: $0.id).isEmpty }
    }

    // MARK: styring
    private var pending: [String: [(String, Any)]] = [:]
    private var busy = Set<String>()

    private func write(_ id: String, _ values: [(String, Any)]) {
        touched[id] = Date()
        guard !demo, let s = services[id] else { return }
        let first = pending[id] == nil
        var merged = pending[id] ?? []
        for (t, v) in values { merged.removeAll { $0.0 == t }; merged.append((t, v)) }
        pending[id] = merged
        guard first, !busy.contains(id) else { return }
        busy.insert(id)
        Task { [weak self] in
            while let self, let vals = self.pending.removeValue(forKey: id) {
                for (t, v) in vals {
                    guard let c = s.characteristics.first(where: { $0.characteristicType == t }) else { continue }
                    await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in c.writeValue(v) { _ in k.resume() } }
                }
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
            self?.busy.remove(id)
        }
    }

    // MARK: scener til Apple Hjem
    /// Én lampe i en Glow-scene: navnet slik det står i Hue, og hvordan den skal lyse.
    struct SceneLampState { let name: String; let on: Bool; let brightness: Double; let hex: String?; let mirek: Double? }

    enum AppleSceneError: LocalizedError {
        case noAccess, noHome, noLights
        var errorDescription: String? {
            switch self {
            case .noAccess: String(localized: "Glow Studio doesn’t have access to Apple Home. Turn it on in Settings → Privacy → HomeKit.")
            case .noHome: String(localized: "No home was found in the Home app.")
            case .noLights: String(localized: "None of the lights in this scene were found in the Home app. Connect the Hue Bridge to Apple Home in the Hue app first.")
            }
        }
    }

    /// Venter til Apple Hjem har lastet hjemmene (første gang tar det et øyeblikk).
    private func readyManager() async -> HMHomeManager? {
        if manager == nil { start() }
        for _ in 0..<40 {
            if let m = manager, !m.homes.isEmpty || m.authorizationStatus.contains(.determined) && !m.authorizationStatus.contains(.authorized) { return m }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        return manager
    }

    /// Lager (eller oppdaterer) en scene i Apple Hjem med samme farge og lysstyrke på hver lampe.
    /// Hue-lampene finnes i Apple Hjem når Bridgen er koblet dit (HomeKit eller Matter) – de kobles på navnet.
    /// Returnerer (lamper funnet, lamper i scenen).
    func addSceneToAppleHome(name: String, lamps: [SceneLampState]) async throws -> (Int, Int) {
        guard let m = await readyManager() else { throw AppleSceneError.noAccess }
        if m.authorizationStatus.contains(.determined) && !m.authorizationStatus.contains(.authorized) { throw AppleSceneError.noAccess }
        guard let home = m.homes.first(where: { $0.isPrimary }) ?? m.homes.first else { throw AppleSceneError.noHome }
        func key(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).trimmingCharacters(in: .whitespaces) }
        var byName: [String: HMService] = [:]
        for acc in home.accessories {
            for sv in acc.services where sv.serviceType == HMServiceTypeLightbulb {
                byName[key(sv.name.isEmpty ? acc.name : sv.name)] = byName[key(sv.name.isEmpty ? acc.name : sv.name)] ?? sv
                byName[key(acc.name)] = byName[key(acc.name)] ?? sv
            }
        }
        var writes: [(HMCharacteristic, NSNumber)] = []
        var found = 0
        for l in lamps {
            guard let sv = byName[key(l.name)] else { continue }
            found += 1
            func ch(_ t: String) -> HMCharacteristic? { sv.characteristics.first { $0.characteristicType == t } }
            if let c = ch(HMCharacteristicTypePowerState) { writes.append((c, NSNumber(value: l.on))) }
            guard l.on else { continue }
            if let c = ch(HMCharacteristicTypeBrightness) { writes.append((c, NSNumber(value: Int(max(1, min(100, l.brightness.rounded())))))) }
            if let hex = l.hex, let hc = ch(HMCharacteristicTypeHue), let sc = ch(HMCharacteristicTypeSaturation) {
                var h: CGFloat = 0, sat: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                UIColor(Color(hex: hex)).getHue(&h, saturation: &sat, brightness: &b, alpha: &a)
                writes.append((hc, NSNumber(value: Double(h * 360))))
                writes.append((sc, NSNumber(value: Double(sat * 100))))
            } else if let mk = l.mirek ?? (l.hex == nil ? nil : 370), let c = ch(HMCharacteristicTypeColorTemperature) {
                writes.append((c, NSNumber(value: Int(max(140, min(500, mk))))))
            }
        }
        guard found > 0 else { throw AppleSceneError.noLights }
        // finnes scenen fra før (samme navn), erstattes den – da kan du sende den på nytt etter endringer
        if let old = home.actionSets.first(where: { key($0.name) == key(name) && $0.actionSetType == HMActionSetTypeUserDefined }) {
            try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
                home.removeActionSet(old) { e in if let e { k.resume(throwing: e) } else { k.resume() } }
            }
        }
        let set: HMActionSet = try await withCheckedThrowingContinuation { k in
            home.addActionSet(withName: name) { set, e in
                if let set { k.resume(returning: set) } else { k.resume(throwing: e ?? AppleSceneError.noHome) }
            }
        }
        for (c, v) in writes {
            let act = HMCharacteristicWriteAction(characteristic: c, targetValue: v)
            try? await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
                set.addAction(act) { e in if let e { k.resume(throwing: e) } else { k.resume() } }
            }
        }
        return (found, lamps.count)
    }

    func setOn(_ id: String, _ on: Bool) {
        lights[id]?.on = on
        write(id, [(HMCharacteristicTypePowerState, on)])
    }

    func setBrightness(_ id: String, _ b: Double) {
        lights[id]?.brightness = b; lights[id]?.on = true
        write(id, [(HMCharacteristicTypePowerState, true), (HMCharacteristicTypeBrightness, Int(max(1, min(100, b))))])
    }

    func setColor(_ id: String, hex: String) {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(Color(hex: hex)).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        lights[id]?.hue = Double(h * 360); lights[id]?.saturation = Double(s * 100); lights[id]?.on = true
        write(id, [(HMCharacteristicTypePowerState, true), (HMCharacteristicTypeHue, Double(h * 360)), (HMCharacteristicTypeSaturation, Double(s * 100))])
    }

    func setMirek(_ id: String, _ m: Double) {
        let v = max(140, min(500, m))
        lights[id]?.mirek = v; lights[id]?.saturation = 0; lights[id]?.on = true
        write(id, [(HMCharacteristicTypePowerState, true), (HMCharacteristicTypeColorTemperature, Int(v))])
    }

    func setRoom(_ ls: [HKLight], on: Bool? = nil, brightness: Double? = nil) {
        for l in ls {
            if let b = brightness { setBrightness(l.id, b) } else if let on { setOn(l.id, on) }
        }
    }

    /// Fargelegger lysene med en palett (scenestudio, maler, musikk).
    func paint(_ ls: [HKLight], colors: [String]) {
        guard !colors.isEmpty else { return }
        for (i, l) in ls.enumerated() where l.hasColor { setColor(l.id, hex: colors[i % colors.count]) }
    }

    // MARK: demo
    func loadDemo(hueRooms: [HueRoom]) {
        demo = true
        let living = hueRooms.first { !$0.isZone }?.name ?? "Living room"
        lights = [
            "hk1": HKLight(id: "hk1", name: "IKEA TRÅDFRI", room: living, roomId: "hkr1", maker: "IKEA", on: true, brightness: 60, hue: 28, saturation: 70),
            "hk2": HKLight(id: "hk2", name: "Nanoleaf Essentials", room: String(localized: "Office"), roomId: "hkr2", maker: "Nanoleaf", on: true, brightness: 80, hue: 200, saturation: 80),
            "hk3": HKLight(id: "hk3", name: "Eve Light Strip", room: String(localized: "Office"), roomId: "hkr2", maker: "Eve", on: false, brightness: 50, hue: 300, saturation: 90, mirek: 300)]
        rooms = [HKRoomInfo(id: "hkr1", name: living), HKRoomInfo(id: "hkr2", name: String(localized: "Office"))]
        enabled = true
    }
}


/// Lar «Min bolig» og andre deler av appen finne Apple Hjem-lysene (f.eks. Plejd via Gateway) uten å eie AppleHomeStore.
@MainActor
enum AppleHomeRef { static weak var store: AppleHomeStore? }

extension HKLight {
    /// Apple Hjem-lys i samme form som Hue-lys, med id «hk:…» så de kan stå i planløsningen.
    var asPlanLight: HueLight {
        HueLight(id: "hk:" + id, name: name, on: on && reachable, brightness: brightness, color: color, hasColor: hasColor, hasCT: hasCT,
                 archetype: "classic_bulb")
    }
}

extension HueStore {
    /// Lys i planløsningen: Hue-lys, eller Apple Hjem-lys med id «hk:…».
    func planLight(_ lid: String) -> HueLight? {
        if lid.hasPrefix("hk:") { return AppleHomeRef.store?.lights[String(lid.dropFirst(3))]?.asPlanLight }
        if lid.hasPrefix("virt-"), let v = HomeRef.store?.virtualLamp(lid)?.virtual {
            return HueLight(id: lid, name: v.name, on: v.on, brightness: v.bri, color: Color(hex: v.color), hasColor: true, hasCT: true,
                            archetype: v.archetype)
        }
        return lights[lid]
    }

    func togglePlanLight(_ lid: String) {
        if lid.hasPrefix("hk:") {
            let id = String(lid.dropFirst(3))
            if let a = AppleHomeRef.store, let l = a.lights[id] { a.setOn(id, !l.on) }
        } else if lid.hasPrefix("virt-") {
            HomeRef.store?.updateVirtual(lid) { $0.on.toggle() }
            objectWillChange.send()
        } else { toggleLight(lid) }
    }

    /// Alle lys som kan plasseres i planen.
    var planLights: [HueLight] {
        let hk = (AppleHomeRef.store?.enabled == true) ? (AppleHomeRef.store?.lights.values.map(\.asPlanLight) ?? []) : []
        return Array(lights.values) + hk
    }
}

