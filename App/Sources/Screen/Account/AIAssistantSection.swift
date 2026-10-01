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
        case .apple:
            BillingSection(showsHeader: true, onShowMemory: onShowMemory)
        case nil:
            Section("AI 助手") {
                Button(action: onLogin) {
                    TileRow("Musubicho Cloud", subtitle: "登录后使用，每月有免费额度", symbol: "sparkles", color: .accentColor, chevron: true) {
                        Text("登录")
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
                Section("AI 助手") {
                    Picker("AI 来源", selection: $choice) {
                        Text("Musubicho Cloud").tag(AISource.cloud.rawValue)
                        Text("LobeHub").tag(AISource.lobehub.rawValue)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("ai-source")
                }
                .listRowBackground(Color.cardBackground)
                if choice == AISource.lobehub.rawValue {
                    LobeHubSection(onShowMemory: onShowMemory)
                } else {
                    BillingSection(showsHeader: false, onShowMemory: onShowMemory)
                }
            } else {
                BillingSection(showsHeader: true, onShowMemory: onShowMemory)
                Section {
                    Button { account.signInWithLobeHub() } label: {
                        TileRow(title: "LobeHub", subtitle: "未连接，AI 先用 Musubicho Cloud", chevron: true) {
                            LobeHubIcon(size: 32)
                        } trailing: {
                            Text("重新连接")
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
    @State private var picksModel = false
    var onShowMemory: () -> Void

    var body: some View {
        Section {
            TileRow(title: "LobeHub", subtitle: [lobehub.info?.name, lobehub.info?.email].compactMap { $0 }.joined(separator: " · ")) {
                LobeHubIcon(size: 32)
            } trailing: {
                if lobehub.isSignedIn { Text("已连接").font(.caption.weight(.semibold)).foregroundStyle(Color.matcha) }
            }
            Button { picksModel = true } label: {
                TileRow("模型", symbol: "cpu", color: .kin, chevron: true) {
                    Text(lobehub.models.first { $0.id == lobehub.selectedId }?.name ?? LobeHub.storedModel?.name ?? "")
                }
            }
            Button(action: onShowMemory) { TileRow("已保存的记忆", symbol: "bookmark", color: .kin, chevron: true) }
        } footer: {
            Text("对话保存在本机，用量计入你的 LobeHub 额度。")
        }
        .listRowBackground(Color.cardBackground)
        .sheet(isPresented: $picksModel) { LobeHubModelPicker() }
    }
}

private struct LobeHubModelPicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var lobehub = LobeHubAccount.shared

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(lobehub.models) { model in
                        Button { lobehub.select(model); dismiss() } label: {
                            HStack {
                                Text(model.name).foregroundStyle(.primary)
                                Spacer()
                                if model.id == lobehub.selectedId { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                            }
                        }
                    }
                } header: {
                    Text("LobeHub 托管模型")
                } footer: {
                    Text("都能看懂小票照片、调用记账工具。用量按 LobeHub 的计价计入你的额度；换模型只影响之后的对话。")
                }
                .listRowBackground(Color.cardBackground)
            }
            .settingsStyle()
            .navigationTitle("模型")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .task { await lobehub.refresh() }
        }
    }
}

private struct SafariView: UIViewControllerRepresentable {
    var url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
