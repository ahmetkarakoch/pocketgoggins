import CryptoKit
import Foundation

@MainActor
final class LocalBrainEngine {
    private let stateURL: URL
    private(set) var state: LocalBrainState

    init() {
        let docs = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent(AppBrand.storageFolderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.stateURL = dir.appendingPathComponent("local_brain_state.json")

        if let data = try? Data(contentsOf: stateURL),
           let decoded = try? JSONDecoder().decode(LocalBrainState.self, from: data) {
            self.state = decoded
        } else {
            self.state = LocalBrainState()
        }
        ensureDailyFreshnessAndDecay()
    }

    func save() {
        state.updatedAt = Date().timeIntervalSince1970
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }

    func exportRawJSON() -> Data? {
        try? JSONEncoder().encode(state)
    }

    func replaceState(_ newState: LocalBrainState) {
        self.state = newState
        ensureDailyFreshnessAndDecay()
        save()
    }

    func mergeRemoteState(_ remote: LocalBrainState) {
        // Union append-only logs & device registry, pick freshest daily operational state by updatedAt
        let keepRemoteDaily = remote.updatedAt > state.updatedAt
        let weights = Dictionary(grouping: state.weightHistory + remote.weightHistory, by: \.id)
            .compactMapValues(\.first).values.sorted { ($0.date, $0.time) < ($1.date, $1.time) }
        let countries = Dictionary(grouping: state.countriesHistory + remote.countriesHistory, by: \.id)
            .compactMapValues(\.first).values.sorted { ($0.date, $0.time) < ($1.date, $1.time) }
        let devices = Dictionary(grouping: state.registeredDevices + remote.registeredDevices, by: \.id)
            .compactMapValues { group in group.max(by: { $0.lastSeen < $1.lastSeen }) }
            .values.sorted { $0.name < $1.name }

        var plans = state.futurePlans
        for rp in remote.futurePlans {
            if let idx = plans.firstIndex(where: { $0.text.caseInsensitiveCompare(rp.text) == .orderedSame }) {
                plans[idx].done = plans[idx].done || rp.done
            } else {
                plans.append(rp)
            }
        }

        if keepRemoteDaily {
            state = remote
        }
        state.weightHistory = weights
        state.countriesHistory = countries
        state.registeredDevices = devices
        state.futurePlans = plans
        let mergedNotes = Dictionary(grouping: (state.requestsAndNotes ?? []) + (remote.requestsAndNotes ?? []), by: \.id)
            .compactMapValues(\.first).values.sorted { $0.date > $1.date }
        state.requestsAndNotes = mergedNotes
        ensureDailyFreshnessAndDecay()
        save()
    }

    func ensureDailyFreshnessAndDecay() {
        let today = DateFormatters.todayString()
        if state.lastResetDate != today {
            state.mood = LocalBrainState.baselineMood
            state.doghouse = false
            state.doghouseReason = nil
            state.killsToday = 0
            state.recentOpens = [:]
            state.mustHabits = Dictionary(uniqueKeysWithValues: state.mustHabitDefs.keys.map { ($0, false) })
            state.dailyTasks = []
            state.todaySwim = SwimState(scheduled: DateFormatters.isMonWedFri(), asked: false, status: nil)
            state.todayWorkout = WorkoutState(asked: false, plan: nil, done: false)
            if var routines = state.recurringRoutines {
                for i in routines.indices { routines[i].doneToday = false }
                state.recurringRoutines = routines
            }
            let prevBank = state.todayBankHabit.text
            let pool = state.habitBank.filter { $0 != prevBank }
            let picked = (pool.isEmpty ? state.habitBank : pool).randomElement()
            state.todayBankHabit = BankHabitState(text: picked, assigned: false, done: false)
            state.todayCatastrophes = []
            state.todayGoodnesses = []
            state.todayProofs = []
            state.moodCredits = [:]
            state.lastResetDate = today
            state.lastDecayTs = Date().timeIntervalSince1970
            save()
            return
        }

        let now = Date().timeIntervalSince1970
        if now - state.lastDecayTs >= LocalBrainState.moodDecayIntervalSecs {
            let steps = Int((now - state.lastDecayTs) / LocalBrainState.moodDecayIntervalSecs)
            state.lastDecayTs += Double(steps) * LocalBrainState.moodDecayIntervalSecs
            if !state.doghouse && state.mood > LocalBrainState.baselineMood {
                state.mood = max(LocalBrainState.baselineMood, state.mood - steps * LocalBrainState.moodDecayAmount)
                save()
            }
        }
    }

    // MARK: - Mood & Audit Helpers

    private func logGoodness(_ text: String) {
        state.todayGoodnesses.append(LogEventItem(time: DateFormatters.nowHHMM(), text: text))
        if state.todayGoodnesses.count > 50 {
            state.todayGoodnesses = Array(state.todayGoodnesses.suffix(50))
        }
    }

    private func removeMatchingGoodness(_ text: String) {
        if let idx = state.todayGoodnesses.lastIndex(where: { $0.text == text }) {
            state.todayGoodnesses.remove(at: idx)
        }
    }

    private func logCatastrophe(_ text: String) {
        state.todayCatastrophes.append(LogEventItem(time: DateFormatters.nowHHMM(), text: text))
        if state.todayCatastrophes.count > 50 {
            state.todayCatastrophes = Array(state.todayCatastrophes.suffix(50))
        }
    }

    private func applyMoodCredit(key: String, amount: Int = 10) {
        guard state.moodCredits[key] == nil else { return }
        if state.doghouse {
            state.moodCredits[key] = 0
            return
        }
        let floor = LocalBrainState.baselineMood - 5
        let oldMood = state.mood
        let newMood = max(floor, oldMood - amount)
        state.mood = newMood
        state.moodCredits[key] = max(0, oldMood - newMood)
    }

    private func revertMoodCredit(key: String) {
        guard let delta = state.moodCredits.removeValue(forKey: key), delta > 0 else { return }
        if !state.doghouse {
            state.mood = min(100, state.mood + delta)
        }
    }

    private func checkDoghouseTrigger() {
        guard !state.doghouse else { return }
        if state.mood >= LocalBrainState.doghouseMoodThreshold {
            state.doghouse = true
            state.doghouseReason = "Mood reached \(state.mood)/100"
            logCatastrophe("Entered Doghouse Mode (\(state.doghouseReason ?? ""))")
        } else if state.killsToday >= LocalBrainState.doghouseKillsThreshold {
            state.doghouse = true
            state.doghouseReason = "\(state.killsToday) distraction blocks today"
            logCatastrophe("Entered Doghouse Mode (\(state.doghouseReason ?? ""))")
        }
    }

    // MARK: - Device Registry

    func registerDevice(id: String, name: String, platform: String, role: String) {
        let entry = ConnectedDeviceItem(
            id: id,
            name: name.isEmpty ? platform : name,
            platform: platform,
            lastSeen: DateFormatters.nowISO(),
            role: role
        )
        if let idx = state.registeredDevices.firstIndex(where: { $0.id == id }) {
            state.registeredDevices[idx] = entry
        } else {
            state.registeredDevices.append(entry)
        }
        save()
    }

    // MARK: - Mutations Matching Server API

    func toggleMustHabit(_ key: String) {
        ensureDailyFreshnessAndDecay()
        guard let label = state.mustHabitDefs[key] else { return }
        let cur = state.mustHabits[key] ?? false
        state.mustHabits[key] = !cur
        if cur {
            revertMoodCredit(key: "habit:\(key)")
            removeMatchingGoodness("MUST habit: \(label)")
        } else {
            applyMoodCredit(key: "habit:\(key)", amount: 10)
            logGoodness("MUST habit: \(label)")
        }
        save()
    }

    func addMustHabit(_ label: String) {
        ensureDailyFreshnessAndDecay()
        let cleaned = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              !state.mustHabitDefs.values.contains(where: { $0.caseInsensitiveCompare(cleaned) == .orderedSame })
        else { return }
        let slugBase = cleaned.lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: "_", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        var key = String((slugBase.isEmpty ? "habit" : slugBase).prefix(28))
        var n = 2
        while state.mustHabitDefs[key] != nil {
            key = "\(slugBase)_\(n)"
            n += 1
        }
        state.mustHabitDefs[key] = cleaned
        state.mustHabitOrder.append(key)
        state.mustHabits[key] = false
        save()
    }

    func renameMustHabit(_ key: String, newLabel: String) {
        ensureDailyFreshnessAndDecay()
        let cleaned = newLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, state.mustHabitDefs[key] != nil else { return }
        state.mustHabitDefs[key] = cleaned
        save()
    }

    func replaceAllMustHabits(_ labels: [String]) {
        ensureDailyFreshnessAndDecay()
        let prevDefs = state.mustHabitDefs
        let prevDone = state.mustHabits
        state.mustHabitDefs = [:]
        state.mustHabitOrder = []
        state.mustHabits = [:]
        for raw in labels {
            let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            if let existing = prevDefs.first(where: { $0.value.caseInsensitiveCompare(cleaned) == .orderedSame }) {
                state.mustHabitDefs[existing.key] = cleaned
                state.mustHabitOrder.append(existing.key)
                state.mustHabits[existing.key] = prevDone[existing.key] ?? false
            } else {
                addMustHabit(cleaned)
            }
        }
        save()
    }

    func deleteMustHabit(_ key: String) {
        ensureDailyFreshnessAndDecay()
        state.mustHabitDefs.removeValue(forKey: key)
        state.mustHabits.removeValue(forKey: key)
        state.mustHabitOrder.removeAll { $0 == key }
        save()
    }

    func renameDailyTask(index: Int, newText: String) {
        ensureDailyFreshnessAndDecay()
        let cleaned = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, state.dailyTasks.indices.contains(index) else { return }
        state.dailyTasks[index].text = cleaned
        save()
    }

    func addDailyTask(_ text: String) {
        ensureDailyFreshnessAndDecay()
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              !state.dailyTasks.contains(where: { $0.text.caseInsensitiveCompare(cleaned) == .orderedSame })
        else { return }
        state.dailyTasks.append(DailyTaskItem(text: cleaned, done: false))
        save()
    }

    func toggleDailyTask(index: Int) {
        ensureDailyFreshnessAndDecay()
        guard state.dailyTasks.indices.contains(index) else { return }
        let wasDone = state.dailyTasks[index].done
        state.dailyTasks[index].done = !wasDone
        let txt = state.dailyTasks[index].text
        if wasDone {
            revertMoodCredit(key: "task:\(txt)")
            removeMatchingGoodness("Task done: \(txt)")
        } else {
            applyMoodCredit(key: "task:\(txt)", amount: 10)
            logGoodness("Task done: \(txt)")
        }
        save()
    }

    func deleteDailyTask(index: Int) {
        ensureDailyFreshnessAndDecay()
        guard state.dailyTasks.indices.contains(index) else { return }
        state.dailyTasks.remove(at: index)
        save()
    }

    func logWeight(_ raw: String) {
        ensureDailyFreshnessAndDecay()
        guard let (kg, lbs, unit) = Self.parseWeight(raw) else { return }
        state.weightHistory.append(WeightEntry(
            date: DateFormatters.todayString(),
            time: DateFormatters.nowHHMM(),
            kg: kg,
            lbs: lbs,
            inputUnit: unit
        ))
        if let wtKey = state.mustHabitDefs.first(where: { $0.key == "weight" || $0.value.lowercased().contains("weight") })?.key {
            let wasDone = state.mustHabits[wtKey] ?? false
            state.mustHabits[wtKey] = true
            if !wasDone {
                logGoodness(String(format: "Logged weight: %.1f kg (%.1f lbs)", kg, lbs))
            }
            applyMoodCredit(key: "habit:\(wtKey)", amount: 5)
        } else {
            logGoodness(String(format: "Logged weight: %.1f kg (%.1f lbs)", kg, lbs))
        }
        save()
    }

    static func parseWeight(_ raw: String) -> (kg: Double, lbs: Double, unit: String)? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let regex = try? NSRegularExpression(pattern: "(\\d+(?:\\.\\d+)?)\\s*(kg|kilo|kilos|lb|lbs|pound|pounds)?"),
              let m = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let valRange = Range(m.range(at: 1), in: s),
              let val = Double(s[valRange])
        else { return nil }
        var unitRaw = "kg"
        if m.range(at: 2).location != NSNotFound, let uRange = Range(m.range(at: 2), in: s) {
            unitRaw = String(s[uRange])
        }
        let kg: Double
        let lbs: Double
        let unit: String
        if unitRaw.hasPrefix("lb") || unitRaw.hasPrefix("pound") {
            lbs = (val * 100).rounded() / 100
            kg = ((val * LocalBrainState.kgPerLb) * 100).rounded() / 100
            unit = "lbs"
        } else {
            kg = (val * 100).rounded() / 100
            lbs = ((val / LocalBrainState.kgPerLb) * 100).rounded() / 100
            unit = "kg"
        }
        guard (30...300).contains(kg) else { return nil }
        return (kg, lbs, unit)
    }

    func logCountries(_ note: String) {
        ensureDailyFreshnessAndDecay()
        let cleaned = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        state.countriesHistory.append(CountriesEntry(
            date: DateFormatters.todayString(),
            time: DateFormatters.nowHHMM(),
            note: cleaned
        ))
        if let cnKey = state.mustHabitDefs.first(where: { $0.key == "countries" || $0.value.lowercased().contains("countr") })?.key {
            let wasDone = state.mustHabits[cnKey] ?? false
            state.mustHabits[cnKey] = true
            logGoodness("Countries: \(cleaned)")
            if !wasDone {
                applyMoodCredit(key: "habit:\(cnKey)", amount: 10)
            }
        } else {
            logGoodness("Countries: \(cleaned)")
        }
        save()
    }

    func logSwim(_ status: String) {
        ensureDailyFreshnessAndDecay()
        guard ["attended", "missed", "rested"].contains(status),
              state.todaySwim.status != status
        else { return }
        state.todaySwim.status = status
        state.todaySwim.asked = true
        state.swimHistory.append(SwimRecord(date: DateFormatters.todayString(), status: status))
        if status == "attended" {
            logGoodness("Attended morning swimming")
            applyMoodCredit(key: "swim", amount: 10)
        }
        save()
    }

    func updateWorkout(plan: String, done: Bool) {
        ensureDailyFreshnessAndDecay()
        let trimmed = plan.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            state.todayWorkout.plan = trimmed
        }
        if done && !state.todayWorkout.done {
            state.todayWorkout.done = true
            let finalPlan = state.todayWorkout.plan ?? "Workout"
            state.todayWorkout.plan = finalPlan
            state.lastWorkout = LastWorkout(date: DateFormatters.todayString(), plan: finalPlan)
            if finalPlan.lowercased() != "rest" {
                applyMoodCredit(key: "workout", amount: 12)
                logGoodness("Workout finished (\(finalPlan))")
            }
        }
        save()
    }

    func addBankHabit(_ text: String) {
        ensureDailyFreshnessAndDecay()
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !state.habitBank.contains(cleaned) else { return }
        state.habitBank.append(cleaned)
        save()
    }

    func renameBankHabit(index: Int, newText: String) {
        ensureDailyFreshnessAndDecay()
        let cleaned = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, state.habitBank.indices.contains(index) else { return }
        let old = state.habitBank[index]
        state.habitBank[index] = cleaned
        if state.todayBankHabit.text == old {
            state.todayBankHabit.text = cleaned
        }
        save()
    }

    func deleteBankHabit(index: Int) {
        ensureDailyFreshnessAndDecay()
        guard state.habitBank.indices.contains(index) else { return }
        let removed = state.habitBank.remove(at: index)
        if state.todayBankHabit.text == removed {
            state.todayBankHabit.text = state.habitBank.first
            state.todayBankHabit.done = false
        }
        save()
    }

    func setWorkoutConfig(enabled: Bool, splits: [String]) {
        ensureDailyFreshnessAndDecay()
        state.workoutTrackingEnabled = enabled
        let cleaned = splits.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        state.workoutSplits = cleaned.isEmpty ? LocalBrainState.defaultWorkoutSplits : cleaned
        save()
    }

    func setWeightConfig(enabled: Bool, goalKg: Double?) {
        ensureDailyFreshnessAndDecay()
        state.weightTrackingEnabled = enabled
        if let goalKg {
            state.weightGoalKg = max(35, min(250, goalKg))
        }
        save()
    }

    func toggleRecurringRoutine(id: String) {
        ensureDailyFreshnessAndDecay()
        var routines = state.effectiveRecurringRoutines
        guard let idx = routines.firstIndex(where: { $0.id == id }) else { return }
        let wasDone = routines[idx].doneToday
        routines[idx].doneToday = !wasDone
        state.recurringRoutines = routines
        let title = routines[idx].title
        if wasDone {
            revertMoodCredit(key: "routine:\(id)")
            removeMatchingGoodness("Routine: \(title)")
        } else {
            applyMoodCredit(key: "routine:\(id)", amount: 8)
            logGoodness("Routine: \(title)")
        }
        save()
    }

    func addRecurringRoutine(_ item: RecurringRoutineItem) {
        ensureDailyFreshnessAndDecay()
        let cleaned = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        var copy = item
        copy.title = cleaned
        var routines = state.effectiveRecurringRoutines
        routines.append(copy)
        state.recurringRoutines = routines
        save()
    }

    func deleteRecurringRoutine(id: String) {
        ensureDailyFreshnessAndDecay()
        var routines = state.effectiveRecurringRoutines
        routines.removeAll { $0.id == id }
        state.recurringRoutines = routines
        save()
    }

    func addFeedbackNote(_ text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        var notes = state.requestsAndNotes ?? []
        let stamp = "\(DateFormatters.todayString()) \(DateFormatters.nowHHMM())"
        notes.insert(FeedbackNoteItem(date: stamp, text: cleaned), at: 0)
        state.requestsAndNotes = notes
        save()
    }

    func deleteFeedbackNote(id: String) {
        var notes = state.requestsAndNotes ?? []
        notes.removeAll { $0.id == id }
        state.requestsAndNotes = notes
        save()
    }

    func setCheckinConfig(enabled: Bool, hours: [Int], quietStart: Int, quietEnd: Int, quietSilencesDistractions: Bool) {
        let cleaned = Array(Set(hours.map { max(0, min(23, $0)) })).sorted()
        state.checkinEnabled = enabled
        state.checkinHours = cleaned.isEmpty ? [10, 14, 18, 21] : cleaned
        state.quietStartHour = max(0, min(23, quietStart))
        state.quietEndHour = max(0, min(23, quietEnd))
        state.quietSilencesDistractions = quietSilencesDistractions
        save()
    }

    func toggleBankHabit() {
        ensureDailyFreshnessAndDecay()
        guard let txt = state.todayBankHabit.text else { return }
        let wasDone = state.todayBankHabit.done
        state.todayBankHabit.done = !wasDone
        state.todayBankHabit.assigned = true
        if wasDone {
            revertMoodCredit(key: "bank")
            removeMatchingGoodness("Bank habit: \(txt)")
        } else {
            applyMoodCredit(key: "bank", amount: 10)
            logGoodness("Bank habit: \(txt)")
        }
        save()
    }

    func pickNewBankHabit() {
        ensureDailyFreshnessAndDecay()
        guard !state.habitBank.isEmpty else { return }
        let cur = state.todayBankHabit.text
        let choices = state.habitBank.filter { $0 != cur }
        let next = (choices.isEmpty ? state.habitBank : choices).randomElement()
        state.todayBankHabit = BankHabitState(text: next, assigned: true, done: false)
        save()
    }

    func addFuturePlan(_ text: String) {
        ensureDailyFreshnessAndDecay()
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        state.futurePlans.append(FuturePlanItem(text: cleaned, done: false, created: DateFormatters.todayString()))
        save()
    }

    func toggleFuturePlan(index: Int) {
        ensureDailyFreshnessAndDecay()
        guard state.futurePlans.indices.contains(index) else { return }
        let wasDone = state.futurePlans[index].done
        state.futurePlans[index].done = !wasDone
        let txt = state.futurePlans[index].text
        if wasDone {
            removeMatchingGoodness("Future plan completed: \(txt)")
        } else {
            logGoodness("Future plan completed: \(txt)")
        }
        save()
    }

    func deleteFuturePlan(index: Int) {
        ensureDailyFreshnessAndDecay()
        guard state.futurePlans.indices.contains(index) else { return }
        state.futurePlans.remove(at: index)
        save()
    }

    func toggleEnforcer() {
        ensureDailyFreshnessAndDecay()
        state.enforcerEnabled.toggle()
        save()
    }

    func configureOnboardingGoals(
        weightTrackingEnabled: Bool,
        weightGoalKg: Double,
        workoutTrackingEnabled: Bool,
        workoutSplits: [String],
        mustHabits: [String],
        recurringRoutines: [RecurringRoutineItem],
        bankHabits: [String]? = nil,
        routineProfileSummary: String? = nil
    ) {
        ensureDailyFreshnessAndDecay()
        state.weightTrackingEnabled = weightTrackingEnabled
        state.weightGoalKg = max(35, min(250, weightGoalKg))
        state.workoutTrackingEnabled = workoutTrackingEnabled
        let cleanedSplits = workoutSplits.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        state.workoutSplits = cleanedSplits.isEmpty ? LocalBrainState.defaultWorkoutSplits : cleanedSplits
        replaceAllMustHabits(mustHabits)
        state.recurringRoutines = recurringRoutines
        state.swimScheduleEnabled = false
        state.todaySwim.scheduled = false
        if let bankHabits {
            let cleanedBank = bankHabits.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if !cleanedBank.isEmpty {
                state.habitBank = cleanedBank
                if let first = cleanedBank.first, !cleanedBank.contains(state.todayBankHabit.text ?? "") {
                    state.todayBankHabit = BankHabitState(text: first, assigned: false, done: false)
                }
            }
        }
        if let routineProfileSummary {
            let trimmed = routineProfileSummary.trimmingCharacters(in: .whitespacesAndNewlines)
            state.routineProfileSummary = trimmed.isEmpty ? nil : trimmed
        }
        save()
    }

    func configureOnboardingGoals(weightGoalKg: Double, swimEnabled: Bool) {
        ensureDailyFreshnessAndDecay()
        state.weightGoalKg = max(35, min(250, weightGoalKg))
        state.swimScheduleEnabled = swimEnabled
        state.todaySwim.scheduled = swimEnabled && DateFormatters.isMonWedFri()
        save()
    }

    // MARK: - Activity, Chat Updates & Proof-of-Work

    func recordDistractionOpen(device: String, app: String) -> (mood: Int, doghouse: Bool, openCount: Int) {
        ensureDailyFreshnessAndDecay()
        let key = "\(device):\(app)"
        let now = Date().timeIntervalSince1970
        var arr = (state.recentOpens[key] ?? []).filter { now - $0 <= 600 }
        arr.append(now)
        state.recentOpens[key] = arr

        let bump = state.doghouse ? 18 : (arr.count >= 3 ? 16 : 10)
        state.mood = min(100, state.mood + bump)
        logCatastrophe("Opened \(app) on \(device)")
        checkDoghouseTrigger()
        save()
        return (state.mood, state.doghouse, arr.count)
    }

    func appendChatHistory(user: String, model: String) {
        state.history.append(ChatTurnRecord(role: "user", text: user))
        state.history.append(ChatTurnRecord(role: "model", text: model))
        if state.history.count > LocalBrainState.maxHistoryTurns {
            state.history = Array(state.history.suffix(LocalBrainState.maxHistoryTurns))
        }
        save()
    }

    func applyChatActions(_ actions: ChatTurnAction) -> [String] {
        ensureDailyFreshnessAndDecay()
        var notes: [String] = []

        if let wt = actions.weightInput, !wt.isEmpty {
            let beforeCount = state.weightHistory.count
            logWeight(wt)
            if state.weightHistory.count > beforeCount, let latest = state.weightHistory.last {
                notes.append(String(format: "✓ Weight: %.1f kg (%.1f lbs)", latest.kg, latest.lbs))
            }
        }
        if let cn = actions.countriesProgress, !cn.isEmpty {
            logCountries(cn)
            notes.append("✓ Countries: \(cn)")
        }
        for label in actions.addMustHabits ?? [] {
            addMustHabit(label)
            notes.append("+ MUST habit: \(label)")
        }
        for target in actions.removeMustHabits ?? [] {
            if let key = resolveMustKey(target) {
                let name = state.mustHabitDefs[key] ?? key
                deleteMustHabit(key)
                notes.append("- Removed MUST: \(name)")
            }
        }
        for rawKey in actions.completeMustHabits ?? [] {
            if let key = resolveMustKey(rawKey), state.mustHabits[key] != true {
                toggleMustHabit(key)
                notes.append("✓ \(state.mustHabitDefs[key] ?? key)")
            }
        }
        for t in actions.addDailyTasks ?? [] {
            let before = state.dailyTasks.count
            addDailyTask(t)
            if state.dailyTasks.count > before {
                notes.append("+ Task: \(t)")
            }
        }
        for num in actions.completeDailyTasks ?? [] {
            let idx = num - 1
            if state.dailyTasks.indices.contains(idx), !state.dailyTasks[idx].done {
                toggleDailyTask(index: idx)
                notes.append("✓ Task #\(num): \(state.dailyTasks[idx].text)")
            }
        }
        for num in Set(actions.removeDailyTasks ?? []).sorted(by: >) {
            let idx = num - 1
            if state.dailyTasks.indices.contains(idx) {
                let txt = state.dailyTasks[idx].text
                deleteDailyTask(index: idx)
                notes.append("- Removed task: \(txt)")
            }
        }
        if let swim = actions.swimStatus, ["attended", "missed", "rested"].contains(swim), state.todaySwim.status != swim {
            logSwim(swim)
            notes.append("✓ Swim: \(swim)")
        }
        if let wp = actions.workoutPlan, !wp.isEmpty {
            let done = wp.lowercased() == "rest" || (actions.workoutDone ?? false)
            updateWorkout(plan: wp, done: done)
            notes.append(done ? "✓ Workout: \(wp)" : "+ Workout: \(wp)")
        } else if actions.workoutDone == true && !state.todayWorkout.done {
            updateWorkout(plan: state.todayWorkout.plan ?? "Workout", done: true)
            notes.append("✓ Workout done")
        }
        if actions.completeBankHabit == true, state.todayBankHabit.text != nil, !state.todayBankHabit.done {
            toggleBankHabit()
            notes.append("✓ Bank habit")
        }
        for b in actions.addBankHabits ?? [] {
            addBankHabit(b)
            notes.append("+ Bank: \(b)")
        }
        for p in actions.addFuturePlans ?? [] {
            addFuturePlan(p)
            notes.append("+ Plan: \(p)")
        }
        for num in actions.completeFuturePlans ?? [] {
            let idx = num - 1
            if state.futurePlans.indices.contains(idx), !state.futurePlans[idx].done {
                toggleFuturePlan(index: idx)
                notes.append("✓ Plan #\(num)")
            }
        }
        save()
        return notes
    }

    private func resolveMustKey(_ target: String) -> String? {
        let q = target.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if state.mustHabitDefs[q] != nil { return q }
        for (k, v) in state.mustHabitDefs {
            if v.lowercased() == q || v.lowercased().contains(q) {
                return k
            }
        }
        return nil
    }

    func checkProofDuplicateHash(_ jpegData: Data) -> String? {
        ensureDailyFreshnessAndDecay()
        let hash = sha256Hex(jpegData)
        if state.todayProofs.contains(where: { $0.hash == hash }) {
            return nil // Already sent exact duplicate image today
        }
        return hash
    }

    func applyApprovedProof(hash: String, verdict: VisionVerdictResult) -> (drop: Int, mood: Int, wasDoghouse: Bool) {
        ensureDailyFreshnessAndDecay()
        let drop = max(8, min(35, verdict.moodDrop))
        let wasDoghouse = state.doghouse
        var newMood = max(LocalBrainState.baselineMood, state.mood - drop)
        if wasDoghouse && newMood >= LocalBrainState.doghouseMoodThreshold {
            newMood = min(newMood, 65)
        }
        state.mood = newMood
        state.doghouse = false
        state.doghouseReason = nil
        state.todayProofs.append(VisionProofRecord(
            ts: Date().timeIntervalSince1970,
            time: DateFormatters.nowHHMM(),
            hash: hash,
            summary: verdict.activitySummary,
            moodDrop: drop
        ))
        logGoodness("Vision proof (\(verdict.activitySummary), -\(drop) mood)")
        save()
        return (drop, newMood, wasDoghouse)
    }

    private func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Snapshot for Views & Hub API

    func toDashboardResponse(activeSessions: [String] = [], latestMacAlert: MacAlertPayload? = nil) -> DashboardResponse {
        ensureDailyFreshnessAndDecay()
        let orderedKeys = state.mustHabitOrder.filter { state.mustHabitDefs[$0] != nil }
            + state.mustHabitDefs.keys.filter { !state.mustHabitOrder.contains($0) }.sorted()
        let mustItems = orderedKeys.map { k in
            MustHabitItem(key: k, label: state.mustHabitDefs[k] ?? k, done: state.mustHabits[k] ?? false)
        }

        return DashboardResponse(
            mood: state.mood,
            doghouse: state.doghouse,
            doghouseReason: state.doghouseReason,
            killsToday: state.killsToday,
            enforcerEnabled: state.enforcerEnabled,
            voiceEnabled: state.voiceEnabled,
            mustHabits: mustItems,
            dailyTasks: state.dailyTasks,
            needsDailySpecificTask: state.dailyTasks.isEmpty,
            todayBankHabit: state.todayBankHabit,
            habitBank: state.habitBank,
            todaySwim: state.todaySwim,
            todayWorkout: state.todayWorkout,
            lastWorkout: state.lastWorkout,
            ankiSpanish: AnkiSpanishStats.unavailable,
            weightGoalKg: state.weightGoalKg,
            latestWeight: state.weightHistory.last,
            weightHistory: state.weightHistory,
            latestCountries: state.countriesHistory.last,
            countriesHistory: state.countriesHistory,
            futurePlans: state.futurePlans,
            catastrophes: state.todayCatastrophes,
            goodnesses: state.todayGoodnesses,
            activeSessions: activeSessions,
            latestMacAlert: latestMacAlert,
            registeredDevices: state.registeredDevices,
            weightTrackingEnabled: state.isWeightTrackingEnabled,
            workoutTrackingEnabled: state.isWorkoutTrackingEnabled,
            workoutSplits: state.effectiveWorkoutSplits,
            recurringRoutines: state.effectiveRecurringRoutines,
            routineProfileSummary: state.routineProfileSummary,
            checkinEnabled: state.isCheckinEnabled,
            checkinHours: state.effectiveCheckinHours,
            quietStartHour: state.effectiveQuietStartHour,
            quietEndHour: state.effectiveQuietEndHour,
            quietSilencesDistractions: state.isQuietSilencingDistractions
        )
    }
}
