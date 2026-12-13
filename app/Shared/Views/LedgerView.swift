import SwiftUI

struct LedgerView: View {
    @ObservedObject var store: BrainStore

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let dash = store.dashboard {
                    HStack(spacing: 12) {
                        scorePill(
                            title: "Goodnesses",
                            count: dash.goodnesses.count,
                            icon: "arrow.up.right.circle.fill",
                            color: EnforcerTheme.chill
                        )
                        scorePill(
                            title: "Catastrophes",
                            count: dash.catastrophes.count,
                            icon: "exclamationmark.triangle.fill",
                            color: EnforcerTheme.hot
                        )
                    }

                    GlassCard(accent: EnforcerTheme.chill.opacity(0.6)) {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionHeader(title: "Today's Goodnesses", icon: "checkmark.seal.fill")
                            if dash.goodnesses.isEmpty {
                                Text("Nothing logged yet today. Knock out a habit or upload proof.")
                                    .font(.caption)
                                    .foregroundStyle(EnforcerTheme.subtleText)
                            } else {
                                ForEach(dash.goodnesses.reversed()) { item in
                                    eventRow(item, color: EnforcerTheme.chill, symbol: "+")
                                }
                            }
                        }
                    }

                    GlassCard(accent: EnforcerTheme.hot.opacity(0.6)) {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionHeader(title: "Today's Catastrophes", icon: "flame.circle.fill")
                            if dash.catastrophes.isEmpty {
                                Text("Clean record so far today. Keep it that way.")
                                    .font(.caption)
                                    .foregroundStyle(EnforcerTheme.chill)
                            } else {
                                ForEach(dash.catastrophes.reversed()) { item in
                                    eventRow(item, color: EnforcerTheme.hot, symbol: "!")
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    private func scorePill(title: String, count: Int, icon: String, color: Color) -> some View {
        GlassCard(accent: color.opacity(0.6)) {
            HStack {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(color)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(count)")
                        .font(.system(size: 24, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(EnforcerTheme.subtleText)
                }
                Spacer()
            }
        }
    }

    private func eventRow(_ item: LogEventItem, color: Color, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(item.time)
                .font(.caption2.monospaced())
                .foregroundStyle(color)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(color.opacity(0.16), in: Capsule())
            Text("\(symbol) \(item.text)")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.92))
            Spacer()
        }
    }
}
