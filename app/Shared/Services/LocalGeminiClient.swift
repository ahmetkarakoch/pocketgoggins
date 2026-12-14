import Foundation

struct ChatTurnAction: Codable {
    let reply: String
    let completeMustHabits: [String]?
    let addMustHabits: [String]?
    let removeMustHabits: [String]?
    let addDailyTasks: [String]?
    let completeDailyTasks: [Int]?
    let removeDailyTasks: [Int]?
    let weightInput: String?
    let countriesProgress: String?
    let swimStatus: String?
    let workoutPlan: String?
    let workoutDone: Bool?
    let completeBankHabit: Bool?
    let addBankHabits: [String]?
    let addFuturePlans: [String]?
    let completeFuturePlans: [Int]?

    enum CodingKeys: String, CodingKey {
        case reply
        case completeMustHabits = "complete_must_habits"
        case addMustHabits = "add_must_habits"
        case removeMustHabits = "remove_must_habits"
        case addDailyTasks = "add_daily_tasks"
        case completeDailyTasks = "complete_daily_tasks"
        case removeDailyTasks = "remove_daily_tasks"
        case weightInput = "weight_input"
        case countriesProgress = "countries_progress"
        case swimStatus = "swim_status"
        case workoutPlan = "workout_plan"
        case workoutDone = "workout_done"
        case completeBankHabit = "complete_bank_habit"
        case addBankHabits = "add_bank_habits"
        case addFuturePlans = "add_future_plans"
        case completeFuturePlans = "complete_future_plans"
    }
}

struct AIRoutineScheduledItem: Codable {
    let title: String
    let weekdays: [Int]
    let checkInHour: Int?
    let checkInMinute: Int?
    let timeNote: String?

    enum CodingKeys: String, CodingKey {
        case title, weekdays
        case checkInHour = "check_in_hour"
        case checkInMinute = "check_in_minute"
        case timeNote = "time_note"
    }
}

struct AIRoutinePlanResult: Codable {
    let mustHabits: [String]
    let bankHabits: [String]?
    let workoutTrackingEnabled: Bool
    let workoutSplits: [String]
    let recurringRoutines: [AIRoutineScheduledItem]
    let weightTrackingEnabled: Bool
    let weightGoalKg: Double?
    let routineSummary: String

    enum CodingKeys: String, CodingKey {
        case mustHabits = "must_habits"
        case bankHabits = "bank_habits"
        case workoutTrackingEnabled = "workout_tracking_enabled"
        case workoutSplits = "workout_splits"
        case recurringRoutines = "recurring_routines"
        case weightTrackingEnabled = "weight_tracking_enabled"
        case weightGoalKg = "weight_goal_kg"
        case routineSummary = "routine_summary"
    }
}

struct VisionVerdictResult: Codable {
    let approved: Bool
    let moodDrop: Int
    let activitySummary: String
    let reply: String

    enum CodingKeys: String, CodingKey {
        case approved, reply
        case moodDrop = "mood_drop"
        case activitySummary = "activity_summary"
    }
}

final class LocalGeminiClient {
    private let session: URLSession
    private var modelCooldowns: [String: Date] = [:]
    private var discoveredFastModels: [String] = []
    private var discoveredSmartModels: [String] = []

    private let defaultFastChain = [
        "gemini-3.8-flash",
        "gemini-3.5-flash-lite",
        "gemini-2.5-flash",
        "gemini-2.5-flash-lite",
    ]
    private let defaultSmartChain = [
        "gemini-4-hydrogen",
        "gemini-3.8-flash",
        "gemini-3.5-flash-lite",
        "gemini-2.5-flash",
    ]

    private let fallbackRoasts = [
        "Put that down and finish what's on your list first.",
        "Still stalling? Your habits aren't going to finish themselves.",
        "Close the distraction and get one real task checked off.",
        "Clock's ticking. Stop negotiating with yourself and execute.",
    ]

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 75
        self.session = URLSession(configuration: cfg)
    }

    // MARK: - Key Verification & Dynamic Model Discovery

    func verifyApiKey(_ rawKey: String) async -> (ok: Bool, detail: String, models: [String]) {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return (false, "API key cannot be empty.", [])
        }
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models?key=\(key)") else {
            return (false, "Invalid API key format.", [])
        }
        do {
            let (data, resp) = try await session.data(from: url)
            guard let http = resp as? HTTPURLResponse else {
                return (false, "No HTTP response.", [])
            }
            if http.statusCode != 200 {
                let errText = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
                return (false, "API rejected key (\(http.statusCode)): \(String(errText.prefix(120)))", [])
            }
            struct ModelsResp: Decodable {
                struct Entry: Decodable {
                    let name: String
                    let supportedGenerationMethods: [String]?
                }
                let models: [Entry]?
            }
            let decoded = try JSONDecoder().decode(ModelsResp.self, from: data)
            let genModels = (decoded.models ?? [])
                .filter { $0.supportedGenerationMethods?.contains("generateContent") ?? true }
                .map { $0.name.replacingOccurrences(of: "models/", with: "") }
            cacheDiscoveredModels(genModels)
            let preview = genModels.prefix(4).joined(separator: ", ")
            return (true, "Valid key! Found \(genModels.count) models (\(preview)).", genModels)
        } catch {
            return (false, "Network error: \(error.localizedDescription)", [])
        }
    }

    private func cacheDiscoveredModels(_ models: [String]) {
        guard !models.isEmpty else { return }
        let flash = models.filter { $0.contains("flash") }
        let smart = models.filter { $0.contains("hydrogen") || $0.contains("pro") || $0.contains("flash") }
        if !flash.isEmpty { discoveredFastModels = flash }
        if !smart.isEmpty { discoveredSmartModels = smart }
    }

    private func activeChain(smart: Bool) -> [String] {
        let now = Date()
        let base = smart ? (defaultSmartChain + discoveredSmartModels) : (defaultFastChain + discoveredFastModels)
        var deduped: [String] = []
        for m in base where !deduped.contains(m) {
            deduped.append(m)
        }
        let available = deduped.filter { now >= (modelCooldowns[$0] ?? .distantPast) }
        return available.isEmpty ? deduped : available
    }

    // MARK: - System Prompt

    func buildSystemPrompt(state: LocalBrainState) -> String {
        let defs = state.mustHabitDefs
        let orderedKeys = state.mustHabitOrder.filter { defs[$0] != nil } + defs.keys.filter { !state.mustHabitOrder.contains($0) }.sorted()
        let mustSummary = orderedKeys.map { k in
            "\(k) ('\(defs[k] ?? k)'): \(state.mustHabits[k] == true ? "DONE" : "pending")"
        }.joined(separator: "; ")

        let taskSummary = state.dailyTasks.enumerated().map { idx, t in
            "\(idx + 1). [\(t.done ? "x" : " ")] \(t.text)"
        }.joined(separator: "; ")

        let planSummary = state.futurePlans.enumerated().map { idx, p in
            "\(idx + 1). [\(p.done ? "x" : " ")] \(p.text)"
        }.joined(separator: "; ")

        let wtLine: String
        if state.isWeightTrackingEnabled || !state.weightHistory.isEmpty {
            if let latestWt = state.weightHistory.last {
                wtLine = String(format: "%.1f kg (%.1f lbs) on %@ vs %.1f kg goal", latestWt.kg, latestWt.lbs, latestWt.date, state.weightGoalKg)
            } else {
                wtLine = String(format: "Tracking enabled (goal: %.1f kg)", state.weightGoalKg)
            }
        } else {
            wtLine = "Weight tracking not enabled"
        }

        let scheduledToday = state.effectiveRecurringRoutines.filter(\.isScheduledToday)
        let routinesLine = scheduledToday.isEmpty
            ? (state.swimScheduleEnabled ? (state.todaySwim.scheduled ? "Swim scheduled today: \(state.todaySwim.status ?? "pending")" : "None scheduled today") : "None configured")
            : scheduledToday.map { "\($0.title) (\($0.scheduleSummary)): \($0.doneToday ? "DONE" : "pending")" }.joined(separator: "; ")

        let workoutLine = state.isWorkoutTrackingEnabled
            ? "\(state.todayWorkout.plan ?? "not set") (\(state.todayWorkout.done ? "DONE" : "pending")) · User splits: \(state.effectiveWorkoutSplits.joined(separator: "/"))"
            : "Workout tracking disabled"

        let tone: String
        if state.doghouse || state.mood >= 85 {
            tone = "DOGHOUSE / FULL MENACE MODE: Blunt, ruthless, zero tolerance for excuses until real Proof-of-Work photo."
        } else if state.mood <= 30 {
            tone = "STRICT HOMIE / OLDER BROTHER: Grounded, dry humor, capable of reasoning. Never fake-nice, keep them sharp."
        } else if state.mood <= 65 {
            tone = "SKEPTICAL & PRESSING: Calling out distractions directly and pushing toward unfinished habits."
        } else {
            tone = "BLUNT & IMPATIENT: Sharp-tongued, sarcastic, tired of procrastination."
        }

        let profileCtx = (state.routineProfileSummary?.isEmpty == false) ? "\nUser's Own Routine Profile: \(state.routineProfileSummary!)" : ""

        return """
        You are a sharp, no-BS accountability enforcer—like a strict older brother / tough drill-sergeant coach.
        Keep replies punchy (1-3 sentences), direct like a real text message. Never sound robotic.\(profileCtx)
        Mood Level: \(state.mood)/100. Doghouse Mode: \(state.doghouse ? "ACTIVE" : "OFF").
        Tone: \(tone)
        MUST Habits: \(mustSummary.isEmpty ? "none" : mustSummary).
        Today's Tasks: \(taskSummary.isEmpty ? "MISSING today's unique daily task" : taskSummary).
        Future Plans: \(planSummary.isEmpty ? "none" : planSummary).
        Bank Habit: \(state.todayBankHabit.text ?? "none") [\(state.todayBankHabit.done ? "DONE" : "pending")].
        Scheduled Today: \(routinesLine).
        Workout: \(workoutLine).
        Weight: \(wtLine).
        Today's Catastrophes: \(state.todayCatastrophes.count) | Goodnesses: \(state.todayGoodnesses.count).
        Note: Never tell the user to type slash commands; they can speak in plain English and you update their state automatically.
        """
    }

    // MARK: - Fast Roast

    func generateRoast(prompt: String, state: LocalBrainState, apiKey: String) async -> String {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return fallbackRoasts.randomElement()! }

        let systemPrompt = buildSystemPrompt(state: state)
        var contents: [[String: Any]] = state.history.suffix(8).map {
            ["role": $0.role, "parts": [["text": $0.text]]]
        }
        contents.append(["role": "user", "parts": [["text": prompt]]])

        for model in activeChain(smart: false) {
            if let text = await callGenerateText(model: model, apiKey: key, systemPrompt: systemPrompt, contents: contents, timeoutSecs: 8) {
                return text
            }
        }
        return fallbackRoasts.randomElement()!
    }

    // MARK: - Natural Conversational Chat (Structured JSON State Updates)

    func processNaturalChat(userText: String, state: LocalBrainState, apiKey: String) async -> (reply: String, action: ChatTurnAction?, errorNote: String?) {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return ("Add your Google AI Studio API key in Settings -> Onboarding so I can think and judge your excuses.", nil, "No API key configured")
        }

        let systemPrompt = buildSystemPrompt(state: state) + """

        Update the user's tracker via JSON fields:
        1) Mark MUST habits/tasks done ONLY when the user explicitly states they finished them today (never for future promises).
        2) You can add/remove `daily_tasks` or `must_habits` when requested or when holding them accountable.
        3) Map plain replies for swimming (`attended`, `missed` if sick/overslept/skipped, `rested`) and workouts automatically.
        4) Doghouse Mode CANNOT be cleared by text chat—remind them a Proof-of-Work photo is needed.
        """

        var contents: [[String: Any]] = state.history.suffix(16).map {
            ["role": $0.role, "parts": [["text": $0.text]]]
        }
        contents.append(["role": "user", "parts": [["text": "User texted you: \(userText)"]] ])

        let schema: [String: Any] = [
            "type": "OBJECT",
            "properties": [
                "reply": ["type": "STRING"],
                "complete_must_habits": ["type": "ARRAY", "items": ["type": "STRING"]],
                "add_must_habits": ["type": "ARRAY", "items": ["type": "STRING"]],
                "remove_must_habits": ["type": "ARRAY", "items": ["type": "STRING"]],
                "add_daily_tasks": ["type": "ARRAY", "items": ["type": "STRING"]],
                "complete_daily_tasks": ["type": "ARRAY", "items": ["type": "INTEGER"]],
                "remove_daily_tasks": ["type": "ARRAY", "items": ["type": "INTEGER"]],
                "weight_input": ["type": "STRING", "nullable": true],
                "countries_progress": ["type": "STRING", "nullable": true],
                "swim_status": ["type": "STRING", "nullable": true],
                "workout_plan": ["type": "STRING", "nullable": true],
                "workout_done": ["type": "BOOLEAN"],
                "complete_bank_habit": ["type": "BOOLEAN"],
                "add_bank_habits": ["type": "ARRAY", "items": ["type": "STRING"]],
                "add_future_plans": ["type": "ARRAY", "items": ["type": "STRING"]],
                "complete_future_plans": ["type": "ARRAY", "items": ["type": "INTEGER"]],
            ],
            "required": ["reply"],
        ]

        for model in activeChain(smart: true) {
            if let raw = await callGenerateJSON(model: model, apiKey: key, systemPrompt: systemPrompt, contents: contents, schema: schema, temperature: 0.8, timeoutSecs: 14),
               let data = raw.data(using: .utf8),
               let parsed = try? JSONDecoder().decode(ChatTurnAction.self, from: data) {
                return (parsed.reply.trimmingCharacters(in: .whitespacesAndNewlines), parsed, nil)
            }
        }
        let fallback = await generateRoast(prompt: "Reply briefly in-character to: \(userText)", state: state, apiKey: key)
        return (fallback, nil, nil)
    }

    // MARK: - Vision Proof-of-Work

    func judgeVisionProof(jpegData: Data, caption: String, state: LocalBrainState, apiKey: String) async -> (verdict: VisionVerdictResult, modelUsed: String) {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return (VisionVerdictResult(approved: false, moodDrop: 0, activitySummary: "No API Key", reply: "Add your Gemini API key in Settings first."), "none")
        }

        let nowTs = Date().timeIntervalSince1970
        let recentProofs = state.todayProofs.suffix(8).map { p -> String in
            let mins = max(0, Int((nowTs - p.ts) / 60.0))
            return "[\(p.time), \(mins)m ago] \(p.summary) (-\(p.moodDrop) mood)"
        }
        let proofsCtx = recentProofs.isEmpty ? "None yet today" : recentProofs.joined(separator: "; ")

        let antiRepeat = state.doghouse
            ? "User is in DOGHOUSE MODE: approve genuine focused work so they can unlock it."
            : "STRICT ANTI-REPETITION RULE: Already approved proofs today: \(proofsCtx). Reject (approved=false, mood_drop=0) if this photo shows the SAME ongoing activity/desk/screen already credited today without >=2h gap and clear new completion. Allow different tasks anytime."

        let systemPrompt = buildSystemPrompt(state: state) + """

        Inspect this Proof-of-Work photo fairly.
        \(antiRepeat)
        Approve genuine study, books, notes, coding/work, gym, pool, or weigh-in scale. Reject memes, feeds, games, or stalling.
        Set mood_drop conservatively between 8 and 35 based on effort (8-15 small check, 15-25 solid study/coding, 25-35 heavy workout/milestone).
        """

        let contents: [[String: Any]] = [[
            "role": "user",
            "parts": [
                ["inline_data": ["mime_type": "image/jpeg", "data": jpegData.base64EncodedString()]],
                ["text": "User caption: '\(caption.isEmpty ? "No caption provided" : caption)'. Evaluate this proof photo."],
            ],
        ]]

        let schema: [String: Any] = [
            "type": "OBJECT",
            "properties": [
                "approved": ["type": "BOOLEAN"],
                "mood_drop": ["type": "INTEGER"],
                "activity_summary": ["type": "STRING"],
                "reply": ["type": "STRING"],
            ],
            "required": ["approved", "mood_drop", "activity_summary", "reply"],
        ]

        for model in activeChain(smart: true) {
            if let raw = await callGenerateJSON(model: model, apiKey: key, systemPrompt: systemPrompt, contents: contents, schema: schema, temperature: 0.4, timeoutSecs: 14),
               let data = raw.data(using: .utf8),
               let parsed = try? JSONDecoder().decode(VisionVerdictResult.self, from: data) {
                return (parsed, model)
            }
        }
        return (VisionVerdictResult(approved: false, moodDrop: 0, activitySummary: "Vision API busy", reply: "Vision models are temporarily busy—try sending again in a moment."), "unavailable")
    }

    // MARK: - AI Routine Builder (Onboarding)

    func generateOnboardingPlan(description: String, apiKey: String) async -> (plan: AIRoutinePlanResult?, errorNote: String?) {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (nil, "Write a sentence or two about your routine first.")
        }
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return (nil, "Add your Gemini API key in the previous step first, or customize the sections below manually.")
        }

        let sys = """
        You convert a user's plain-English description of their weekly routine and accountability goals into structured app settings.
        Weekday numbering uses Apple Calendar convention: 1=Sunday, 2=Monday, 3=Tuesday, 4=Wednesday, 5=Thursday, 6=Friday, 7=Saturday. Empty array [] means EVERY day.
        Rules:
        - Put non-negotiable daily habits into `must_habits` (concise titles, 2-6 items).
        - Put flexible bonus habits into `bank_habits` (0-5 items).
        - If the user mentions scheduled classes, swims, walks, runs, or weekday commitments, put them in `recurring_routines` with accurate `weekdays`, optional `time_note` (like "5:30 AM"), and a reasonable `check_in_hour` (0-23, default 10 for morning activities so it checks in later if not logged, or afternoon/evening hour matching their activity).
        - If they mention gym/lifting/workout splits (e.g. Chest/Back/Arms/Legs or Push/Pull/Legs or Upper/Lower), set `workout_tracking_enabled = true` and list their exact split names in `workout_splits` (include "Rest" at the end if appropriate). If they don't mention lifting/workouts at all, set `workout_tracking_enabled = false` and `workout_splits = ["Push", "Pull", "Legs", "Rest"]`.
        - If they mention weight loss/gain or weighing themselves, set `weight_tracking_enabled = true` and convert goal weight to kg in `weight_goal_kg` (1 lb = 0.453592 kg). Otherwise `weight_tracking_enabled = false`.
        - Summarize their lifestyle cleanly in `routine_summary` (1-2 sentences) so the accountability coach remembers it.
        """

        let schema: [String: Any] = [
            "type": "OBJECT",
            "properties": [
                "must_habits": ["type": "ARRAY", "items": ["type": "STRING"]],
                "bank_habits": ["type": "ARRAY", "items": ["type": "STRING"]],
                "workout_tracking_enabled": ["type": "BOOLEAN"],
                "workout_splits": ["type": "ARRAY", "items": ["type": "STRING"]],
                "recurring_routines": [
                    "type": "ARRAY",
                    "items": [
                        "type": "OBJECT",
                        "properties": [
                            "title": ["type": "STRING"],
                            "weekdays": ["type": "ARRAY", "items": ["type": "INTEGER"]],
                            "check_in_hour": ["type": "INTEGER"],
                            "check_in_minute": ["type": "INTEGER"],
                            "time_note": ["type": "STRING", "nullable": true],
                        ],
                        "required": ["title", "weekdays"],
                    ],
                ],
                "weight_tracking_enabled": ["type": "BOOLEAN"],
                "weight_goal_kg": ["type": "NUMBER", "nullable": true],
                "routine_summary": ["type": "STRING"],
            ],
            "required": ["must_habits", "workout_tracking_enabled", "workout_splits", "recurring_routines", "weight_tracking_enabled", "routine_summary"],
        ]

        let contents: [[String: Any]] = [[
            "role": "user",
            "parts": [["text": "Build my routine settings from this description:\n\(trimmed)"]]
        ]]

        for model in activeChain(smart: true) {
            if let raw = await callGenerateJSON(model: model, apiKey: key, systemPrompt: sys, contents: contents, schema: schema, temperature: 0.3, timeoutSecs: 16),
               let data = raw.data(using: .utf8),
               let parsed = try? JSONDecoder().decode(AIRoutinePlanResult.self, from: data) {
                return (parsed, nil)
            }
        }
        return (nil, "Could not reach Gemini right now — you can still customize every field manually below.")
    }

    // MARK: - Low-Level REST Helpers

    private func callGenerateText(model: String, apiKey: String, systemPrompt: String, contents: [[String: Any]], timeoutSecs: Double) async -> String? {
        guard let raw = await performGenerateCall(model: model, apiKey: apiKey, systemPrompt: systemPrompt, contents: contents, schema: nil, temperature: 0.95, timeoutSecs: timeoutSecs) else {
            return nil
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func callGenerateJSON(model: String, apiKey: String, systemPrompt: String, contents: [[String: Any]], schema: [String: Any], temperature: Double, timeoutSecs: Double) async -> String? {
        await performGenerateCall(model: model, apiKey: apiKey, systemPrompt: systemPrompt, contents: contents, schema: schema, temperature: temperature, timeoutSecs: timeoutSecs)
    }

    private func performGenerateCall(model: String, apiKey: String, systemPrompt: String, contents: [[String: Any]], schema: [String: Any]?, temperature: Double, timeoutSecs: Double) async -> String? {
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent?key=\(apiKey)") else {
            return nil
        }
        var genConfig: [String: Any] = ["temperature": temperature]
        if let schema {
            genConfig["response_mime_type"] = "application/json"
            genConfig["response_schema"] = schema
        }
        let body: [String: Any] = [
            "system_instruction": ["parts": [["text": systemPrompt]]],
            "contents": contents,
            "generationConfig": genConfig,
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = timeoutSecs
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 429 || code == 404 {
                modelCooldowns[model] = Date().addingTimeInterval(3600)
                return nil
            }
            guard (200...299).contains(code) else { return nil }

            struct GeminiResp: Decodable {
                struct Candidate: Decodable {
                    struct Content: Decodable {
                        struct Part: Decodable { let text: String? }
                        let parts: [Part]?
                    }
                    let content: Content?
                }
                let candidates: [Candidate]?
            }
            let decoded = try JSONDecoder().decode(GeminiResp.self, from: data)
            return decoded.candidates?.first?.content?.parts?.first?.text
        } catch {
            return nil
        }
    }
}
