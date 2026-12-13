import SwiftUI

struct MoodGaugeView: View {
    let mood: Int
    let doghouse: Bool
    let doghouseReason: String?
    let killsToday: Int
    let enforcerEnabled: Bool
    var avatarURL: String = ""

    private var color: Color {
        EnforcerTheme.moodColor(for: mood, doghouse: doghouse)
    }

    private var progress: Double {
        min(max(Double(mood) / 100.0, 0.02), 1.0)
    }

    var body: some View {
        GlassCard(accent: doghouse ? EnforcerTheme.menace : nil) {
            HStack(spacing: 14) {
                if !avatarURL.isEmpty {
                    CoachAvatarView(urlString: avatarURL, size: 68, borderColor: color)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(color)
                            .frame(width: 8, height: 8)
                        Text(EnforcerTheme.moodTitle(for: mood, doghouse: doghouse))
                            .font(.system(size: 13, weight: .heavy, design: .rounded))
                            .foregroundStyle(color)
                    }

                    if doghouse {
                        Text(doghouseReason ?? "Send a Vision Proof-of-Work photo to unlock.")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.9))
                    } else {
                        Text("Who's gonna carry the boats? Tap any task to tick or untick.")
                            .font(.caption)
                            .foregroundStyle(EnforcerTheme.subtleText)
                    }

                    HStack(spacing: 8) {
                        Label("\(killsToday) kills", systemImage: "bolt.slash.fill")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.08), in: Capsule())

                        Label(enforcerEnabled ? "Enforcer ON" : "Roast-Only", systemImage: enforcerEnabled ? "shield.fill" : "shield.slash")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(enforcerEnabled ? EnforcerTheme.chill : EnforcerTheme.warning)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.08), in: Capsule())
                    }
                }

                Spacer(minLength: 4)

                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.08), lineWidth: 9)
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(
                            AngularGradient(
                                colors: [color.opacity(0.7), color],
                                center: .center
                            ),
                            style: StrokeStyle(lineWidth: 9, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(.spring(response: 0.55, dampingFraction: 0.8), value: mood)

                    VStack(spacing: 0) {
                        Text("\(mood)")
                            .font(.system(size: 22, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                        Text("/100")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(EnforcerTheme.subtleText)
                    }
                }
                .frame(width: 72, height: 72)
            }
        }
    }
}
