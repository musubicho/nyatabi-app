import SwiftUI
import UIKit

struct AISignInPanel: View {
    enum Context { case compose(String?), receipt, form }
    var context: Context
    var compact = false
    var onManual: (() -> Void)?
    var onSignedIn: () -> Void

    @State private var account = AccountModel.shared
    @State private var lobehub = LobeHubAccount.shared

    static func notice(trip: Bool) -> String {
        trip ? "登录后，AI 帮你排行程、记账 · 每月有免费额度" : "登录后，AI 帮你记账 · 每月有免费额度"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? Spacing.s : Spacing.l) {
            Text(title)
                .font(compact ? .subheadline.weight(.semibold) : .system(.title3, design: .rounded, weight: .bold))
                .accessibilityIdentifier("sign-in-title")
            if case .compose(let text?) = context {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(text)
                        .padding(Spacing.m)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                        .accessibilityIdentifier("sign-in-pending-text")
                    Text("这句话已经留着，登录后自动发出").font(.caption).foregroundStyle(.secondary)
                }
            }
            if !compact {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    benefit("每月有免费额度")
                    benefit("换手机登录，旅行和账都还在")
                }
            }
            AppleSignInButton()
            #if DEBUG
            if let session = Self.debugSession {
                Button("Debug 登录") { account.signIn(debugSession: session) }.accessibilityIdentifier("signin-debug")
            }
            #endif
            HStack {
                Button("用 LobeHub 账号") { lobehub.signIn() }
                    .foregroundStyle(Color.accentColor)
                    .accessibilityIdentifier("sign-in-lobehub")
                Spacer()
                if let onManual {
                    Button("先自己填", action: onManual)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("sign-in-manual")
                }
            }
            .font(.subheadline)
            if let message = account.message ?? lobehub.message {
                Text(message).font(.footnote).foregroundStyle(.red)
            }
        }
        .disabled(account.isBusy)
        .lobeHubVerificationSheet()
        .onChange(of: account.isSignedIn || lobehub.isSignedIn) { _, signedIn in
            if signedIn { onSignedIn() }
        }
    }

    #if DEBUG
    private static var debugSession: String? {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.firstIndex(of: "-debug-panel-session").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    }
    #endif

    private var title: String {
        if compact { return "登录后，AI 帮你填这一项" }
        return switch context {
        case .compose: "登录后，AI 接着帮你"
        case .receipt: "小票已保存，登录后马上识别"
        case .form: "登录后，AI 帮你填"
        }
    }

    private func benefit(_ text: String) -> some View {
        Label {
            Text(text).font(.subheadline)
        } icon: {
            Image(systemName: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(Color.matcha)
        }
    }
}

extension UIApplication {
    func dismissKeyboard() {
        sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

extension UIViewController {
    func presentSignIn(_ context: AISignInPanel.Context, onManual: (() -> Void)?, onSignedIn: @escaping () -> Void) {
        weak var host: UIViewController?
        let finish: (@escaping () -> Void) -> Void = { next in
            let panel = host
            Task { @MainActor in close(panel, then: next) }
        }
        let panel = AISignInPanel(context: context, onManual: onManual.map { manual in { finish(manual) } }, onSignedIn: { finish(onSignedIn) })
            .padding(Spacing.xl)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Color.pageBackground)
        let controller = UIHostingController(rootView: panel)
        controller.view.backgroundColor = .pageBackground
        controller.sheetPresentationController?.detents = [.medium()]
        controller.sheetPresentationController?.prefersGrabberVisible = true
        host = controller
        (navigationController ?? self).present(controller, animated: true)
    }
}

@MainActor private func close(_ panel: UIViewController?, then next: @escaping () -> Void) {
    guard let panel, let presenter = panel.presentingViewController else { return next() }
    // A LobeHub sign-in closes its Safari sheet at the same moment; a dismiss issued mid-transition can be dropped along with its completion.
    if let transition = panel.presentedViewController?.transitionCoordinator ?? panel.transitionCoordinator {
        transition.animate(alongsideTransition: nil) { _ in close(panel, then: next) }
        return
    }
    presenter.dismiss(animated: true, completion: next)
}
