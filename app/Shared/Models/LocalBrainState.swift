import Foundation

struct ChatTurnRecord: Codable, Hashable {
    var role: String // "user" | "model"
    var text: String
}

struct SwimRecord: Codable, Hashable {
    var date: String
    var status: String
}

struct VisionProofRecord: Codable, Hashable {
    var ts: Double
    var time: String
    var hash: String
    var summary: String
    var moodDrop: Int
}

struct LocalBrainState: Codable {
    static let baselineMood = 15
    static let doghouseMoodThreshold = 85
    static let doghouseKillsThreshold = 3
    static let moodDecayIntervalSecs: Double = 1500
    static let moodDecayAmount = 5
    static let maxHistoryTurns = 20
    static let kgPerLb = 0.45359237

    static let defaultMustOrder: [(key: String, label: String)] = [
        ("read_daily", "Read 20+ minutes"),
        ("move_daily", "Walk / Exercise 30 min"),
        ("clean_eating", "Stick to clean eating"),
    ]

    static let defaultMustHabits: [String: String] = Dictionary(
        uniqueKeysWithValues: defaultMustOrder.map { ($0.key, $0.label) }
    )

    static let mustHabitSuggestions: [String] = [
        "Read 20+ minutes",
        "Walk 30 min outside",
        "Study flashcards / language",
        "Deep work / coding (1 hr)",
        "Weight check",
        "Learn World's Countries",
        "Clean eating / No junk food",
        "Journal / plan tomorrow",
    ]

    static let defaultWorkoutSplits: [String] = ["Push", "Pull", "Legs", "Rest"]

    static let defaultHabitBank: [String] = [
        "Clean desk & reset workspace (10 min)",
        "15-minute stretch / mobility",
        "Drink 2.5L+ water today",
        "Plan tomorrow's top 3 priorities",
        "20-minute walk outside without phone",
    ]

    var updatedAt: Double = Date().timeIntervalSince1970
    var mood: Int = baselineMood
    var doghouse: Bool = false
    var doghouseReason: String? = nil
    var killsToday: Int = 0
    var enforcerEnabled: Bool = true
    var voiceEnabled: Bool = true
    var swimScheduleEnabled: Bool = false
    var weightTrackingEnabled: Bool? = false
    var workoutTrackingEnabled: Bool? = true
    var workoutSplits: [String]? = defaultWorkoutSplits
    var recurringRoutines: [RecurringRoutineItem]? = []
    var routineProfileSummary: String? = nil
    var checkinEnabled: Bool? = true
    var checkinHours: [Int]? = [10, 14, 18, 21]
    var quietStartHour: Int? = 22
    var quietEndHour: Int? = 8
    var quietSilencesDistractions: Bool? = false
    var weightGoalKg: Double = 80.0
    var lastResetDate: String = DateFormatters.todayString()
    var lastDecayTs: Double = Date().timeIntervalSince1970

    var mustHabitOrder: [String] = ["read_daily", "move_daily", "clean_eating"]
    var mustHabitDefs: [String: String] = defaultMustHabits
    var mustHabits: [String: Bool] = ["read_daily": false, "move_daily": false, "clean_eating": false]
    var dailyTasks: [DailyTaskItem] = []

    var isWeightTrackingEnabled: Bool { weightTrackingEnabled ?? false }
    var isWorkoutTrackingEnabled: Bool { workoutTrackingEnabled ?? true }
    var effectiveWorkoutSplits: [String] {
        if let workoutSplits, !workoutSplits.isEmpty { return workoutSplits }
        return Self.defaultWorkoutSplits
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

    static func isHour(_ hour: Int, inQuietFrom start: Int, to end: Int) -> Bool {
        if start == end { return false }
        if start > end { return hour >= start || hour < end }
        return hour >= start && hour < end
    }

    var habitBank: [String] = defaultHabitBank
    var todayBankHabit: BankHabitState = BankHabitState(text: defaultHabitBank.first, assigned: false, done: false)

    var todaySwim: SwimState = SwimState(scheduled: DateFormatters.isMonWedFri(), asked: false, status: nil)
    var swimHistory: [SwimRecord] = []
    var todayWorkout: WorkoutState = WorkoutState(asked: false, plan: nil, done: false)
    var lastWorkout: LastWorkout? = nil

    var weightHistory: [WeightEntry] = []
    var countriesHistory: [CountriesEntry] = []
    var futurePlans: [FuturePlanItem] = []

    var todayCatastrophes: [LogEventItem] = []
    var todayGoodnesses: [LogEventItem] = []
    var todayProofs: [VisionProofRecord] = []
    var moodCredits: [String: Int] = [:]
    var recentOpens: [String: [Double]] = [:]
    var history: [ChatTurnRecord] = []
    var registeredDevices: [ConnectedDeviceItem] = []
    var requestsAndNotes: [FeedbackNoteItem]? = []
}

enum DateFormatters {
    private static let dayFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let isoFmt: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        return f
    }()

    static func todayString(date: Date = Date()) -> String {
        dayFmt.string(from: date)
    }

    static func nowHHMM(date: Date = Date()) -> String {
        timeFmt.string(from: date)
    }

    static func nowISO(date: Date = Date()) -> String {
        isoFmt.string(from: date)
    }

    static func isMonWedFri(date: Date = Date()) -> Bool {
        // Calendar weekday: 1=Sun, 2=Mon, 4=Wed, 6=Fri
        let wd = Calendar.current.component(.weekday, from: date)
        return wd == 2 || wd == 4 || wd == 6
    }
}
