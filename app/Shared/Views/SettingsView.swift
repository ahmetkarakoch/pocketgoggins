import SwiftUI
#if os(iOS)
import PhotosUI
import UIKit
#elseif os(macOS)
import AppKit
import UniformTypeIdentifiers
#endif

struct SettingsView: View {
    @ObservedObject var store: BrainStore
    var extraContent: AnyView? = nil
    var onOpenOnboarding: ((Int) -> Void)? = nil

    @State private var keyCheckMsg: String?
    @State private var avatarMsg: String?
    @State private var feedbackDraft = ""
    @State private var feedbackCopiedMsg: String?
    @State private var checkinEnabled = true
    @State private var checkinHours: [Int] = [10, 14, 18, 21]
    @State private var quietStartHour = 22
    @State private var quietEndHour = 8
    @State private var quietSilencesDistractions = false
    @State private var checkinSavedMsg: String?
    #if os(iOS)
    @State private var selectedAvatarPhoto: PhotosPickerItem?
    #endif

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                GlassCard(accent: EnforcerTheme.accentViolet.opacity(0.6)) {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(
                            title: "App Guide & Setup",
                            icon: "sparkles",
                            trailing: store.isConnected ? "Ready" : "Not Linked"
                        )
                        Text("Current Setup: \(store.backendMode.displayName)")
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                        if let note = store.lastSyncNote {
                            Text(note)
                                .font(.caption2)
                                .foregroundStyle(EnforcerTheme.chill)
                        }
                        if let reminder = store.setupReminderText {
                            Text(reminder)
                                .font(.caption2)
                                .foregroundStyle(EnforcerTheme.warning)
                        }

                        Picker("Mode", selection: $store.backendMode) {
                            Text("On Device").tag(BrainBackendMode.standalone)
                            Text("Link Mac").tag(BrainBackendMode.localHub)
                            Text("Self-Hosted").tag(BrainBackendMode.homeServer)
                        }
                        .pickerStyle(.segmented)

                        HStack {
                            if let onOpenOnboarding {
                                Button {
                                    onOpenOnboarding(0)
                                } label: {
                                    Label("App Guide & Setup Wizard", systemImage: "book.pages")
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(EnforcerTheme.accentViolet)
                            }
                            Button("Sync Now") {
                                Task { await store.refresh() }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }

                if store.backendMode == .standalone {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionHeader(title: "Google Gemini API Keys", icon: "key.fill")
                            SecureField("Main Key: Chat & Roasts (AIza...)", text: $store.geminiApiKey)
                                .textFieldStyle(.roundedBorder)
                            SecureField("Optional 2nd Key: Photo Proof", text: $store.geminiVisionApiKey)
                                .textFieldStyle(.roundedBorder)
                            HStack {
                                Button("Check Key #1") {
                                    Task {
                                        let res = await store.gemini.verifyApiKey(store.geminiApiKey)
                                        keyCheckMsg = res.detail
                                    }
                                }
                                .buttonStyle(.bordered)
                                Spacer()
                            }
                            if let keyCheckMsg {
                                Text(keyCheckMsg)
                                    .font(.caption2)
                                    .foregroundStyle(EnforcerTheme.chill)
                            }
                            Text("Keep all API keys and tokens strictly private — never share, screenshot, or publish them.")
                                .font(.caption2)
                                .foregroundStyle(EnforcerTheme.hot)
                        }
                    }
                } else {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionHeader(
                                title: store.backendMode == .localHub ? "Linked Mac Address" : "Self-Hosted Server",
                                icon: "server.rack",
                                trailing: store.isConnected ? "Connected" : "Offline"
                            )
                            TextField("http://192.168.x.x:8765", text: $store.serverURL)
                                .textFieldStyle(.roundedBorder)
                            HStack {
                                Button("Test & Sync Now") {
                                    Task { await store.refresh() }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(EnforcerTheme.accentViolet)
                                if let dash = store.dashboard {
                                    Button(dash.enforcerEnabled ? "Pause Blocking" : "Enable Blocking") {
                                        Task { await store.toggleEnforcer() }
                                    }
                                    .buttonStyle(.bordered)
                                }
                                Spacer()
                                if let err = store.lastError {
                                    Text(err)
                                        .font(.caption2)
                                        .foregroundStyle(EnforcerTheme.hot)
                                        .lineLimit(2)
                                }
                            }
                        }
                    }
                }

                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        let devices = store.dashboard?.registeredDevices ?? []
                        SectionHeader(
                            title: "Your Devices",
                            icon: "laptopcomputer.and.iphone",
                            trailing: "\(max(1, devices.count))"
                        )
                        TextField("This device name", text: $store.deviceName)
                            .textFieldStyle(.roundedBorder)

                        if devices.isEmpty {
                            Text("This device (\(store.deviceName) · \(BrainStore.currentPlatformLabel))")
                                .font(.caption)
                                .foregroundStyle(EnforcerTheme.subtleText)
                        } else {
                            ForEach(devices) { dev in
                                HStack {
                                    Image(systemName: dev.platform == "macOS" ? "desktopcomputer" : "iphone")
                                        .foregroundStyle(EnforcerTheme.accentViolet)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(dev.name)
                                            .font(.caption.bold())
                                            .foregroundStyle(.white)
                                        Text("\(dev.platform) · \(dev.role)")
                                            .font(.caption2)
                                            .foregroundStyle(EnforcerTheme.subtleText)
                                    }
                                    Spacer()
                                    if dev.id == store.deviceId {
                                        Text("THIS DEVICE")
                                            .font(.caption2.bold())
                                            .foregroundStyle(EnforcerTheme.chill)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                }

                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Coach Avatar", icon: "person.crop.circle.fill")
                        Text("Pick a photo from your device or paste any image link.")
                            .font(.caption)
                            .foregroundStyle(EnforcerTheme.subtleText)
                        HStack(spacing: 12) {
                            CoachAvatarView(urlString: store.avatarURL, size: 54)
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    #if os(iOS)
                                    PhotosPicker(selection: $selectedAvatarPhoto, matching: .images) {
                                        Label("Upload Photo", systemImage: "photo.on.rectangle")
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(EnforcerTheme.accentViolet)
                                    #elseif os(macOS)
                                    Button {
                                        pickMacAvatarPhoto()
                                    } label: {
                                        Label("Upload Photo", systemImage: "folder")
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(EnforcerTheme.accentViolet)
                                    #endif

                                    Button("Default") {
                                        store.resetAvatar()
                                        avatarMsg = "Reset to built-in avatar."
                                    }
                                    .buttonStyle(.bordered)
                                }

                                TextField("Or paste image URL (blank = default)", text: avatarURLFieldBinding)
                                    .textFieldStyle(.roundedBorder)
                                    #if os(iOS)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    #endif
                            }
                        }

                        if store.isCustomUploadedAvatar {
                            Text("Using uploaded photo saved on this device.")
                                .font(.caption2)
                                .foregroundStyle(EnforcerTheme.chill)
                        } else if let avatarMsg {
                            Text(avatarMsg)
                                .font(.caption2)
                                .foregroundStyle(EnforcerTheme.subtleText)
                        }
                    }
                }

                CheckInScheduleCard(
                    enabled: $checkinEnabled,
                    hours: $checkinHours,
                    quietStart: $quietStartHour,
                    quietEnd: $quietEndHour,
                    quietSilencesDistractions: $quietSilencesDistractions,
                    showApplyButton: true
                ) {
                    Task {
                        await store.setCheckinConfig(
                            enabled: checkinEnabled,
                            hours: checkinHours,
                            quietStart: quietStartHour,
                            quietEnd: quietEndHour,
                            quietSilencesDistractions: quietSilencesDistractions
                        )
                        checkinSavedMsg = "Notification schedule saved!"
                    }
                }
                if let checkinSavedMsg {
                    Text(checkinSavedMsg)
                        .font(.caption2)
                        .foregroundStyle(EnforcerTheme.chill)
                }

                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(
                            title: "Requests & Recommendations",
                            icon: "text.bubble.fill",
                            trailing: store.feedbackNotes.isEmpty ? nil : "\(store.feedbackNotes.count) saved"
                        )
                        Text("Jot down feature ideas, bugs, or feedback anytime so nothing gets forgotten.")
                            .font(.caption)
                            .foregroundStyle(EnforcerTheme.subtleText)

                        TextEditor(text: $feedbackDraft)
                            .frame(minHeight: 74)
                            .font(.caption)
                            .padding(6)
                            .scrollContentBackground(.hidden)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(alignment: .topLeading) {
                                if feedbackDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    Text("Write a request, bug, or recommendation...")
                                        .font(.caption)
                                        .foregroundStyle(EnforcerTheme.subtleText.opacity(0.7))
                                        .padding(11)
                                        .allowsHitTesting(false)
                                }
                            }

                        HStack(spacing: 10) {
                            Button {
                                dismissKeyboard()
                                store.addFeedbackNote(feedbackDraft)
                                feedbackDraft = ""
                                feedbackCopiedMsg = "Saved note!"
                            } label: {
                                Label("Save Note", systemImage: "square.and.arrow.down")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(EnforcerTheme.accentViolet)
                            .disabled(feedbackDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            if !store.feedbackNotes.isEmpty {
                                Button {
                                    let joined = store.feedbackNotes
                                        .map { "[\($0.date)] \($0.text)" }
                                        .joined(separator: "\n")
                                    #if os(iOS)
                                    UIPasteboard.general.string = joined
                                    #elseif os(macOS)
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(joined, forType: .string)
                                    #endif
                                    feedbackCopiedMsg = "Copied all notes!"
                                } label: {
                                    Label("Copy All", systemImage: "doc.on.doc")
                                }
                                .buttonStyle(.bordered)
                            }

                            if let feedbackCopiedMsg {
                                Text(feedbackCopiedMsg)
                                    .font(.caption2)
                                    .foregroundStyle(EnforcerTheme.chill)
                            }
                        }

                        if !store.feedbackNotes.isEmpty {
                            Divider()
                            ForEach(store.feedbackNotes) { note in
                                HStack(alignment: .top, spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(note.date)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(EnforcerTheme.accentViolet)
                                        Text(note.text)
                                            .font(.caption)
                                            .foregroundStyle(.white)
                                    }
                                    Spacer()
                                    Button {
                                        store.deleteFeedbackNote(id: note.id)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption2)
                                            .foregroundStyle(EnforcerTheme.hot)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(8)
                                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                    }
                }

                if let extraContent {
                    extraContent
                }
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear {
            let dash = store.dashboard
            let st = store.localEngine.state
            checkinEnabled = dash?.isCheckinEnabled ?? st.isCheckinEnabled
            checkinHours = dash?.effectiveCheckinHours ?? st.effectiveCheckinHours
            quietStartHour = dash?.effectiveQuietStartHour ?? st.effectiveQuietStartHour
            quietEndHour = dash?.effectiveQuietEndHour ?? st.effectiveQuietEndHour
            quietSilencesDistractions = dash?.isQuietSilencingDistractions ?? st.isQuietSilencingDistractions
        }
        #if os(iOS)
        .onChange(of: selectedAvatarPhoto) { newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    let ok = store.saveCustomAvatar(data)
                    avatarMsg = ok ? "Saved uploaded photo!" : "Could not read that image format."
                } else {
                    avatarMsg = "Failed to load selected photo."
                }
            }
        }
        #endif
    }

    private var avatarURLFieldBinding: Binding<String> {
        Binding(
            get: { store.isCustomUploadedAvatar ? "" : store.avatarURL },
            set: { newValue in
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, store.isCustomUploadedAvatar {
                    try? FileManager.default.removeItem(at: BrainStore.customAvatarFileURL)
                }
                store.avatarURL = trimmed
                avatarMsg = nil
            }
        )
    }

    #if os(macOS)
    private func pickMacAvatarPhoto() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = "Choose Coach Avatar Image"
        guard panel.runModal() == .OK, let url = panel.url,
              let data = try? Data(contentsOf: url) else {
            return
        }
        let ok = store.saveCustomAvatar(data)
        avatarMsg = ok ? "Saved uploaded photo!" : "Could not read that image file."
    }
    #endif
}
