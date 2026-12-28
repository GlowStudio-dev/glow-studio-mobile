import Foundation
import Network

struct FoundBridge: Hashable {
    let name: String
    let ip: String
}

/// Finner Hue Bridge på hjemmenettet – uten å spørre noen tjeneste på internett.
/// 1) Bonjour (_hue._tcp), tvunget til IPv4.  2) Hvis det ikke gir noe: sjekker alle adressene på Wi-Fi-nettet
/// (x.x.x.1–254) og spør hver om /api/config, slik PC-appen gjør.
@MainActor
final class BridgeDiscovery {
    func scan() async -> [FoundBridge] {
        // Spør om lov til lokalt nettverk først, og vent på svaret (før: søket ga opp etter 4 s mens spørsmålet
        // ennå ikke var besvart – på iPad måtte man prøve flere ganger før det dukket opp)
        _ = await LocalNetworkPermission.shared.request()
        var out = await bonjour(timeout: 4)
        if out.isEmpty { out = await subnetScan() }
        var seen = Set<String>()
        return out.filter { seen.insert($0.ip).inserted }.sorted { $0.name < $1.name }
    }

    // MARK: Bonjour
    private func bonjour(timeout: TimeInterval) async -> [FoundBridge] {
        let params = NWParameters.tcp
        let browser = NWBrowser(for: .bonjour(type: "_hue._tcp", domain: nil), using: params)
        var endpoints: [NWEndpoint] = []
        browser.browseResultsChangedHandler = { results, _ in
            endpoints = results.map(\.endpoint)
        }
        browser.start(queue: .main)
        try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
        browser.cancel()
        var found: [FoundBridge] = []
        for ep in endpoints {
            guard case let .service(name, _, _, _) = ep else { continue }
            if let ip = await Self.resolveIPv4(ep) { found.append(FoundBridge(name: name, ip: ip)) }
        }
        return found
    }

    nonisolated private static func resolveIPv4(_ endpoint: NWEndpoint) async -> String? {
        await withCheckedContinuation { cont in
            let params = NWParameters.tcp
            if let ip = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options { ip.version = .v4 }
            let conn = NWConnection(to: endpoint, using: params)
            let lock = NSLock()
            var done = false
            func finish(_ v: String?) {
                lock.lock(); defer { lock.unlock() }
                guard !done else { return }
                done = true
                conn.cancel()
                cont.resume(returning: v)
            }
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if case let .hostPort(host, _) = conn.currentPath?.remoteEndpoint, case let .ipv4(a) = host {
                        finish("\(a)".components(separatedBy: "%").first)
                    } else { finish(nil) }
                case .failed, .cancelled: finish(nil)
                default: break
                }
            }
            conn.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { finish(nil) }
        }
    }

    // MARK: søk i nettet
    private func subnetScan() async -> [FoundBridge] {
        guard let me = Self.wifiIPv4() else { return [] }
        let parts = me.split(separator: ".")
        guard parts.count == 4 else { return [] }
        let prefix = parts.prefix(3).joined(separator: ".")
        let session = URLSession(configuration: {
            let c = URLSessionConfiguration.ephemeral
            c.timeoutIntervalForRequest = 1.5
            c.timeoutIntervalForResource = 2
            c.httpMaximumConnectionsPerHost = 1
            return c
        }(), delegate: AnyCert(), delegateQueue: nil)
        return await withTaskGroup(of: FoundBridge?.self) { group in
            for i in 1...254 {
                let ip = "\(prefix).\(i)"
                if ip == me { continue }
                group.addTask { await Self.probe(ip, session) }
            }
            var out: [FoundBridge] = []
            for await r in group { if let r { out.append(r) } }
            return out
        }
    }

    nonisolated private static func probe(_ ip: String, _ s: URLSession) async -> FoundBridge? {
        for scheme in ["https", "http"] {
            guard let url = URL(string: "\(scheme)://\(ip)/api/config") else { continue }
            if let (data, _) = try? await s.data(from: url),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               obj["bridgeid"] != nil || (obj["modelid"] as? String)?.hasPrefix("BSB") == true {
                return FoundBridge(name: obj["name"] as? String ?? "Hue Bridge", ip: ip)
            }
        }
        return nil
    }

    /// Telefonens egen IPv4-adresse på Wi-Fi (en0).
    nonisolated static func wifiIPv4() -> String? {
        var addrs: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addrs) == 0, let first = addrs else { return nil }
        defer { freeifaddrs(addrs) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        var result: String?
        while let cur = p {
            let ifa = cur.pointee
            if ifa.ifa_addr.pointee.sa_family == UInt8(AF_INET), String(cString: ifa.ifa_name) == "en0" {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                getnameinfo(ifa.ifa_addr, socklen_t(ifa.ifa_addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
                result = String(cString: host)
            }
            p = ifa.ifa_next
        }
        return result
    }
}

/// Kun for /api/config under søket: Bridge har eget sertifikat, og vi sender ingenting hemmelig.
private final class AnyCert: NSObject, URLSessionDelegate {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if let t = challenge.protectionSpace.serverTrust { completionHandler(.useCredential, URLCredential(trust: t)) }
        else { completionHandler(.performDefaultHandling, nil) }
    }
}


/// Utløser iOS sitt spørsmål om lokalt nettverk med en gang, og venter til brukeren har svart.
/// (Vanlig metode: annonser en liten Bonjour-tjeneste og se etter den. Lykkes det, har vi lov.)
@MainActor
final class LocalNetworkPermission: NSObject, NetServiceDelegate {
    static let shared = LocalNetworkPermission()
    private var browser: NWBrowser?
    private var service: NetService?
    private var waiters: [CheckedContinuation<Bool, Never>] = []
    private(set) var granted: Bool?

    /// true = lov, false = nektet (eller ingen svar innen 60 s).
    func request() async -> Bool {
        if let granted, granted { return true }
        return await withCheckedContinuation { cont in
            waiters.append(cont)
            guard waiters.count == 1 else { return }
            start()
        }
    }

    private func start() {
        let params = NWParameters()
        params.includePeerToPeer = true
        let b = NWBrowser(for: .bonjour(type: "_glowlnp._tcp", domain: nil), using: params)
        b.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .failed: self?.finish(false)
                case .waiting(let e):
                    // PolicyDenied = brukeren har sagt nei (eller ikke svart ennå – da kommer .ready/publish senere)
                    if case .dns(let code) = e, code == -65570 { self?.finish(false) }
                default: break
                }
            }
        }
        browser = b
        b.start(queue: .main)
        let s = NetService(domain: "local.", type: "_glowlnp._tcp.", name: "GlowStudio-\(UUID().uuidString.prefix(6))", port: 1100)
        s.delegate = self
        service = s
        s.publish()
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.finish(false) }
    }

    private func finish(_ ok: Bool) {
        guard !waiters.isEmpty else { return }
        granted = ok
        browser?.cancel(); browser = nil
        service?.stop(); service = nil
        let w = waiters; waiters = []
        for c in w { c.resume(returning: ok) }
    }

    nonisolated func netServiceDidPublish(_ sender: NetService) {
        Task { @MainActor in self.finish(true) }
    }
    nonisolated func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        Task { @MainActor in self.finish(false) }
    }
}
