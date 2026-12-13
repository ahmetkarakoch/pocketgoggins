import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

@MainActor
final class MacActivityMonitor: ObservableObject {
    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "mac_monitor_enabled")
            if !isEnabled {
                resetSessionIfNeeded()
                statusText = "Paused (read-only)"
            } else {
                statusText = "Monitoring active window (read-only)"
            }
        }
    }
    @Published var trackAllYouTube: Bool {
        didSet {
            UserDefaults.standard.set(trackAllYouTube, forKey: "mac_monitor_all_youtube")
        }
    }
    @Published var statusText = "Initializing..."
    @Published var watchingApp: String?
    @Published var graceSecondsRemaining: Int?
    @Published var hasAccessibility = false
    var onRoast: ((String, String) -> Void)?

    private weak var store: BrainStore?
    private var timer: Timer?

    private let pollSeconds: TimeInterval = 5
    private let graceSeconds: TimeInterval = 120
    private let offTolerance: TimeInterval = 15
    private let afkSeconds: TimeInterval = 120

    private var candidateApp: String?
    private var candidateStart: Date?
    private var reportedApp: String?
    private var offSince: Date?

    private let distractions: [(label: String, keywords: [String])] = [
        ("Instagram", ["instagram.com", "instagram"]),
        ("TikTok", ["tiktok.com", "tiktok"]),
        ("Reddit", ["reddit.com", " - reddit"]),
        ("X / Twitter", ["://x.com", ".x.com", "twitter.com", " / x"]),
        ("Twitch", ["twitch.tv", " - twitch"]),
        ("YouTube Shorts", ["youtube.com/shorts"]),
    ]

    init() {
        if UserDefaults.standard.object(forKey: "mac_monitor_enabled") == nil {
            self.isEnabled = true
        } else {
            self.isEnabled = UserDefaults.standard.bool(forKey: "mac_monitor_enabled")
        }
        self.trackAllYouTube = UserDefaults.standard.bool(forKey: "mac_monitor_all_youtube")
        refreshPermissions()
    }

    func start(store: BrainStore) {
        self.store = store
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: pollSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.tick()
            }
        }
        Task { await tick() }
    }

    func refreshPermissions() {
        hasAccessibility = AXIsProcessTrusted()
    }

    func requestAccessibilityPrompt() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            self.refreshPermissions()
        }
    }

    private func resetSessionIfNeeded() {
        if let rep = reportedApp, let store {
            Task { _ = await store.reportActivity(device: "Mac", app: rep, status: "closed") }
        }
        candidateApp = nil
        candidateStart = nil
        reportedApp = nil
        offSince = nil
        watchingApp = nil
        graceSecondsRemaining = nil
    }

    private func idleSeconds() -> TimeInterval {
        let events: [CGEventType] = [.keyDown, .mouseMoved, .leftMouseDown, .scrollWheel]
        return events.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
    }

    private func frontWindowTitle(pid: pid_t) -> String {
        guard AXIsProcessTrusted() else { return "" }
        let appElem = AXUIElementCreateApplication(pid)
        var focusedWin: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(appElem, kAXFocusedWindowAttribute as CFString, &focusedWin)
        guard err == .success, let win = focusedWin else { return "" }
        var titleRef: CFTypeRef?
        let tErr = AXUIElementCopyAttributeValue(win as! AXUIElement, kAXTitleAttribute as CFString, &titleRef)
        guard tErr == .success, let title = titleRef as? String else { return "" }
        return title
    }

    private func activeBrowserTabInfo(bundleID: String, appName: String) -> String {
        let scriptText: String?
        if bundleID == "com.apple.Safari" {
            scriptText = "tell application \"Safari\" to if (count of documents) > 0 then return (URL of front document) & \" \" & (name of front document)"
        } else if ["com.google.Chrome", "com.brave.Browser", "company.thebrowser.Browser", "com.microsoft.edgemac", "com.vivaldi.Vivaldi"].contains(bundleID) {
            let safeName = appName.replacingOccurrences(of: "\"", with: "\\\"")
            scriptText = "tell application \"\(safeName)\" to if (count of windows) > 0 then return (URL of active tab of front window) & \" \" & (title of active tab of front window)"
        } else {
            scriptText = nil
        }

        guard let source = scriptText, let script = NSAppleScript(source: source) else { return "" }
        var errDict: NSDictionary?
        let res = script.executeAndReturnError(&errDict)
        return res.stringValue ?? ""
    }

    private func detectDistraction() -> String? {
        if idleSeconds() >= afkSeconds {
            return nil
        }
        guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let appName = front.localizedName ?? ""
        let bundleID = front.bundleIdentifier ?? ""
        let winTitle = frontWindowTitle(pid: front.processIdentifier)
        let browserInfo = activeBrowserTabInfo(bundleID: bundleID, appName: appName)

        let blob = "\(appName) \(winTitle) \(browserInfo)".lowercased()
        for entry in distractions {
            if entry.keywords.contains(where: { blob.contains($0) }) {
                return entry.label
            }
        }
        if trackAllYouTube && (blob.contains("youtube.com") || blob.contains(" - youtube")) {
            return "YouTube"
        }
        return nil
    }

    private func tick() async {
        refreshPermissions()
        guard isEnabled else { return }

        let now = Date()
        let detected = detectDistraction()

        if let current = detected {
            offSince = nil
            if current != candidateApp {
                if let rep = reportedApp, rep != current {
                    _ = await store?.reportActivity(device: "Mac", app: rep, status: "closed")
                    reportedApp = nil
                }
                candidateApp = current
                candidateStart = now
                watchingApp = current
                graceSecondsRemaining = Int(graceSeconds)
                statusText = "Watching \(current) (grace: \(Int(graceSeconds))s)"
            } else if reportedApp == nil, let start = candidateStart {
                let elapsed = now.timeIntervalSince(start)
                let remaining = max(0, Int(graceSeconds - elapsed))
                graceSecondsRemaining = remaining
                if elapsed >= graceSeconds {
                    let res = await store?.reportActivity(device: "Mac", app: current, status: "opened")
                    reportedApp = current
                    statusText = "Snitched on \(current) (active)"
                    let curHour = Calendar.current.component(.hour, from: Date())
                    let dash = store?.dashboard
                    let st = store?.localEngine.state
                    let muteDistractions = dash?.isQuietSilencingDistractions ?? st?.isQuietSilencingDistractions ?? false
                    let qStart = dash?.effectiveQuietStartHour ?? st?.effectiveQuietStartHour ?? 22
                    let qEnd = dash?.effectiveQuietEndHour ?? st?.effectiveQuietEndHour ?? 8
                    let inQuiet = muteDistractions && LocalBrainState.isHour(curHour, inQuietFrom: qStart, to: qEnd)
                    if !inQuiet, let roast = res?.roast, !roast.isEmpty {
                        let mood = res?.mood ?? dash?.mood ?? 15
                        onRoast?("\(AppBrand.displayName) · Mood \(mood)/100", roast)
                    }
                } else {
                    statusText = "Watching \(current) (\(remaining)s until snitch)"
                }
            }
        } else {
            if candidateApp != nil || reportedApp != nil {
                if offSince == nil {
                    offSince = now
                } else if let off = offSince, now.timeIntervalSince(off) >= offTolerance {
                    if let rep = reportedApp {
                        _ = await store?.reportActivity(device: "Mac", app: rep, status: "closed")
                        reportedApp = nil
                    }
                    candidateApp = nil
                    candidateStart = nil
                    offSince = nil
                    watchingApp = nil
                    graceSecondsRemaining = nil
                    statusText = "Clean focus (read-only)"
                }
            } else {
                statusText = "Clean focus (read-only)"
            }
        }
    }
}
