import Combine
import Foundation
import Network

struct DiscoveredHub: Identifiable, Hashable {
    let id: String
    let name: String
    let endpoint: NWEndpoint
}

@MainActor
final class HubDiscoveryManager: ObservableObject {
    @Published var hubs: [DiscoveredHub] = []
    @Published var isScanning = false

    private var browser: NWBrowser?

    func startScan() {
        stopScan()
        hubs = []
        isScanning = true
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let b = NWBrowser(for: .bonjour(type: "_pocketgoggins._tcp", domain: nil), using: params)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                self?.hubs = results.compactMap { res in
                    if case let .service(name, _, _, _) = res.endpoint {
                        return DiscoveredHub(id: "\(name)-\(res.endpoint.debugDescription)", name: name, endpoint: res.endpoint)
                    }
                    return nil
                }
            }
        }
        b.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                Task { @MainActor in self?.isScanning = false }
            }
        }
        b.start(queue: .main)
        self.browser = b
    }

    func stopScan() {
        browser?.cancel()
        browser = nil
        isScanning = false
    }

    func resolveHostAndPort(_ endpoint: NWEndpoint) async -> String? {
        await withCheckedContinuation { cont in
            let conn = NWConnection(to: endpoint, using: .tcp)
            var resumed = false
            let finish: (String?) -> Void = { val in
                guard !resumed else { return }
                resumed = true
                conn.cancel()
                cont.resume(returning: val)
            }
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let remote = conn.currentPath?.remoteEndpoint,
                       case let .hostPort(host, port) = remote {
                        let rawHost = "\(host)"
                        // Strip %interface zone ID if IPv6 link-local or keep clean IPv4/host
                        let cleanHost = rawHost.components(separatedBy: "%").first ?? rawHost
                        if cleanHost.contains(":") {
                            finish("http://[\(cleanHost)]:\(port.rawValue)")
                        } else {
                            finish("http://\(cleanHost):\(port.rawValue)")
                        }
                    } else {
                        finish(nil)
                    }
                case .failed, .cancelled:
                    finish(nil)
                default:
                    break
                }
            }
            conn.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 4) {
                finish(nil)
            }
        }
    }
}
