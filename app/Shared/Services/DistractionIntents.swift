import AppIntents
import Foundation
import UserNotifications

struct CheckDistractionIntent: AppIntent {
    static var title: LocalizedStringResource = "Check Distraction"
    static var description = IntentDescription(
        "Reports opening a tracked distracting app, raises Mood, roasts you via Gemini, and schedules a 60s follow-up reminder."
    )
    static var openAppWhenRun: Bool = false

    @Parameter(title: "App Name (optional)", default: "Banned App")
    var appName: String

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let store = BrainStore()
        let cleanApp = appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Banned App" : appName
        let deviceLabel = await MainActor.run { store.deviceName }
        let res = await store.reportActivity(device: deviceLabel, app: cleanApp, status: "opened")

        let moodNow = res?.mood ?? store.dashboard?.mood ?? 25
        let doghouse = res?.doghouse ?? store.dashboard?.doghouse ?? false
        let roast = res?.roast ?? "Put the phone down and finish your daily tasks first."

        let curHour = Calendar.current.component(.hour, from: Date())
        let muteInQuiet = store.dashboard?.isQuietSilencingDistractions ?? store.localEngine.state.isQuietSilencingDistractions
        let qStart = store.dashboard?.effectiveQuietStartHour ?? store.localEngine.state.effectiveQuietStartHour
        let qEnd = store.dashboard?.effectiveQuietEndHour ?? store.localEngine.state.effectiveQuietEndHour
        let inQuiet = muteInQuiet && LocalBrainState.isHour(curHour, inQuietFrom: qStart, to: qEnd)

        if !inQuiet {
            await MainActor.run {
                DistractionLocalNotifier.fireImmediateRoast(
                    title: doghouse ? "DOGHOUSE · Mood \(moodNow)/100" : "\(AppBrand.displayName) · Mood \(moodNow)/100",
                    body: roast,
                    scheduleFollowupSeconds: 60,
                    appName: cleanApp
                )
            }
        }
        return .result(value: roast)
    }
}

struct ClosedDistractionIntent: AppIntent {
    static var title: LocalizedStringResource = "Closed Distraction"
    static var description = IntentDescription("Cancels the pending 60-second nag reminder when you close the distracting app.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "App Name (optional)", default: "Banned App")
    var appName: String

    @MainActor
    func perform() async throws -> some IntentResult {
        let store = BrainStore()
        let cleanApp = appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Banned App" : appName
        let deviceLabel = await MainActor.run { store.deviceName }
        _ = await store.reportActivity(device: deviceLabel, app: cleanApp, status: "closed")
        DistractionLocalNotifier.cancelPendingFollowup()
        return .result()
    }
}

struct PocketGogginsShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CheckDistractionIntent(),
            phrases: ["Check distraction with \(.applicationName)"],
            shortTitle: "Check Distraction",
            systemImageName: "flame.fill"
        )
    }
}

enum DistractionLocalNotifier {
    private static let followupID = "pg_shortcut_60s_followup"

    static func fireImmediateRoast(title: String, body: String, scheduleFollowupSeconds: TimeInterval, appName: String) {
        let center = UNUserNotificationCenter.current()

        let nowContent = UNMutableNotificationContent()
        nowContent.title = title
        nowContent.body = body
        nowContent.sound = .default
        let nowReq = UNNotificationRequest(identifier: "pg_roast_\(UUID().uuidString)", content: nowContent, trigger: nil)
        center.add(nowReq)

        center.removePendingNotificationRequests(withIdentifiers: [followupID])
        let nagContent = UNMutableNotificationContent()
        nagContent.title = "Still on \(appName)?"
        nagContent.body = "60 seconds wasted. Close it and handle what's still pending."
        nagContent.sound = .default
        let nagTrigger = UNTimeIntervalNotificationTrigger(timeInterval: scheduleFollowupSeconds, repeats: false)
        center.add(UNNotificationRequest(identifier: followupID, content: nagContent, trigger: nagTrigger))
    }

    static func cancelPendingFollowup() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [followupID])
    }
}
