import LedgerDomain
import LedgerPersistence
import PhotosUI
import SwiftUI

typealias PlanFormDraft = PlanDraftInput

struct PlanAssistantBar: View {
    var assistant: FormAssistant<PlanFormDraft>
    var placeholder: String
    var available: CGFloat
    var onSignedIn: () -> Void
    var onSend: (String, [AgentImage]) -> Void

    @State private var text = ""
    @State private var pickingPhoto = false
    @State private var photo: PhotosPickerItem?

    var body: some View {
        FormAssistantPanel(assistant: assistant, title: "AI 只帮你填这一项", placeholder: placeholder, available: available,
                           compactSignIn: true, attachmentMenu: menu, text: $text,
                           send: { value in _ = send(value, images: []) },
                           onManual: {
                               text = assistant.pendingSignIn?.text ?? text
                               assistant.dismissSignIn()
                           },
                           onSignedIn: onSignedIn) { EmptyView() }
            .photosPicker(isPresented: $pickingPhoto, selection: $photo, matching: .images)
            .onChange(of: photo) { _, item in
                guard let item else { return }
                photo = nil
                Task { @MainActor in
                    guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data),
                          let jpeg = LedgerViewController.receiptJPEG(image) else { return }
                    guard send(text.isEmpty ? "从这张截图填写这一项" : text, images: [AgentImage(mimeType: "image/jpeg", data: jpeg)]) else { return }
                    text = ""
                    if assistant.pendingSignIn != nil { UIApplication.shared.dismissKeyboard() }
                }
            }
    }

    private var menu: UIMenu {
        UIMenu(children: [UIAction(title: "从相册选截图", image: UIImage(systemName: "photo.on.rectangle")) { _ in pickingPhoto = true }])
    }

    private func send(_ value: String, images: [AgentImage]) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !images.isEmpty, !assistant.isRunning else { return false }
        onSend(trimmed, images)
        return true
    }
}
