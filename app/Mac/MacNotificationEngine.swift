import AppKit
import Foundation
import UserNotifications

@MainActor
final class MacNotificationEngine: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published var notificationsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(notificationsEnabled, forKey: "mac_notifications_enabled")
        }
    }
    @Published var isAuthorized = false

    override init() {
        if UserDefaults.standard.object(forKey: "mac_notifications_enabled") == nil {
            self.notificationsEnabled = true
        } else {
            self.notificationsEnabled = UserDefaults.standard.bool(forKey: "mac_notifications_enabled")
        }
        super.init()
        UNUserNotificationCenter.current().delegate = self
        requestPermission()
    }

    func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            Task { @MainActor in
                self.isAuthorized = granted
            }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        return [.banner, .sound]
    }

    func notify(title: String = "Pocket Goggins", body: String) {
        guard notificationsEnabled else { return }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req) { [weak self] error in
            if error != nil {
                Task { @MainActor in
                    self?.fallbackAppleScriptNotify(title: title, body: body)
                }
                return
            }
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                if settings.authorizationStatus == .denied {
                    Task { @MainActor in
                        self?.fallbackAppleScriptNotify(title: title, body: body)
                    }
                }
            }
        }
    }

    private func fallbackAppleScriptNotify(title: String, body: String) {
        let safeTitle = title.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let safeBody = body.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let src = "display notification \"\(safeBody)\" with title \"\(safeTitle)\" sound name \"Glass\""
        NSAppleScript(source: src)?.executeAndReturnError(nil)
    }
}
