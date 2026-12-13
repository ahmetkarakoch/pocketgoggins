import SwiftUI

struct ChatAndProofView: View {
    @ObservedObject var store: BrainStore
    @Binding var proofCaption: String
    @Binding var pendingProofImage: Data?
    @State private var messageText = ""
    let onPickCamera: (() -> Void)?
    let onPickLibrary: (() -> Void)?

    init(
        store: BrainStore,
        proofCaption: Binding<String>,
        pendingProofImage: Binding<Data?>,
        onPickCamera: (() -> Void)? = nil,
        onPickLibrary: (() -> Void)? = nil
    ) {
        self.store = store
        self._proofCaption = proofCaption
        self._pendingProofImage = pendingProofImage
        self.onPickCamera = onPickCamera
        self.onPickLibrary = onPickLibrary
    }

    var body: some View {
        VStack(spacing: 12) {
            GlassCard(accent: (store.dashboard?.doghouse == true) ? EnforcerTheme.menace : EnforcerTheme.accentViolet.opacity(0.5)) {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(
                        title: "Vision Proof-of-Work (Hydrogen)",
                        icon: "camera.viewfinder",
                        trailing: (store.dashboard?.doghouse == true) ? "UNLOCK DOGHOUSE" : "Earn Mood Drop"
                    )

                    if store.isUploadingProof {
                        HStack(spacing: 10) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Verifying photo with Gemini Hydrogen...")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        .padding(.vertical, 6)
                    } else if let imgData = pendingProofImage {
                        HStack(alignment: .top, spacing: 12) {
                            ZStack(alignment: .topTrailing) {
                                if let thumb = platformImage(from: imgData) {
                                    thumb
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 72, height: 72)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                } else {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color.white.opacity(0.1))
                                        .frame(width: 72, height: 72)
                                        .overlay {
                                            Image(systemName: "photo.fill")
                                                .foregroundStyle(.white.opacity(0.7))
                                        }
                                }
                                Button {
                                    pendingProofImage = nil
                                    proofCaption = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 18))
                                        .foregroundStyle(.white, Color.black.opacity(0.75))
                                }
                                .buttonStyle(.plain)
                                .offset(x: 5, y: -5)
                            }

                            VStack(alignment: .leading, spacing: 8) {
                                TextField("Add a quick note (optional)...", text: $proofCaption)
                                    .textFieldStyle(.roundedBorder)
                                    .submitLabel(.send)
                                    .onSubmit(sendPendingProof)

                                HStack(spacing: 8) {
                                    Button(action: sendPendingProof) {
                                        Label("Send Proof", systemImage: "paperplane.fill")
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(EnforcerTheme.accentViolet)

                                    Button("Discard") {
                                        dismissKeyboard()
                                        pendingProofImage = nil
                                        proofCaption = ""
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                        }
                    } else {
                        HStack(spacing: 10) {
                            if let onPickCamera {
                                Button(action: onPickCamera) {
                                    Label("Take Photo", systemImage: "camera.fill")
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(EnforcerTheme.accentViolet)
                            }
                            if let onPickLibrary {
                                Button(action: onPickLibrary) {
                                    Label("Choose Photo", systemImage: "photo.on.rectangle")
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        Text("Pick or snap a photo first — you'll preview it and can add a note before sending.")
                            .font(.caption2)
                            .foregroundStyle(EnforcerTheme.subtleText)
                    }

                    if let proof = store.lastProofResult {
                        HStack(spacing: 8) {
                            Image(systemName: proof.approved ? "checkmark.shield.fill" : "xmark.shield.fill")
                                .foregroundStyle(proof.approved ? EnforcerTheme.chill : EnforcerTheme.hot)
                            Text("\(proof.approved ? "Approved (-\(proof.moodDrop) mood)" : "Rejected") · \(proof.modelUsed): \(proof.reply)")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.9))
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if store.chatMessages.isEmpty {
                            Text("Tell your enforcer what you finished today, ask what's due, or negotiate your plan.")
                                .font(.caption)
                                .foregroundStyle(EnforcerTheme.subtleText)
                                .padding(.top, 24)
                        }
                        ForEach(store.chatMessages) { msg in
                            HStack {
                                if msg.isUser { Spacer(minLength: 40) }
                                VStack(alignment: msg.isUser ? .trailing : .leading, spacing: 4) {
                                    Text(msg.text)
                                        .font(.subheadline)
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 9)
                                        .background(
                                            msg.isUser
                                                ? AnyShapeStyle(EnforcerTheme.accentViolet.opacity(0.75))
                                                : AnyShapeStyle(Color.white.opacity(0.09)),
                                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        )
                                    if !msg.updates.isEmpty {
                                        Text("Saved: " + msg.updates.joined(separator: " · "))
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(EnforcerTheme.chill)
                                    }
                                }
                                if !msg.isUser { Spacer(minLength: 40) }
                            }
                            .id(msg.id)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollDismissesKeyboard(.interactively)
                .contentShape(Rectangle())
                .onTapGesture {
                    dismissKeyboard()
                }
                .onChange(of: store.chatMessages.count) { _ in
                    if let last = store.chatMessages.last {
                        withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }

            HStack(spacing: 8) {
                TextField("Tell the AI what you finished or ask anything...", text: $messageText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(send)
                Button(action: send) {
                    Image(systemName: store.isSendingChat ? "hourglass" : "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundStyle(EnforcerTheme.accentViolet)
                }
                .buttonStyle(.plain)
                .disabled(store.isSendingChat)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }

    private func send() {
        let text = messageText
        messageText = ""
        Task { await store.sendChat(text) }
    }

    private func sendPendingProof() {
        guard let imageData = pendingProofImage else { return }
        dismissKeyboard()
        let caption = proofCaption
        pendingProofImage = nil
        proofCaption = ""
        Task { await store.uploadProof(imageData: imageData, caption: caption) }
    }
}
