import Foundation
import Network

struct FoundBridge: Hashable {
    let name: String
    let ip: String
}

/// Finner Hue Bridge på hjemmenettet med Bonjour (_hue._tcp). Ingenting sendes til internett.
final class BridgeDiscovery {
    private var browser: NWBrowser?
    private var found: [String: String] = [:]   // navn -> ip

    func scan(timeout: TimeInterval = 4) async -> [FoundBridge] {
        await withCheckedContinuation { cont in
            let b = NWBrowser(for: .bonjour(type: "_hue._tcp", domain: nil), using: .tcp)
            browser = b
            let group = DispatchGroup()
            b.browseResultsChangedHandler = { [weak self] results, _ in
                for r in results {
                    guard case let .service(name, _, _, _) = r.endpoint else { continue }
                    group.enter()
                    self?.resolve(r.endpoint) { ip in
                        if let ip { DispatchQueue.main.async { self?.found[name] = ip } }
                        group.leave()
                    }
                }
            }
            b.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
                b.cancel()
                let out = (self?.found ?? [:]).map { FoundBridge(name: $0.key, ip: $0.value) }.sorted { $0.name < $1.name }
                cont.resume(returning: out)
            }
        }
    }

    private func resolve(_ endpoint: NWEndpoint, done: @escaping (String?) -> Void) {
        let conn = NWConnection(to: endpoint, using: .tcp)
        var finished = false
        conn.stateUpdateHandler = { state in
            guard !finished else { return }
            switch state {
            case .ready:
                finished = true
                var ip: String?
                if case let .hostPort(host, _) = conn.currentPath?.remoteEndpoint ?? endpoint {
                    switch host {
                    case .ipv4(let a): ip = "\(a)"
                    case .name(let n, _): ip = n
                    default: ip = nil
                    }
                }
                conn.cancel()
                done(ip?.components(separatedBy: "%").first)
            case .failed, .cancelled:
                finished = true
                done(nil)
            default: break
            }
        }
        conn.start(queue: .global())
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { if !finished { finished = true; conn.cancel(); done(nil) } }
    }
}
