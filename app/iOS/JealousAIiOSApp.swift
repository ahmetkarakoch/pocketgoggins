import PhotosUI
import SwiftUI
import UIKit

@main
struct JealousAIiOSApp: App {
    @StateObject private var store = BrainStore()
    @StateObject private var alerts = iOSAlertEngine()

    var body: some Scene {
        WindowGroup {
            iOSRootView(store: store, alerts: alerts)
                .onAppear {
                    store.onMacAlert = { alert in
                        alerts.triggerRoastAlert(title: alert.title, message: alert.body)
                    }
                    store.startAutoRefresh(interval: 15)
                    alerts.requestNotificationPermission()
                    if store.backendMode == .standalone && store.hasCompletedOnboarding {
                        store.scheduleDailyLocalReminders(swimEnabled: store.localEngine.state.swimScheduleEnabled)
                    }
                }
                .onOpenURL { url in
                    let scheme = url.scheme?.lowercased() ?? ""
                    guard scheme == "jealousai" || scheme == "pocketgoggins" else { return }
                    let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
                    let items = comps?.queryItems ?? []
                    let title = items.first(where: { $0.name == "title" })?.value ?? "Pocket Goggins"
                    let msg = items.first(where: { $0.name == "msg" })?.value ?? "Put the distractions down and get back to work."
                    alerts.triggerRoastAlert(title: title, message: msg)
                    Task { await store.refresh(silent: true) }
                }
        }
    }
}

struct iOSRootView: View {
    @ObservedObject var store: BrainStore
    @ObservedObject var alerts: iOSAlertEngine
    @State private var selectedTab = 0
    @State private var proofCaption = ""
    @State private var pendingProofImage: Data?
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var showCamera = false
    @State private var showSettings = false
    @State private var pendingOnboardingStep: Int?

    var body: some View {
        TabView(selection: $selectedTab) {
            navWrapped(title: AppBrand.displayName) {
                DashboardView(store: store)
            }
            .tabItem { Label("Today", systemImage: "flame.fill") }
            .tag(0)

            navWrapped(title: "Progress & Plans") {
                ProgressLogsView(store: store)
            }
            .tabItem { Label("Progress", systemImage: "chart.line.uptrend.xyaxis") }
            .tag(1)

            navWrapped(title: "Wins & Catastrophes") {
                LedgerView(store: store)
            }
            .tabItem { Label("Ledger", systemImage: "list.bullet.rectangle.portrait.fill") }
            .tag(2)

            navWrapped(title: "AI Chat & Proof") {
                ChatAndProofView(
                    store: store,
                    proofCaption: $proofCaption,
                    pendingProofImage: $pendingProofImage,
                    onPickCamera: { showCamera = true },
                    onPickLibrary: { showPhotoPicker = true }
                )
            }
            .tabItem { Label("Chat & Proof", systemImage: "camera.viewfinder") }
            .tag(3)

            navWrapped(title: "Games") {
                WorldCountriesView(store: store, includeWordleTab: true)
            }
            .tabItem { Label("Games", systemImage: "gamecontroller.fill") }
            .tag(4)
        }
        .tint(EnforcerTheme.accentViolet)
        .preferredColorScheme(.dark)
        .onChange(of: selectedTab) { _ in
            dismissKeyboard()
        }
        .fullScreenCover(isPresented: Binding(
            get: { !store.hasCompletedOnboarding || store.showOnboardingSheet },
            set: { val in
                if !val {
                    store.showOnboardingSheet = false
                    store.hasCompletedOnboarding = true
                }
            }
        )) {
            OnboardingWizardView(store: store)
        }
        .sheet(isPresented: $showSettings, onDismiss: {
            if let step = pendingOnboardingStep {
                pendingOnboardingStep = nil
                store.openSetup(atStep: step)
            }
        }) {
            NavigationStack {
                ZStack {
                    LinearGradient(
                        colors: [EnforcerTheme.bgTop, EnforcerTheme.bgBottom],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .ignoresSafeArea()
                    SettingsView(
                        store: store,
                        extraContent: AnyView(iosSettingsCard),
                        onOpenOnboarding: { step in
                            pendingOnboardingStep = step
                            showSettings = false
                        }
                    )
                }
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { showSettings = false }
                    }
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Done") { dismissKeyboard() }
                            .fontWeight(.semibold)
                    }
                }
            }
            .preferredColorScheme(.dark)
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotoItem, matching: .images)
        .onChange(of: selectedPhotoItem) { newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    pendingProofImage = data
                }
                selectedPhotoItem = nil
            }
        }
        .sheet(isPresented: $showCamera) {
            CameraCaptureView { imageData in
                pendingProofImage = imageData
            }
        }
    }

    @ViewBuilder
    private func navWrapped<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [EnforcerTheme.bgTop, EnforcerTheme.bgBottom],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()
                content()
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if let dash = store.dashboard {
                        Text("Mood \(dash.mood)")
                            .font(.caption.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(EnforcerTheme.moodColor(for: dash.mood, doghouse: dash.doghouse).opacity(0.25), in: Capsule())
                            .foregroundStyle(EnforcerTheme.moodColor(for: dash.mood, doghouse: dash.doghouse))
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        Button {
                            Task { await store.refresh() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        Button {
                            showSettings = true
                        } label: {
                            Image(systemName: "gearshape.fill")
                        }
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { dismissKeyboard() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private var iosSettingsCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "iPhone Speaker & Notifications", icon: "speaker.wave.3.fill")
                Toggle("Speak roasts out loud on speaker", isOn: $alerts.speakerRoastsEnabled)
                Button("Test Simultaneous Speaker + Notification") {
                    alerts.triggerRoastAlert(
                        title: "Pocket Goggins · Mood \(store.dashboard?.mood ?? 15)/100",
                        message: "Put the phone down and handle your daily habits."
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(EnforcerTheme.accentViolet)
            }
        }
    }
}

struct CameraCaptureView: UIViewControllerRepresentable {
    let onCapture: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let parent: CameraCaptureView
        init(_ parent: CameraCaptureView) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage, let data = img.jpegData(compressionQuality: 0.8) {
                parent.onCapture(data)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
