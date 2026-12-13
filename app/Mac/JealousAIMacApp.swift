import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct JealousAIMacApp: App {
    @StateObject private var store = BrainStore()
    @StateObject private var monitor = MacActivityMonitor()
    @StateObject private var notifier = MacNotificationEngine()
    @StateObject private var hubServer = LocalHubServer()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window(AppBrand.displayName, id: "main-dashboard") {
            MacRootView(store: store, monitor: monitor, notifier: notifier, hubServer: hubServer)
                .frame(minWidth: 820, minHeight: 620)
                .onAppear {
                    monitor.onRoast = { title, body in
                        notifier.notify(title: title, body: body)
                    }
                    store.onMacAlert = { alert in
                        notifier.notify(title: alert.title, body: alert.body)
                    }
                    store.startAutoRefresh(interval: 15)
                    monitor.start(store: store)
                    if store.backendMode == .standalone && store.zeroSyncMode == .macHubHost && !hubServer.isRunning {
                        hubServer.start(store: store)
                    }
                    if store.backendMode == .standalone && store.hasCompletedOnboarding {
                        store.scheduleDailyLocalReminders(swimEnabled: store.localEngine.state.swimScheduleEnabled)
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)

        MenuBarExtra {
            MacMenuBarPopover(store: store, monitor: monitor, hubServer: hubServer) {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main-dashboard")
            }
            .frame(width: 340)
        } label: {
            let mood = store.dashboard?.mood ?? 0
            let doghouse = store.dashboard?.doghouse ?? false
            HStack(spacing: 4) {
                Image(systemName: doghouse ? "flame.fill" : "eye.fill")
                Text(store.isConnected ? "\(mood)" : "--")
            }
        }
        .menuBarExtraStyle(.window)
    }
}

struct MacMenuBarPopover: View {
    @ObservedObject var store: BrainStore
    @ObservedObject var monitor: MacActivityMonitor
    @ObservedObject var hubServer: LocalHubServer
    let onOpenWindow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                CoachAvatarView(
                    urlString: store.avatarURL,
                    size: 38,
                    borderColor: EnforcerTheme.moodColor(
                        for: store.dashboard?.mood ?? 15,
                        doghouse: store.dashboard?.doghouse ?? false
                    )
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(AppBrand.displayName)
                        .font(.headline.bold())
                    Text(monitor.statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let dash = store.dashboard {
                    Text("\(dash.mood)/100")
                        .font(.system(size: 18, weight: .black, design: .rounded))
                        .foregroundStyle(EnforcerTheme.moodColor(for: dash.mood, doghouse: dash.doghouse))
                }
            }

            if let dash = store.dashboard {
                if dash.doghouse {
                    Text("DOGHOUSE MODE ACTIVE — send photo proof!")
                        .font(.caption.bold())
                        .foregroundStyle(EnforcerTheme.menace)
                }

                let pending = dash.mustHabits.filter { !$0.done }
                Text("Remaining MUSTs: \(pending.isEmpty ? "All done!" : pending.map(\.label).joined(separator: ", "))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            if hubServer.isRunning {
                Text("Sync Hub: \(hubServer.reachableURLs.first ?? "port \(hubServer.port)")")
                    .font(.caption2.monospaced())
                    .foregroundStyle(EnforcerTheme.chill)
            }

            Divider()

            Toggle("Mac Distraction Monitor (Read-Only)", isOn: $monitor.isEnabled)
                .font(.caption)

            HStack {
                Button("Open Full Dashboard") {
                    onOpenWindow()
                }
                .buttonStyle(.borderedProminent)
                .tint(EnforcerTheme.accentViolet)

                Spacer()

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .font(.caption)
            }
        }
        .padding(14)
    }
}

enum MacTab: String, CaseIterable, Identifiable {
    case today = "Today"
    case progress = "Progress & Plans"
    case ledger = "Wins & Catastrophes"
    case chat = "AI Chat & Proof"
    case worldCountries = "World's Countries"
    case wordle = "Wordle"
    case settings = "Settings"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .today: return "flame.fill"
        case .progress: return "chart.line.uptrend.xyaxis"
        case .ledger: return "list.bullet.rectangle.portrait.fill"
        case .chat: return "bubble.left.and.exclamationmark.bubble.right.fill"
        case .worldCountries: return "globe.europe.africa.fill"
        case .wordle: return "gamecontroller.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

struct MacRootView: View {
    @ObservedObject var store: BrainStore
    @ObservedObject var monitor: MacActivityMonitor
    @ObservedObject var notifier: MacNotificationEngine
    @ObservedObject var hubServer: LocalHubServer
    @State private var selectedTab: MacTab = .today
    @State private var proofCaption = ""
    @State private var pendingProofImage: Data?

    var body: some View {
        NavigationSplitView {
            List(MacTab.allCases, selection: $selectedTab) { tab in
                Label(tab.rawValue, systemImage: tab.icon)
                    .tag(tab)
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Divider()
                    HStack(spacing: 6) {
                        Circle()
                            .fill(store.isConnected ? EnforcerTheme.chill : EnforcerTheme.hot)
                            .frame(width: 7, height: 7)
                        Text(store.backendMode == .standalone ? "Zero-Server Live" : (store.isConnected ? "Connected" : "Offline"))
                            .font(.caption2.bold())
                        Spacer()
                        Button {
                            Task { await store.refresh() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption2)
                        }
                        .buttonStyle(.plain)
                    }
                    Text(monitor.statusText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .padding(12)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220)
        } detail: {
            ZStack {
                LinearGradient(
                    colors: [EnforcerTheme.bgTop, EnforcerTheme.bgBottom],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                switch selectedTab {
                case .today:
                    DashboardView(store: store)
                case .progress:
                    ProgressLogsView(store: store)
                case .ledger:
                    LedgerView(store: store)
                case .chat:
                    ChatAndProofView(
                        store: store,
                        proofCaption: $proofCaption,
                        pendingProofImage: $pendingProofImage,
                        onPickLibrary: { pickMacImage() }
                    )
                case .worldCountries:
                    WorldCountriesView(store: store, includeWordleTab: false)
                case .wordle:
                    WordleView()
                case .settings:
                    SettingsView(
                        store: store,
                        extraContent: AnyView(macMonitorAndHubCard),
                        onOpenOnboarding: { step in store.openSetup(atStep: step) }
                    )
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: Binding(
            get: { !store.hasCompletedOnboarding || store.showOnboardingSheet },
            set: { val in
                if !val {
                    store.showOnboardingSheet = false
                    store.hasCompletedOnboarding = true
                }
            }
        )) {
            OnboardingWizardView(
                store: store,
                onStartMacHub: {
                    store.zeroSyncMode = .macHubHost
                    hubServer.start(store: store)
                },
                macHubURLs: hubServer.reachableURLs
            )
            .frame(minWidth: 560, minHeight: 620)
        }
    }

    private var macMonitorAndHubCard: some View {
        VStack(spacing: 14) {
            if store.backendMode == .standalone {
                GlassCard(accent: hubServer.isRunning ? EnforcerTheme.chill.opacity(0.6) : nil) {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(
                            title: "Share Progress With Other Devices",
                            icon: "wifi.router",
                            trailing: hubServer.statusMessage
                        )
                        Toggle(
                            "Allow my iPhone / iPad to sync live with this Mac over Wi-Fi",
                            isOn: Binding(
                                get: { hubServer.isRunning },
                                set: { enable in
                                    if enable {
                                        store.zeroSyncMode = .macHubHost
                                        hubServer.start(store: store)
                                    } else {
                                        hubServer.stop()
                                        if store.zeroSyncMode == .macHubHost {
                                            store.zeroSyncMode = .singleDevice
                                        }
                                    }
                                }
                            )
                        )
                        if !hubServer.reachableURLs.isEmpty {
                            Text("Paste any URL into other devices (or use Wi-Fi Bonjour scan):")
                                .font(.caption2)
                                .foregroundStyle(EnforcerTheme.subtleText)
                            ForEach(hubServer.reachableURLs, id: \.self) { url in
                                Text(url)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(EnforcerTheme.chill)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }

            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(
                        title: "Mac Snitch (Native Read-Only)",
                        icon: "macbook",
                        trailing: monitor.isEnabled ? "Active" : "Paused"
                    )
                    Toggle("Monitor distracting websites/apps (zero killing)", isOn: $monitor.isEnabled)
                    Toggle("Flag ALL YouTube (not just Shorts)", isOn: $monitor.trackAllYouTube)
                    Toggle("Native macOS Roast Notifications", isOn: $notifier.notificationsEnabled)
                    HStack {
                        Button("Test Mac Notification") {
                            notifier.notify(
                                title: "\(AppBrand.displayName) · Mood \(store.dashboard?.mood ?? 15)/100",
                                body: "Close the distractions and finish your daily habits."
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(EnforcerTheme.accentViolet)
                        Spacer()
                    }
                    HStack {
                        Image(systemName: monitor.hasAccessibility ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(monitor.hasAccessibility ? EnforcerTheme.chill : EnforcerTheme.warning)
                        Text(monitor.hasAccessibility ? "Accessibility permission granted" : "Grant Accessibility for window title reading")
                            .font(.caption)
                        Spacer()
                        if !monitor.hasAccessibility {
                            Button("Grant Access") {
                                monitor.requestAccessibilityPrompt()
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
        }
    }

    private func pickMacImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) {
            pendingProofImage = data
        }
    }
}
