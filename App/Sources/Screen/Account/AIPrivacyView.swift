import SwiftUI
import UIKit

struct AIPrivacyView: View {
    @State private var disclosure: AIPrivacy.Disclosure?
    @State private var message: String?
    @State private var busy = false
    var onAllow: () async throws -> Void

    var body: some View {
        Form {
            Section {
                Text(AIPrivacy.dataNotice)
                if AISource.isCloud { Text(AIPrivacy.memoryNotice) }
                Text(AIPrivacy.choiceNotice)
            } header: { Text("AI Data Sharing") }
            if let disclosure {
                Section {
                    ForEach(disclosure.processors) { processor in
                        VStack(alignment: .leading) { Text(processor.name); Text(processor.host).font(.footnote).foregroundStyle(.secondary) }
                    }
                    if !disclosure.granted {
                        Button("Review and Allow AI") {
                            busy = true
                            Task {
                                do { try await onAllow(); await refresh() }
                                catch { message = error.localizedDescription }
                                busy = false
                            }
                        }.accessibilityIdentifier("privacy-ai-allow")
                    }
                } header: { Text(disclosure.source.title) }
            }
            Section {
                if AIPrivacy.shared.isAuthorized || AccountModel.shared.isSignedIn {
                    Button("Withdraw All AI Permissions", role: .destructive) {
                        busy = true
                        Task {
                            do { try await AIPrivacy.shared.revoke(); await refresh() }
                            catch { message = error.localizedDescription }
                            busy = false
                        }
                    }.accessibilityIdentifier("privacy-ai-revoke")
                }
            }
            if let message { Section { Text(message).foregroundStyle(.secondary) } }
        }
        .disabled(busy)
        .settingsStyle()
        .task { await refresh() }
    }
    private func refresh() async {
        do { disclosure = try await AIPrivacy.shared.disclosure(); message = nil }
        catch { message = error.localizedDescription }
    }
}

final class AIPrivacyViewController: UIHostingController<AIPrivacyView> {
    init() {
        super.init(rootView: AIPrivacyView(onAllow: {}))
        title = String(localized: "Privacy")
        rootView = AIPrivacyView { [weak self] in
            guard let self else { return }
            _ = try await AIPrivacy.shared.authorize(from: self)
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }
}
