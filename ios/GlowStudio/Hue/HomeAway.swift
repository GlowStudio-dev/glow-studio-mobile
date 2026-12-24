import Foundation
import CoreLocation
import UIKit

/// Hjemme/borte: telefonen merker når du drar fra og kommer hjem (et område rundt hjemmet ditt).
/// - Når den siste i huset drar, slås alt lys av.
/// - Når den første kommer hjem, slås en valgt scene på.
/// Hvem som er hjemme lagres på Bridgen (én «tilstedeværelses-sensor» per telefon), så det virker for hele familien.
/// Er du ikke på hjemmenettet, går kommandoene via «Styr hjemmefra» (Philips' sky).
@MainActor
final class HomeAway: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = HomeAway()
    private let manager = CLLocationManager()
    private let regionId = "glow-home"
    private let modelId = "GlowPresence"

    @Published var enabled = UserDefaults.standard.bool(forKey: "GlowHomeAway") {
        didSet { UserDefaults.standard.set(enabled, forKey: "GlowHomeAway"); enabled ? startMonitoring() : stopMonitoring() }
    }
    @Published var leaveOff = UserDefaults.standard.object(forKey: "GlowHomeAwayOff") as? Bool ?? true {
        didSet { UserDefaults.standard.set(leaveOff, forKey: "GlowHomeAwayOff") }
    }
    /// Scene som slås på når den første kommer hjem (nil = ingen)
    @Published var arriveScene = UserDefaults.standard.string(forKey: "GlowHomeAwayScene") {
        didSet { UserDefaults.standard.set(arriveScene, forKey: "GlowHomeAwayScene") }
    }
    @Published var onlyDark = UserDefaults.standard.object(forKey: "GlowHomeAwayDark") as? Bool ?? true {
        didSet { UserDefaults.standard.set(onlyDark, forKey: "GlowHomeAwayDark") }
    }
    @Published var hasHome = UserDefaults.standard.object(forKey: "GlowHomeLat") != nil
    @Published var status: String?
    @Published var authorization: CLAuthorizationStatus = .notDetermined
    private var wantHomeHere = false

    override init() {
        super.init()
        manager.delegate = self
        authorization = manager.authorizationStatus
    }

    // MARK: oppsett
    func setHomeHere() {
        wantHomeHere = true
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.requestLocation()
    }

    func requestAlways() { manager.requestAlwaysAuthorization() }

    private func startMonitoring() {
        guard let lat = UserDefaults.standard.object(forKey: "GlowHomeLat") as? Double,
              let lon = UserDefaults.standard.object(forKey: "GlowHomeLon") as? Double else { return }
        if manager.authorizationStatus != .authorizedAlways { manager.requestAlwaysAuthorization() }
        let r = CLCircularRegion(center: CLLocationCoordinate2D(latitude: lat, longitude: lon), radius: 150, identifier: regionId)
        r.notifyOnEntry = true
        r.notifyOnExit = true
        manager.startMonitoring(for: r)
        Task { _ = await presenceId() }
    }

    private func stopMonitoring() {
        for r in manager.monitoredRegions where r.identifier == regionId { manager.stopMonitoring(for: r) }
    }

    // MARK: CLLocationManagerDelegate
    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        Task { @MainActor in
            guard self.wantHomeHere else { return }
            self.wantHomeHere = false
            UserDefaults.standard.set(loc.coordinate.latitude, forKey: "GlowHomeLat")
            UserDefaults.standard.set(loc.coordinate.longitude, forKey: "GlowHomeLon")
            self.hasHome = true
            self.status = String(localized: "Home is set to where you are now.")
            if self.enabled { self.stopMonitoring(); self.startMonitoring() }
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.status = error.localizedDescription }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        let st = m.authorizationStatus
        Task { @MainActor in
            self.authorization = st
            if self.wantHomeHere && (st == .authorizedWhenInUse || st == .authorizedAlways) { self.manager.requestLocation() }
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didEnterRegion region: CLRegion) {
        guard region.identifier == "glow-home" else { return }
        Task { @MainActor in await self.arrived() }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didExitRegion region: CLRegion) {
        guard region.identifier == "glow-home" else { return }
        Task { @MainActor in await self.left() }
    }

    // MARK: handlinger
    private func client() async -> HueClient? {
        guard let info = Keychain.codable(BridgeInfo.self, "bridge") else { return nil }
        let c = HueClient(info: info)
        if await c.reachableLocally() { return c }
        if let r = try? await HueRemote.fresh() { c.remote = r; return c }      // borte: via Philips' sky
        return nil
    }

    private var deviceTag: String {
        let id = UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString
        return String(id.replacingOccurrences(of: "-", with: "").prefix(12)).lowercased()
    }

    /// Telefonens egen tilstedeværelses-sensor på Bridgen (lages første gang).
    private func presenceId(_ cIn: HueClient? = nil) async -> String? {
        var found = cIn
        if found == nil { found = await client() }
        guard let c = found else { return nil }
        if let saved = UserDefaults.standard.string(forKey: "GlowPresenceId"),
           let s = try? await c.v1("GET", "/sensors/\(saved)") as? [String: Any], s["modelid"] as? String == modelId { return saved }
        if let all = try? await c.v1("GET", "/sensors") as? [String: Any] {
            for (id, raw) in all {
                if let s = raw as? [String: Any], s["modelid"] as? String == modelId, s["uniqueid"] as? String == deviceTag {
                    UserDefaults.standard.set(id, forKey: "GlowPresenceId"); return id
                }
            }
        }
        let name = String(("Glow " + UIDevice.current.name).prefix(32))
        guard let res = try? await c.v1("POST", "/sensors", body: ["name": name, "type": "CLIPPresence", "modelid": modelId,
                                                                    "manufacturername": "Hildrehyn", "swversion": "1", "uniqueid": deviceTag]) as? [[String: Any]],
              let id = (res.first?["success"] as? [String: Any])?["id"] as? String else { return nil }
        UserDefaults.standard.set(id, forKey: "GlowPresenceId")
        return id
    }

    private func setPresence(_ home: Bool, _ c: HueClient) async {
        guard let id = await presenceId(c) else { return }
        _ = try? await c.v1("PUT", "/sensors/\(id)/state", body: ["presence": home])
    }

    /// Er noen andre (andre telefoner med Glow Studio) hjemme?
    private func othersHome(_ c: HueClient) async -> Bool {
        let mine = UserDefaults.standard.string(forKey: "GlowPresenceId")
        guard let all = try? await c.v1("GET", "/sensors") as? [String: Any] else { return false }
        return all.contains { id, raw in
            guard id != mine, let s = raw as? [String: Any], s["modelid"] as? String == modelId else { return false }
            return (s["state"] as? [String: Any])?["presence"] as? Bool == true
        }
    }

    func left() async {
        guard enabled, let c = await client() else { return }
        await setPresence(false, c)
        guard leaveOff, !(await othersHome(c)) else { return }
        for g in (try? await c.get("grouped_light")) ?? [] {
            guard let id = g["id"] as? String, (g["owner"] as? [String: Any])?["rtype"] as? String == "bridge_home" else { continue }
            try? await c.put("grouped_light", id, ["on": ["on": false]])
        }
    }

    func arrived() async {
        guard enabled, let c = await client() else { return }
        let someone = await othersHome(c)
        await setPresence(true, c)
        guard !someone, let sid = arriveScene, !sid.isEmpty else { return }
        if onlyDark && !Self.isDark() { return }
        try? await c.put("scene", sid, ["recall": ["action": "active"]])
    }

    /// Enkel sjekk av om det er mørkt ute (etter solnedgang / før soloppgang), ut fra hjemmets posisjon.
    static func isDark(_ date: Date = Date()) -> Bool {
        guard let lat = UserDefaults.standard.object(forKey: "GlowHomeLat") as? Double,
              let lon = UserDefaults.standard.object(forKey: "GlowHomeLon") as? Double else {
            let h = Calendar.current.component(.hour, from: date); return h < 7 || h >= 17
        }
        let cal = Calendar(identifier: .gregorian)
        let day = Double(cal.ordinality(of: .day, in: .year, for: date) ?? 180)
        let decl = 23.44 * sin((360.0 / 365.0 * (day - 81)) * .pi / 180)
        let cosH = (sin(-0.833 * .pi / 180) - sin(lat * .pi / 180) * sin(decl * .pi / 180)) / (cos(lat * .pi / 180) * cos(decl * .pi / 180))
        if cosH >= 1 { return true }            // polarnatt
        if cosH <= -1 { return false }          // midnattssol
        let half = acos(cosH) * 180 / .pi / 15  // timer fra solens høyeste punkt
        let utc = Double(cal.dateComponents(in: TimeZone(identifier: "UTC")!, from: date).hour ?? 12)
            + Double(cal.dateComponents(in: TimeZone(identifier: "UTC")!, from: date).minute ?? 0) / 60
        let noon = 12 - lon / 15
        return utc < noon - half || utc > noon + half
    }
}
