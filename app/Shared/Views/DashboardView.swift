import SwiftUI

struct DashboardView: View {
    @ObservedObject var store: BrainStore
    @State private var newTaskText = ""
    @State private var newMustText = ""
    @State private var newBankText = ""
    @State private var showAddMust = false
    @State private var isEditingMusts = false
    @State private var mustDrafts: [String: String] = [:]

    @State private var isEditingTasks = false
    @State private var taskDrafts: [Int: String] = [:]

    @State private var isEditingRoutine = false
    @State private var splitsDraft = ""
    @State private var newRoutineTitle = ""
    @State private var newRoutineTimeNote = ""
    @State private var newRoutineWeekdays: Set<Int> = []
    @State private var newRoutineHour = 10

    @State private var isEditingBank = false
    @State private var bankDrafts: [Int: String] = [:]

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let reminder = store.setupReminderText {
                    GlassCard(accent: EnforcerTheme.warning) {
                        HStack(alignment: .center, spacing: 10) {
                            Image(systemName: "sparkles")
                                .font(.title3)
                                .foregroundStyle(EnforcerTheme.warning)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Setup Not Finished Yet")
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                Text(reminder)
                                    .font(.caption2)
                                    .foregroundStyle(EnforcerTheme.subtleText)
                            }
                            Spacer()
                            Button("Finish Setup") {
                                store.openSetup(atStep: store.backendMode == .standalone ? 3 : 2)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(EnforcerTheme.accentViolet)
                            .controlSize(.small)
                        }
                    }
                }

                if let dash = store.dashboard {
                    MoodGaugeView(
                        mood: dash.mood,
                        doghouse: dash.doghouse,
                        doghouseReason: dash.doghouseReason,
                        killsToday: dash.killsToday,
                        enforcerEnabled: dash.enforcerEnabled,
                        avatarURL: store.avatarURL
                    )

                    if dash.ankiSpanish.available {
                        ankiCard(dash.ankiSpanish)
                    }
                    mustHabitsCard(dash)
                    dailyTasksCard(dash)
                    cycleCard(dash)
                    bankHabitCard(dash)
                } else if store.isLoading {
                    ProgressView("Connecting to Brain...")
                        .tint(.white)
                        .foregroundStyle(.white)
                        .padding(.top, 60)
                } else {
                    GlassCard {
                        VStack(spacing: 10) {
                            Image(systemName: "wifi.exclamationmark")
                                .font(.largeTitle)
                                .foregroundStyle(EnforcerTheme.warning)
                            Text("Brain unreachable at \(store.serverURL)")
                                .font(.headline)
                                .foregroundStyle(.white)
                            if let err = store.lastError {
                                Text(err).font(.caption).foregroundStyle(EnforcerTheme.subtleText)
                            }
                            Button("Retry") {
                                Task { await store.refresh() }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(EnforcerTheme.accentViolet)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            await store.refresh()
        }
    }

    @ViewBuilder
    private func ankiCard(_ anki: AnkiSpanishStats) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(
                    title: anki.deckName.map { "Anki · \($0)" } ?? "Anki Flashcards",
                    icon: "character.book.closed.fill",
                    trailing: anki.available ? "\(anki.reviewedToday ?? 0) reviewed today" : "Offline"
                )
                if anki.available {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(anki.totalDue ?? 0)")
                                .font(.system(size: 30, weight: .black, design: .rounded))
                                .foregroundStyle((anki.totalDue ?? 0) == 0 ? EnforcerTheme.chill : EnforcerTheme.warning)
                            Text("cards due right now")
                                .font(.caption)
                                .foregroundStyle(EnforcerTheme.subtleText)
                        }
                        Spacer()
                        HStack(spacing: 12) {
                            statPill(label: "Review", value: anki.reviewDue ?? 0, color: EnforcerTheme.accentViolet)
                            statPill(label: "Learn", value: anki.learnDue ?? 0, color: EnforcerTheme.hot)
                        }
                    }
                    if let learned = anki.totalLearned, let mature = anki.matureCards {
                        HStack(spacing: 6) {
                            let wordsLabel = anki.uniqueWords.map { "\($0) words (\((learned)) cards)" } ?? "\(learned) cards"
                            Label(wordsLabel, systemImage: "brain.head.profile")
                                .font(.caption2.bold())
                                .foregroundStyle(EnforcerTheme.chill)
                            Text("· \(mature) mature")
                                .font(.caption2)
                                .foregroundStyle(EnforcerTheme.subtleText)
                            if let revs = anki.totalReviews, let hrs = anki.studyHours {
                                Text(String(format: "· %d revs · %.1fh", revs, hrs))
                                    .font(.caption2)
                                    .foregroundStyle(EnforcerTheme.subtleText)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(EnforcerTheme.chill.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    if let sync = anki.lastSync {
                        Text("Last synced activity: \(sync)")
                            .font(.caption2)
                            .foregroundStyle(EnforcerTheme.subtleText)
                    }
                } else {
                    Text(anki.reason ?? "Anki stats unavailable")
                        .font(.caption)
                        .foregroundStyle(EnforcerTheme.subtleText)
                }
            }
        }
    }

    private func statPill(label: String, value: Int, color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(color)
            Text(label)
                .font(.caption2)
                .foregroundStyle(EnforcerTheme.subtleText)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private func mustHabitsCard(_ dash: DashboardResponse) -> some View {
        let doneCount = dash.mustHabits.filter(\.done).count
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    SectionHeader(
                        title: "Everyday MUSTs",
                        icon: "flame.fill",
                        trailing: "\(doneCount)/\(dash.mustHabits.count)"
                    )
                    Button(isEditingMusts ? "Done" : "Edit") {
                        if isEditingMusts {
                            commitMustEdits(dash)
                        } else {
                            mustDrafts = Dictionary(uniqueKeysWithValues: dash.mustHabits.map { ($0.key, $0.label) })
                        }
                        withAnimation { isEditingMusts.toggle() }
                    }
                    .font(.caption.bold())
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Button {
                        withAnimation { showAddMust.toggle() }
                    } label: {
                        Image(systemName: showAddMust ? "minus.circle.fill" : "plus.circle.fill")
                            .foregroundStyle(EnforcerTheme.accentViolet)
                    }
                    .buttonStyle(.plain)
                }

                if showAddMust {
                    HStack {
                        TextField("New Everyday MUST habit...", text: $newMustText)
                            .textFieldStyle(.roundedBorder)
                        Button("Add") {
                            let val = newMustText
                            newMustText = ""
                            showAddMust = false
                            Task { await store.addMustHabit(val) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(EnforcerTheme.accentViolet)
                    }
                }

                if dash.mustHabits.isEmpty {
                    Text("No Everyday MUSTs yet — tap + or Edit in Onboarding to add yours.")
                        .font(.caption)
                        .foregroundStyle(EnforcerTheme.subtleText)
                }

                ForEach(dash.mustHabits) { item in
                    HStack(spacing: 10) {
                        if isEditingMusts {
                            TextField("Habit name", text: Binding(
                                get: { mustDrafts[item.key] ?? item.label },
                                set: { mustDrafts[item.key] = $0 }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .font(.subheadline)

                            Button {
                                Task { await store.deleteMustHabit(item.key) }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(EnforcerTheme.hot)
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button {
                                Task { await store.toggleMustHabit(item.key) }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 18))
                                        .foregroundStyle(item.done ? EnforcerTheme.chill : EnforcerTheme.subtleText)
                                    Text(item.label)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(item.done ? EnforcerTheme.subtleText : .white)
                                        .strikethrough(item.done)
                                    Spacer()
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    private func commitMustEdits(_ dash: DashboardResponse) {
        let map = Dictionary(uniqueKeysWithValues: dash.mustHabits.map { ($0.key, $0.label) })
        for (key, updated) in mustDrafts {
            let clean = updated.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty, clean != map[key] {
                Task { await store.renameMustHabit(key, newLabel: clean) }
            }
        }
    }

    @ViewBuilder
    private func dailyTasksCard(_ dash: DashboardResponse) -> some View {
        GlassCard(accent: dash.needsDailySpecificTask ? EnforcerTheme.warning : nil) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    SectionHeader(
                        title: "Today's Unique Tasks",
                        icon: "target",
                        trailing: dash.needsDailySpecificTask ? "Need at least 1" : "\(dash.dailyTasks.filter(\.done).count)/\(dash.dailyTasks.count)"
                    )
                    if !dash.dailyTasks.isEmpty {
                        Button(isEditingTasks ? "Done" : "Edit") {
                            if isEditingTasks {
                                for (idx, val) in taskDrafts {
                                    let clean = val.trimmingCharacters(in: .whitespacesAndNewlines)
                                    if dash.dailyTasks.indices.contains(idx), !clean.isEmpty, clean != dash.dailyTasks[idx].text {
                                        Task { await store.renameDailyTask(index: idx, newText: clean) }
                                    }
                                }
                            } else {
                                taskDrafts = Dictionary(uniqueKeysWithValues: dash.dailyTasks.enumerated().map { ($0.offset, $0.element.text) })
                            }
                            withAnimation { isEditingTasks.toggle() }
                        }
                        .font(.caption.bold())
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }

                if dash.dailyTasks.isEmpty {
                    Text("No unique task set for today yet — don't repeat yesterday.")
                        .font(.caption)
                        .foregroundStyle(EnforcerTheme.warning)
                }

                ForEach(Array(dash.dailyTasks.enumerated()), id: \.offset) { idx, task in
                    HStack(spacing: 10) {
                        if isEditingTasks {
                            TextField("Task...", text: Binding(
                                get: { taskDrafts[idx] ?? task.text },
                                set: { taskDrafts[idx] = $0 }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .font(.subheadline)
                        } else {
                            Button {
                                Task { await store.toggleDailyTask(index: idx) }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 18))
                                        .foregroundStyle(task.done ? EnforcerTheme.chill : EnforcerTheme.subtleText)
                                    Text(task.text)
                                        .font(.subheadline)
                                        .foregroundStyle(task.done ? EnforcerTheme.subtleText : .white)
                                        .strikethrough(task.done)
                                    Spacer()
                                }
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            Task { await store.deleteDailyTask(index: idx) }
                        } label: {
                            Image(systemName: isEditingTasks ? "trash" : "xmark.circle")
                                .font(.caption)
                                .foregroundStyle(isEditingTasks ? EnforcerTheme.hot : EnforcerTheme.subtleText)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 2)
                }

                HStack {
                    TextField("Add today's unique task...", text: $newTaskText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            let val = newTaskText
                            newTaskText = ""
                            Task { await store.addDailyTask(val) }
                        }
                    Button("Add") {
                        let val = newTaskText
                        newTaskText = ""
                        Task { await store.addDailyTask(val) }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(EnforcerTheme.accentViolet)
                }
            }
        }
    }

    @ViewBuilder
    private func cycleCard(_ dash: DashboardResponse) -> some View {
        let scheduledToday = dash.effectiveRecurringRoutines.filter(\.isScheduledToday)
        let splits = dash.effectiveWorkoutSplits

        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionHeader(title: "Schedule & Workouts", icon: "figure.strengthtraining.traditional")
                    Button(isEditingRoutine ? "Done" : "Edit") {
                        if !isEditingRoutine {
                            splitsDraft = splits.joined(separator: ", ")
                        }
                        withAnimation { isEditingRoutine.toggle() }
                    }
                    .font(.caption.bold())
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                if !scheduledToday.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(scheduledToday) { item in
                            Button {
                                Task { await store.toggleRecurringRoutine(id: item.id) }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: item.doneToday ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(item.doneToday ? EnforcerTheme.chill : EnforcerTheme.accentViolet)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(item.doneToday ? EnforcerTheme.subtleText : .white)
                                            .strikethrough(item.doneToday)
                                        Text(item.scheduleSummary)
                                            .font(.caption2)
                                            .foregroundStyle(EnforcerTheme.subtleText)
                                    }
                                    Spacer()
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else if dash.todaySwim.scheduled {
                    HStack {
                        Label("Swim", systemImage: "figure.pool.swim")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Spacer()
                        ForEach(["attended", "rested", "missed"], id: \.self) { opt in
                            Button(opt.capitalized) {
                                Task { await store.logSwim(opt) }
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                (dash.todaySwim.status == opt ? EnforcerTheme.chill : Color.white.opacity(0.08)),
                                in: Capsule()
                            )
                            .foregroundStyle(.white)
                            .buttonStyle(.plain)
                        }
                    }
                }

                if dash.isWorkoutTrackingEnabled {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Workout: \(dash.todayWorkout.plan ?? "Not set")")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                            if dash.todayWorkout.done {
                                Text("DONE")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(EnforcerTheme.chill.opacity(0.25), in: Capsule())
                                    .foregroundStyle(EnforcerTheme.chill)
                            }
                            Spacer()
                            if let last = dash.lastWorkout {
                                Text("Prev: \(last.plan)")
                                    .font(.caption2)
                                    .foregroundStyle(EnforcerTheme.subtleText)
                            }
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(splits, id: \.self) { split in
                                    Button(split) {
                                        Task {
                                            await store.updateWorkout(plan: split, done: split.lowercased() == "rest")
                                        }
                                    }
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        (dash.todayWorkout.plan == split ? EnforcerTheme.accentViolet : Color.white.opacity(0.08)),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(.white)
                                    .buttonStyle(.plain)
                                }
                                if !dash.todayWorkout.done {
                                    Button("Mark Done") {
                                        let plan = dash.todayWorkout.plan ?? "Workout"
                                        Task { await store.updateWorkout(plan: plan, done: true) }
                                    }
                                    .font(.caption.weight(.bold))
                                    .buttonStyle(.borderedProminent)
                                    .tint(EnforcerTheme.chill)
                                }
                            }
                        }
                    }
                }

                if isEditingRoutine {
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("EDIT SCHEDULE & SPLITS")
                            .font(.caption2.bold())
                            .foregroundStyle(EnforcerTheme.subtleText)

                        Toggle("Show Workout Splits Card", isOn: Binding(
                            get: { dash.isWorkoutTrackingEnabled },
                            set: { enabled in
                                let parsed = splitsDraft.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                                Task { await store.setWorkoutConfig(enabled: enabled, splits: parsed.isEmpty ? splits : parsed) }
                            }
                        ))
                        .font(.caption)

                        if dash.isWorkoutTrackingEnabled {
                            HStack {
                                TextField("Chest, Back, Arms, Legs, Rest", text: $splitsDraft)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption)
                                Button("Save Splits") {
                                    let parsed = splitsDraft.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                                    Task { await store.setWorkoutConfig(enabled: true, splits: parsed) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }

                        if !dash.effectiveRecurringRoutines.isEmpty {
                            Text("All Scheduled Activities:")
                                .font(.caption2.bold())
                                .foregroundStyle(.white)
                            ForEach(dash.effectiveRecurringRoutines) { item in
                                HStack {
                                    Text("\(item.title) (\(item.scheduleSummary))")
                                        .font(.caption2)
                                        .foregroundStyle(.white.opacity(0.9))
                                    Spacer()
                                    Button {
                                        Task { await store.deleteRecurringRoutine(id: item.id) }
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption2)
                                            .foregroundStyle(EnforcerTheme.hot)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        HStack(spacing: 6) {
                            TextField("Add weekly activity...", text: $newRoutineTitle)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                            TextField("Time (opt.)", text: $newRoutineTimeNote)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                                .frame(maxWidth: 96)
                        }
                        HStack(spacing: 4) {
                            ForEach([(1, "S"), (2, "M"), (3, "T"), (4, "W"), (5, "T"), (6, "F"), (7, "S")], id: \.0) { wd, letter in
                                let picked = newRoutineWeekdays.contains(wd)
                                Button(letter) {
                                    if picked { newRoutineWeekdays.remove(wd) } else { newRoutineWeekdays.insert(wd) }
                                }
                                .font(.caption2.bold())
                                .frame(width: 26, height: 26)
                                .background(picked ? EnforcerTheme.accentViolet : Color.white.opacity(0.08), in: Circle())
                                .foregroundStyle(.white)
                                .buttonStyle(.plain)
                            }
                            Spacer()
                            Stepper("\(newRoutineHour):00", value: $newRoutineHour, in: 6...22)
                                .font(.caption2)
                                .labelsHidden()
                            Text("\(newRoutineHour):00")
                                .font(.caption2.monospaced())
                            Button("Add") {
                                let t = newRoutineTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !t.isEmpty else { return }
                                let n = newRoutineTimeNote.trimmingCharacters(in: .whitespacesAndNewlines)
                                let item = RecurringRoutineItem(
                                    title: t,
                                    weekdays: Array(newRoutineWeekdays).sorted(),
                                    checkInHour: newRoutineHour,
                                    checkInMinute: 0,
                                    timeNote: n.isEmpty ? nil : n
                                )
                                newRoutineTitle = ""
                                newRoutineTimeNote = ""
                                newRoutineWeekdays = []
                                Task { await store.addRecurringRoutine(item) }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(EnforcerTheme.accentViolet)
                            .controlSize(.small)
                        }
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    @ViewBuilder
    private func bankHabitCard(_ dash: DashboardResponse) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    SectionHeader(
                        title: "Daily Habit Bank",
                        icon: "dice.fill",
                        trailing: dash.todayBankHabit.done ? "Done" : (dash.todayBankHabit.assigned ? "Assigned" : "Suggested")
                    )
                    Button(isEditingBank ? "Done" : "Edit Stock") {
                        if isEditingBank {
                            for (idx, val) in bankDrafts {
                                let clean = val.trimmingCharacters(in: .whitespacesAndNewlines)
                                if dash.habitBank.indices.contains(idx), !clean.isEmpty, clean != dash.habitBank[idx] {
                                    Task { await store.renameBankHabit(index: idx, newText: clean) }
                                }
                            }
                        } else {
                            bankDrafts = Dictionary(uniqueKeysWithValues: dash.habitBank.enumerated().map { ($0.offset, $0.element) })
                        }
                        withAnimation { isEditingBank.toggle() }
                    }
                    .font(.caption.bold())
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                if let text = dash.todayBankHabit.text {
                    HStack {
                        Button {
                            Task { await store.toggleBankHabit() }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: dash.todayBankHabit.done ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(dash.todayBankHabit.done ? EnforcerTheme.chill : EnforcerTheme.accentViolet)
                                Text(text)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(dash.todayBankHabit.done ? EnforcerTheme.subtleText : .white)
                                    .strikethrough(dash.todayBankHabit.done)
                            }
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        Button {
                            Task { await store.pickNewBankHabit() }
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.caption)
                                .foregroundStyle(EnforcerTheme.accentViolet)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if isEditingBank {
                    Divider()
                    Text("ALL STOCKED BONUS HABITS (EDIT OR REMOVE)")
                        .font(.caption2.bold())
                        .foregroundStyle(EnforcerTheme.subtleText)
                    ForEach(Array(dash.habitBank.enumerated()), id: \.offset) { idx, item in
                        HStack(spacing: 8) {
                            TextField("Habit...", text: Binding(
                                get: { bankDrafts[idx] ?? item },
                                set: { bankDrafts[idx] = $0 }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)

                            Button {
                                Task { await store.deleteBankHabit(index: idx) }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(EnforcerTheme.hot)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                HStack {
                    TextField("Add new habit to bank stock...", text: $newBankText)
                        .textFieldStyle(.roundedBorder)
                    Button("Stock") {
                        let val = newBankText
                        newBankText = ""
                        Task { await store.addBankHabit(val) }
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }
}
