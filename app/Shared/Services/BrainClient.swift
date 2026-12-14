import Combine
import Foundation
import UserNotifications

#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

@MainActor
final class BrainStore: ObservableObject {
    static let defaultAvatarURL = AppBrand.defaultAvatarURL
    static let customAvatarPrefix = "local://custom_avatar"

    let localEngine = LocalBrainEngine()
    let gemini = LocalGeminiClient()
    let gistSync = GistSyncService()

    // MARK: - Persisted Setup & Config

    @Published var hasCompletedOnboarding: Bool {
        didSet { UserDefaults.standard.set(hasCompletedOnboarding, forKey: "pg_onboarding_v2_done") }
    }
    @Published var showOnboardingSheet = false
    @Published var onboardingRequestedStep: Int = 0

    var setupReminderText: String? {
        if backendMode == .standalone {
            if geminiApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "AI Chat & Photo Proof aren't active yet — tap Finish Setup to add your free Gemini API key (or keep using Habits, Maps & Wordle offline)."
            }
            if zeroSyncMode == .gistCloud && (githubToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || gistId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                return "Cloud Sync isn't linked yet — add your GitHub token & Gist ID in Setup to sync across devices."
            }
            return nil
        }
        if serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !isConnected {
            return "Not linked to your host device yet — tap Finish Setup to connect."
        }
        return nil
    }

    func openSetup(atStep step: Int = 0) {
        onboardingRequestedStep = step
        showOnboardingSheet = true
    }
    @Published var backendMode: BrainBackendMode {
        didSet {
            UserDefaults.standard.set(backendMode.rawValue, forKey: "pg_backend_mode")
            Task { await refresh() }
        }
    }
    @Published var zeroSyncMode: ZeroServerSyncMode {
        didSet { UserDefaults.standard.set(zeroSyncMode.rawValue, forKey: "pg_zero_sync_mode") }
    }
    @Published var geminiApiKey: String {
        didSet { UserDefaults.standard.set(geminiApiKey, forKey: "pg_gemini_key") }
    }
    @Published var geminiVisionApiKey: String {
        didSet { UserDefaults.standard.set(geminiVisionApiKey, forKey: "pg_gemini_vision_key") }
    }
    @Published var githubToken: String {
        didSet { UserDefaults.standard.set(githubToken, forKey: "pg_github_token") }
    }
    @Published var gistId: String {
        didSet { UserDefaults.standard.set(gistId, forKey: "pg_gist_id") }
    }
    @Published var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: "jealous_brain_url") }
    }
    @Published var avatarURL: String {
        didSet { UserDefaults.standard.set(avatarURL, forKey: "jealous_avatar_url") }
    }
    @Published var deviceName: String {
        didSet { UserDefaults.standard.set(deviceName, forKey: "pg_device_name") }
    }
    let deviceId: String

    // MARK: - Published UI State

    @Published var dashboard: DashboardResponse?
    @Published var isLoading = false
    @Published var isConnected = false
    @Published var lastError: String?
    @Published var lastSyncNote: String?
    @Published var chatMessages: [ChatMessageItem] = []
    @Published var isSendingChat = false
    @Published var isUploadingProof = false
    @Published var lastProofResult: ProofResponse?
    @Published var feedbackNotes: [FeedbackNoteItem] = []

    var onMacAlert: ((MacAlertPayload) -> Void)?
    private var lastAlertID = 0
    private var localMacAlertSeq = 0
    private var latestLocalMacAlert: MacAlertPayload? = nil
    private let session: URLSession
    private var pollTimer: Timer?
    private var registeredThisSession = false

    static var currentPlatformLabel: String {
        #if os(macOS)
        return "macOS"
        #elseif os(iOS)
        return UIDevice.current.userInterfaceIdiom == .pad ? "iPadOS" : "iOS"
        #else
        return "Apple"
        #endif
    }

    private static var defaultDeviceName: String {
        #if os(macOS)
        return Host.current().localizedName ?? "My Mac"
        #elseif os(iOS)
        return UIDevice.current.name
        #else
        return "My Device"
        #endif
    }

    init() {
        let ud = UserDefaults.standard
        if let existingId = ud.string(forKey: "pg_device_id"), !existingId.isEmpty {
            self.deviceId = existingId
        } else {
            let newId = UUID().uuidString
            ud.set(newId, forKey: "pg_device_id")
            self.deviceId = newId
        }

        self.hasCompletedOnboarding = (ud.object(forKey: "pg_onboarding_v2_done") as? Bool) ?? AppBrand.defaultOnboardingDone
        self.backendMode = BrainBackendMode(rawValue: ud.string(forKey: "pg_backend_mode") ?? "") ?? AppBrand.defaultBackendMode
        self.zeroSyncMode = ZeroServerSyncMode(rawValue: ud.string(forKey: "pg_zero_sync_mode") ?? "") ?? .singleDevice
        self.geminiApiKey = ud.string(forKey: "pg_gemini_key") ?? ""
        self.geminiVisionApiKey = ud.string(forKey: "pg_gemini_vision_key") ?? ""
        self.githubToken = ud.string(forKey: "pg_github_token") ?? ""
        self.gistId = ud.string(forKey: "pg_gist_id") ?? ""
        let savedServer = ud.string(forKey: "jealous_brain_url") ?? ""
        self.serverURL = savedServer.isEmpty ? AppBrand.defaultServerURL : savedServer
        let savedAvatar = ud.string(forKey: "jealous_avatar_url") ?? ""
        self.avatarURL = savedAvatar.isEmpty ? Self.defaultAvatarURL : savedAvatar
        let savedName = ud.string(forKey: "pg_device_name") ?? ""
        self.deviceName = savedName.isEmpty ? Self.defaultDeviceName : savedName

        if let noteData = ud.data(forKey: "pg_requests_notes"),
           let decodedNotes = try? JSONDecoder().decode([FeedbackNoteItem].self, from: noteData) {
            self.feedbackNotes = decodedNotes
        } else {
            self.feedbackNotes = localEngine.state.requestsAndNotes ?? []
        }

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 65
        config.timeoutIntervalForResource = 90
        self.session = URLSession(configuration: config)

        if backendMode == .standalone {
            localEngine.registerDevice(
                id: deviceId,
                name: deviceName,
                platform: Self.currentPlatformLabel,
                role: zeroSyncMode == .macHubHost ? "hub-host" : "standalone"
            )
            self.dashboard = localEngine.toDashboardResponse()
            self.isConnected = true
        }
    }

    // MARK: - Refresh Loop

    func startAutoRefresh(interval: TimeInterval = 15) {
        stopAutoRefresh()
        Task { await refresh() }
        pollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refresh(silent: true)
            }
        }
    }

    func stopAutoRefresh() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    func refresh(silent: Bool = false) async {
        if !silent { isLoading = true }
        defer { if !silent { isLoading = false } }

        if backendMode == .standalone {
            localEngine.ensureDailyFreshnessAndDecay()
            if zeroSyncMode == .gistCloud && !githubToken.isEmpty && !gistId.isEmpty {
                if let remote = await gistSync.pullState(token: githubToken, gistId: gistId) {
                    localEngine.mergeRemoteState(remote)
                    lastSyncNote = "Gist synced \(DateFormatters.nowHHMM())"
                }
            }
            localEngine.registerDevice(
                id: deviceId,
                name: deviceName,
                platform: Self.currentPlatformLabel,
                role: zeroSyncMode == .macHubHost ? "hub-host" : "standalone"
            )
            self.dashboard = localEngine.toDashboardResponse(latestMacAlert: latestLocalMacAlert)
            self.isConnected = true
            self.lastError = nil
            return
        }

        // Remote Hub (.localHub) or Docker Power Server (.homeServer)
        do {
            var req = URLRequest(url: try makeURL("/api/dashboard"))
            req.timeoutInterval = 12
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            let decoded = try JSONDecoder().decode(DashboardResponse.self, from: data)
            self.dashboard = decoded
            self.isConnected = true
            self.lastError = nil

            if !registeredThisSession {
                registeredThisSession = true
                Task {
                    try? await postJSON("/api/devices/register", body: [
                        "id": deviceId,
                        "name": deviceName,
                        "platform": Self.currentPlatformLabel,
                        "role": "client",
                    ])
                }
            }

            if let alert = decoded.latestMacAlert, alert.id > 0 {
                if self.lastAlertID == 0 {
                    self.lastAlertID = alert.id
                } else if alert.id > self.lastAlertID {
                    self.lastAlertID = alert.id
                    self.onMacAlert?(alert)
                }
            }
        } catch {
            self.isConnected = false
            self.lastError = error.localizedDescription
        }
    }

    private func makeURL(_ path: String) throws -> URL {
        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty, let url = URL(string: trimmed + path) else {
            throw URLError(.badURL)
        }
        return url
    }

    private func postJSON(_ path: String, body: [String: Any]) async throws {
        var req = URLRequest(url: try makeURL(path))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (_, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }

    private func deletePath(_ path: String) async throws {
        var req = URLRequest(url: try makeURL(path))
        req.httpMethod = "DELETE"
        let (_, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }

    private func syncAfterLocalMutation() async {
        self.dashboard = localEngine.toDashboardResponse(latestMacAlert: latestLocalMacAlert)
        if zeroSyncMode == .gistCloud && !githubToken.isEmpty && !gistId.isEmpty {
            let ok = await gistSync.pushState(token: githubToken, gistId: gistId, state: localEngine.state)
            if ok { lastSyncNote = "Pushed to Gist \(DateFormatters.nowHHMM())" }
        }
    }

    // MARK: - Actions (Unified Local + Remote Hub + Home Server)

    func toggleMustHabit(_ key: String) async {
        if backendMode == .standalone {
            localEngine.toggleMustHabit(key)
            await syncAfterLocalMutation()
            return
        }
        try? await postJSON("/api/habits/\(key)/toggle", body: [:])
        await refresh(silent: true)
    }

    func addMustHabit(_ label: String) async {
        guard !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if backendMode == .standalone {
            localEngine.addMustHabit(label)
            await syncAfterLocalMutation()
            return
        }
        try? await postJSON("/api/musts", body: ["text": label])
        await refresh(silent: true)
    }

    func renameMustHabit(_ key: String, newLabel: String) async {
        guard !newLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if backendMode == .standalone {
            localEngine.renameMustHabit(key, newLabel: newLabel)
            await syncAfterLocalMutation()
            return
        }
        try? await postJSON("/api/musts/rename", body: ["key": key, "text": newLabel])
        await refresh(silent: true)
    }

    func deleteMustHabit(_ key: String) async {
        if backendMode == .standalone {
            localEngine.deleteMustHabit(key)
            await syncAfterLocalMutation()
            return
        }
        let encoded = key.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? key
        try? await deletePath("/api/musts/\(encoded)")
        await refresh(silent: true)
    }

    func addDailyTask(_ text: String) async {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if backendMode == .standalone {
            localEngine.addDailyTask(text)
            await syncAfterLocalMutation()
            return
        }
        try? await postJSON("/api/tasks", body: ["text": text])
        await refresh(silent: true)
    }

    func toggleDailyTask(index: Int) async {
        if backendMode == .standalone {
            localEngine.toggleDailyTask(index: index)
            await syncAfterLocalMutation()
            return
        }
        try? await postJSON("/api/tasks/\(index)/toggle", body: [:])
        await refresh(silent: true)
    }

    func renameDailyTask(index: Int, newText: String) async {
        guard !newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if backendMode == .standalone {
            localEngine.renameDailyTask(index: index, newText: newText)
            await syncAfterLocalMutation()
            return
        }
        try? await postJSON("/api/tasks/rename", body: ["index": index, "text": newText])
        await refresh(silent: true)
    }

    func deleteDailyTask(index: Int) async {
        if backendMode == .standalone {
            localEngine.deleteDailyTask(index: index)
            await syncAfterLocalMutation()
            return
        }
        try? await deletePath("/api/tasks/\(index)")
        await refresh(silent: true)
    }

    func logWeight(_ value: String) async {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if backendMode == .standalone {
            localEngine.logWeight(value)
            await syncAfterLocalMutation()
            return
        }
        try? await postJSON("/api/weight", body: ["value": value])
        await refresh(silent: true)
    }

    func logCountries(_ note: String) async {
        guard !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if backendMode == .standalone {
            localEngine.logCountries(note)
            await syncAfterLocalMutation()
            return
        }
        try? await postJSON("/api/countries", body: ["text": note])
        await refresh(silent: true)
    }

    func logSwim(_ status: String) async {
        if backendMode == .standalone {
            localEngine.logSwim(status)
            await syncAfterLocalMutation()
            return
        }
        try? await postJSON("/api/swim", body: ["status": status])
        await refresh(silent: true)
    }

    func updateWorkout(plan: String, done: Bool) async {
        if backendMode == .standalone {
            localEngine.updateWorkout(plan: plan, done: done)
            await syncAfterLocalMutation()
            return
        }
        try? await postJSON("/api/workout", body: ["plan": plan, "done": done])
        await refresh(silent: true)
    }

    func addBankHabit(_ text: String) async {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if backendMode == .standalone {
            localEngine.addBankHabit(text)
            await syncAfterLocalMutation()
            return
        }
        try? await postJSON("/api/bank/add", body: ["text": text])
        await refresh(silent: true)
    }

    func renameBankHabit(index: Int, newText: String) async {
        guard !newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if backendMode == .standalone {
            localEngine.renameBankHabit(index: index, newText: newText)
            await syncAfterLocalMutation()
            return
        }
        try? await postJSON("/api/bank/rename", body: ["index": index, "text": newText])
        await refresh(silent: true)
    }

    func deleteBankHabit(index: Int) async {
        if backendMode == .standalone {
            localEngine.deleteBankHabit(index: index)
            await syncAfterLocalMutation()
            return
        }
        if backendMode == .homeServer {
            try? await deletePath("/api/bank/\(index)")
        } else {
            try? await postJSON("/api/bank/delete", body: ["index": index])
        }
        await refresh(silent: true)
    }

    func setWorkoutConfig(enabled: Bool, splits: [String]) async {
        if backendMode == .standalone {
            localEngine.setWorkoutConfig(enabled: enabled, splits: splits)
            await syncAfterLocalMutation()
            return
        }
        try? await postJSON("/api/workout/config", body: ["enabled": enabled, "splits": splits])
        await refresh(silent: true)
    }

    func setWeightConfig(enabled: Bool, goalKg: Double?) async {
        if backendMode == .standalone {
            localEngine.setWeightConfig(enabled: enabled, goalKg: goalKg)
            await syncAfterLocalMutation()
            return
        }
        var payload: [String: Any] = ["enabled": enabled]
        if let goalKg { payload["goal_kg"] = goalKg }
        try? await postJSON("/api/weight/config", body: payload)
        await refresh(silent: true)
    }

    func toggleRecurringRoutine(id: String) async {
        if backendMode == .standalone {
            localEngine.toggleRecurringRoutine(id: id)
            await syncAfterLocalMutation()
            return
        }
        try? await postJSON("/api/routines/toggle", body: ["id": id])
        await refresh(silent: true)
    }

    func addRecurringRoutine(_ item: RecurringRoutineItem) async {
        if backendMode == .standalone {
            localEngine.addRecurringRoutine(item)
            scheduleDailyLocalReminders()
            await syncAfterLocalMutation()
            return
        }
        if let data = try? JSONEncoder().encode(item),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            try? await postJSON("/api/routines/add", body: obj)
        }
        await refresh(silent: true)
    }

    func deleteRecurringRoutine(id: String) async {
        if backendMode == .standalone {
            localEngine.deleteRecurringRoutine(id: id)
            scheduleDailyLocalReminders()
            await syncAfterLocalMutation()
            return
        }
        try? await postJSON("/api/routines/delete", body: ["id": id])
        await refresh(silent: true)
    }

    func toggleBankHabit() async {
        if backendMode == .standalone {
            localEngine.toggleBankHabit()
            await syncAfterLocalMutation()
            return
        }
        try? await postJSON("/api/bank/toggle", body: [:])
        await refresh(silent: true)
    }

    func pickNewBankHabit() async {
        if backendMode == .standalone {
            localEngine.pickNewBankHabit()
            await syncAfterLocalMutation()
            return
        }
        try? await postJSON("/api/bank/pick", body: [:])
        await refresh(silent: true)
    }

    func addFuturePlan(_ text: String) async {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if backendMode == .standalone {
            localEngine.addFuturePlan(text)
            await syncAfterLocalMutation()
            return
        }
        try? await postJSON("/api/plans", body: ["text": text])
        await refresh(silent: true)
    }

    func toggleFuturePlan(index: Int) async {
        if backendMode == .standalone {
            localEngine.toggleFuturePlan(index: index)
            await syncAfterLocalMutation()
            return
        }
        try? await postJSON("/api/plans/\(index)/toggle", body: [:])
        await refresh(silent: true)
    }

    func deleteFuturePlan(index: Int) async {
        if backendMode == .standalone {
            localEngine.deleteFuturePlan(index: index)
            await syncAfterLocalMutation()
            return
        }
        try? await deletePath("/api/plans/\(index)")
        await refresh(silent: true)
    }

    func toggleEnforcer() async {
        if backendMode == .standalone {
            localEngine.toggleEnforcer()
            await syncAfterLocalMutation()
            return
        }
        try? await postJSON("/api/enforcer/toggle", body: [:])
        await refresh(silent: true)
    }

    // MARK: - Chat & Vision Proof

    func sendChat(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        chatMessages.append(ChatMessageItem(isUser: true, text: trimmed, updates: [], timestamp: Date()))
        isSendingChat = true
        defer { isSendingChat = false }

        if backendMode == .standalone {
            let res = await handleRemoteHubChat(trimmed)
            chatMessages.append(ChatMessageItem(isUser: false, text: res.reply, updates: res.updates ?? [], timestamp: Date()))
            return
        }

        do {
            var req = URLRequest(url: try makeURL("/api/chat"))
            req.httpMethod = "POST"
            req.timeoutInterval = 65
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: ["text": trimmed])
            let (data, _) = try await session.data(for: req)
            let res = try JSONDecoder().decode(ChatResponse.self, from: data)
            chatMessages.append(ChatMessageItem(isUser: false, text: res.reply, updates: res.updates ?? [], timestamp: Date()))
            await refresh(silent: true)
        } catch {
            chatMessages.append(ChatMessageItem(isUser: false, text: "Connection error: \(error.localizedDescription)", updates: [], timestamp: Date()))
        }
    }

    func handleRemoteHubChat(_ text: String) async -> ChatResponse {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let (reply, actions, _) = await gemini.processNaturalChat(userText: trimmed, state: localEngine.state, apiKey: geminiApiKey)
        var updates: [String] = []
        if let actions {
            updates = localEngine.applyChatActions(actions)
        }
        localEngine.appendChatHistory(user: trimmed, model: reply)
        await syncAfterLocalMutation()
        return ChatResponse(reply: reply, updates: updates, mood: localEngine.state.mood, doghouse: localEngine.state.doghouse)
    }

    func uploadProof(imageData: Data, caption: String) async {
        isUploadingProof = true
        defer { isUploadingProof = false }

        if backendMode == .standalone {
            self.lastProofResult = await handleRemoteHubProof(imageData: imageData, caption: caption)
            return
        }

        do {
            let boundary = "Boundary-\(UUID().uuidString)"
            var req = URLRequest(url: try makeURL("/api/proof"))
            req.httpMethod = "POST"
            req.timeoutInterval = 70
            req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

            var body = Data()
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"caption\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(caption)\r\n".data(using: .utf8)!)

            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"file\"; filename=\"proof.jpg\"\r\n".data(using: .utf8)!)
            body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
            body.append(imageData)
            body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

            req.httpBody = body
            let (data, _) = try await session.data(for: req)
            let res = try JSONDecoder().decode(ProofResponse.self, from: data)
            self.lastProofResult = res
            await refresh(silent: true)
        } catch {
            self.lastError = "Proof upload failed: \(error.localizedDescription)"
            self.lastProofResult = ProofResponse(
                approved: false,
                moodDrop: 0,
                mood: dashboard?.mood ?? 15,
                doghouse: dashboard?.doghouse ?? false,
                modelUsed: "timeout",
                summary: "Upload timed out",
                reply: "Proof check timed out: \(error.localizedDescription). Try sending again."
            )
        }
    }

    func handleRemoteHubProof(imageData: Data, caption: String) async -> ProofResponse {
        guard let hash = localEngine.checkProofDuplicateHash(imageData) else {
            return ProofResponse(
                approved: false,
                moodDrop: 0,
                mood: localEngine.state.mood,
                doghouse: localEngine.state.doghouse,
                modelUsed: "guard",
                summary: "Duplicate photo",
                reply: "You already sent this exact photo today. Do real work instead of recycling images."
            )
        }
        let key = geminiVisionApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? geminiApiKey : geminiVisionApiKey
        let (verdict, modelUsed) = await gemini.judgeVisionProof(jpegData: imageData, caption: caption, state: localEngine.state, apiKey: key)
        if verdict.approved {
            let (drop, newMood, _) = localEngine.applyApprovedProof(hash: hash, verdict: verdict)
            await syncAfterLocalMutation()
            return ProofResponse(approved: true, moodDrop: drop, mood: newMood, doghouse: false, modelUsed: modelUsed, summary: verdict.activitySummary, reply: verdict.reply)
        }
        return ProofResponse(approved: false, moodDrop: 0, mood: localEngine.state.mood, doghouse: localEngine.state.doghouse, modelUsed: modelUsed, summary: verdict.activitySummary, reply: verdict.reply)
    }

    func reportActivity(device: String, app: String, status: String) async -> ActivityResponse? {
        if backendMode == .standalone {
            guard status.lowercased() == "opened" else {
                return ActivityResponse(sent: true, mood: localEngine.state.mood, doghouse: localEngine.state.doghouse, openCount: 0, roast: nil, status: "closed")
            }
            let (mood, doghouse, openCount) = localEngine.recordDistractionOpen(device: device, app: app)
            let roast = await gemini.generateRoast(
                prompt: "[EVENT] User opened \(app) on \(device) (open #\(openCount) in 10m). Mood is \(mood)/100. Call them out sharply.",
                state: localEngine.state,
                apiKey: geminiApiKey
            )
            localMacAlertSeq += 1
            let title = doghouse ? "DOGHOUSE · Mood \(mood)/100" : "Pocket Goggins · Mood \(mood)/100"
            latestLocalMacAlert = MacAlertPayload(id: localMacAlertSeq, title: title, body: roast)
            if device.lowercased() != "mac", let alert = latestLocalMacAlert {
                onMacAlert?(alert)
            }
            await syncAfterLocalMutation()
            return ActivityResponse(sent: true, mood: mood, doghouse: doghouse, openCount: openCount, roast: roast, status: "opened")
        }

        do {
            var req = URLRequest(url: try makeURL("/activity"))
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: [
                "device": device,
                "app": app,
                "status": status,
            ])
            let (data, _) = try await session.data(for: req)
            let res = try JSONDecoder().decode(ActivityResponse.self, from: data)
            await refresh(silent: true)
            return res
        } catch {
            return nil
        }
    }

    func setCheckinConfig(enabled: Bool, hours: [Int], quietStart: Int, quietEnd: Int, quietSilencesDistractions: Bool) async {
        let cleanHours = Array(Set(hours.map { max(0, min(23, $0)) })).sorted()
        if backendMode == .standalone {
            localEngine.setCheckinConfig(
                enabled: enabled,
                hours: cleanHours,
                quietStart: quietStart,
                quietEnd: quietEnd,
                quietSilencesDistractions: quietSilencesDistractions
            )
            scheduleDailyLocalReminders()
            await syncAfterLocalMutation()
            return
        }
        try? await postJSON("/api/checkin/config", body: [
            "enabled": enabled,
            "hours": cleanHours,
            "quiet_start": quietStart,
            "quiet_end": quietEnd,
            "quiet_silences_distractions": quietSilencesDistractions,
        ])
        await refresh(silent: true)
    }

    // MARK: - Goal Preferences & Daily Local Check-ins

    func applyOnboardingPlan(
        weightTrackingEnabled: Bool,
        weightGoalKg: Double,
        workoutTrackingEnabled: Bool,
        workoutSplits: [String],
        mustHabits: [String],
        recurringRoutines: [RecurringRoutineItem],
        bankHabits: [String]? = nil,
        routineProfileSummary: String? = nil
    ) {
        localEngine.configureOnboardingGoals(
            weightTrackingEnabled: weightTrackingEnabled,
            weightGoalKg: weightGoalKg,
            workoutTrackingEnabled: workoutTrackingEnabled,
            workoutSplits: workoutSplits,
            mustHabits: mustHabits,
            recurringRoutines: recurringRoutines,
            bankHabits: bankHabits,
            routineProfileSummary: routineProfileSummary
        )
        scheduleDailyLocalReminders()
        Task { await syncAfterLocalMutation() }
    }

    func applyOnboardingConfig(weightGoalKg: Double, swimEnabled: Bool) {
        localEngine.configureOnboardingGoals(weightGoalKg: weightGoalKg, swimEnabled: swimEnabled)
        scheduleDailyLocalReminders(swimEnabled: swimEnabled)
        Task { await syncAfterLocalMutation() }
    }

    func scheduleDailyLocalReminders(swimEnabled: Bool = false) {
        let center = UNUserNotificationCenter.current()
        let routines = localEngine.state.effectiveRecurringRoutines
        let trackWeight = localEngine.state.isWeightTrackingEnabled
        let checkinEnabled = localEngine.state.isCheckinEnabled
        let checkinHours = localEngine.state.effectiveCheckinHours
        let qStart = localEngine.state.effectiveQuietStartHour
        let qEnd = localEngine.state.effectiveQuietEndHour
        let brandTitle = AppBrand.displayName

        center.getPendingNotificationRequests { pending in
            let oldIds = pending.map(\.identifier).filter {
                $0.hasPrefix("pg_daily_") || $0.hasPrefix("pg_swim_") || $0.hasPrefix("pg_routine_") || $0.hasPrefix("pg_checkin_")
            }
            center.removePendingNotificationRequests(withIdentifiers: oldIds)

            func addCalTrigger(id: String, title: String, body: String, hour: Int, minute: Int, weekday: Int? = nil) {
                var comps = DateComponents()
                comps.hour = hour
                comps.minute = minute
                if let weekday { comps.weekday = weekday }
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = body
                content.sound = .default
                let req = UNNotificationRequest(
                    identifier: id,
                    content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
                )
                center.add(req)
            }

            if checkinEnabled {
                let activeHours = Array(Set(checkinHours)).sorted().filter {
                    !LocalBrainState.isHour($0, inQuietFrom: qStart, to: qEnd)
                }
                for h in activeHours {
                    let msg: String
                    if h < 12 {
                        msg = "Morning push: knock out your first Everyday MUST and set today's unique daily task."
                    } else if h < 17 {
                        msg = "Midday check: stop stalling — finish your pending MUSTs and knock down today's unique task."
                    } else if h < 20 {
                        msg = "Evening push: day's slipping away — lock in any remaining habits before it's late."
                    } else {
                        msg = trackWeight
                            ? "Night audit: log your weight, unfinished MUSTs, and daily tasks before midnight."
                            : "Night audit: finish any remaining MUSTs and today's unique task before midnight."
                    }
                    addCalTrigger(
                        id: "pg_checkin_\(h)",
                        title: "\(brandTitle) · \(String(format: "%02d:00", h)) Check-in",
                        body: msg,
                        hour: h,
                        minute: 0
                    )
                }
            }

            for routine in routines {
                let h = max(0, min(23, routine.checkInHour))
                guard !LocalBrainState.isHour(h, inQuietFrom: qStart, to: qEnd) else { continue }
                let m = max(0, min(59, routine.checkInMinute))
                let timeLabel = routine.timeNote.map { " (\($0))" } ?? ""
                let body = "Scheduled today: \(routine.title)\(timeLabel). Check it off or update in chat whenever ready."
                if routine.weekdays.isEmpty {
                    addCalTrigger(id: "pg_routine_\(routine.id)", title: "Routine Check-in · \(routine.title)", body: body, hour: h, minute: m)
                } else {
                    for wd in routine.weekdays {
                        addCalTrigger(id: "pg_routine_\(routine.id)_\(wd)", title: "Routine Check-in · \(routine.title)", body: body, hour: h, minute: m, weekday: wd)
                    }
                }
            }

            if swimEnabled && routines.isEmpty && !LocalBrainState.isHour(10, inQuietFrom: qStart, to: qEnd) {
                for (id, wd) in [("pg_swim_mon", 2), ("pg_swim_wed", 4), ("pg_swim_fri", 6)] {
                    addCalTrigger(
                        id: id,
                        title: "Swimming Check-in",
                        body: "Did you make your morning swim today? Reply in chat whenever you're up.",
                        hour: 10,
                        minute: 0,
                        weekday: wd
                    )
                }
            }
        }
    }

    // MARK: - Requests & Recommendations

    func addFeedbackNote(_ text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        localEngine.addFeedbackNote(cleaned)
        if let synced = localEngine.state.requestsAndNotes {
            feedbackNotes = synced
        }
        persistFeedbackNotes()
        Task { await syncAfterLocalMutation() }
    }

    func deleteFeedbackNote(id: String) {
        localEngine.deleteFeedbackNote(id: id)
        feedbackNotes.removeAll { $0.id == id }
        persistFeedbackNotes()
        Task { await syncAfterLocalMutation() }
    }

    private func persistFeedbackNotes() {
        if let data = try? JSONEncoder().encode(feedbackNotes) {
            UserDefaults.standard.set(data, forKey: "pg_requests_notes")
        }
    }

    // MARK: - Custom Avatar Storage

    var isCustomUploadedAvatar: Bool {
        avatarURL.hasPrefix(Self.customAvatarPrefix)
    }

    static var customAvatarFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent(AppBrand.storageFolderName, isDirectory: true)
            .appendingPathComponent("custom_avatar.jpg")
    }

    nonisolated static func loadCustomAvatarData() -> Data? {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let url = base.appendingPathComponent(AppBrand.storageFolderName, isDirectory: true)
            .appendingPathComponent("custom_avatar.jpg")
        return try? Data(contentsOf: url)
    }

    @discardableResult
    func saveCustomAvatar(_ rawData: Data) -> Bool {
        let dir = Self.customAvatarFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        guard let preparedData = Self.prepareAvatarJPEGData(from: rawData) else {
            return false
        }
        do {
            try preparedData.write(to: Self.customAvatarFileURL, options: .atomic)
            let stamp = Int(Date().timeIntervalSince1970 * 1000)
            avatarURL = "\(Self.customAvatarPrefix)?v=\(stamp)"
            return true
        } catch {
            return false
        }
    }

    func resetAvatar() {
        try? FileManager.default.removeItem(at: Self.customAvatarFileURL)
        avatarURL = Self.defaultAvatarURL
    }

    private static func prepareAvatarJPEGData(from rawData: Data, maxDimension: CGFloat = 512) -> Data? {
        #if os(iOS)
        guard let image = UIImage(data: rawData) else { return nil }
        let size = image.size
        let longest = max(size.width, size.height)
        let targetImage: UIImage
        if longest > maxDimension, longest > 0 {
            let scale = maxDimension / longest
            let newSize = CGSize(width: size.width * scale, height: size.height * scale)
            let renderer = UIGraphicsImageRenderer(size: newSize)
            targetImage = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: newSize))
            }
        } else {
            targetImage = image
        }
        return targetImage.jpegData(compressionQuality: 0.86)
        #elseif os(macOS)
        guard let nsImage = NSImage(data: rawData) else { return nil }
        let size = nsImage.size
        let longest = max(size.width, size.height)
        let targetSize: NSSize
        if longest > maxDimension, longest > 0 {
            let scale = maxDimension / longest
            targetSize = NSSize(width: size.width * scale, height: size.height * scale)
        } else if size.width > 0 && size.height > 0 {
            targetSize = size
        } else {
            targetSize = NSSize(width: maxDimension, height: maxDimension)
        }
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: max(1, Int(targetSize.width)),
            pixelsHigh: max(1, Int(targetSize.height)),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        guard let bitmapRep = rep else { return nil }
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: bitmapRep) {
            NSGraphicsContext.current = ctx
            nsImage.draw(in: NSRect(origin: .zero, size: targetSize), from: .zero, operation: .copy, fraction: 1.0)
        }
        NSGraphicsContext.restoreGraphicsState()
        return bitmapRep.representation(using: .jpeg, properties: [.compressionFactor: 0.86])
        #else
        return rawData
        #endif
    }
}
