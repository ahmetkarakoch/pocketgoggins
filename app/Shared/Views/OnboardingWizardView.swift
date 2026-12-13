import SwiftUI

struct OnboardingWizardView: View {
    @ObservedObject var store: BrainStore
    @StateObject private var discovery = HubDiscoveryManager()
    var onStartMacHub: (() -> Void)? = nil
    var macHubURLs: [String] = []

    @Environment(\.openURL) private var openURL
    @State private var step = 0
    @State private var showSkipNotice = false

    @State private var routinePromptText = ""
    @State private var aiPlanStatus: String?
    @State private var aiPlanOk = false
    @State private var isBuildingAIPlan = false

    @State private var draftMustHabits: [String] = []
    @State private var newMustDraft = ""
    @State private var draftRoutines: [RecurringRoutineItem] = []
    @State private var newRoutineTitle = ""
    @State private var newRoutineWeekdays: Set<Int> = []
    @State private var newRoutineTimeNote = ""
    @State private var newRoutineCheckHour = 10

    @State private var workoutTrackingEnabled = true
    @State private var workoutSplitsInput = "Push, Pull, Legs, Rest"
    @State private var weightTrackingEnabled = false
    @State private var weightGoalInput = "80 kg"
    @State private var draftBankHabits: [String] = []
    @State private var draftRoutineSummary = ""
    @State private var checkinEnabled = true
    @State private var checkinHours: [Int] = [10, 14, 18, 21]
    @State private var quietStartHour = 22
    @State private var quietEndHour = 8
    @State private var quietSilencesDistractions = false

    @State private var key1Status: String?
    @State private var key1Ok = false
    @State private var key2Status: String?
    @State private var key2Ok = false
    @State private var isTestingKey = false

    @State private var gistStatus: String?
    @State private var hubTestStatus: String?
    @State private var isTestingHub = false

    private let totalSteps = 6

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [EnforcerTheme.bgTop, EnforcerTheme.bgBottom],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                VStack(spacing: 14) {
                    progressHeader
                        .padding(.horizontal, 16)
                        .padding(.top, 10)

                    ScrollView {
                        VStack(spacing: 14) {
                            switch step {
                            case 0: stepUserGuideOverview
                            case 1: stepChooseSetup
                            case 2: stepMultiDeviceSync
                            case 3: stepGeminiKeysGuide
                            case 4: stepShortcutsAndGuardGuide
                            default: stepGoalsAndFinish
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 16)
                    }
                    .scrollDismissesKeyboard(.interactively)

                    footerControls
                        .padding(.horizontal, 16)
                        .padding(.bottom, 14)
                }
            }
            .navigationTitle("Pocket Goggins Guide & Setup")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { dismissKeyboard() }
                        .fontWeight(.semibold)
                }
            }
            #endif
        }
        .preferredColorScheme(.dark)
        .onAppear {
            step = max(0, min(totalSteps - 1, store.onboardingRequestedStep))
            loadGoalDraftsFromStore()
        }
        .onDisappear {
            discovery.stopScan()
        }
        .alert("Explore Now, Finish Anytime", isPresented: $showSkipNotice) {
            Button("Got It — Let Me Look Around") {
                dismissKeyboard()
                store.hasCompletedOnboarding = true
                store.showOnboardingSheet = false
            }
            Button("Keep Setting Up", role: .cancel) {}
        } message: {
            Text("You can browse Habits, Logs, World's Countries, and Wordle right away. Until you add a free Google Gemini API key (or link to a host Mac), AI Chat, smart roasts, and Photo Proof won't respond yet — you'll see a 'Finish Setup' reminder at the top of Today whenever you're ready.")
        }
    }

    // MARK: - Progress Bar

    private var progressHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("STEP \(step + 1) OF \(totalSteps)")
                    .font(.caption.bold())
                    .foregroundStyle(EnforcerTheme.accentViolet)
                Spacer()
                Button("Skip for Now") {
                    dismissKeyboard()
                    if store.setupReminderText != nil {
                        showSkipNotice = true
                    } else {
                        store.hasCompletedOnboarding = true
                        store.showOnboardingSheet = false
                    }
                }
                .font(.caption.bold())
                .buttonStyle(.plain)
                .foregroundStyle(EnforcerTheme.subtleText)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.1))
                    Capsule()
                        .fill(EnforcerTheme.accentViolet)
                        .frame(width: geo.size.width * CGFloat(step + 1) / CGFloat(totalSteps))
                        .animation(.easeOut(duration: 0.2), value: step)
                }
            }
            .frame(height: 6)
        }
    }

    // MARK: - Step 0: Plain-English User Guide

    private var stepUserGuideOverview: some View {
        VStack(spacing: 14) {
            GlassCard(accent: EnforcerTheme.accentViolet) {
                HStack(spacing: 14) {
                    CoachAvatarView(urlString: store.avatarURL, size: 58)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Welcome to \(AppBrand.displayName)")
                            .font(.headline.bold())
                            .foregroundStyle(.white)
                        Text("Think of this app as a strict older brother in your pocket that calls you out when you doomscroll instead of getting things done.")
                            .font(.caption)
                            .foregroundStyle(EnforcerTheme.subtleText)
                    }
                }
            }

            GlassCard {
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "How The App Works", icon: "book.fill")

                    guideRow(
                        icon: "flame.fill",
                        color: EnforcerTheme.hot,
                        title: "1. The Mood Meter (0 to 100)",
                        detail: "Starts calm at 15. Every time you open a distracting app, your Mood spikes. Staying focused and checking off real habits brings it back down."
                    )
                    guideRow(
                        icon: "checklist",
                        color: EnforcerTheme.accentViolet,
                        title: "2. Everyday MUSTs & Today's Task",
                        detail: "Your 'Today' tab holds your non-negotiable daily habits (Reading, Studying, Weight, Geography) plus 1 unique task each day."
                    )
                    guideRow(
                        icon: "camera.viewfinder",
                        color: EnforcerTheme.menace,
                        title: "3. Doghouse Mode & Photo Proof",
                        detail: "If your Mood hits 85+, you enter Doghouse Mode. Snap a live photo of real work (desk, book, gym, scale) in 'Chat & Proof' so the AI verifies it and drops your Mood."
                    )
                    guideRow(
                        icon: "bubble.left.and.bubble.right.fill",
                        color: EnforcerTheme.chill,
                        title: "4. Just Talk Naturally",
                        detail: "You don't need special commands. Text the AI right inside 'Chat & Proof' ('I weighed 84.5 kg', 'Finished reading') and it updates your checklist. If you run the optional Self-Hosted Docker server, you can also chat over a 24/7 Telegram bot."
                    )
                    guideRow(
                        icon: "globe.europe.africa.fill",
                        color: EnforcerTheme.warning,
                        title: "5. Offline Brain Breaks",
                        detail: "The 'World's Countries' tab lets you practice every continent map quiz + Wordle — and beating a map automatically logs your progress."
                    )
                }
            }
        }
    }

    private func guideRow(icon: String, color: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(color)
                .frame(width: 26)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(EnforcerTheme.subtleText)
            }
        }
    }

    // MARK: - Step 1: Plain-English Setup Choice

    private var stepChooseSetup: some View {
        VStack(spacing: 14) {
            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Name This Device", icon: "iphone")
                    Text("Helpful if you later connect a phone, iPad, or Mac together.")
                        .font(.caption)
                        .foregroundStyle(EnforcerTheme.subtleText)
                    TextField("e.g., My iPhone / Study Mac", text: $store.deviceName)
                        .textFieldStyle(.roundedBorder)
                }
            }

            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "How Do You Want to Run It?", icon: "slider.horizontal.3")
                    ForEach(BrainBackendMode.allCases) { mode in
                        let selected = store.backendMode == mode
                        Button {
                            store.backendMode = mode
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected ? EnforcerTheme.chill : EnforcerTheme.subtleText)
                                    .padding(.top, 2)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(mode.displayName)
                                        .font(.subheadline.bold())
                                        .foregroundStyle(.white)
                                    Text(modePlainDescription(mode))
                                        .font(.caption2)
                                        .foregroundStyle(EnforcerTheme.subtleText)
                                        .multilineTextAlignment(.leading)
                                }
                                Spacer()
                            }
                            .padding(10)
                            .background(
                                selected ? EnforcerTheme.accentViolet.opacity(0.18) : Color.white.opacity(0.04),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func modePlainDescription(_ mode: BrainBackendMode) -> String {
        switch mode {
        case .standalone:
            return "Everything runs right inside this app using your own free Google Gemini key — no extra server needed. Still lets you sync with other devices if you want."
        case .localHub:
            return "Already set up \(AppBrand.displayName) on your Mac? Pick this to automatically share all habits, Mood, and progress with that Mac."
        case .homeServer:
            return "Only if you run your own always-on Python/Docker server (`brain/`) for a 24/7 Telegram bot or custom home automations."
        }
    }

    private func secretWarningBanner(_ extraNote: String? = nil) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.shield.fill")
                .font(.subheadline)
                .foregroundStyle(EnforcerTheme.hot)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text("KEEP ALL API KEYS & TOKENS SECRET")
                    .font(.caption2.bold())
                    .foregroundStyle(EnforcerTheme.hot)
                Text(extraNote ?? "Never share, screenshot, upload, or distribute your Gemini keys, Telegram Bot Token, `.env` file, or GitHub token. Anyone who sees them can burn your quota or hijack your bot.")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.88))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(EnforcerTheme.hot.opacity(0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(EnforcerTheme.hot.opacity(0.45), lineWidth: 1)
                )
        )
    }

    private func numberedStep(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(number).")
                .font(.caption.bold())
                .foregroundStyle(EnforcerTheme.accentViolet)
                .frame(width: 18, alignment: .leading)
            Text(text)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.9))
                .textSelection(.enabled)
        }
    }

    // MARK: - Step 2: Multi-Device Sync

    private var stepMultiDeviceSync: some View {
        VStack(spacing: 14) {
            if store.backendMode == .standalone {
                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Using One Device or Multiple?", icon: "laptopcomputer.and.iphone")
                        Text("You can start on one device right now and add phones, iPads, or Macs anytime later.")
                            .font(.caption)
                            .foregroundStyle(EnforcerTheme.subtleText)

                        Picker("Sync Option", selection: $store.zeroSyncMode) {
                            Text("Just This Device").tag(ZeroServerSyncMode.singleDevice)
                            Text("Sync Anywhere (GitHub)").tag(ZeroServerSyncMode.gistCloud)
                            #if os(macOS)
                            Text("Share With My Phone").tag(ZeroServerSyncMode.macHubHost)
                            #endif
                        }
                        .pickerStyle(.segmented)

                        if store.zeroSyncMode == .singleDevice {
                            Text("Simplest option: everything saves safely right on this device. No extra logins required.")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.85))
                        } else if store.zeroSyncMode == .macHubHost {
                            Text("Keep this Mac app open and any iPhone/iPad on the same Wi-Fi (or Tailscale) can connect automatically — zero technical setup.")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.85))
                            Button("Turn On Mac Sharing Now") {
                                onStartMacHub?()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(EnforcerTheme.accentViolet)

                            if !macHubURLs.isEmpty {
                                Text("Addresses for your other devices:")
                                    .font(.caption2.bold())
                                    .foregroundStyle(EnforcerTheme.chill)
                                ForEach(macHubURLs, id: \.self) { url in
                                    Text(url)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.white)
                                        .textSelection(.enabled)
                                }
                            }
                        } else if store.zeroSyncMode == .gistCloud {
                            Text("Great if you have 2+ phones/iPads or no Mac: store a private sync file on a free GitHub account so every device updates automatically from anywhere.")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.85))
                            Text("1. Tap the button below to create a quick GitHub token (keep the 'gist' box checked).\n2. Paste the token here.\n3. On your 1st device tap 'Create Sync File'. On your 2nd device, paste that same Sync ID.")
                                .font(.caption2)
                                .foregroundStyle(EnforcerTheme.subtleText)

                            Button("Open GitHub Token Page") {
                                if let u = URL(string: "https://github.com/settings/tokens/new?scopes=gist&description=PocketGogginsSync") {
                                    openURL(u)
                                }
                            }
                            .buttonStyle(.bordered)

                            SecureField("Paste GitHub token (optional — can skip)", text: $store.githubToken)
                                .textFieldStyle(.roundedBorder)

                            secretWarningBanner("Keep your GitHub token strictly private — never share it or post screenshots showing it.")

                            HStack {
                                TextField("Sync ID (auto-filled on 1st device)", text: $store.gistId)
                                    .textFieldStyle(.roundedBorder)
                                Button("Create Sync File") {
                                    Task {
                                        let res = await store.gistSync.createPrivateGist(token: store.githubToken, initialState: store.localEngine.state)
                                        if let gid = res.gistId {
                                            store.gistId = gid
                                        }
                                        gistStatus = res.detail
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(EnforcerTheme.accentViolet)
                                .disabled(store.githubToken.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                            if let gistStatus {
                                Text(gistStatus)
                                    .font(.caption2)
                                    .foregroundStyle(store.gistId.isEmpty ? EnforcerTheme.hot : EnforcerTheme.chill)
                            }
                        }
                    }
                }
            } else if store.backendMode == .localHub {
                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Link to Your Mac", icon: "wifi")
                        Text("Open \(AppBrand.displayName) on your Mac and turn on 'Share With My Phone', then tap Scan below.")
                            .font(.caption)
                            .foregroundStyle(EnforcerTheme.subtleText)

                        HStack {
                            Button(discovery.isScanning ? "Scanning Wi-Fi..." : "Find My Mac Nearby") {
                                discovery.startScan()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(EnforcerTheme.accentViolet)

                            if discovery.isScanning {
                                ProgressView().controlSize(.small)
                            }
                        }

                        ForEach(discovery.hubs) { hub in
                            Button {
                                Task {
                                    if let urlStr = await discovery.resolveHostAndPort(hub.endpoint) {
                                        store.serverURL = urlStr
                                        await testRemoteHub()
                                    }
                                }
                            } label: {
                                HStack {
                                    Image(systemName: "desktopcomputer")
                                    Text("Connect to \(hub.name)")
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                }
                                .padding(10)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }

                        TextField("Or type Mac address (e.g. http://192.168.1.25:8765)", text: $store.serverURL)
                            .textFieldStyle(.roundedBorder)
                        HStack {
                            Button("Test Connection") {
                                Task { await testRemoteHub() }
                            }
                            .buttonStyle(.bordered)
                            if isTestingHub { ProgressView().controlSize(.small) }
                        }
                        if let hubTestStatus {
                            Text(hubTestStatus)
                                .font(.caption2)
                                .foregroundStyle(store.isConnected ? EnforcerTheme.chill : EnforcerTheme.warning)
                        }
                    }
                }
            } else {
                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Self-Hosted Server (Advanced)", icon: "server.rack")
                        Text("Where does `brain/` come from? Download or `git clone` the \(AppBrand.displayName) repository onto the Mac/PC/Linux machine you want running 24/7 — the `brain/` folder is inside that repo.")
                            .font(.caption)
                            .foregroundStyle(EnforcerTheme.subtleText)
                        TextField("http://YOUR-SERVER-IP:8000", text: $store.serverURL)
                            .textFieldStyle(.roundedBorder)
                        Button("Test Server Connection") {
                            Task { await testRemoteHub() }
                        }
                        .buttonStyle(.borderedProminent)
                        if let hubTestStatus {
                            Text(hubTestStatus).font(.caption2)
                        }
                    }
                }

                GlassCard(accent: EnforcerTheme.accentViolet.opacity(0.6)) {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Docker + Telegram Bot Setup Guide", icon: "paperplane.fill")
                        Text("You do NOT need this if you chose Zero-Server (This Device Only) mode. If you want a 24/7 Telegram bot + Docker backend, follow these steps in order:")
                            .font(.caption)
                            .foregroundStyle(EnforcerTheme.subtleText)

                        numberedStep(1, "Install Docker: Download and open Docker Desktop (Mac/Windows) or Docker Engine (Linux) on the computer staying powered on 24/7.")
                        numberedStep(2, "Create your Telegram Bot: Open Telegram, message `@BotFather`, send `/newbot`, pick a name and username ending in `bot`, and copy the HTTP API Bot Token (`123456:ABC...`).")
                        numberedStep(3, "Download the \(AppBrand.displayName) GitHub repo onto that computer, open Terminal inside its `brain/` folder, and run `cp .env.example .env`. Open `.env` and paste your `TELEGRAM_TOKEN` and Google `GEMINI_API_KEY` (leave `ALLOWED_USER_ID=` blank for a moment).")
                        numberedStep(4, "Start Docker: Inside `brain/` run `docker compose up -d --build` (check it started cleanly with `docker compose logs -f`).")
                        numberedStep(5, "Lock the bot to YOU: Open your own new bot in Telegram and send `/myid`. Copy the numeric ID it replies with into `ALLOWED_USER_ID=` in `.env`, then run `docker compose up -d --force-recreate`. (See `brain/RUNBOOK.md` in the repo for full server commands.)")

                        HStack(spacing: 10) {
                            Button {
                                if let url = URL(string: "https://t.me/BotFather") {
                                    openURL(url)
                                }
                            } label: {
                                Label("Open @BotFather", systemImage: "arrow.up.right.square")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(EnforcerTheme.accentViolet)

                            #if os(macOS)
                            Button {
                                if let url = URL(string: "https://www.docker.com/products/docker-desktop/") {
                                    openURL(url)
                                }
                            } label: {
                                Label("Get Docker Desktop", systemImage: "shippingbox.fill")
                            }
                            .buttonStyle(.bordered)
                            #endif
                        }

                        secretWarningBanner()
                    }
                }
            }
        }
    }

    // MARK: - Step 3: Gemini API Keys

    private var stepGeminiKeysGuide: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Connect Google Gemini AI", icon: "sparkles")

                if store.backendMode != .standalone {
                    Text("Your Mac or Home Server already handles the AI connection — you can move right to the next step.")
                        .font(.caption)
                        .foregroundStyle(EnforcerTheme.chill)
                } else {
                    Text("Pocket Goggins doesn't charge a monthly fee because it connects straight to Google's free AI Studio using your own personal key.")
                        .font(.caption)
                        .foregroundStyle(EnforcerTheme.subtleText)

                    Text("How to get your free key in ~30 seconds:\n1. Tap 'Get Free Gemini Key' below and sign in with Google.\n2. Click 'Create API Key' → copy the code (starts with AIza...).\n3. Paste it below and tap Check.")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.9))

                    Button {
                        if let u = URL(string: "https://aistudio.google.com/app/apikey") {
                            openURL(u)
                        }
                    } label: {
                        Label("Get Free Gemini Key (Google AI Studio)", systemImage: "arrow.up.right.square.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(EnforcerTheme.accentViolet)

                    Text("Don't have a key handy right now? You can leave this blank and add it later in Settings (Habits, Maps & Wordle still work without it).")
                        .font(.caption2)
                        .foregroundStyle(EnforcerTheme.warning)

                    secretWarningBanner()

                    Divider()

                    Text("MAIN AI KEY (CHAT, ROASTS & HABIT UPDATES)")
                        .font(.caption2.bold())
                        .foregroundStyle(EnforcerTheme.subtleText)
                    HStack {
                        SecureField("Paste key here (AIza...)", text: $store.geminiApiKey)
                            .textFieldStyle(.roundedBorder)
                        Button("Check") {
                            Task { await testKey1() }
                        }
                        .buttonStyle(.bordered)
                        .disabled(isTestingKey || store.geminiApiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if let key1Status {
                        Text(key1Status)
                            .font(.caption2)
                            .foregroundStyle(key1Ok ? EnforcerTheme.chill : EnforcerTheme.hot)
                    }

                    DisclosureGroup("Optional: Add a 2nd Key for Extra Photo Limits") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Google gives free keys a daily limit. If you send lots of Proof-of-Work photos, you can make a 2nd Google Cloud project in AI Studio and paste a 2nd key just for photos.")
                                .font(.caption2)
                                .foregroundStyle(EnforcerTheme.subtleText)
                            HStack {
                                SecureField("Optional 2nd AIza... key", text: $store.geminiVisionApiKey)
                                    .textFieldStyle(.roundedBorder)
                                Button("Check") {
                                    Task { await testKey2() }
                                }
                                .buttonStyle(.bordered)
                                .disabled(isTestingKey || store.geminiVisionApiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                            if let key2Status {
                                Text(key2Status)
                                    .font(.caption2)
                                    .foregroundStyle(key2Ok ? EnforcerTheme.chill : EnforcerTheme.hot)
                            }
                        }
                        .padding(.top, 6)
                    }
                    .font(.caption.bold())
                    .tint(EnforcerTheme.accentViolet)
                }
            }
        }
    }

    // MARK: - Step 4: Shortcuts & App Blocker Guide

    private var stepShortcutsAndGuardGuide: some View {
        VStack(spacing: 14) {
            GlassCard(accent: EnforcerTheme.accentViolet.opacity(0.65)) {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Catch Distractions Automatically (Optional)", icon: "bolt.shield.fill")
                    Text("iOS doesn't let apps spy on when you open Instagram or TikTok on their own, so we use Apple's built-in Shortcuts app. Best trick: put ALL your distracting apps inside ONE single automation:")
                        .font(.caption)
                        .foregroundStyle(EnforcerTheme.subtleText)

                    Text("""
                    1. Open Apple's Shortcuts app → tap Automation at the bottom → +.
                    2. Tap App → Choose → check every distracting app you want blocked (Instagram, TikTok, Reddit, YouTube, etc.) → Done.
                    3. Pick 'Is Opened' and 'Run Immediately' → Next.
                    4. Choose 'New Blank Automation', search for 'Check Distraction' (from \(AppBrand.displayName)), then add 'Go to Home Screen' right underneath it.
                    """)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.92))

                    Text("Tip: Grouping all apps into 1 automation bounces you out immediately and takes ~30 seconds to set up. Want your phone to yell the roast out loud too? Add Apple's 'Speak Text' action using the Check Distraction result!")
                        .font(.caption2)
                        .foregroundStyle(EnforcerTheme.subtleText)

                    Button {
                        DistractionLocalNotifier.fireImmediateRoast(
                            title: "Pocket Goggins Test · Mood \(store.dashboard?.mood ?? 15)/100",
                            body: "Notifications work! Close distractions and knock out a task.",
                            scheduleFollowupSeconds: 5,
                            appName: "Test"
                        )
                    } label: {
                        Label("Test Notification Right Now", systemImage: "bell.badge.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(EnforcerTheme.accentViolet)
                }
            }

            GlassCard {
                DisclosureGroup("For Advanced / Jailbroken Users (Optional)") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("• Jailbroken iOS (NathanLR / TrollStore): Instead of Apple Shortcuts, you can build & install the optional `.deb` tweak inside the `ios-tweak/` folder of the GitHub repo for silent SpringBoard app detection + YouTube Shorts-only tracking.\n• Mac Companion App: Watches distracting browser tabs read-only once Accessibility permission is granted in Settings.")
                            .font(.caption2)
                            .foregroundStyle(EnforcerTheme.subtleText)
                            .padding(.top, 4)
                    }
                }
                .font(.caption.bold())
                .tint(EnforcerTheme.accentViolet)
            }
        }
    }

    // MARK: - Step 5: Universal Routine Builder & Finish

    private var stepGoalsAndFinish: some View {
        VStack(spacing: 14) {
            GlassCard(accent: EnforcerTheme.accentViolet.opacity(0.6)) {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Let AI Build Your Routine (Optional)", icon: "wand.and.stars")
                    Text("Everyone's life is different. Describe your week in plain words (habits, classes, walk goals, gym split, or optional weight goal) and Gemini will fill everything below for you:")
                        .font(.caption)
                        .foregroundStyle(EnforcerTheme.subtleText)

                    TextEditor(text: $routinePromptText)
                        .frame(minHeight: 84)
                        .font(.caption)
                        .padding(6)
                        .scrollContentBackground(.hidden)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(alignment: .topLeading) {
                            if routinePromptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Text("Example: Daily musts: read 20 min, walk 30 min. Swimming Mon/Wed/Fri at 5:30 AM (check in at 10 AM). Gym split: Chest, Back, Arms, Legs, Rest. Goal weight 78 kg.")
                                    .font(.caption)
                                    .foregroundStyle(EnforcerTheme.subtleText.opacity(0.75))
                                    .padding(11)
                                    .allowsHitTesting(false)
                            }
                        }

                    HStack {
                        Button {
                            dismissKeyboard()
                            Task { await buildRoutineWithAI() }
                        } label: {
                            Label(isBuildingAIPlan ? "Building Plan..." : "Build Routine with AI", systemImage: "sparkles")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(EnforcerTheme.accentViolet)
                        .disabled(isBuildingAIPlan || routinePromptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if isBuildingAIPlan { ProgressView().controlSize(.small) }
                    }

                    if let aiPlanStatus {
                        Text(aiPlanStatus)
                            .font(.caption2)
                            .foregroundStyle(aiPlanOk ? EnforcerTheme.chill : EnforcerTheme.warning)
                    }
                }
            }

            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Your Everyday MUSTs", icon: "flame.fill", trailing: "\(draftMustHabits.count) set")
                    Text("These are YOUR non-negotiables every day. Add, edit, or delete anything — you can also edit them anytime on Today.")
                        .font(.caption)
                        .foregroundStyle(EnforcerTheme.subtleText)

                    ForEach(draftMustHabits.indices, id: \.self) { idx in
                        HStack(spacing: 8) {
                            TextField("Habit...", text: Binding(
                                get: { draftMustHabits.indices.contains(idx) ? draftMustHabits[idx] : "" },
                                set: { if draftMustHabits.indices.contains(idx) { draftMustHabits[idx] = $0 } }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)

                            Button {
                                if draftMustHabits.indices.contains(idx) {
                                    draftMustHabits.remove(at: idx)
                                }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(EnforcerTheme.hot)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack {
                        TextField("Add an Everyday MUST (e.g. Walk 30 min)...", text: $newMustDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                        Button("Add") {
                            let cleaned = newMustDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !cleaned.isEmpty else { return }
                            if !draftMustHabits.contains(where: { $0.caseInsensitiveCompare(cleaned) == .orderedSame }) {
                                draftMustHabits.append(cleaned)
                            }
                            newMustDraft = ""
                        }
                        .buttonStyle(.bordered)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(LocalBrainState.mustHabitSuggestions, id: \.self) { suggestion in
                                let alreadyAdded = draftMustHabits.contains { $0.caseInsensitiveCompare(suggestion) == .orderedSame }
                                Button(alreadyAdded ? "✓ \(suggestion)" : "+ \(suggestion)") {
                                    if !alreadyAdded {
                                        draftMustHabits.append(suggestion)
                                    }
                                }
                                .font(.caption2)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background((alreadyAdded ? EnforcerTheme.chill : Color.white).opacity(alreadyAdded ? 0.2 : 0.08), in: Capsule())
                                .foregroundStyle(.white)
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Weekly Schedule & Reminders", icon: "calendar.badge.clock")
                    Text("Separate from weight workouts — add classes, walks, cardio, or study days on any days you choose.")
                        .font(.caption)
                        .foregroundStyle(EnforcerTheme.subtleText)

                    ForEach(draftRoutines) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                Text("\(item.scheduleSummary) · Check-in \(String(format: "%02d:%02d", item.checkInHour, item.checkInMinute))")
                                    .font(.caption2)
                                    .foregroundStyle(EnforcerTheme.subtleText)
                            }
                            Spacer()
                            Button {
                                draftRoutines.removeAll { $0.id == item.id }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(EnforcerTheme.hot)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(8)
                        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            TextField("Activity (e.g. Swimming, Walk 30m)", text: $newRoutineTitle)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                            TextField("Time (opt. 5:30 AM)", text: $newRoutineTimeNote)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                                .frame(maxWidth: 120)
                        }

                        HStack(spacing: 5) {
                            ForEach([(1, "S"), (2, "M"), (3, "T"), (4, "W"), (5, "T"), (6, "F"), (7, "S")], id: \.0) { wd, letter in
                                let picked = newRoutineWeekdays.contains(wd)
                                Button(letter) {
                                    if picked { newRoutineWeekdays.remove(wd) } else { newRoutineWeekdays.insert(wd) }
                                }
                                .font(.caption2.bold())
                                .frame(width: 28, height: 28)
                                .background(picked ? EnforcerTheme.accentViolet : Color.white.opacity(0.08), in: Circle())
                                .foregroundStyle(.white)
                                .buttonStyle(.plain)
                            }
                            Spacer()
                            Text(newRoutineWeekdays.isEmpty ? "Every day" : "\(newRoutineWeekdays.count)d/wk")
                                .font(.caption2)
                                .foregroundStyle(EnforcerTheme.subtleText)
                        }

                        HStack {
                            Stepper("Remind at \(newRoutineCheckHour):00", value: $newRoutineCheckHour, in: 6...22)
                                .font(.caption2)
                            Button("Add") {
                                let title = newRoutineTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !title.isEmpty else { return }
                                let note = newRoutineTimeNote.trimmingCharacters(in: .whitespacesAndNewlines)
                                draftRoutines.append(RecurringRoutineItem(
                                    title: title,
                                    weekdays: Array(newRoutineWeekdays).sorted(),
                                    checkInHour: newRoutineCheckHour,
                                    checkInMinute: 0,
                                    timeNote: note.isEmpty ? nil : note
                                ))
                                newRoutineTitle = ""
                                newRoutineTimeNote = ""
                                newRoutineWeekdays = []
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(EnforcerTheme.accentViolet)
                            .disabled(newRoutineTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    .padding(10)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }

            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Workouts & Optional Weight Goal", icon: "figure.strengthtraining.traditional")

                    Toggle("Track Workout Splits", isOn: $workoutTrackingEnabled)
                        .font(.caption.bold())

                    if workoutTrackingEnabled {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach([
                                    "Push, Pull, Legs, Rest",
                                    "Chest, Back, Arms, Legs, Rest",
                                    "Upper, Lower, Rest",
                                    "Full Body, Cardio, Rest",
                                ], id: \.self) { preset in
                                    Button(preset) {
                                        workoutSplitsInput = preset
                                    }
                                    .font(.caption2)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background((workoutSplitsInput == preset ? EnforcerTheme.accentViolet : Color.white.opacity(0.08)), in: Capsule())
                                    .foregroundStyle(.white)
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        TextField("Custom splits (comma-separated)", text: $workoutSplitsInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                    }

                    Divider()

                    Toggle("Track a Weight Target (Optional)", isOn: $weightTrackingEnabled)
                        .font(.caption.bold())

                    if weightTrackingEnabled {
                        TextField("Target weight (e.g. 80 kg or 175 lbs)", text: $weightGoalInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                    }
                }
            }

            CheckInScheduleCard(
                enabled: $checkinEnabled,
                hours: $checkinHours,
                quietStart: $quietStartHour,
                quietEnd: $quietEndHour,
                quietSilencesDistractions: $quietSilencesDistractions
            )

            if let reminder = store.setupReminderText {
                GlassCard(accent: EnforcerTheme.warning) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(EnforcerTheme.warning)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Quick Heads Up Before You Start")
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                            Text(reminder)
                                .font(.caption2)
                                .foregroundStyle(EnforcerTheme.subtleText)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Footer Buttons

    private var footerControls: some View {
        HStack(spacing: 12) {
            if step > 0 {
                Button("Back") {
                    dismissKeyboard()
                    withAnimation { step -= 1 }
                }
                .buttonStyle(.bordered)
            }
            Spacer()
            if step < totalSteps - 1 {
                Button("Next") {
                    dismissKeyboard()
                    withAnimation { step += 1 }
                }
                .buttonStyle(.borderedProminent)
                .tint(EnforcerTheme.accentViolet)
            } else {
                Button("Finish & Open App") {
                    dismissKeyboard()
                    saveOnboardingRoutineToStore()
                    store.hasCompletedOnboarding = true
                    store.showOnboardingSheet = false
                }
                .buttonStyle(.borderedProminent)
                .tint(EnforcerTheme.chill)
            }
        }
    }

    // MARK: - Routine Helpers

    private func loadGoalDraftsFromStore() {
        let st = store.localEngine.state
        let keys = st.mustHabitOrder.filter { st.mustHabitDefs[$0] != nil }
            + st.mustHabitDefs.keys.filter { !st.mustHabitOrder.contains($0) }.sorted()
        draftMustHabits = keys.compactMap { st.mustHabitDefs[$0] }
        draftRoutines = st.effectiveRecurringRoutines
        workoutTrackingEnabled = st.isWorkoutTrackingEnabled
        workoutSplitsInput = st.effectiveWorkoutSplits.joined(separator: ", ")
        weightTrackingEnabled = st.isWeightTrackingEnabled
        weightGoalInput = String(format: "%.0f kg", st.weightGoalKg)
        draftBankHabits = st.habitBank
        draftRoutineSummary = st.routineProfileSummary ?? ""
        checkinEnabled = st.isCheckinEnabled
        checkinHours = st.effectiveCheckinHours
        quietStartHour = st.effectiveQuietStartHour
        quietEndHour = st.effectiveQuietEndHour
        quietSilencesDistractions = st.isQuietSilencingDistractions
    }

    private func buildRoutineWithAI() async {
        isBuildingAIPlan = true
        defer { isBuildingAIPlan = false }
        let res = await store.gemini.generateOnboardingPlan(description: routinePromptText, apiKey: store.geminiApiKey)
        guard let plan = res.plan else {
            aiPlanOk = false
            aiPlanStatus = res.errorNote ?? "Could not generate plan."
            return
        }
        if !plan.mustHabits.isEmpty {
            draftMustHabits = plan.mustHabits
        }
        if let bank = plan.bankHabits, !bank.isEmpty {
            draftBankHabits = bank
        }
        workoutTrackingEnabled = plan.workoutTrackingEnabled
        if !plan.workoutSplits.isEmpty {
            workoutSplitsInput = plan.workoutSplits.joined(separator: ", ")
        }
        draftRoutines = plan.recurringRoutines.map { item in
            RecurringRoutineItem(
                title: item.title,
                weekdays: item.weekdays.filter { (1...7).contains($0) },
                checkInHour: max(0, min(23, item.checkInHour ?? 10)),
                checkInMinute: max(0, min(59, item.checkInMinute ?? 0)),
                timeNote: item.timeNote
            )
        }
        weightTrackingEnabled = plan.weightTrackingEnabled
        if let kg = plan.weightGoalKg, kg >= 35, kg <= 250 {
            weightGoalInput = String(format: "%.0f kg", kg)
        }
        draftRoutineSummary = plan.routineSummary.isEmpty ? routinePromptText : plan.routineSummary
        aiPlanOk = true
        aiPlanStatus = "Built your custom plan below! Review and tweak anything before finishing."
    }

    private func saveOnboardingRoutineToStore() {
        let parsedKg = LocalBrainEngine.parseWeight(weightGoalInput)?.kg ?? 80.0
        let splits = workoutSplitsInput
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let summary = draftRoutineSummary.isEmpty ? routinePromptText : draftRoutineSummary
        store.applyOnboardingPlan(
            weightTrackingEnabled: weightTrackingEnabled,
            weightGoalKg: parsedKg,
            workoutTrackingEnabled: workoutTrackingEnabled,
            workoutSplits: splits.isEmpty ? LocalBrainState.defaultWorkoutSplits : splits,
            mustHabits: draftMustHabits,
            recurringRoutines: draftRoutines,
            bankHabits: draftBankHabits,
            routineProfileSummary: summary
        )
        Task {
            await store.setCheckinConfig(
                enabled: checkinEnabled,
                hours: checkinHours,
                quietStart: quietStartHour,
                quietEnd: quietEndHour,
                quietSilencesDistractions: quietSilencesDistractions
            )
        }
    }

    // MARK: - Async Checks

    private func testKey1() async {
        isTestingKey = true
        defer { isTestingKey = false }
        let res = await store.gemini.verifyApiKey(store.geminiApiKey)
        key1Ok = res.ok
        key1Status = res.detail
    }

    private func testKey2() async {
        isTestingKey = true
        defer { isTestingKey = false }
        let res = await store.gemini.verifyApiKey(store.geminiVisionApiKey)
        key2Ok = res.ok
        key2Status = res.detail
    }

    private func testRemoteHub() async {
        isTestingHub = true
        defer { isTestingHub = false }
        await store.refresh()
        hubTestStatus = store.isConnected
            ? "Connected! Mood \(store.dashboard?.mood ?? 15)/100"
            : "Could not reach \(store.serverURL): \(store.lastError ?? "Check IP/Wi-Fi")"
    }
}
