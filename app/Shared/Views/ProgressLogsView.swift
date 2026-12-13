import Charts
import SwiftUI

struct ProgressLogsView: View {
    @ObservedObject var store: BrainStore
    @State private var weightInput = ""
    @State private var countriesInput = ""
    @State private var futurePlanInput = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let dash = store.dashboard {
                    weightCard(dash)
                    countriesCard(dash)
                    futurePlansCard(dash)
                } else {
                    Text("Connect to Brain to view progress logs.")
                        .foregroundStyle(EnforcerTheme.subtleText)
                        .padding(.top, 40)
                }
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder
    private func weightCard(_ dash: DashboardResponse) -> some View {
        if !dash.isWeightTrackingEnabled && dash.weightHistory.isEmpty {
            GlassCard {
                HStack {
                    SectionHeader(title: "Weight Tracker (Optional)", icon: "scalemass.fill")
                    Button("Enable") {
                        Task { await store.setWeightConfig(enabled: true, goalKg: dash.weightGoalKg) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        } else {
            GlassCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        SectionHeader(
                            title: "Weight Tracker",
                            icon: "scalemass.fill",
                            trailing: String(format: "Goal %.0f kg", dash.weightGoalKg)
                        )
                        if dash.weightHistory.isEmpty {
                            Button("Hide") {
                                Task { await store.setWeightConfig(enabled: false, goalKg: dash.weightGoalKg) }
                            }
                            .font(.caption2)
                            .buttonStyle(.plain)
                            .foregroundStyle(EnforcerTheme.subtleText)
                        }
                    }

                    if let w = dash.latestWeight {
                        let delta = w.kg - dash.weightGoalKg
                        HStack(alignment: .firstTextBaseline) {
                            Text(String(format: "%.1f kg", w.kg))
                                .font(.system(size: 28, weight: .black, design: .rounded))
                                .foregroundStyle(.white)
                            Text(String(format: "(%.1f lbs)", w.lbs))
                                .font(.subheadline)
                                .foregroundStyle(EnforcerTheme.subtleText)
                            Spacer()
                            Text(String(format: "%+.1f kg to goal", delta))
                                .font(.caption.bold())
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background((delta <= 0 ? EnforcerTheme.chill : EnforcerTheme.accentViolet).opacity(0.22), in: Capsule())
                                .foregroundStyle(delta <= 0 ? EnforcerTheme.chill : EnforcerTheme.accentViolet)
                        }
                    } else {
                        Text("No weigh-ins logged yet. Supports kg or lbs (e.g. 80 or 175 lbs).")
                            .font(.caption)
                            .foregroundStyle(EnforcerTheme.subtleText)
                    }

                    if dash.weightHistory.count >= 2 {
                        Chart(dash.weightHistory) { entry in
                            LineMark(
                                x: .value("Date", entry.date),
                                y: .value("kg", entry.kg)
                            )
                            .foregroundStyle(EnforcerTheme.accentViolet)
                            .interpolationMethod(.catmullRom)
                            PointMark(
                                x: .value("Date", entry.date),
                                y: .value("kg", entry.kg)
                            )
                            .foregroundStyle(.white)
                            RuleMark(y: .value("Goal", dash.weightGoalKg))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                                .foregroundStyle(EnforcerTheme.chill.opacity(0.75))
                        }
                        .frame(height: 140)
                        .chartYScale(domain: .automatic(includesZero: false))
                    }

                    HStack {
                        TextField("Log weight (e.g. 80 or 175 lbs)", text: $weightInput)
                            .textFieldStyle(.roundedBorder)
                        Button("Log") {
                            let val = weightInput
                            weightInput = ""
                            Task { await store.logWeight(val) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(EnforcerTheme.accentViolet)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func countriesCard(_ dash: DashboardResponse) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(
                    title: "World's Countries Progress",
                    icon: "globe.europe.africa.fill",
                    trailing: "\(dash.countriesHistory.count) milestones"
                )

                if dash.countriesHistory.isEmpty {
                    Text("No geography milestones logged yet.")
                        .font(.caption)
                        .foregroundStyle(EnforcerTheme.subtleText)
                } else {
                    ForEach(dash.countriesHistory.reversed().prefix(8)) { item in
                        HStack(alignment: .top, spacing: 10) {
                            Text(item.date)
                                .font(.caption2.monospaced())
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(EnforcerTheme.accentViolet.opacity(0.22), in: Capsule())
                                .foregroundStyle(EnforcerTheme.accentViolet)
                            Text(item.note)
                                .font(.subheadline)
                                .foregroundStyle(.white)
                            Spacer()
                        }
                    }
                }

                HStack {
                    TextField("What did you learn? (e.g. Finished Europe map)", text: $countriesInput)
                        .textFieldStyle(.roundedBorder)
                    Button("Save") {
                        let val = countriesInput
                        countriesInput = ""
                        Task { await store.logCountries(val) }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(EnforcerTheme.chill)
                }
            }
        }
    }

    @ViewBuilder
    private func futurePlansCard(_ dash: DashboardResponse) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(
                    title: "Future Plans",
                    icon: "sparkles",
                    trailing: "\(dash.futurePlans.filter { !$0.done }.count) active"
                )

                if dash.futurePlans.isEmpty {
                    Text("Add long-term plans or upcoming projects here.")
                        .font(.caption)
                        .foregroundStyle(EnforcerTheme.subtleText)
                }

                ForEach(Array(dash.futurePlans.enumerated()), id: \.offset) { idx, plan in
                    HStack(spacing: 10) {
                        Button {
                            Task { await store.toggleFuturePlan(index: idx) }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: plan.done ? "checkmark.seal.fill" : "circle.dashed")
                                    .foregroundStyle(plan.done ? EnforcerTheme.chill : EnforcerTheme.accentViolet)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(plan.text)
                                        .font(.subheadline)
                                        .foregroundStyle(plan.done ? EnforcerTheme.subtleText : .white)
                                        .strikethrough(plan.done)
                                    if let created = plan.created {
                                        Text("Added \(created)")
                                            .font(.caption2)
                                            .foregroundStyle(EnforcerTheme.subtleText)
                                    }
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)

                        Button {
                            Task { await store.deleteFuturePlan(index: idx) }
                        } label: {
                            Image(systemName: "xmark.circle")
                                .font(.caption)
                                .foregroundStyle(EnforcerTheme.subtleText)
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack {
                    TextField("Add a future plan...", text: $futurePlanInput)
                        .textFieldStyle(.roundedBorder)
                    Button("Add") {
                        let val = futurePlanInput
                        futurePlanInput = ""
                        Task { await store.addFuturePlan(val) }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(EnforcerTheme.accentViolet)
                }
            }
        }
    }
}
