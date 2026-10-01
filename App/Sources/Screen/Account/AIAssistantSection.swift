import LedgerSync
import SafariServices
import SwiftUI

struct AIAssistantSection: View {
    @State private var account = AccountModel.shared
    @State private var lobehub = LobeHubAccount.shared
    @AppStorage(AISource.choiceKey) private var choice = AISource.cloud.rawValue
    var onLogin: () -> Void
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
                .listRowBackground(Color.cardBackground)
            }
            if usesLobeHub {
                LobeHubSection(showsHeader: !both, onShowMemory: onShowMemory)
            } else if account.isSignedIn {
                BillingSection(showsHeader: !both, onShowMemory: onShowMemory)
            }
            if !lobehub.isSignedIn {
                Section {
                    if !account.isSignedIn {
                        Button(action: onLogin) {
                            TileRow("Musubicho Cloud", subtitle: "登录后使用，每月有免费额度", symbol: "sparkles", color: .accentColor, chevron: true) {
                                Text("登录")
                            }
                        }
                    }
                    Button { lobehub.signIn() } label: {
                        TileRow(title: "LobeHub", subtitle: account.isSignedIn ? "用 LobeHub 额度使用 AI" : "已有 LobeHub 账号？用它的额度", chevron: true) {
                            LobeHubIcon(size: 32)
                        } trailing: {
                            Text("登录")
                        }
                    }
                    .accessibilityIdentifier("lobehub-sign-in")
                } header: {
                    Text(account.isSignedIn ? "其他 AI 来源" : "AI 助手")
                } footer: {
                    if let message = lobehub.message { Text(message).foregroundStyle(.red) }
                    else if !account.isSignedIn { Text("两种方式都没有登录时，手动记账照常可用。") }
                }
                .listRowBackground(Color.cardBackground)
            }
        }
        .task { await lobehub.refresh() }
        .lobeHubVerificationSheet()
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

private struct LobeHubIcon: View {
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
    var showsHeader: Bool
    var onShowMemory: () -> Void

    var body: some View {
        Section {
            TileRow(title: "LobeHub", subtitle: [lobehub.info?.name, lobehub.info?.email].compactMap { $0 }.joined(separator: " · ")) {
                LobeHubIcon(size: 32)
            } trailing: {
                Text("已连接").font(.caption.weight(.semibold)).foregroundStyle(Color.matcha)
            }
            Button { picksModel = true } label: {
                TileRow("模型", symbol: "cpu", color: .kin, chevron: true) {
                    Text(lobehub.models.first { $0.id == lobehub.selectedId }?.name ?? LobeHub.storedModel?.name ?? "")
                }
            }
            Button(action: onShowMemory) { TileRow("已保存的记忆", symbol: "bookmark", color: .kin, chevron: true) }
            Button { lobehub.signOut() } label: {
                TileRow("退出 LobeHub", symbol: "rectangle.portrait.and.arrow.right", color: .accentColor)
            }
        } header: {
            if showsHeader { Text("AI 助手") }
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
