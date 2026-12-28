import Foundation
import CryptoKit

struct BridgeInfo: Codable, Equatable {
    var ip: String
    var key: String              // hue-application-key
    var clientKey: String?       // til Entertainment-strømming senere
    var pin: String?             // SHA-256 av Bridge-sertifikatet (festes første gang)
    var name: String?
}

/// Nøklene for «Styr hjemmefra». Lagres kryptert i nøkkelringen, aldri i filer eller logger.
struct RemoteAuth: Codable, Equatable {
    var access: String
    var refresh: String
    var expires: Date
    var appKey: String?          // hue-application-key for Bridgen via skyen
}

/// Philips Hue sin sky (Remote API).
let hueCloudBase = "https://api.meethue.com"

enum HueError: LocalizedError {
    case linkButton, http(Int), bad(String), notConnected

    var errorDescription: String? {
        switch self {
        case .linkButton: return String(localized: "Press the round button on the Hue Bridge, then try again.")
        case .http(let c): return String(localized: "The Bridge answered with an error (\(c)).")
        case .bad(let s): return s
        case .notConnected: return String(localized: "Not connected to a Hue Bridge.")
        }
    }
}

/// Snakker med Hue Bridge (CLIP v2) på det lokale nettet. Sertifikatet festes første gang (som i PC-appen).
final class HueClient: NSObject, URLSessionDelegate {
    private(set) var info: BridgeInfo
    private lazy var session = URLSession(configuration: {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        c.httpMaximumConnectionsPerHost = 4
        return c
    }(), delegate: self, delegateQueue: nil)
    var onPinned: ((String) -> Void)?
    /// Satt når vi er borte: kommandoene går via Philips' sky i stedet for rett til Bridgen.
    var remote: RemoteAuth?
    var isRemote: Bool { remote != nil }
    private var appKey: String { remote?.appKey ?? info.key }

    init(info: BridgeInfo) { self.info = info }

    // MARK: TLS – fest sertifikatet til Bridge
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.host != info.ip {              // Philips' sky: vanlig sertifikatsjekk
            completionHandler(.performDefaultHandling, nil); return
        }
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else {
            completionHandler(.cancelAuthenticationChallenge, nil); return
        }
        let der = SecCertificateCopyData(leaf) as Data
        let fp = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
        if let pin = info.pin, pin != fp {
            completionHandler(.cancelAuthenticationChallenge, nil)      // et annet sertifikat enn sist: stopp
            return
        }
        if info.pin == nil {
            info.pin = fp
            onPinned?(fp)
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    // MARK: forespørsler
    private func request(_ method: String, _ path: String, body: Any? = nil, auth: Bool = true, timeout: TimeInterval? = nil) async throws -> Any {
        let host = remote != nil ? "\(hueCloudBase)/route" : "https://\(info.ip)"
        guard let url = URL(string: host + path) else { throw HueError.bad("URL") }
        var r = URLRequest(url: url)
        r.httpMethod = method
        if let timeout { r.timeoutInterval = timeout }
        if let remote { r.setValue("Bearer \(remote.access)", forHTTPHeaderField: "Authorization") }
        if auth { r.setValue(appKey, forHTTPHeaderField: "hue-application-key") }
        if let body {
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        // Bridge tåler ca. 10 endringer i sekundet totalt. Vi holder litt avstand mellom skrivinger,
        // og får vi likevel «for mange» (429), venter vi litt og prøver igjen i stedet for å vise en feil.
        if method != "GET" { await HueClient.gate.wait(remote != nil ? 0.25 : 0.09) }
        var attempt = 0
        while true {
            let (data, resp) = try await session.data(for: r)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 429 && attempt < 3 {
                attempt += 1
                try? await Task.sleep(nanoseconds: UInt64(Double(attempt) * 0.4 * 1e9))
                continue
            }
            guard (200..<300).contains(code) else {
                // Bridgen forklarer ofte hva som er galt – vis det i stedet for bare en kode.
                if let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let e = (o["errors"] as? [[String: Any]])?.first?["description"] as? String, !e.isEmpty { throw HueError.bad(e) }
                throw HueError.http(code)
            }
            return try JSONSerialization.jsonObject(with: data.isEmpty ? Data("{}".utf8) : data)
        }
    }

    /// Felles «kø» for skrivinger til Bridgen (alle lamper og rom deler den).
    private actor Gate {
        private var next = Date.distantPast
        func wait(_ gap: TimeInterval) async {
            let now = Date()
            let at = max(now, next)
            next = at.addingTimeInterval(gap)
            let d = at.timeIntervalSince(now)
            if d > 0 { try? await Task.sleep(nanoseconds: UInt64(d * 1e9)) }
        }
    }
    private static let gate = Gate()

    /// Rask sjekk av om Bridgen svarer på hjemmenettet.
    func reachableLocally() async -> Bool {
        guard let url = URL(string: "https://\(info.ip)/api/config") else { return false }
        var r = URLRequest(url: url)
        r.timeoutInterval = 2.5
        return (try? await session.data(for: r)).map { ($0.1 as? HTTPURLResponse)?.statusCode == 200 } ?? false
    }

    func get(_ type: String) async throws -> [[String: Any]] {
        let obj = try await request("GET", "/clip/v2/resource/\(type)") as? [String: Any]
        return obj?["data"] as? [[String: Any]] ?? []
    }

    func put(_ type: String, _ id: String, _ body: [String: Any]) async throws {
        _ = try await request("PUT", "/clip/v2/resource/\(type)/\(id)", body: body)
        Self.markSceneSaved(type, body)
    }

    /// Når du lagrer en scene her, skal scenene med samme navn bli like med en gang (ikke etter opptil ett minutt).
    static func markSceneSaved(_ type: String, _ body: [String: Any]) {
        guard type == "scene", body["recall"] == nil, !UserDefaults.standard.bool(forKey: "GlowAlikeSyncing") else { return }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "GlowSceneSavedAt")
    }

    /// Scenen du nettopp lagret: den er fasit når scener med samme navn gjøres like.
    static func markSceneSaved(id: String) {
        UserDefaults.standard.set(id, forKey: "GlowSceneSavedId")
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "GlowSceneSavedAt")
    }

    @discardableResult
    func post(_ type: String, _ body: [String: Any]) async throws -> String {
        let obj = try await request("POST", "/clip/v2/resource/\(type)", body: body) as? [String: Any]
        Self.markSceneSaved(type, body)
        if let errs = obj?["errors"] as? [[String: Any]], let e = errs.first?["description"] as? String { throw HueError.bad(e) }
        return ((obj?["data"] as? [[String: Any]])?.first?["rid"] as? String) ?? ""
    }

    func delete(_ type: String, _ id: String) async throws {
        _ = try await request("DELETE", "/clip/v2/resource/\(type)/\(id)")
    }

    /// Hendelser fra Bridge mens appen er åpen (Server-Sent Events). Hver melding er en liste med endringer.
    func events() -> AsyncThrowingStream<[[String: Any]], Error> {
        AsyncThrowingStream { cont in
            let task = Task {
                do {
                    guard self.remote == nil, let url = URL(string: "https://\(info.ip)/eventstream/clip/v2") else { throw HueError.bad("remote") }
                    var r = URLRequest(url: url)
                    r.timeoutInterval = 300                       // Bridge sender «hi» jevnlig; vi kobler til på nytt ved stillhet
                    r.setValue(info.key, forHTTPHeaderField: "hue-application-key")
                    r.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    let (bytes, resp) = try await session.bytes(for: r)
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    guard (200..<300).contains(code) else { throw HueError.http(code) }
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        let json = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if let arr = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]] {
                            cont.yield(arr)
                        }
                    }
                    cont.finish()
                } catch {
                    cont.finish(throwing: error)
                }
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }

    /// v1-API (tidsplaner, bryterregler, Touchlink og hjemme/borte-sensorer): /api/<nøkkel>/schedules, /rules, /config, /sensors
    func v1(_ method: String, _ path: String, body: Any? = nil) async throws -> Any {
        guard path.hasPrefix("/schedules") || path.hasPrefix("/rules") || path == "/config" || path.hasPrefix("/sensors")
                || path.hasPrefix("/resourcelinks") else { throw HueError.bad("v1") }
        let res = try await request(method, "/api/\(appKey)\(path)", body: body, auth: false)
        // v1 svarer «200 OK» også ved feil, med [{"error": {...}}] – før gikk det stille og så ut som lagret.
        if let arr = res as? [[String: Any]],
           let e = arr.compactMap({ ($0["error"] as? [String: Any])?["description"] as? String }).first { throw HueError.bad(e) }
        return res
    }

    /// Trykk på knappen på Bridge først. Gir nøkkel og klientnøkkel.
    static func pair(ip: String, device: String) async throws -> BridgeInfo {
        let c = HueClient(info: BridgeInfo(ip: ip, key: ""))
        guard let arr = try await c.request("POST", "/api", body: ["devicetype": "glow_studio#\(device.prefix(19))",
                                                                   "generateclientkey": true], auth: false) as? [[String: Any]],
              let first = arr.first else { throw HueError.bad("pair") }
        if let err = first["error"] as? [String: Any] {
            if (err["type"] as? Int) == 101 { throw HueError.linkButton }
            throw HueError.bad(err["description"] as? String ?? "pair")
        }
        guard let ok = first["success"] as? [String: Any], let user = ok["username"] as? String else { throw HueError.bad("pair") }
        var info = c.info
        info.key = user
        info.clientKey = ok["clientkey"] as? String
        return info
    }
}
