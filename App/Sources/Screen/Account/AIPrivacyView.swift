import LedgerPersistence
import SwiftUI
import UIKit

struct AIPrivacyView: View {
    @State private var disclosure: AIPrivacy.Disclosure?
    @State private var message: String?
    @State private var busy = false
    @State private var confirmingSyncOff = false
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
                                catch { message = NetworkFailure.message(error) }
                                busy = false
                            }
                        }.accessibilityIdentifier("privacy-ai-allow")
                    }
                } header: { Text(disclosure.source.title) }
            }
            if AccountModel.shared.isSignedIn {
                Section {
                    Toggle("Cloud Sync for Ledgers", isOn: Binding(
                        get: { AccountModel.shared.cloudSync },
                        set: { on in if on { setCloudSync(true) } else { confirmingSyncOff = true } }
                    ))
                    .accessibilityIdentifier("privacy-cloud-sync")
                } footer: {
                    Text("When on, ledgers are stored on the server so AI replies can finish in the background and new devices sync automatically. Shared ledgers always sync.")
                }
            }
            Section {
                if AIPrivacy.shared.isAuthorized || AccountModel.shared.isSignedIn {
                    Button("Withdraw All AI Permissions", role: .destructive) {
                        busy = true
                        Task {
                            do { try await AIPrivacy.shared.revoke(); await refresh() }
                            catch { message = NetworkFailure.message(error) }
                            busy = false
                        }
                    }.accessibilityIdentifier("privacy-ai-revoke")
                }
            }
            if let message { Section { Text(message).foregroundStyle(.secondary) } }
        }
        .disabled(busy)
        .confirmationDialog("Turn Off Cloud Sync?", isPresented: $confirmingSyncOff, titleVisibility: .visible) {
            Button("Turn Off and Delete from Server", role: .destructive) { setCloudSync(false) }
        } message: {
            Text("Your private ledgers will be deleted from the server. Everything on this iPhone stays, and shared ledgers keep syncing.")
        }
        .settingsStyle()
        .task { await refresh() }
    }
    private func setCloudSync(_ enabled: Bool) {
        busy = true
        Task {
            do { try await AccountModel.shared.setCloudSync(enabled); message = nil }
            catch { message = NetworkFailure.message(error) }
            busy = false
        }
    }

    private func refresh() async {
        do { disclosure = try await AIPrivacy.shared.disclosure(); message = nil }
        catch { message = NetworkFailure.message(error) }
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
