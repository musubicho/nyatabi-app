import LedgerDomain
import LedgerPersistence
import PhotosUI
import SwiftUI

struct PlanFormDraft: Codable, Hashable, Sendable {
    var kind: String
    var title: String
    var startDate: String?
    var startTime: String?
    var endDate: String?
    var endTime: String?
    var timeZone: String?
    var endTimeZone: String?
    var confirmation: String?
    var note: String?
    var place: PlaceHint?
    var endPlace: PlaceHint?
}

struct PlanAssistantBar: View {
    var assistant: FormAssistant<PlanFormDraft>
    var placeholder: String
    var onSignedIn: () -> Void
    var onSend: (String, [AgentImage]) -> Void

    @State private var text = ""
    @State private var height: CGFloat = 60
    @State private var pickingPhoto = false
    @State private var photo: PhotosPickerItem?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if assistant.pendingSignIn != nil {
                AISignInPanel(context: .form, compact: true, onManual: {
                    text = assistant.pendingSignIn?.text ?? text
                    assistant.dismissSignIn()
                }, onSignedIn: onSignedIn)
                    .padding(Spacing.m)
                    .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                    .padding(.horizontal, Spacing.l)
            } else if let reply {
                Text(reply).font(.caption).foregroundStyle(.secondary).lineLimit(3).padding(.horizontal, Spacing.l + Spacing.xs)
            }
            LedgerFormComposer(text: $text, height: $height, isRunning: assistant.isRunning, showsConversation: false,
                               onFocus: {}, onSend: { value, _ in send(value, images: []) }, onStop: assistant.stop,
                               placeholder: placeholder, attachmentMenu: menu)
                .frame(height: height)
        }
        .padding(.top, Spacing.s)
        .background(Color.pageBackground)
        .photosPicker(isPresented: $pickingPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task { @MainActor in
                guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data),
                      let jpeg = LedgerViewController.receiptJPEG(image) else { return }
                send(text.isEmpty ? "从这张截图填写这一项" : text, images: [AgentImage(mimeType: "image/jpeg", data: jpeg)])
            }
        }
    }

    private var reply: String? {
        guard let last = assistant.messages.last, !last.isUser else { return nil }
        return last.text.isEmpty ? "正在整理…" : last.text
    }

    private var menu: UIMenu {
        UIMenu(children: [UIAction(title: "从相册选截图", image: UIImage(systemName: "photo.on.rectangle")) { _ in pickingPhoto = true }])
    }

    private func send(_ value: String, images: [AgentImage]) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !images.isEmpty, !assistant.isRunning else { return }
        text = ""
        onSend(trimmed, images)
        if assistant.pendingSignIn != nil { UIApplication.shared.dismissKeyboard() }
    }
}
