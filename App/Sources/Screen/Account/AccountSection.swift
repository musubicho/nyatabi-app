import AuthenticationServices
import SwiftUI

struct AccountSection: View {
    @State private var model = AccountModel.shared
    @State private var confirmsDeletion = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Section {
            if model.isSignedIn {
                HStack(spacing: Spacing.m) {
                    tile("checkmark.seal.fill", Color.matcha)
                    Text("已使用 Apple 登录").font(.body.weight(.medium))
                    Spacer()
                    if model.isBusy { ProgressView() }
                }
                Button { model.signOut() } label: {
                    HStack(spacing: Spacing.m) {
                        tile("rectangle.portrait.and.arrow.right", Color.accentColor)
                        Text("退出").font(.body.weight(.medium)).foregroundStyle(.primary)
                    }
                }
                Button { confirmsDeletion = true } label: {
                    HStack(spacing: Spacing.m) {
                        tile("person.crop.circle.badge.xmark", .red)
                        Text("注销账号").font(.body.weight(.medium)).foregroundStyle(.red)
                    }
                }
            } else {
                SignInWithAppleButton(.signIn, onRequest: model.prepare, onCompletion: model.signIn)
                    .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                    .frame(height: 44)
                    .overlay { if model.isBusy { ProgressView() } }
            }
        } header: {
            Text("账号")
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                if let message = model.message { Text(message).foregroundStyle(.red) }
                Text(model.isSignedIn
                     ? "退出后，账号中的账本在本机变为只读，重新登录即可恢复。"
                     : "登录后本机账本会上传到你的账号，在新设备登录即可恢复。")
            }
        }
        .listRowBackground(Color.cardBackground)
        .disabled(model.isBusy)
        .alert("注销账号？", isPresented: $confirmsDeletion) {
            Button("注销", role: .destructive) { model.deleteAccount() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("云端对话与账号将删除，本机账本保留；订阅请到系统设置取消")
        }
    }

    private func tile(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(color)
            .frame(width: 32, height: 32)
            .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
    }
}
