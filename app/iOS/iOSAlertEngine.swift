import AVFoundation
import Foundation
import UserNotifications

@MainActor
final class iOSAlertEngine: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published var speakerRoastsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(speakerRoastsEnabled, forKey: "ios_speaker_roasts")
        }
    }
    @Published var notificationsAuthorized = false

    private let synthesizer = AVSpeechSynthesizer()

    override init() {
        if UserDefaults.standard.object(forKey: "ios_speaker_roasts") == nil {
            self.speakerRoastsEnabled = true
        } else {
            self.speakerRoastsEnabled = UserDefaults.standard.bool(forKey: "ios_speaker_roasts")
        }
        super.init()
        UNUserNotificationCenter.current().delegate = self
        refreshNotificationStatus()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        return [.banner, .sound]
    }

    func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            Task { @MainActor in
                self.notificationsAuthorized = granted
            }
        }
    }

    func refreshNotificationStatus() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            Task { @MainActor in
                self.notificationsAuthorized = (settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional)
            }
        }
    }

    /// Speaks roast over speaker/AirPods AND fires a simultaneous local notification so you know you're not trippin.
    func triggerRoastAlert(title: String = "Pocket Goggins", message: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = message
        content.sound = .default

        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)

        guard speakerRoastsEnabled else { return }

        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try audioSession.setActive(true)
        } catch {
            // Fall through and still attempt speech synthesis
        }

        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: message)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = 0.52
        utterance.pitchMultiplier = 0.95
        synthesizer.speak(utterance)
    }
}
