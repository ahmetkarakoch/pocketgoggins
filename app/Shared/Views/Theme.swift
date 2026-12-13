import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

func dismissKeyboard() {
    #if os(iOS)
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    #endif
}

func platformImage(from data: Data) -> Image? {
    #if os(iOS)
    guard let ui = UIImage(data: data) else { return nil }
    return Image(uiImage: ui)
    #elseif os(macOS)
    guard let ns = NSImage(data: data) else { return nil }
    return Image(nsImage: ns)
    #else
    return nil
    #endif
}

enum EnforcerTheme {
    static let bgTop = Color(red: 0.06, green: 0.06, blue: 0.09)
    static let bgBottom = Color(red: 0.10, green: 0.08, blue: 0.14)
    static let cardFill = Color.white.opacity(0.06)
    static let cardStroke = Color.white.opacity(0.11)
    static let subtleText = Color.white.opacity(0.62)

    static let chill = Color(red: 0.22, green: 0.82, blue: 0.62)
    static let warning = Color(red: 0.98, green: 0.72, blue: 0.24)
    static let hot = Color(red: 0.98, green: 0.36, blue: 0.28)
    static let menace = Color(red: 0.92, green: 0.14, blue: 0.36)
    static let accentViolet = Color(red: 0.58, green: 0.44, blue: 0.98)

    static func moodColor(for mood: Int, doghouse: Bool) -> Color {
        if doghouse || mood >= 85 { return menace }
        if mood >= 66 { return hot }
        if mood >= 31 { return warning }
        return chill
    }

    static func moodTitle(for mood: Int, doghouse: Bool) -> String {
        if doghouse { return "DOGHOUSE LOCKDOWN" }
        if mood >= 85 { return "FULL MENACE" }
        if mood >= 66 { return "BLUNT & IMPATIENT" }
        if mood >= 31 { return "SKEPTICAL" }
        return "WATCHFUL HOMIE"
    }
}

struct GlassCard<Content: View>: View {
    let accent: Color?
    @ViewBuilder let content: Content

    init(accent: Color? = nil, @ViewBuilder content: () -> Content) {
        self.accent = accent
        self.content = content()
    }

    var body: some View {
        content
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(EnforcerTheme.cardFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(
                                (accent ?? EnforcerTheme.cardStroke).opacity(accent == nil ? 1.0 : 0.45),
                                lineWidth: 1
                            )
                    )
            )
    }
}

struct SectionHeader: View {
    let title: String
    let icon: String
    var trailing: String? = nil

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(EnforcerTheme.accentViolet)
            Text(title.uppercased())
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .tracking(1.1)
                .foregroundStyle(EnforcerTheme.subtleText)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.78))
            }
        }
    }
}

struct CoachAvatarView: View {
    let urlString: String
    var size: CGFloat = 68
    var borderColor: Color = EnforcerTheme.accentViolet

    private var isCustomLocalAvatar: Bool {
        urlString.hasPrefix(BrainStore.customAvatarPrefix)
    }

    private var useBundledDefault: Bool {
        urlString.isEmpty || urlString == BrainStore.defaultAvatarURL
    }

    var body: some View {
        Group {
            if isCustomLocalAvatar,
               let data = BrainStore.loadCustomAvatarData(),
               let customImage = platformImage(from: data) {
                customImage
                    .resizable()
                    .scaledToFill()
            } else if useBundledDefault {
                Image("CoachAvatar")
                    .resizable()
                    .scaledToFill()
            } else {
                AsyncImage(url: URL(string: urlString)) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    default:
                        Image("CoachAvatar")
                            .resizable()
                            .scaledToFill()
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(
            Circle()
                .stroke(borderColor, lineWidth: 2.5)
        )
        .shadow(color: borderColor.opacity(0.35), radius: 8)
    }
}
