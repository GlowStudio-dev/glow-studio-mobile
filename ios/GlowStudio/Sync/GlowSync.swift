import Foundation
import UIKit
import CryptoKit

/// Glow Sync v1 – samme protokoll som glowsync.py i PC-appen.
/// Kropp: base64( nonce[12] || chiffertekst || tag[16] ), AES-256-GCM, AAD "glow1:<kommando>".
struct SyncPeer: Codable, Equatable {
    var host: String
    var port: Int
    var key: Data
    var name: String

    /// glowstudio://pair?v=1&h=192.168.1.20&p=47821&k=<base64url>&n=<navn>
    static func parse(_ text: String) -> SyncPeer? {
        guard let c = URLComponents(string: text), c.scheme == "glowstudio", c.host == "pair" else { return nil }
        var q: [String: String] = [:]
        for i in c.queryItems ?? [] { q[i.name] = i.value }
        guard q["v"] == "1", let h = q["h"], let p = Int(q["p"] ?? ""), let k = q["k"].flatMap(base64url), k.count == 32 else { return nil }
        return SyncPeer(host: h, port: p, key: k, name: q["n"] ?? "PC")
    }

    private static func base64url(_ s: String) -> Data? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b)
    }
}

enum SyncError: LocalizedError {
    case notPaired, rejected(Int), bad
    var errorDescription: String? {
        switch self {
        case .notPaired: return String(localized: "Connect to Glow Studio on your PC first (Settings → Connect to PC).")
        case .rejected(let c): return String(localized: "The PC refused the request (\(c)). Connect again with the QR code.")
        case .bad: return String(localized: "Could not read the answer from the PC.")
        }
    }
}

enum GlowSync {
    static func seal(_ key: SymmetricKey, _ command: String, _ obj: [String: Any]) throws -> Data {
        let json = try JSONSerialization.data(withJSONObject: obj)
        let box = try AES.GCM.seal(json, using: key, nonce: AES.GCM.Nonce(), authenticating: Data("glow1:\(command)".utf8))
        guard let combined = box.combined else { throw SyncError.bad }
        return combined.base64EncodedData()
    }

    static func open(_ key: SymmetricKey, _ command: String, _ body: Data) throws -> [String: Any] {
        guard let raw = Data(base64Encoded: body) else { throw SyncError.bad }
        let box = try AES.GCM.SealedBox(combined: raw)
        let data = try AES.GCM.open(box, using: key, authenticating: Data("glow1:reply:\(command)".utf8))
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw SyncError.bad }
        return obj
    }

    static func request(_ peer: SyncPeer, _ command: String, _ payload: [String: Any], timeout: TimeInterval = 30) async throws -> [String: Any] {
        var msg = payload
        msg["ts"] = Int(Date().timeIntervalSince1970)
        msg["id"] = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased()
        let key = SymmetricKey(data: peer.key)
        guard let url = URL(string: "http://\(peer.host):\(peer.port)/v1/\(command)") else { throw SyncError.bad }
        var r = URLRequest(url: url, timeoutInterval: timeout)
        r.httpMethod = "POST"
        r.httpBody = try seal(key, command, msg)
        let (data, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw SyncError.rejected(code) }
        return try open(key, command, data)
    }
}

@MainActor
final class SyncStore: ObservableObject {
    @Published var peer: SyncPeer? = Keychain.codable(SyncPeer.self, "syncPeer")
    @Published var status: String?
    @Published var busy = false
    @Published var failed = false

    var deviceName: String { UIDeviceName.current }

    func pair(with text: String) async -> Bool {
        guard let p = SyncPeer.parse(text) else { status = String(localized: "That is not a Glow Studio code."); return false }
        do {
            let hello = try await GlowSync.request(p, "hello", ["device": deviceName])
            var peer = p
            if let n = hello["name"] as? String { peer.name = n }
            self.peer = peer
            Keychain.setCodable(peer, for: "syncPeer")
            status = String(localized: "Connected to \(peer.name).")
            return true
        } catch {
            status = error.localizedDescription
            return false
        }
    }

    func forget() {
        peer = nil
        Keychain.set(nil, for: "syncPeer")
    }

    /// Sender planløsningen og 3D-modellene som PC-en ikke har fått ennå.
    func send(home: HomeStore) async {
        guard let peer else { status = SyncError.notPaired.localizedDescription; return }
        busy = true; failed = false
        defer { busy = false }
        do {
            let sent = Set(UserDefaults.standard.stringArray(forKey: "syncSentFiles") ?? [])
            var done = sent
            let models = home.plan.syncFiles
            var missing: [String] = []
            for (i, m) in models.enumerated() where !sent.contains(m) {
                let url = HomeStore.scans.appendingPathComponent(m)
                guard let data = try? Data(contentsOf: url) else { missing.append(m); continue }
                // store scanninger (bilder til foto-modus, 3D-nett) sendes i biter på 4 MB, så de aldri blir for store
                let chunk = 4 * 1024 * 1024
                var off = 0
                repeat {
                    let part = data.subdata(in: off..<min(data.count, off + chunk))
                    status = String(localized: "Sending \(i + 1) of \(models.count) … \(Int(Double(min(data.count, off + chunk)) / Double(max(1, data.count)) * 100)) %")
                    _ = try await GlowSync.request(peer, "file.put", ["name": m, "data": part.base64EncodedString(),
                                                                      "offset": off, "total": data.count], timeout: 120)
                    off += chunk
                } while off < data.count
                done.insert(m)
            }
            if !missing.isEmpty { print("GlowSync: mangler filer", missing) }
            UserDefaults.standard.set(Array(done), forKey: "syncSentFiles")
            let planObj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(home.plan))
            _ = try await GlowSync.request(peer, "plan.put", ["plan": planObj, "device": deviceName])
            status = String(localized: "Sent to \(peer.name).")
        } catch {
            failed = true
            status = String(localized: "Couldn’t send to the PC: ") + error.localizedDescription
        }
    }

    func fetch(home: HomeStore) async {
        guard let peer else { status = SyncError.notPaired.localizedDescription; return }
        busy = true; failed = false
        defer { busy = false }
        do {
            let r = try await GlowSync.request(peer, "plan.get", [:])
            guard let p = r["plan"], !(p is NSNull) else { status = String(localized: "The PC has no floor plan yet."); return }
            let plan = try JSONDecoder().decode(HomePlan.self, from: JSONSerialization.data(withJSONObject: p))
            for name in plan.syncFiles {                 // modeller og vegg-/gulvbilder vi ikke har ennå
                let url = HomeStore.scans.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: url.path) { continue }
                if let f = try? await GlowSync.request(peer, "file.get", ["name": name], timeout: 120),
                   let b64 = f["data"] as? String, let data = Data(base64Encoded: b64) {
                    try? data.write(to: url, options: .atomic)
                }
            }
            home.replace(with: plan)
            status = String(localized: "Floor plan fetched from \(peer.name).")
        } catch {
            status = error.localizedDescription
        }
    }

    func autoSend(home: HomeStore) {
        guard peer != nil else { return }
        Task { await send(home: home) }
    }
}

enum UIDeviceName {
    static var current: String {
        #if canImport(UIKit)
        return UIDevice.current.name
        #else
        return "Mobil"
        #endif
    }
}

extension HomePlan {
    /// Filer planen viser til: 3D-modeller og bilder av vegger og gulv.
    var syncFiles: [String] {
        var out: [String] = []
        for f in floors {
            if let m = f.model { out.append(m) }
            for r in f.rooms { out += [r.model, r.floorTex, r.mesh, r.splat].compactMap { $0 } }
            for w in f.walls ?? [] { if let t = w.tex { out.append(t) } }
        }
        return Array(Set(out)).sorted()
    }
}
