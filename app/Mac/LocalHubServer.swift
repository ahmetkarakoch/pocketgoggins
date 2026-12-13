import Combine
import Foundation
import Network

@MainActor
final class LocalHubServer: ObservableObject {
    @Published var isRunning = false
    @Published var port: UInt16 = 8765
    @Published var statusMessage = "Off"
    @Published var reachableURLs: [String] = []

    private var listener: NWListener?
    private weak var store: BrainStore?

    func start(store: BrainStore, port: UInt16 = 8765) {
        stop()
        self.store = store
        self.port = port

        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let l = try NWListener(using: params, on: nwPort)
            let hostName = Host.current().localizedName ?? "Mac Sync Hub"
            l.service = NWListener.Service(name: hostName, type: "_pocketgoggins._tcp")
            l.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    switch state {
                    case .ready:
                        self?.isRunning = true
                        self?.reachableURLs = Self.localIPAddresses(port: port)
                        self?.statusMessage = "Live on port \(port)"
                    case .failed(let err):
                        self?.isRunning = false
                        self?.statusMessage = "Failed: \(err.localizedDescription)"
                    case .cancelled:
                        self?.isRunning = false
                        self?.statusMessage = "Stopped"
                    default:
                        break
                    }
                }
            }
            l.newConnectionHandler = { [weak self] conn in
                self?.handleConnection(conn)
            }
            l.start(queue: .global(qos: .userInitiated))
            self.listener = l
        } catch {
            statusMessage = "Error: \(error.localizedDescription)"
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
        statusMessage = "Off"
        reachableURLs = []
    }

    // MARK: - Minimal HTTP/1.1 Connection Reader

    private nonisolated func handleConnection(_ conn: NWConnection) {
        conn.start(queue: .global(qos: .userInitiated))
        var buffer = Data()

        func receiveChunk() {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, isComplete, error in
                if let data { buffer.append(data) }
                if let parsed = Self.tryParseHTTPRequest(buffer) {
                    Task { @MainActor in
                        let response = await self?.routeRequest(parsed) ?? Self.jsonResponse(status: 500, object: ["error": "Hub unavailable"])
                        conn.send(content: response, completion: .contentProcessed { _ in
                            conn.cancel()
                        })
                    }
                    return
                }
                if isComplete || error != nil {
                    conn.cancel()
                    return
                }
                receiveChunk()
            }
        }
        receiveChunk()
    }

    private struct ParsedHTTP {
        let method: String
        let path: String
        let contentType: String
        let body: Data
    }

    private nonisolated static func tryParseHTTPRequest(_ data: Data) -> ParsedHTTP? {
        guard let sep = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let headerData = data[..<sep.lowerBound]
        guard let headerStr = String(data: headerData, encoding: .utf8) else { return nil }
        let lines = headerStr.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0]).uppercased()
        let fullTarget = String(parts[1])
        let path = fullTarget.components(separatedBy: "?").first ?? fullTarget

        var contentLength = 0
        var contentType = ""
        for line in lines.dropFirst() {
            let lower = line.lowercased()
            if lower.hasPrefix("content-length:") {
                contentLength = Int(line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) ?? 0
            } else if lower.hasPrefix("content-type:") {
                contentType = line.dropFirst("content-type:".count).trimmingCharacters(in: .whitespaces)
            }
        }
        let bodyStart = sep.upperBound
        guard data.count >= bodyStart + contentLength else { return nil }
        let body = data[bodyStart..<(bodyStart + contentLength)]
        return ParsedHTTP(method: method, path: path, contentType: contentType, body: Data(body))
    }

    // MARK: - Router Matching Brain API

    private func routeRequest(_ req: ParsedHTTP) async -> Data {
        guard let store else {
            return Self.jsonResponse(status: 503, object: ["error": "Store not initialized"])
        }

        let jsonObj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] ?? [:]

        if req.method == "GET" && req.path == "/health" {
            let dash = store.localEngine.toDashboardResponse()
            return Self.jsonResponse(status: 200, object: [
                "status": "alive",
                "mode": "mac_local_hub",
                "mood": dash.mood,
                "doghouse": dash.doghouse,
                "devices": dash.registeredDevices?.count ?? 0,
            ])
        }

        if req.method == "GET" && req.path == "/api/dashboard" {
            let dash = store.localEngine.toDashboardResponse()
            if let data = try? JSONEncoder().encode(dash) {
                return Self.rawJSONResponse(status: 200, body: data)
            }
        }

        if req.method == "POST" && req.path == "/api/devices/register" {
            let id = jsonObj["id"] as? String ?? UUID().uuidString
            let name = jsonObj["name"] as? String ?? "Device"
            let platform = jsonObj["platform"] as? String ?? "iOS"
            let role = jsonObj["role"] as? String ?? "client"
            store.localEngine.registerDevice(id: id, name: name, platform: platform, role: role)
            await store.refresh(silent: true)
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path.hasPrefix("/api/habits/") && req.path.hasSuffix("/toggle") {
            let raw = String(req.path.dropFirst("/api/habits/".count).dropLast("/toggle".count))
            let key = raw.removingPercentEncoding ?? raw
            await store.toggleMustHabit(key)
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/musts" {
            if let txt = jsonObj["text"] as? String {
                await store.addMustHabit(txt)
            }
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/musts/rename" {
            if let key = jsonObj["key"] as? String, let txt = jsonObj["text"] as? String {
                await store.renameMustHabit(key, newLabel: txt)
            }
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "DELETE" && req.path.hasPrefix("/api/musts/") {
            let raw = String(req.path.dropFirst("/api/musts/".count))
            await store.deleteMustHabit(raw.removingPercentEncoding ?? raw)
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/tasks" {
            if let txt = jsonObj["text"] as? String {
                await store.addDailyTask(txt)
            }
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/tasks/rename" {
            if let idx = jsonObj["index"] as? Int, let txt = jsonObj["text"] as? String {
                await store.renameDailyTask(index: idx, newText: txt)
            }
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path.hasPrefix("/api/tasks/") && req.path.hasSuffix("/toggle") {
            let idxStr = String(req.path.dropFirst("/api/tasks/".count).dropLast("/toggle".count))
            if let idx = Int(idxStr) { await store.toggleDailyTask(index: idx) }
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "DELETE" && req.path.hasPrefix("/api/tasks/") {
            let idxStr = String(req.path.dropFirst("/api/tasks/".count))
            if let idx = Int(idxStr) { await store.deleteDailyTask(index: idx) }
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/weight" {
            if let val = jsonObj["value"] as? String { await store.logWeight(val) }
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/countries" {
            if let txt = jsonObj["text"] as? String { await store.logCountries(txt) }
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/swim" {
            if let st = jsonObj["status"] as? String { await store.logSwim(st) }
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/workout" {
            let plan = jsonObj["plan"] as? String ?? ""
            let done = jsonObj["done"] as? Bool ?? false
            await store.updateWorkout(plan: plan, done: done)
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/bank/add" {
            if let txt = jsonObj["text"] as? String { await store.addBankHabit(txt) }
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/bank/rename" {
            if let idx = jsonObj["index"] as? Int, let txt = jsonObj["text"] as? String {
                await store.renameBankHabit(index: idx, newText: txt)
            }
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/bank/delete" {
            if let idx = jsonObj["index"] as? Int {
                await store.deleteBankHabit(index: idx)
            }
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/workout/config" {
            let enabled = jsonObj["enabled"] as? Bool ?? true
            let splits = jsonObj["splits"] as? [String] ?? []
            await store.setWorkoutConfig(enabled: enabled, splits: splits)
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/weight/config" {
            let enabled = jsonObj["enabled"] as? Bool ?? false
            let goal = jsonObj["goal_kg"] as? Double
            await store.setWeightConfig(enabled: enabled, goalKg: goal)
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/routines/toggle" {
            if let id = jsonObj["id"] as? String { await store.toggleRecurringRoutine(id: id) }
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/routines/add" {
            if let item = try? JSONDecoder().decode(RecurringRoutineItem.self, from: req.body) {
                await store.addRecurringRoutine(item)
            }
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/routines/delete" {
            if let id = jsonObj["id"] as? String { await store.deleteRecurringRoutine(id: id) }
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/bank/toggle" {
            await store.toggleBankHabit()
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/bank/pick" {
            await store.pickNewBankHabit()
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/plans" {
            if let txt = jsonObj["text"] as? String { await store.addFuturePlan(txt) }
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path.hasPrefix("/api/plans/") && req.path.hasSuffix("/toggle") {
            let idxStr = String(req.path.dropFirst("/api/plans/".count).dropLast("/toggle".count))
            if let idx = Int(idxStr) { await store.toggleFuturePlan(index: idx) }
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "DELETE" && req.path.hasPrefix("/api/plans/") {
            let idxStr = String(req.path.dropFirst("/api/plans/".count))
            if let idx = Int(idxStr) { await store.deleteFuturePlan(index: idx) }
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/enforcer/toggle" {
            await store.toggleEnforcer()
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/checkin/config" {
            let enabled = jsonObj["enabled"] as? Bool ?? true
            let hours = jsonObj["hours"] as? [Int] ?? [10, 14, 18, 21]
            let qStart = jsonObj["quiet_start"] as? Int ?? 22
            let qEnd = jsonObj["quiet_end"] as? Int ?? 8
            let quietDistract = jsonObj["quiet_silences_distractions"] as? Bool ?? false
            await store.setCheckinConfig(
                enabled: enabled,
                hours: hours,
                quietStart: qStart,
                quietEnd: qEnd,
                quietSilencesDistractions: quietDistract
            )
            return Self.jsonResponse(status: 200, object: ["ok": true])
        }

        if req.method == "POST" && req.path == "/api/chat" {
            let text = jsonObj["text"] as? String ?? ""
            let res = await store.handleRemoteHubChat(text)
            if let data = try? JSONEncoder().encode(res) {
                return Self.rawJSONResponse(status: 200, body: data)
            }
        }

        if req.method == "POST" && req.path == "/api/proof" {
            if let (imgData, caption) = Self.parseMultipartProof(body: req.body, contentType: req.contentType) {
                let res = await store.handleRemoteHubProof(imageData: imgData, caption: caption)
                if let data = try? JSONEncoder().encode(res) {
                    return Self.rawJSONResponse(status: 200, body: data)
                }
            }
            return Self.jsonResponse(status: 400, object: ["error": "Invalid multipart upload"])
        }

        if req.method == "POST" && req.path == "/activity" {
            let dev = jsonObj["device"] as? String ?? "iPhone"
            let app = jsonObj["app"] as? String ?? "Distraction"
            let status = jsonObj["status"] as? String ?? "opened"
            let res = await store.reportActivity(device: dev, app: app, status: status)
            if let res, let data = try? JSONEncoder().encode(res) {
                return Self.rawJSONResponse(status: 200, body: data)
            }
            return Self.jsonResponse(status: 200, object: ["sent": false])
        }

        return Self.jsonResponse(status: 404, object: ["error": "Not found"])
    }

    private nonisolated static func parseMultipartProof(body: Data, contentType: String) -> (Data, String)? {
        guard let bRange = contentType.range(of: "boundary=") else { return nil }
        let boundary = String(contentType[bRange.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "\" ;"))
        let sep = Data("--\(boundary)".utf8)
        let crlf2 = Data("\r\n\r\n".utf8)
        var caption = ""
        var imageData: Data?

        var cursor = body.startIndex
        while let start = body.range(of: sep, in: cursor..<body.endIndex) {
            let afterSep = start.upperBound
            guard let nextStart = body.range(of: sep, in: afterSep..<body.endIndex) else { break }
            let part = body[afterSep..<nextStart.lowerBound]
            if let hEnd = part.range(of: crlf2),
               let headers = String(data: part[..<hEnd.lowerBound], encoding: .utf8) {
                var content = Data(part[hEnd.upperBound...])
                if content.suffix(2) == Data("\r\n".utf8) {
                    content.removeLast(2)
                }
                if headers.contains("name=\"caption\"") {
                    caption = String(data: content, encoding: .utf8) ?? ""
                } else if headers.contains("name=\"file\"") {
                    imageData = content
                }
            }
            cursor = nextStart.lowerBound
        }
        guard let imageData else { return nil }
        return (imageData, caption)
    }

    private nonisolated static func jsonResponse(status: Int, object: [String: Any]) -> Data {
        let body = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        return rawJSONResponse(status: status, body: body)
    }

    private nonisolated static func rawJSONResponse(status: Int, body: Data) -> Data {
        let header = "HTTP/1.1 \(status) OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var out = Data(header.utf8)
        out.append(body)
        return out
    }

    private nonisolated static func localIPAddresses(port: UInt16) -> [String] {
        var urls: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let iface = ptr.pointee
            let family = iface.ifa_addr.pointee.sa_family
            if family == UInt8(AF_INET) {
                let name = String(cString: iface.ifa_name)
                if name == "lo0" { continue }
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                getnameinfo(iface.ifa_addr, socklen_t(iface.ifa_addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                let ip = String(cString: hostname)
                if !ip.isEmpty && !ip.hasPrefix("169.254.") {
                    urls.append("http://\(ip):\(port)")
                }
            }
        }
        return urls
    }
}
