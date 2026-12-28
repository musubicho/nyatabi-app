import CoreLocation
import LedgerPersistence
import LedgerSync
import SwiftUI
import UIKit

struct AIPrivacyView: View {
    @State private var disclosure = AIPrivacy.shared.knownDisclosure
    @State private var message: String?
    @State private var busy = false
    @State private var confirmingSyncOff = false
    @State private var confirmingWithdraw = false
    @State private var location = CLLocationManager().authorizationStatus
    @Environment(\.openURL) private var openURL
    var onAllow: () async throws -> Void
    var onOpenMemory: () -> Void

    private var granted: Bool { disclosure?.granted == true }
    private var showsGranted: Bool { disclosure == nil || granted }
    private static let placeholderProcessor = AIProcessor(kind: "model", name: "Processor", host: "example.com")

    var body: some View {
        Form {
            status
            Section {
                TileRow(String(localized: "Messages & Photos"), subtitle: String(localized: "What you type and attach, plus related chat history"), symbol: "photo", color: .secondary)
                TileRow(String(localized: "Ledger Details"), subtitle: String(localized: "Amounts, people and itinerary"), symbol: "book.closed", color: .secondary)
                Button { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } } label: {
                    TileRow(String(localized: "Location"), subtitle: String(localized: "Only when you turn it on or allow once"), symbol: "mappin", color: .secondary, chevron: true) {
                        Text(locationTitle)
                    }
                }
                .accessibilityIdentifier("privacy-location")
                if AISource.isCloud {
                    Button(action: onOpenMemory) {
                        TileRow(String(localized: "Saved Memories"), subtitle: String(localized: "Preferences you share, including diet and health notes"), symbol: "bookmark", color: .secondary, chevron: true)
                    }
                    .accessibilityIdentifier("privacy-memories")
                }
            } header: {
                if showsGranted { Text("What AI Receives") } else { Text("If You Allow AI, It Receives") }
            } footer: {
                if granted { Text("Sent only when you use AI. Data already sent isn't recalled if you withdraw.") }
            }
            .listRowBackground(Color.cardBackground)
            Section {
                ForEach(disclosure?.processors ?? [Self.placeholderProcessor]) { processor in
                    TileRow(processor.name, subtitle: processor.name == processor.host ? Self.kindTitle(processor.kind) : "\(Self.kindTitle(processor.kind)) · \(processor.host)",
                            symbol: Self.kindSymbol(processor.kind), color: .secondary)
                }
                .redacted(reason: disclosure == nil ? .placeholder : [])
            } header: {
                if showsGranted { Text("Processed By") } else { Text("Would Be Processed By") }
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if !showsGranted { Text("Nothing is sent until you allow AI.") }
                }
            }
            .listRowBackground(Color.cardBackground)
            if AccountModel.shared.isSignedIn {
                Section {
                    Toggle(isOn: Binding(
                        get: { AccountModel.shared.cloudSync },
                        set: { on in if on { setCloudSync(true) } else { confirmingSyncOff = true } }
                    )) {
                        TileRow(String(localized: "Cloud Sync for Ledgers"), symbol: "icloud", color: .secondary)
                    }
                    .accessibilityIdentifier("privacy-cloud-sync")
                } header: {
                    Text("Sync")
                } footer: {
                    Text("Private ledgers are kept on the server so new devices sync. Shared ledgers always sync.")
                }
                .listRowBackground(Color.cardBackground)
            }
            Section {
                TileRow(String(localized: "Automatic Categories"), symbol: "tag.fill", color: .secondary) {
                    Text(CategoryModel.isReady ? String(localized: "Apple Intelligence") : String(localized: "Basic"))
                }
            } header: {
                Text("On This iPhone")
            } footer: {
                Text("Expense categories come from your past expenses, plans and keywords. With Apple Intelligence on (iPhone 15 Pro or later), names those miss are sorted on this iPhone too. Nothing is sent.")
            }
            .listRowBackground(Color.cardBackground)
            Section {
                Link(destination: PaywallLinks.privacy) {
                    HStack {
                        Text("Privacy Policy")
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                }
                .tint(.primary)
            }
            .listRowBackground(Color.cardBackground)
            if granted || AIPrivacy.shared.isAuthorized {
                Section {
                    Button("Withdraw AI Permission", role: .destructive) { confirmingWithdraw = true }
                        .accessibilityIdentifier("privacy-ai-revoke")
                } footer: {
                    Text("AI is optional. You can keep recording by hand.")
                }
                .listRowBackground(Color.cardBackground)
            }
            if let message { Section { Text(message).foregroundStyle(.secondary) }.listRowBackground(Color.cardBackground) }
        }
        .disabled(busy)
        .alert("Turn Off Cloud Sync?", isPresented: $confirmingSyncOff) {
            Button("Turn Off and Delete from Server", role: .destructive) { setCloudSync(false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your private ledgers will be deleted from the server. Everything on this iPhone stays, and shared ledgers keep syncing.")
        }
        .alert("Withdraw AI Permission?", isPresented: $confirmingWithdraw) {
            Button("Withdraw", role: .destructive, action: withdraw)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("AI stops receiving new requests. Data already sent isn't recalled.")
        }
        .settingsStyle()
        .task { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            location = CLLocationManager().authorizationStatus
        }
    }

    private var status: some View {
        Section {
            // Both layouts are always laid out so loading, on and off never change the row's height.
            ZStack(alignment: .topLeading) {
                ForEach([true, false], id: \.self) { on in
                    statusContent(granted: on, shown: on == showsGranted)
                        .opacity(on == showsGranted ? 1 : 0)
                        .allowsHitTesting(on == showsGranted)
                        .accessibilityHidden(on != showsGranted)
                }
            }
            .redacted(reason: disclosure == nil ? .placeholder : [])
            .padding(.vertical, Spacing.xs)
        }
        .listRowBackground(Color.cardBackground)
    }

    // The layout that is not shown keeps its size but its button is .hidden(): opacity and accessibilityHidden alone still left
    // "Review and Allow" in the accessibility tree after AI was allowed.
    private func statusContent(granted: Bool, shown: Bool) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(spacing: Spacing.m) {
                MusubiIcon(symbol: "sparkles")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(granted ? Color.accentColor : .secondary)
                    .frame(width: 44, height: 44)
                    .background((granted ? Color.accentColor : .secondary).opacity(0.16), in: RoundedRectangle(cornerRadius: Spacing.m, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    if granted {
                        Text("AI Is On").font(.headline)
                        Text("Allowed for \((disclosure?.source ?? AISource.current).title) AI. Chat with the assistant and scan receipts anytime.").font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Text("AI Is Off").font(.headline)
                        Text("Recording by hand works without it. Allow AI to chat with the assistant and scan receipts.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                Spacer()
                if granted {
                    Label("Allowed", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.matcha)
                        .frame(height: 28)
                } else if shown {
                    allowButton
                } else {
                    allowButton.hidden()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var allowButton: some View {
        Button("Review and Allow", action: allow)
            .buttonStyle(.capsule(.primary))
            .controlSize(.small)
            .accessibilityIdentifier("privacy-ai-allow")
    }

    private var locationTitle: String {
        switch location {
        case .authorizedAlways: String(localized: "Always")
        case .authorizedWhenInUse: String(localized: "While Using")
        case .denied, .restricted: String(localized: "Off")
        default: String(localized: "Not Set")
        }
    }

    private static func kindTitle(_ kind: String) -> String {
        switch kind {
        case "memory": String(localized: "Memory")
        case "web": String(localized: "Web Search & Pages")
        default: String(localized: "Model")
        }
    }

    private static func kindSymbol(_ kind: String) -> String {
        switch kind {
        case "memory": "bookmark"
        case "web": "magnifyingglass"
        default: "cpu"
        }
    }

    private func allow() {
        busy = true
        Task {
            do { try await onAllow(); await refresh() }
            catch { message = NetworkFailure.message(error) }
            busy = false
        }
    }

    private func withdraw() {
        busy = true
        Task {
            do { try await AIPrivacy.shared.revoke(); await refresh() }
            catch { message = NetworkFailure.message(error) }
            busy = false
        }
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
        do { disclosure = try await AIPrivacy.shared.disclosure(refresh: true); message = nil }
        catch { message = NetworkFailure.message(error) }
    }
}

final class AIPrivacyViewController: UIHostingController<AIPrivacyView> {
    init() {
        super.init(rootView: AIPrivacyView(onAllow: {}, onOpenMemory: {}))
        title = String(localized: "Privacy")
        rootView = AIPrivacyView { [weak self] in
            guard let self else { return }
            _ = try await AIPrivacy.shared.authorize(from: self)
        } onOpenMemory: { [weak self] in
            self?.navigationController?.pushViewController(AgentMemoryViewController(), animated: true)
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }
}
