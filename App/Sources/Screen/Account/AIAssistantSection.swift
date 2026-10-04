import LedgerSync
import SafariServices
import SwiftUI

struct AIAssistantSection: View {
    @State private var account = AccountModel.shared
    var onLogin: () -> Void
    var onShowMemory: () -> Void

    var body: some View {
        switch account.provider {
        case .lobehub:
            LobeHubSourceSections(onShowMemory: onShowMemory)
        case .apple, .email:
            BillingSection(showsHeader: true, onShowMemory: onShowMemory)
        case nil where DeveloperMode.isSandbox:
            EmptyView()
        case nil:
            Section("AI Assistant") {
                Button(action: onLogin) {
                    TileRow("Musubicho Cloud", subtitle: String(localized: "Sign in to use · free quota every month"), symbol: "sparkles", color: .accentColor, chevron: true) {
                        Text("Sign In")
                    }
                }
                .accessibilityIdentifier("ai-login")
            }
            .listRowBackground(Color.cardBackground)
        }
    }
}

private struct LobeHubSourceSections: View {
    @State private var lobehub = LobeHubAccount.shared
    @State private var account = AccountModel.shared
    @AppStorage(AISource.choiceKey) private var choice = AISource.cloud.rawValue
    var onShowMemory: () -> Void

    var body: some View {
        Group {
            if lobehub.isSignedIn {
                if !DeveloperMode.isSandbox {
                    Section("AI Assistant") {
                        Menu {
                            Picker("AI Source", selection: $choice) {
                                Text("Musubicho Cloud").tag(AISource.cloud.rawValue)
                                Text("LobeHub").tag(AISource.lobehub.rawValue)
                            }
                        } label: {
                            TileRow(String(localized: "AI Source"), symbol: "sparkles", color: .accentColor) {
                                HStack(spacing: 4) {
                                    Text(choice == AISource.lobehub.rawValue ? "LobeHub" : "Musubicho Cloud")
                                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                                }
                                .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("ai-source")
                    }
                    .listRowBackground(Color.cardBackground)
                }
                if DeveloperMode.isSandbox || choice == AISource.lobehub.rawValue {
                    LobeHubSection()
                    BillingSection(showsHeader: true, showsCloudUsage: false, onShowMemory: onShowMemory)
                } else {
                    BillingSection(showsHeader: false, onShowMemory: onShowMemory)
                }
            } else {
                BillingSection(showsHeader: true, onShowMemory: onShowMemory)
                Section {
                    Button { account.signInWithLobeHub() } label: {
                        TileRow(title: "LobeHub", subtitle: DeveloperMode.isSandbox ? String(localized: "Not connected") : String(localized: "Not connected · AI uses Musubicho Cloud for now"), chevron: true) {
                            LobeHubIcon(size: 32)
                        } trailing: {
                            Text("Reconnect")
                        }
                    }
                    .accessibilityIdentifier("lobehub-reconnect")
                } footer: {
                    if let message = account.message ?? lobehub.message { Text(message).foregroundStyle(.red) }
                }
                .listRowBackground(Color.cardBackground)
                .disabled(account.isBusy)
                .lobeHubVerificationSheet()
            }
        }
        .task { await lobehub.refresh() }
    }
}

extension View {
    func lobeHubVerificationSheet() -> some View { modifier(LobeHubVerificationSheet()) }
}

private struct LobeHubVerificationSheet: ViewModifier {
    @State private var lobehub = LobeHubAccount.shared

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(get: { lobehub.verificationURL != nil }, set: { if !$0 { lobehub.cancelSignIn() } })) {
            if let url = lobehub.verificationURL { SafariView(url: url).ignoresSafeArea() }
        }
    }
}

struct LobeHubIcon: View {
    var size: CGFloat

    var body: some View {
        Image("LobeHub").resizable().scaledToFit()
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: size / 4, style: .continuous))
            .accessibilityHidden(true)
    }
}

private struct LobeHubSection: View {
    @State private var lobehub = LobeHubAccount.shared

    var body: some View {
        Section {
            TileRow(title: "LobeHub", subtitle: [lobehub.info?.name, lobehub.info?.email].compactMap { $0 }.joined(separator: " · ")) {
                LobeHubIcon(size: 32)
            } trailing: {
                if lobehub.isSignedIn { Text("Connected").font(.caption.weight(.semibold)).foregroundStyle(Color.matcha) }
            }
            Menu {
                Picker("Model", selection: Binding(get: { lobehub.selectedId }, set: { id in
                    if let model = lobehub.models.first(where: { $0.id == id }) { lobehub.select(model) }
                })) {
                    ForEach(lobehub.models) { Text($0.name).tag(Optional($0.id)) }
                }
            } label: {
                TileRow(String(localized: "Model"), symbol: "cpu", color: .kin) {
                    HStack(spacing: 4) {
                        Text(lobehub.models.first { $0.id == lobehub.selectedId }?.name ?? LobeHub.storedModel?.name ?? "")
                        Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.secondary)
                }
            }
        } footer: {
            Text("Chats are saved on this iPhone; usage counts toward your LobeHub quota.")
        }
        .listRowBackground(Color.cardBackground)
    }
}

private struct SafariView: UIViewControllerRepresentable {
    var url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
