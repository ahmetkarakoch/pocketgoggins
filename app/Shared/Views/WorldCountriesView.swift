import SwiftUI
#if os(iOS)
import UIKit
#endif

// MARK: - World & Continent Vector Map Models

struct WorldMapsBundle: Codable {
    let regions: [MapRegion]
}

struct MapRegion: Codable, Identifiable {
    let id: String
    let name: String
    let subtitle: String
    let icon: String
    let aspect: Double
    let countries: [MapCountry]

    var highScoreKey: String {
        id == "europe" ? "europe_quiz_high_score" : "map_quiz_high_score_\(id)"
    }
}

struct MapCountry: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let flag: String?
    let capital: String?
    let center: [Double]
    let isTiny: Bool
    let polygons: [[[Double]]]
}

enum MapPromptKind: String, CaseIterable {
    case name
    case capital
    case flag
}

struct MapQuizQuestion {
    let country: MapCountry
    var promptKind: MapPromptKind
}

struct FollowUpChallenge: Identifiable {
    enum Kind {
        case capital
        case flag
    }
    let id = UUID()
    let country: MapCountry
    let kind: Kind
    let options: [String]
    let correctAnswer: String
}

private enum WorldMapLoader {
    static let regions: [MapRegion] = {
        guard let url = Bundle.main.url(forResource: "world_maps", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let bundle = try? JSONDecoder().decode(WorldMapsBundle.self, from: data)
        else { return [] }
        return bundle.regions
    }()
}

// MARK: - Shared Quiz Mode Settings State

final class MapQuizSettings: ObservableObject {
    @AppStorage("map_quiz_prompt_name") var promptName = true
    @AppStorage("map_quiz_prompt_capital") var promptCapital = false
    @AppStorage("map_quiz_prompt_flag") var promptFlag = false
    @AppStorage("map_quiz_ask_capital") var askCapitalAfter = false
    @AppStorage("map_quiz_ask_flag") var askFlagAfter = false

    var activePromptKinds: [MapPromptKind] {
        var kinds: [MapPromptKind] = []
        if promptName { kinds.append(.name) }
        if promptCapital { kinds.append(.capital) }
        if promptFlag { kinds.append(.flag) }
        return kinds.isEmpty ? [.name] : kinds
    }

    func togglePrompt(_ kind: MapPromptKind) {
        switch kind {
        case .name:
            if promptName && !promptCapital && !promptFlag { return }
            promptName.toggle()
        case .capital:
            if promptCapital && !promptName && !promptFlag { return }
            promptCapital.toggle()
        case .flag:
            if promptFlag && !promptName && !promptCapital { return }
            promptFlag.toggle()
        }
        objectWillChange.send()
    }
}

// MARK: - World's Countries Hub (Continents List + Interactive Map Quiz)

struct WorldCountriesView: View {
    @ObservedObject var store: BrainStore
    var includeWordleTab: Bool = false

    @StateObject private var quizSettings = MapQuizSettings()
    @State private var activeSubTab: SubTab = .continents
    @State private var selectedRegionID: String = "europe"

    enum SubTab: Hashable {
        case continents
        case quiz
        case wordle
    }

    private var regions: [MapRegion] { WorldMapLoader.regions }
    private var selectedRegion: MapRegion? {
        regions.first(where: { $0.id == selectedRegionID }) ?? regions.first
    }

    var body: some View {
        VStack(spacing: 8) {
            Picker("Section", selection: $activeSubTab) {
                Text("Continents").tag(SubTab.continents)
                Text(selectedRegion?.name ?? "Map Quiz").tag(SubTab.quiz)
                if includeWordleTab {
                    Text("Wordle").tag(SubTab.wordle)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 8)

            switch activeSubTab {
            case .continents:
                continentsListView
            case .quiz:
                if let region = selectedRegion {
                    RegionMapQuizView(
                        store: store,
                        region: region,
                        settings: quizSettings,
                        onChooseContinent: { activeSubTab = .continents }
                    )
                    .id(region.id)
                } else {
                    GlassCard {
                        Text("Missing bundled world_maps.json resource.")
                            .foregroundStyle(EnforcerTheme.hot)
                    }
                    .padding(16)
                    Spacer()
                }
            case .wordle:
                WordleView()
            }
        }
    }

    private var continentsListView: some View {
        ScrollView {
            VStack(spacing: 12) {
                MapQuizModePickerCard(settings: quizSettings)

                ForEach(regions) { region in
                    let isSelected = region.id == selectedRegionID
                    let best = UserDefaults.standard.integer(forKey: region.highScoreKey)
                    let maxPts = region.countries.count * 10
                    Button {
                        selectedRegionID = region.id
                        activeSubTab = .quiz
                    } label: {
                        GlassCard(accent: isSelected ? EnforcerTheme.accentViolet : nil) {
                            HStack(spacing: 14) {
                                Image(systemName: region.icon)
                                    .font(.title2)
                                    .foregroundStyle(region.id == "world" ? EnforcerTheme.chill : EnforcerTheme.accentViolet)
                                    .frame(width: 36)

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(region.name)
                                            .font(.headline.bold())
                                            .foregroundStyle(.white)
                                        Text("\(region.countries.count) countries")
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(Color.white.opacity(0.1), in: Capsule())
                                            .foregroundStyle(.white.opacity(0.85))
                                    }
                                    Text(region.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(EnforcerTheme.subtleText)
                                        .multilineTextAlignment(.leading)
                                    if best > 0 {
                                        Text("High score: \(best) (Map base \(maxPts))")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(EnforcerTheme.chill)
                                    }
                                }
                                Spacer()
                                Image(systemName: "play.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(EnforcerTheme.accentViolet)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
    }
}

struct MapQuizModePickerCard: View {
    @ObservedObject var settings: MapQuizSettings

    var body: some View {
        GlassCard(accent: EnforcerTheme.accentViolet.opacity(0.6)) {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Choose How You Want to Be Tested", icon: "slider.horizontal.3")

                VStack(alignment: .leading, spacing: 6) {
                    Text("1. What shows as the prompt to find on the map:")
                        .font(.caption2.bold())
                        .foregroundStyle(EnforcerTheme.subtleText)
                    HStack(spacing: 8) {
                        modeChip("Country Name", isOn: settings.promptName) { settings.togglePrompt(.name) }
                        modeChip("Capital City", isOn: settings.promptCapital) { settings.togglePrompt(.capital) }
                        modeChip("Flag", isOn: settings.promptFlag) { settings.togglePrompt(.flag) }
                    }
                    Text(promptSummaryText)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.72))
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("2. Extra 4-choice popup after finding a country (optional):")
                        .font(.caption2.bold())
                        .foregroundStyle(EnforcerTheme.subtleText)
                    HStack(spacing: 8) {
                        modeChip("Guess Its Capital", isOn: settings.askCapitalAfter) {
                            settings.askCapitalAfter.toggle()
                        }
                        modeChip("Guess Its Flag", isOn: settings.askFlagAfter) {
                            settings.askFlagAfter.toggle()
                        }
                    }
                }
            }
        }
    }

    private var promptSummaryText: String {
        let count = settings.activePromptKinds.count
        if count >= 2 {
            return "Mixed mode ON — each round randomly switches between your selected prompt types."
        }
        switch settings.activePromptKinds.first ?? .name {
        case .name: return "Shows the country name (e.g. 'France') → tap it on the map."
        case .capital: return "Shows only the capital (e.g. 'Paris') → find which country on the map!"
        case .flag: return "Shows only the flag (e.g. 🇫🇷) → find which country on the map!"
        }
    }

    private func modeChip(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.caption2)
                Text(title)
                    .font(.caption2.weight(.semibold))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                (isOn ? EnforcerTheme.accentViolet : Color.white).opacity(isOn ? 0.30 : 0.08),
                in: Capsule()
            )
            .foregroundStyle(isOn ? .white : EnforcerTheme.subtleText)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Vector Map Quiz View (Reusable for Every Continent + World)

struct RegionMapQuizView: View {
    @ObservedObject var store: BrainStore
    let region: MapRegion
    @ObservedObject var settings: MapQuizSettings
    var onChooseContinent: (() -> Void)? = nil

    @State private var queue: [MapQuizQuestion] = []
    @State private var solvedIDs: Set<String> = []
    @State private var wrongFlashID: String?
    @State private var feedbackText: String?
    @State private var feedbackIsError = false
    @State private var mistakes = 0
    @State private var score = 0
    @State private var highScore = 0
    @State private var elapsedSeconds = 0
    @State private var hasWon = false
    @State private var loggedWinToBrain = false

    @State private var pendingFollowups: [FollowUpChallenge] = []
    @State private var wrongFollowupOptions: Set<String> = []
    @State private var showModeSheet = false

    @State private var zoom: CGFloat = 1.0
    @State private var lastZoom: CGFloat = 1.0
    @State private var pan: CGSize = .zero
    @State private var lastPan: CGSize = .zero

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private var countries: [MapCountry] { region.countries }
    private var currentQuestion: MapQuizQuestion? { queue.first }
    private var activeFollowup: FollowUpChallenge? { pendingFollowups.first }

    var body: some View {
        VStack(spacing: 10) {
            if hasWon {
                winCard
                    .padding(16)
                Spacer()
            } else {
                headerHUD
                    .padding(.horizontal, 16)

                ZStack {
                    mapStage
                        .padding(.horizontal, 12)

                    if let challenge = activeFollowup {
                        Color.black.opacity(0.55)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .padding(.horizontal, 12)
                        followUpOverlay(challenge)
                            .padding(.horizontal, 20)
                    }
                }

                controlsFooter
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }
        }
        .onAppear {
            highScore = UserDefaults.standard.integer(forKey: region.highScoreKey)
            if queue.isEmpty && !hasWon {
                startNewGame()
            }
        }
        .onReceive(timer) { _ in
            guard !hasWon, !queue.isEmpty else { return }
            elapsedSeconds += 1
        }
        .sheet(isPresented: $showModeSheet, onDismiss: {
            retargetRemainingPrompts()
        }) {
            NavigationStack {
                ZStack {
                    LinearGradient(
                        colors: [EnforcerTheme.bgTop, EnforcerTheme.bgBottom],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .ignoresSafeArea()
                    ScrollView {
                        MapQuizModePickerCard(settings: settings)
                            .padding(16)
                    }
                }
                .navigationTitle("Quiz Modes")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showModeSheet = false }
                    }
                }
            }
            .preferredColorScheme(.dark)
        }
    }

    // MARK: - HUD & Controls

    private var headerHUD: some View {
        GlassCard(accent: feedbackIsError ? EnforcerTheme.hot : EnforcerTheme.accentViolet.opacity(0.6)) {
            VStack(spacing: 8) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(promptHeaderLabel)
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .tracking(1.1)
                            .foregroundStyle(EnforcerTheme.subtleText)
                        promptDisplayView
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(formatClock(elapsedSeconds))
                            .font(.system(.headline, design: .monospaced).bold())
                            .foregroundStyle(.white)
                        Text("Left: \(queue.count) · Mistakes: \(mistakes)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(mistakes > 0 ? EnforcerTheme.warning : EnforcerTheme.subtleText)
                    }
                }

                if let feedbackText {
                    HStack(spacing: 6) {
                        Image(systemName: feedbackIsError ? "xmark.octagon.fill" : "checkmark.circle.fill")
                        Text(feedbackText)
                            .font(.caption.weight(.bold))
                        Spacer()
                    }
                    .foregroundStyle(feedbackIsError ? EnforcerTheme.hot : EnforcerTheme.chill)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        (feedbackIsError ? EnforcerTheme.hot : EnforcerTheme.chill).opacity(0.16),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                }
            }
        }
    }

    private var promptHeaderLabel: String {
        let prefix: String
        switch currentQuestion?.promptKind ?? .name {
        case .name: prefix = "FIND COUNTRY"
        case .capital: prefix = "WHICH COUNTRY HAS CAPITAL"
        case .flag: prefix = "WHICH COUNTRY HAS FLAG"
        }
        return "\(prefix) · \(region.name.uppercased())"
    }

    @ViewBuilder
    private var promptDisplayView: some View {
        if let q = currentQuestion {
            switch q.promptKind {
            case .name:
                Text(q.country.name)
                    .font(.title2.bold())
                    .foregroundStyle(.white)
            case .capital:
                Text(q.country.capital ?? q.country.name)
                    .font(.title2.bold())
                    .foregroundStyle(.white)
            case .flag:
                HStack(spacing: 8) {
                    Text(q.country.flag ?? "🏳️")
                        .font(.system(size: 40))
                    if let hint = ambiguousFlagHint(for: q.country) {
                        Text(hint)
                            .font(.caption2.bold())
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.12), in: Capsule())
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
            }
        } else {
            Text("—").font(.title2.bold())
        }
    }

    private func ambiguousFlagHint(for country: MapCountry) -> String? {
        guard region.id == "world" else { return nil }
        switch country.id {
        case "ROU": return "Europe"
        case "TCD": return "Africa"
        case "MCO": return "Europe"
        case "IDN": return "Asia"
        default: return nil
        }
    }

    private func followUpOverlay(_ challenge: FollowUpChallenge) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Found \(challenge.country.name)!", systemImage: "checkmark.circle.fill")
                    .font(.caption.bold())
                    .foregroundStyle(EnforcerTheme.chill)
                Spacer()
                Text("+5 pts")
                    .font(.caption2.bold())
                    .foregroundStyle(EnforcerTheme.subtleText)
            }

            Text(
                challenge.kind == .capital
                    ? "What is the capital of \(challenge.country.name)?"
                    : "Which flag belongs to \(challenge.country.name)?"
            )
            .font(.headline.bold())
            .foregroundStyle(.white)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(challenge.options, id: \.self) { option in
                    let isWrong = wrongFollowupOptions.contains(option)
                    Button {
                        handleFollowUpPick(option, for: challenge)
                    } label: {
                        Text(option)
                            .font(challenge.kind == .flag ? .system(size: 34) : .subheadline.bold())
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: challenge.kind == .flag ? 58 : 44)
                            .padding(.horizontal, 8)
                            .background(
                                (isWrong ? EnforcerTheme.hot : Color.white).opacity(isWrong ? 0.35 : 0.14),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(isWrong ? EnforcerTheme.hot : EnforcerTheme.cardStroke, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(isWrong)
                }
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(red: 0.08, green: 0.08, blue: 0.13).opacity(0.97))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(EnforcerTheme.accentViolet.opacity(0.8), lineWidth: 1.5)
                )
        )
        .shadow(color: .black.opacity(0.75), radius: 24)
    }

    private var mapStage: some View {
        GeometryReader { geo in
            let containerSize = geo.size
            let aspect = CGFloat(region.aspect)
            let fitW = min(containerSize.width, containerSize.height / aspect)

            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(red: 0.08, green: 0.13, blue: 0.22))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(EnforcerTheme.cardStroke, lineWidth: 1)
                    )

                Canvas { ctx, size in
                    drawCountries(in: &ctx, containerSize: size)
                }
                .contentShape(Rectangle())
                .gesture(
                    SpatialTapGesture(coordinateSpace: .local)
                        .onEnded { val in
                            handleTap(at: val.location, in: containerSize)
                        }
                )
                .gesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { val in
                            guard zoom > 1.02 else { return }
                            let maxX = fitW * (zoom - 1.0) * 0.55
                            let maxY = (fitW * aspect) * (zoom - 1.0) * 0.55
                            let nx = min(maxX, max(-maxX, lastPan.width + val.translation.width))
                            let ny = min(maxY, max(-maxY, lastPan.height + val.translation.height))
                            pan = CGSize(width: nx, height: ny)
                        }
                        .onEnded { _ in
                            lastPan = pan
                        }
                )
                .simultaneousGesture(
                    MagnificationGesture()
                        .onChanged { scale in
                            zoom = max(1.0, min(12.0, lastZoom * scale))
                        }
                        .onEnded { _ in
                            lastZoom = zoom
                            if zoom <= 1.02 {
                                resetCamera()
                            }
                        }
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                VStack(spacing: 6) {
                    mapZoomButton(systemName: "plus.magnifyingglass") {
                        adjustZoom(by: 1.6)
                    }
                    mapZoomButton(systemName: "minus.magnifyingglass") {
                        adjustZoom(by: 1.0 / 1.6)
                    }
                    if zoom > 1.05 || pan != .zero {
                        mapZoomButton(systemName: "arrow.up.left.and.arrow.down.right") {
                            resetCamera()
                        }
                    }
                }
                .padding(10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func mapZoomButton(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color.white.opacity(0.2), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private var controlsFooter: some View {
        HStack(spacing: 8) {
            Text("Score: \(score) · Best: \(highScore)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(EnforcerTheme.subtleText)
            Spacer()
            Button {
                showModeSheet = true
            } label: {
                Label("Modes", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            if let onChooseContinent {
                Button("Continents", action: onChooseContinent)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            Button("Restart") {
                startNewGame()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var winCard: some View {
        GlassCard(accent: EnforcerTheme.chill) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Congratulations! You've won.")
                    .font(.title.bold())
                    .foregroundStyle(.white)

                Text(region.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(EnforcerTheme.accentViolet)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Mistakes: \(mistakes)")
                    Text("Time: \(formatLongDuration(elapsedSeconds))")
                    Text("Score: \(score)")
                    Text("High score: \(highScore)")
                    Text("Countries left: 0")
                }
                .font(.headline)
                .foregroundStyle(.white.opacity(0.92))

                if loggedWinToBrain {
                    Label("Logged to Brain Countries notepad & checked off daily habit", systemImage: "checkmark.seal.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(EnforcerTheme.chill)
                }

                HStack(spacing: 10) {
                    Spacer()
                    if let onChooseContinent {
                        Button("Continents", action: onChooseContinent)
                            .buttonStyle(.bordered)
                    }
                    Button("Try Again") {
                        startNewGame()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(EnforcerTheme.accentViolet)
                    Spacer()
                }
                .padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Vector Drawing & Hit Testing

    private func mapRect(in containerSize: CGSize) -> CGRect {
        let aspect = CGFloat(region.aspect)
        let fitW = min(containerSize.width, containerSize.height / aspect)
        let mapW = fitW * zoom
        let mapH = fitW * aspect * zoom
        let ox = (containerSize.width - mapW) * 0.5 + pan.width
        let oy = (containerSize.height - mapH) * 0.5 + pan.height
        return CGRect(x: ox, y: oy, width: mapW, height: mapH)
    }

    private func drawCountries(in ctx: inout GraphicsContext, containerSize: CGSize) {
        let rect = mapRect(in: containerSize)
        let strokeColor = Color(red: 0.08, green: 0.13, blue: 0.22)
        let strokeWidth: CGFloat = region.id == "world" ? 0.65 : 0.85

        for country in countries {
            let fillColor = countryFillColor(for: country.id)
            var combined = Path()
            for ring in country.polygons where ring.count >= 3 {
                combined.move(to: CGPoint(
                    x: rect.minX + ring[0][0] * rect.width,
                    y: rect.minY + ring[0][1] * rect.height
                ))
                for pt in ring.dropFirst() {
                    combined.addLine(to: CGPoint(
                        x: rect.minX + pt[0] * rect.width,
                        y: rect.minY + pt[1] * rect.height
                    ))
                }
                combined.closeSubpath()
            }
            ctx.fill(combined, with: .color(fillColor))
            ctx.stroke(combined, with: .color(strokeColor), lineWidth: strokeWidth)
        }

        let dotRadius: CGFloat = region.id == "world" ? 3.5 : 5.0
        for country in countries where country.isTiny {
            let cx = rect.minX + country.center[0] * rect.width
            let cy = rect.minY + country.center[1] * rect.height
            let dotRect = CGRect(x: cx - dotRadius, y: cy - dotRadius, width: dotRadius * 2, height: dotRadius * 2)
            let circle = Path(ellipseIn: dotRect)
            let fill = countryFillColor(for: country.id)
            ctx.fill(circle, with: .color(fill))
            ctx.stroke(circle, with: .color(.white.opacity(0.9)), lineWidth: 1.0)
        }
    }

    private func countryFillColor(for id: String) -> Color {
        if wrongFlashID == id {
            return EnforcerTheme.hot
        }
        if solvedIDs.contains(id) {
            return EnforcerTheme.chill
        }
        return Color(red: 0.78, green: 0.82, blue: 0.88).opacity(0.86)
    }

    private func handleTap(at point: CGPoint, in containerSize: CGSize) {
        guard !hasWon, activeFollowup == nil, let q = currentQuestion,
              let tapped = hitTestCountry(at: point, in: containerSize)
        else { return }

        let target = q.country
        if tapped.id == target.id {
            solvedIDs.insert(target.id)
            score += 10
            feedbackIsError = false
            feedbackText = "Correct — \(target.flag ?? "") \(target.name) (\(target.capital ?? ""))!"
            triggerHaptic(success: true)

            queue.removeFirst()

            var followups: [FollowUpChallenge] = []
            if settings.askCapitalAfter && q.promptKind != .capital,
               let cap = target.capital, !cap.isEmpty {
                followups.append(buildFollowUp(country: target, kind: .capital, correct: cap))
            }
            if settings.askFlagAfter && q.promptKind != .flag,
               let flg = target.flag, !flg.isEmpty {
                followups.append(buildFollowUp(country: target, kind: .flag, correct: flg))
            }

            if !followups.isEmpty {
                wrongFollowupOptions = []
                pendingFollowups = followups
            } else if queue.isEmpty {
                finishGame()
            }
        } else if solvedIDs.contains(tapped.id) {
            feedbackIsError = false
            feedbackText = "Already found \(tapped.name)."
        } else {
            mistakes += 1
            score = max(0, score - 10)
            wrongFlashID = tapped.id
            feedbackIsError = true
            let lookingForLabel: String
            switch q.promptKind {
            case .name: lookingForLabel = q.country.name
            case .capital: lookingForLabel = q.country.capital ?? q.country.name
            case .flag: lookingForLabel = q.country.flag ?? q.country.name
            }
            feedbackText = "Wrong! That was \(tapped.name) — keep looking for \(lookingForLabel)."
            triggerHaptic(success: false)

            let flashed = tapped.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
                if wrongFlashID == flashed {
                    wrongFlashID = nil
                }
            }
        }
    }

    private func buildFollowUp(country: MapCountry, kind: FollowUpChallenge.Kind, correct: String) -> FollowUpChallenge {
        let pool: [String] = countries.compactMap { c -> String? in
            guard c.id != country.id else { return nil }
            let val = kind == .capital ? c.capital : c.flag
            guard let v = val, !v.isEmpty, v != correct else { return nil }
            return v
        }
        var uniqueDistractors: [String] = []
        for item in pool.shuffled() where !uniqueDistractors.contains(item) {
            uniqueDistractors.append(item)
            if uniqueDistractors.count == 3 { break }
        }
        let choices = ([correct] + uniqueDistractors).shuffled()
        return FollowUpChallenge(country: country, kind: kind, options: choices, correctAnswer: correct)
    }

    private func handleFollowUpPick(_ picked: String, for challenge: FollowUpChallenge) {
        if picked == challenge.correctAnswer {
            score += 5
            wrongFollowupOptions = []
            feedbackIsError = false
            feedbackText = "Nice! \(challenge.country.flag ?? "") \(challenge.country.name) — \(challenge.correctAnswer)"
            triggerHaptic(success: true)
            pendingFollowups.removeFirst()
            if pendingFollowups.isEmpty && queue.isEmpty {
                finishGame()
            }
        } else {
            mistakes += 1
            score = max(0, score - 5)
            wrongFollowupOptions.insert(picked)
            triggerHaptic(success: false)
        }
    }

    private func hitTestCountry(at point: CGPoint, in containerSize: CGSize) -> MapCountry? {
        let rect = mapRect(in: containerSize)

        let hitRadius: CGFloat = region.id == "world" ? 13.0 : 16.0
        var bestTiny: (country: MapCountry, dist: CGFloat)?
        for country in countries where country.isTiny {
            let dx = rect.minX + CGFloat(country.center[0]) * rect.width - point.x
            let dy = rect.minY + CGFloat(country.center[1]) * rect.height - point.y
            let dist = hypot(dx, dy)
            if dist <= hitRadius {
                if bestTiny == nil || dist < bestTiny!.dist {
                    bestTiny = (country, dist)
                }
            }
        }
        if let hit = bestTiny {
            return hit.country
        }

        let nx = (point.x - rect.minX) / rect.width
        let ny = (point.y - rect.minY) / rect.height
        for country in countries {
            for ring in country.polygons where pointInPolygon(x: nx, y: ny, ring: ring) {
                return country
            }
        }
        return nil
    }

    private func pointInPolygon(x: CGFloat, y: CGFloat, ring: [[Double]]) -> Bool {
        guard ring.count >= 3 else { return false }
        var inside = false
        var j = ring.count - 1
        for i in 0..<ring.count {
            let xi = CGFloat(ring[i][0]), yi = CGFloat(ring[i][1])
            let xj = CGFloat(ring[j][0]), yj = CGFloat(ring[j][1])
            let intersect = ((yi > y) != (yj > y)) &&
                (x < (xj - xi) * (y - yi) / ((yj - yi) == 0 ? 1e-9 : (yj - yi)) + xi)
            if intersect { inside.toggle() }
            j = i
        }
        return inside
    }

    // MARK: - Game Lifecycle

    private func pickPromptKind(for country: MapCountry) -> MapPromptKind {
        let allowed = settings.activePromptKinds.filter { kind in
            switch kind {
            case .name: return true
            case .capital: return !(country.capital ?? "").isEmpty
            case .flag: return !(country.flag ?? "").isEmpty
            }
        }
        return (allowed.isEmpty ? [.name] : allowed).randomElement() ?? .name
    }

    private func retargetRemainingPrompts() {
        for idx in queue.indices {
            queue[idx].promptKind = pickPromptKind(for: queue[idx].country)
        }
    }

    private func startNewGame() {
        queue = countries.shuffled().map { c in
            MapQuizQuestion(country: c, promptKind: pickPromptKind(for: c))
        }
        solvedIDs = []
        pendingFollowups = []
        wrongFollowupOptions = []
        wrongFlashID = nil
        feedbackText = nil
        feedbackIsError = false
        mistakes = 0
        score = 0
        elapsedSeconds = 0
        hasWon = false
        loggedWinToBrain = false
        resetCamera()
    }

    private func finishGame() {
        hasWon = true
        if score > highScore {
            highScore = score
            UserDefaults.standard.set(highScore, forKey: region.highScoreKey)
        }
        Task {
            await store.logCountries("\(region.name) Map Quiz won: Score \(score), \(mistakes) mistakes, \(formatLongDuration(elapsedSeconds))")
            loggedWinToBrain = store.isConnected
        }
    }

    private func adjustZoom(by factor: CGFloat) {
        withAnimation(.easeOut(duration: 0.18)) {
            zoom = max(1.0, min(12.0, zoom * factor))
            lastZoom = zoom
            if zoom <= 1.02 {
                zoom = 1.0
                lastZoom = 1.0
                pan = .zero
                lastPan = .zero
            }
        }
    }

    private func resetCamera() {
        withAnimation(.easeOut(duration: 0.18)) {
            zoom = 1.0
            lastZoom = 1.0
            pan = .zero
            lastPan = .zero
        }
    }

    private func triggerHaptic(success: Bool) {
        #if os(iOS)
        let gen = UINotificationFeedbackGenerator()
        gen.notificationOccurred(success ? .success : .error)
        #endif
    }

    private func formatClock(_ secs: Int) -> String {
        String(format: "%d:%02d", secs / 60, secs % 60)
    }

    private func formatLongDuration(_ secs: Int) -> String {
        let m = secs / 60
        let s = secs % 60
        let mLabel = m == 1 ? "minute" : "minutes"
        let sLabel = s == 1 ? "second" : "seconds"
        return "\(m) \(mLabel) and \(s) \(sLabel)"
    }
}
