import AuthenticationServices
import LedgerPersistence
import SwiftUI

struct ProfileCard: View {
    var profile: Profile?
    var onOpen: () -> Void
    var onLogin: () -> Void
    @State private var model = AccountModel.shared

    var body: some View {
        Section {
            Button(action: onOpen) {
                HStack(spacing: Spacing.m) {
                    AvatarBadge(name: name, avatar: profile?.avatar, size: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name).font(.title3.weight(.semibold)).foregroundStyle(Color(uiColor: .label))
                        if model.isSignedIn {
                            Label { Text(model.providerTitle) } icon: { Circle().fill(Color.matcha).frame(width: 7, height: 7) }
                                .labelStyle(DotLabelStyle())
                        } else {
                            Text("未登录 · 账本只在这台 iPhone 上")
                        }
                    }
                    .font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel))
                    Spacer(minLength: Spacing.s)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color(uiColor: .tertiaryLabel))
                }
                .padding(.vertical, Spacing.xs)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("个人资料，\(name)")
            if !model.isSignedIn {
                Button(action: onLogin) {
                    Text("登录").font(.headline).frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("settings-login")
            }
        } footer: {
            if model.message != nil || !model.isSignedIn {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if let message = model.message { Text(message).foregroundStyle(.red) }
                    if !model.isSignedIn { Text("登录后本机账本会上传到你的账号，换手机登录即可恢复。") }
                }
            }
        }
        .listRowBackground(Color.cardBackground)
        .disabled(model.isBusy)
    }

    private var name: String {
        guard let name = profile?.displayName, !name.isEmpty else { return "我" }
        return name
    }
}

struct AccountSections: View {
    @State private var model = AccountModel.shared
    @State private var confirmsDeletion = false
    @State private var showsLogin = false

    var body: some View {
        if model.isSignedIn {
            Section {
                TileRow(model.providerTitle, subtitle: "账本已同步到你的账号", symbol: "checkmark", color: .matcha) {
                    if model.isBusy { ProgressView() }
                }
                Button { model.signOut() } label: {
                    TileRow("退出登录", symbol: "rectangle.portrait.and.arrow.right", color: .accentColor)
                }
            } header: {
                Text("账号")
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if let message = model.message { Text(message).foregroundStyle(.red) }
                    Text("退出后，账号中的账本在本机变为只读，重新登录即可恢复。")
                }
            }
            .listRowBackground(Color.cardBackground)
            .disabled(model.isBusy)
            Section {
                Button { confirmsDeletion = true } label: {
                    TileRow("注销账号", symbol: "person.crop.circle.badge.xmark", color: .red, titleColor: .red)
                }
            } footer: {
                Text("云端对话与账号将删除，本机账本保留；订阅请到系统设置取消。")
            }
            .listRowBackground(Color.cardBackground)
            .disabled(model.isBusy)
            .alert("注销账号？", isPresented: $confirmsDeletion) {
                Button("注销", role: .destructive) { model.deleteAccount() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("云端对话与账号将删除，本机账本保留；订阅请到系统设置取消。")
            }
        } else {
            Section {
                Button { showsLogin = true } label: {
                    Text("登录").font(.headline).frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("account-login")
            } header: {
                Text("账号")
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if let message = model.message { Text(message).foregroundStyle(.red) }
                    Text("登录后本机账本会上传到你的账号，换手机登录即可恢复。")
                }
            }
            .listRowBackground(Color.cardBackground)
            .disabled(model.isBusy)
            .sheet(isPresented: $showsLogin) { LoginView { showsLogin = false } }
        }
    }
}

extension AccountModel {
    var providerTitle: String { provider == .lobehub ? "已使用 LobeHub 登录" : "已使用 Apple 登录" }
}

private struct DotLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon
            configuration.title
        }
    }
}
