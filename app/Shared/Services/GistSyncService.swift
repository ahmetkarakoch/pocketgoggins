import Foundation

final class GistSyncService {
    private let session: URLSession
    private let fileName = "pocket_goggins_state.json"

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        self.session = URLSession(configuration: cfg)
    }

    func createPrivateGist(token: String, initialState: LocalBrainState) async -> (gistId: String?, detail: String) {
        let pat = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pat.isEmpty else { return (nil, "GitHub token is empty.") }
        guard let encoded = try? JSONEncoder().encode(initialState),
              let jsonText = String(data: encoded, encoding: .utf8),
              let url = URL(string: "https://api.github.com/gists")
        else { return (nil, "Could not encode state.") }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(pat)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "description": "Pocket Goggins Cross-Device Accountability State",
            "public": false,
            "files": [fileName: ["content": jsonText]],
        ])

        do {
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(code) else {
                let txt = String(data: data, encoding: .utf8) ?? "HTTP \(code)"
                return (nil, "GitHub rejected (\(code)): \(String(txt.prefix(120)))")
            }
            struct Resp: Decodable { let id: String }
            let created = try JSONDecoder().decode(Resp.self, from: data)
            return (created.id, "Created private Gist \(created.id)!")
        } catch {
            return (nil, "Network error: \(error.localizedDescription)")
        }
    }

    func pullState(token: String, gistId: String) async -> LocalBrainState? {
        let pat = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let gid = gistId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pat.isEmpty, !gid.isEmpty,
              let url = URL(string: "https://api.github.com/gists/\(gid)")
        else { return nil }

        var req = URLRequest(url: url)
        req.setValue("Bearer \(pat)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        do {
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(code) else { return nil }
            struct GistResp: Decodable {
                struct FileItem: Decodable { let content: String? }
                let files: [String: FileItem]?
            }
            let decoded = try JSONDecoder().decode(GistResp.self, from: data)
            guard let content = decoded.files?[fileName]?.content,
                  let stateData = content.data(using: .utf8)
            else { return nil }
            return try? JSONDecoder().decode(LocalBrainState.self, from: stateData)
        } catch {
            return nil
        }
    }

    func pushState(token: String, gistId: String, state: LocalBrainState) async -> Bool {
        let pat = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let gid = gistId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pat.isEmpty, !gid.isEmpty,
              let encoded = try? JSONEncoder().encode(state),
              let jsonText = String(data: encoded, encoding: .utf8),
              let url = URL(string: "https://api.github.com/gists/\(gid)")
        else { return false }

        var req = URLRequest(url: url)
        req.httpMethod = "PATCH"
        req.setValue("Bearer \(pat)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "files": [fileName: ["content": jsonText]],
        ])

        do {
            let (_, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            return (200...299).contains(code)
        } catch {
            return false
        }
    }
}
