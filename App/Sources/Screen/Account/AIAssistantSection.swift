import LedgerSync
import SafariServices
import SwiftUI

struct AIAssistantSection: View {
    @State private var account = AccountModel.shared
    @State private var lobehub = LobeHubAccount.shared
    @AppStorage(AISource.choiceKey) private var choice = AISource.cloud.rawValue
    var onShowMemory: () -> Void

    var body: some View {
        let both = account.isSignedIn && lobehub.isSignedIn
        let usesLobeHub = lobehub.isSignedIn && (!account.isSignedIn || choice == AISource.lobehub.rawValue)
        Group {
            if both {
                Section("AI 助手") {
                    Picker("AI 来源", selection: $choice) {
                        Text("Musubicho Cloud").tag(AISource.cloud.rawValue)
                        Text("LobeHub").tag(AISource.lobehub.rawValue)
                    }
                    .pickerStyle(.segmented)
                }
            }
            if usesLobeHub {
                LobeHubSection(showsHeader: !both, onShowMemory: onShowMemory)
            } else if account.isSignedIn {
                BillingSection(showsHeader: !both, onShowMemory: onShowMemory)
            }
            if !lobehub.isSignedIn {
                Section {
                    if !account.isSignedIn {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Musubicho Cloud").fontWeight(.semibold)
                            Text("登录 Musubicho 后使用。每月有免费额度，订阅 Pro 额度更高。").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Button { lobehub.signIn() } label: {
                        HStack(spacing: Spacing.m) {
                            Image("LobeHub").resizable().scaledToFit().frame(width: 30, height: 30).clipShape(.rect(cornerRadius: 7))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("用 LobeHub 登录").foregroundStyle(.primary)
                                Text("已有 LobeHub 账号？用它的额度使用 AI").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("lobehub-sign-in")
                } header: {
                    Text(account.isSignedIn ? "LobeHub" : "AI 助手")
                } footer: {
                    if let message = lobehub.message { Text(message).foregroundStyle(.red) }
                    else if !account.isSignedIn { Text("两种方式都没有登录时，手动记账照常可用。") }
                }
            }
        }
        .task { await lobehub.refresh() }
        .sheet(isPresented: Binding(get: { lobehub.verificationURL != nil }, set: { if !$0 { lobehub.cancelSignIn() } })) {
            if let url = lobehub.verificationURL { SafariView(url: url).ignoresSafeArea() }
        }
    }
}

private struct LobeHubSection: View {
    @State private var lobehub = LobeHubAccount.shared
    @State private var picksModel = false
    var showsHeader: Bool
    var onShowMemory: () -> Void

    var body: some View {
        Section {
            HStack(spacing: Spacing.m) {
                Image("LobeHub").resizable().scaledToFit().frame(width: 40, height: 40).clipShape(.rect(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text("LobeHub").fontWeight(.medium)
                    Text([lobehub.info?.name, lobehub.info?.email].compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Text("已连接").font(.caption.weight(.semibold)).foregroundStyle(Color.matcha)
            }
            Button { picksModel = true } label: {
                HStack {
                    Text("模型").foregroundStyle(.primary)
                    Spacer()
                    Text(lobehub.models.first { $0.id == lobehub.selectedId }?.name ?? LobeHub.storedModel?.name ?? "").foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            Button("已保存的记忆", action: onShowMemory)
            Button("退出 LobeHub", role: .destructive) { lobehub.signOut() }
        } header: {
            if showsHeader { Text("AI 助手") }
        } footer: {
            Text("对话保存在本机，用量计入你的 LobeHub 额度。")
        }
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
            }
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
