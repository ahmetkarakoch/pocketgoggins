import SwiftUI

struct CheckInScheduleCard: View {
    @Binding var enabled: Bool
    @Binding var hours: [Int]
    @Binding var quietStart: Int
    @Binding var quietEnd: Int
    @Binding var quietSilencesDistractions: Bool
    var showApplyButton: Bool = false
    var onApply: (() -> Void)? = nil

    private let allSelectableHours = Array(6...23)

    private var activeFilteredHours: [Int] {
        hours.sorted().filter { !LocalBrainState.isHour($0, inQuietFrom: quietStart, to: quietEnd) }
    }

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(
                    title: "AI Check-In Intensity & Quiet Hours",
                    icon: "bell.badge.fill",
                    trailing: enabled ? "\(activeFilteredHours.count)x / day" : "Off"
                )

                Toggle("Push me during the day to finish tasks", isOn: $enabled)
                    .font(.caption.bold())

                if enabled {
                    Text("Pick an intensity preset or tap exact hours:")
                        .font(.caption2)
                        .foregroundStyle(EnforcerTheme.subtleText)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            presetPill("Light (2x)", target: [12, 20])
                            presetPill("Strict (4x)", target: [10, 14, 18, 21])
                            presetPill("Hardcore (6x)", target: [9, 11, 13, 15, 18, 21])
                            presetPill("Hourly (8a–10p)", target: Array(8...22))
                        }
                    }

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 6), spacing: 5) {
                        ForEach(allSelectableHours, id: \.self) { h in
                            let selected = hours.contains(h)
                            let isQuiet = LocalBrainState.isHour(h, inQuietFrom: quietStart, to: quietEnd)
                            Button {
                                if selected {
                                    hours.removeAll { $0 == h }
                                } else {
                                    hours = (hours + [h]).sorted()
                                }
                            } label: {
                                Text(formatShortHour(h))
                                    .font(.caption2.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 5)
                                    .background(
                                        selected
                                            ? (isQuiet ? EnforcerTheme.warning.opacity(0.35) : EnforcerTheme.accentViolet)
                                            : Color.white.opacity(0.07),
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    )
                                    .foregroundStyle(isQuiet && selected ? EnforcerTheme.warning : .white)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Divider()

                    Text("DO NOT DISTURB (QUIET HOURS)")
                        .font(.caption2.bold())
                        .foregroundStyle(EnforcerTheme.subtleText)

                    HStack(spacing: 12) {
                        HStack(spacing: 4) {
                            Text("Quiet from")
                                .font(.caption2)
                                .foregroundStyle(EnforcerTheme.subtleText)
                            Picker("Quiet From", selection: $quietStart) {
                                ForEach(0..<24, id: \.self) { h in
                                    Text(String(format: "%02d:00", h)).tag(h)
                                }
                            }
                            .labelsHidden()
                        }

                        HStack(spacing: 4) {
                            Text("to")
                                .font(.caption2)
                                .foregroundStyle(EnforcerTheme.subtleText)
                            Picker("Quiet Until", selection: $quietEnd) {
                                ForEach(0..<24, id: \.self) { h in
                                    Text(String(format: "%02d:00", h)).tag(h)
                                }
                            }
                            .labelsHidden()
                        }
                    }

                    Toggle("Also mute distraction roasts during Quiet Hours", isOn: $quietSilencesDistractions)
                        .font(.caption2)

                    let activeList = activeFilteredHours.map(formatShortHour).joined(separator: ", ")
                    Text(activeFilteredHours.isEmpty
                        ? "All chosen hours fall inside Quiet Hours — pick active hours or adjust Quiet Hours."
                        : "Active reminders (\(activeFilteredHours.count)x/day): \(activeList)")
                        .font(.caption2)
                        .foregroundStyle(activeFilteredHours.isEmpty ? EnforcerTheme.warning : EnforcerTheme.chill)
                }

                if showApplyButton, let onApply {
                    Button("Save Notification Schedule") {
                        onApply()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(EnforcerTheme.accentViolet)
                    .controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder
    private func presetPill(_ title: String, target: [Int]) -> some View {
        let isMatch = hours.sorted() == target.sorted()
        Button(title) {
            hours = target
        }
        .font(.caption2.bold())
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(isMatch ? EnforcerTheme.accentViolet : Color.white.opacity(0.08), in: Capsule())
        .foregroundStyle(.white)
        .buttonStyle(.plain)
    }

    private func formatShortHour(_ h: Int) -> String {
        if h == 0 { return "12a" }
        if h < 12 { return "\(h)a" }
        if h == 12 { return "12p" }
        return "\(h - 12)p"
    }
}
