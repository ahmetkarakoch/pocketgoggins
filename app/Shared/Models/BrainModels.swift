import Foundation

enum BrainBackendMode: String, Codable, CaseIterable, Identifiable {
    case standalone = "standalone"   // Zero-Server: Local Swift Brain + direct Gemini API (+ optional Mac Hub / Gist multi-device sync)
    case localHub = "local_hub"      // Client connected to another device running Mac Menu Bar Hub (zero Docker)
    case homeServer = "home_server"  // Power User: Python/Docker Brain (M1 Air / VPS / Telegram / Anki / SSH kill)

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .standalone: return "On This Device (Recommended)"
        case .localHub: return "Link to Your Mac (Shared Wi-Fi)"
        case .homeServer: return "Self-Hosted Server (Advanced)"
        }
    }
}

enum ZeroServerSyncMode: String, Codable, CaseIterable, Identifiable {
    case singleDevice = "single"
    case macHubHost = "mac_hub_host"
    case gistCloud = "gist_cloud"

    var id: String { rawValue }
}

struct ConnectedDeviceItem: Codable, Hashable, Identifiable {
    let id: String
    var name: String
    var platform: String
    var lastSeen: String
    var role: String

    enum CodingKeys: String, CodingKey {
        case id, name, platform, role
        case lastSeen = "last_seen"
    }
}

struct MustHabitItem: Codable, Identifiable, Hashable {
    var id: String { key }
    let key: String
    let label: String
    let done: Bool
}

struct DailyTaskItem: Codable, Hashable {
    var text: String
    var done: Bool
}

struct BankHabitState: Codable, Hashable {
    var text: String?
    var assigned: Bool
    var done: Bool
}

struct SwimState: Codable, Hashable {
    var scheduled: Bool
    var asked: Bool
    var status: String?
}

struct RecurringRoutineItem: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var title: String
    /// Calendar weekdays: 1=Sun, 2=Mon, 3=Tue, 4=Wed, 5=Thu, 6=Fri, 7=Sat. Empty = Daily.
    var weekdays: [Int]
    var checkInHour: Int = 10
    var checkInMinute: Int = 0
    var timeNote: String? = nil
    var doneToday: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, title, weekdays
        case checkInHour = "check_in_hour"
        case checkInMinute = "check_in_minute"
        case timeNote = "time_note"
        case doneToday = "done_today"
    }

    var isScheduledToday: Bool {
        weekdays.isEmpty || weekdays.contains(Calendar.current.component(.weekday, from: Date()))
    }

    var scheduleSummary: String {
        let dayPart: String
        if weekdays.isEmpty || weekdays.count == 7 {
            dayPart = "Every day"
        } else {
            let names = [1: "Sun", 2: "Mon", 3: "Tue", 4: "Wed", 5: "Thu", 6: "Fri", 7: "Sat"]
            dayPart = weekdays.sorted().compactMap { names[$0] }.joined(separator: "/")
        }
        if let timeNote, !timeNote.isEmpty {
            return "\(dayPart) · \(timeNote)"
        }
        return dayPart
    }
}

struct WorkoutState: Codable, Hashable {
    var asked: Bool
    var plan: String?
    var done: Bool
}

struct LastWorkout: Codable, Hashable {
    var date: String
    var plan: String
}

struct AnkiSpanishStats: Codable, Hashable {
    let available: Bool
    let deckName: String?
    let learnDue: Int?
    let reviewDue: Int?
    let totalDue: Int?
    let newAvailable: Int?
    let reviewedToday: Int?
    let matureCards: Int?
    let youngCards: Int?
    let totalLearned: Int?
    let uniqueWords: Int?
    let totalReviews: Int?
    let studyHours: Double?
    let lastSync: String?
    let reason: String?

    enum CodingKeys: String, CodingKey {
        case available
        case deckName = "deck_name"
        case learnDue = "learn_due"
        case reviewDue = "review_due"
        case totalDue = "total_due"
        case newAvailable = "new_available"
        case reviewedToday = "reviewed_today"
        case matureCards = "mature_cards"
        case youngCards = "young_cards"
        case totalLearned = "total_learned"
        case uniqueWords = "unique_words"
        case totalReviews = "total_reviews"
        case studyHours = "study_hours"
        case lastSync = "last_sync"
        case reason
    }

    static let unavailable = AnkiSpanishStats(
        available: false, deckName: nil, learnDue: nil, reviewDue: nil, totalDue: nil,
        newAvailable: nil, reviewedToday: nil, matureCards: nil, youngCards: nil,
        totalLearned: nil, uniqueWords: nil, totalReviews: nil, studyHours: nil,
        lastSync: nil, reason: "Zero-Server Mode (manual or connect Docker Anki server)"
    )
}

struct WeightEntry: Codable, Hashable, Identifiable {
    var id: String { "\(date)-\(time)-\(kg)" }
    let date: String
    let time: String
    let kg: Double
    let lbs: Double
    let inputUnit: String

    enum CodingKeys: String, CodingKey {
        case date, time, kg, lbs
        case inputUnit = "input_unit"
    }
}

struct CountriesEntry: Codable, Hashable, Identifiable {
    var id: String { "\(date)-\(time)-\(note)" }
    let date: String
    let time: String
    let note: String
}

struct FuturePlanItem: Codable, Hashable {
    var text: String
    var done: Bool
    var created: String?
}

struct LogEventItem: Codable, Hashable, Identifiable {
    var id: String { "\(time)-\(text)" }
    let time: String
    let text: String
}

struct MacAlertPayload: Codable, Hashable {
    let id: Int
    let title: String
    let body: String
}

struct DashboardResponse: Codable {
    let mood: Int
    let doghouse: Bool
    let doghouseReason: String?
    let killsToday: Int
    let enforcerEnabled: Bool
    let voiceEnabled: Bool
    let mustHabits: [MustHabitItem]
    let dailyTasks: [DailyTaskItem]
    let needsDailySpecificTask: Bool
    let todayBankHabit: BankHabitState
    let habitBank: [String]
    let todaySwim: SwimState
    let todayWorkout: WorkoutState
    let lastWorkout: LastWorkout?
    let ankiSpanish: AnkiSpanishStats
    let weightGoalKg: Double
    let latestWeight: WeightEntry?
    let weightHistory: [WeightEntry]
    let latestCountries: CountriesEntry?
    let countriesHistory: [CountriesEntry]
    let futurePlans: [FuturePlanItem]
    let catastrophes: [LogEventItem]
    let goodnesses: [LogEventItem]
    let activeSessions: [String]
    let latestMacAlert: MacAlertPayload?
    let registeredDevices: [ConnectedDeviceItem]?
    let weightTrackingEnabled: Bool?
    let workoutTrackingEnabled: Bool?
    let workoutSplits: [String]?
    let recurringRoutines: [RecurringRoutineItem]?
    let routineProfileSummary: String?
    let checkinEnabled: Bool?
    let checkinHours: [Int]?
    let quietStartHour: Int?
    let quietEndHour: Int?
    let quietSilencesDistractions: Bool?

    var isWeightTrackingEnabled: Bool { weightTrackingEnabled ?? true }
    var isWorkoutTrackingEnabled: Bool { workoutTrackingEnabled ?? true }
    var effectiveWorkoutSplits: [String] {
        if let workoutSplits, !workoutSplits.isEmpty { return workoutSplits }
        return ["Push", "Pull", "Legs", "Rest"]
    }
    var effectiveRecurringRoutines: [RecurringRoutineItem] { recurringRoutines ?? [] }
    var isCheckinEnabled: Bool { checkinEnabled ?? true }
    var effectiveCheckinHours: [Int] {
        if let checkinHours, !checkinHours.isEmpty { return checkinHours }
        return [10, 14, 18, 21]
    }
    var effectiveQuietStartHour: Int { quietStartHour ?? 22 }
    var effectiveQuietEndHour: Int { quietEndHour ?? 8 }
    var isQuietSilencingDistractions: Bool { quietSilencesDistractions ?? false }

    enum CodingKeys: String, CodingKey {
        case mood, doghouse
        case doghouseReason = "doghouse_reason"
        case killsToday = "kills_today"
        case enforcerEnabled = "enforcer_enabled"
        case voiceEnabled = "voice_enabled"
        case mustHabits = "must_habits"
        case dailyTasks = "daily_tasks"
        case needsDailySpecificTask = "needs_daily_specific_task"
        case todayBankHabit = "today_bank_habit"
        case habitBank = "habit_bank"
        case todaySwim = "today_swim"
        case todayWorkout = "today_workout"
        case lastWorkout = "last_workout"
        case ankiSpanish = "anki_spanish"
        case weightGoalKg = "weight_goal_kg"
        case latestWeight = "latest_weight"
        case weightHistory = "weight_history"
        case latestCountries = "latest_countries"
        case countriesHistory = "countries_history"
        case futurePlans = "future_plans"
        case catastrophes, goodnesses
        case activeSessions = "active_sessions"
        case latestMacAlert = "latest_mac_alert"
        case registeredDevices = "registered_devices"
        case weightTrackingEnabled = "weight_tracking_enabled"
        case workoutTrackingEnabled = "workout_tracking_enabled"
        case workoutSplits = "workout_splits"
        case recurringRoutines = "recurring_routines"
        case routineProfileSummary = "routine_profile_summary"
        case checkinEnabled = "checkin_enabled"
        case checkinHours = "checkin_hours"
        case quietStartHour = "quiet_start_hour"
        case quietEndHour = "quiet_end_hour"
        case quietSilencesDistractions = "quiet_silences_distractions"
    }
}

struct ChatResponse: Codable {
    let reply: String
    let updates: [String]?
    let mood: Int
    let doghouse: Bool
}

struct ProofResponse: Codable {
    let approved: Bool
    let moodDrop: Int
    let mood: Int
    let doghouse: Bool
    let modelUsed: String
    let summary: String
    let reply: String

    enum CodingKeys: String, CodingKey {
        case approved, mood, doghouse, summary, reply
        case moodDrop = "mood_drop"
        case modelUsed = "model_used"
    }
}

struct ActivityResponse: Codable {
    let sent: Bool?
    let mood: Int?
    let doghouse: Bool?
    let openCount: Int?
    let roast: String?
    let status: String?

    enum CodingKeys: String, CodingKey {
        case sent, mood, doghouse, roast, status
        case openCount = "open_count"
    }
}

struct FeedbackNoteItem: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var date: String
    var text: String
}

struct ChatMessageItem: Identifiable, Hashable {
    let id = UUID()
    let isUser: Bool
    let text: String
    let updates: [String]
    let timestamp: Date
}
