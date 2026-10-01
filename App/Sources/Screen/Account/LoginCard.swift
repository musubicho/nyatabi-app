import SwiftUI
import UIKit

struct LoginSheetCard: View {
    var context: LoginView.Context
    var hop: Int
    var stamped: Bool
    var onManual: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                LoginScene(horizon: geo.size.height - 8, shown: Set(LoginStage.allCases).subtracting([.sky]), hop: hop, scale: 0.36)
            }
            .frame(minHeight: 56, maxHeight: 110)
            .background(LinearGradient(colors: [Color(red: 0.95, green: 0.85, blue: 0.78), Color(red: 0.97, green: 0.93, blue: 0.89)], startPoint: .top, endPoint: .bottom))
            .clipped()
            VStack(alignment: .leading, spacing: Spacing.m) {
                Text(title)
                    .font(.system(.title3, design: .rounded, weight: .heavy))
                    .accessibilityIdentifier("sign-in-title")
                if case .compose(let text?) = context {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(text).font(.subheadline).accessibilityIdentifier("sign-in-pending-text")
                        Text("这句话已经留着，登录后自动发出").font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(Spacing.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.pageBackground, in: RoundedRectangle(cornerRadius: Spacing.m, style: .continuous))
                }
                LoginButtons(height: 50)
                if let onManual { ManualButton(action: onManual) }
            }
            .padding(.horizontal, Spacing.xl)
            .padding(.top, Spacing.l)
            .padding(.bottom, Spacing.s)
            .fixedSize(horizontal: false, vertical: true)
            .overlay(alignment: .topTrailing) {
                Postmark(stamped: true, shown: stamped).padding(.trailing, Spacing.xl).offset(y: -36)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.cardBackground)
    }

    private var title: String {
        switch context {
        case .compose: "登录后，AI 接着帮你"
        case .receipt: "小票已保存，登录后马上识别"
        case .form: "登录后，AI 帮你填"
        }
    }
}

struct LoginInlineCard: View {
    var compact: Bool
    var onManual: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(compact ? "登录后，AI 帮你填这一项" : "登录后，AI 帮你填")
                    .font(compact ? .subheadline.weight(.semibold) : .headline)
                    .accessibilityIdentifier("sign-in-title")
                if !compact {
                    Text("这句话已经留着，登录后自动发出").font(.footnote).foregroundStyle(.secondary)
                }
            }
            LoginButtons(compact: true, height: 44)
            if let onManual { ManualButton(action: onManual) }
        }
    }
}

struct LoginButtons: View {
    var compact = false
    var height: CGFloat
    @State private var account = AccountModel.shared
    @State private var lobehub = LobeHubAccount.shared
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: Spacing.s) {
            let layout = compact ? AnyLayout(HStackLayout(spacing: Spacing.s)) : AnyLayout(VStackLayout(spacing: Spacing.m))
            layout {
                Button(action: account.signInWithApple) {
                    Label(compact ? "Apple" : "通过 Apple 登录", systemImage: "apple.logo")
                        .labelStyle(LoginLabelStyle())
                        .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                        .frame(maxWidth: .infinity, minHeight: height)
                        .background(colorScheme == .dark ? Color.white : Color.black, in: shape)
                }
                .accessibilityIdentifier("sign-in-apple")
                Button(action: account.signInWithLobeHub) {
                    Label { Text(compact ? "LobeHub" : "通过 LobeHub 登录") } icon: { LobeHubIcon(size: compact ? 20 : 22) }
                        .labelStyle(LoginLabelStyle())
                        .foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity, minHeight: height)
                        .background(Color.cardBackground, in: shape)
                        .overlay { shape.strokeBorder(Color.primary.opacity(0.18), lineWidth: 1.5) }
                }
                .accessibilityIdentifier("sign-in-lobehub")
            }
            .font(compact ? .subheadline.weight(.semibold) : .headline)
            .buttonStyle(.plain)
            .opacity(account.isBusy ? 0.5 : 1)
            .overlay { if account.isBusy { ProgressView() } }
            #if DEBUG
            if let session = Self.debugSession {
                Button("Debug 登录") { account.signIn(debugSession: session) }.font(.footnote).accessibilityIdentifier("signin-debug")
            }
            #endif
            if let message = account.message ?? lobehub.message {
                Text(message).font(.footnote).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .disabled(account.isBusy)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Spacing.m, style: .continuous) }

    #if DEBUG
    private static var debugSession: String? {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.firstIndex(of: "-debug-panel-session").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    }
    #endif
}

private struct LoginLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Spacing.s) {
            configuration.icon
            configuration.title
        }
    }
}

private struct ManualButton: View {
    var action: () -> Void

    var body: some View {
        Button("先自己填", action: action)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("sign-in-manual")
    }
}

struct Postmark: View {
    var stamped: Bool
    var shown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Text("MUSUBICHO").font(.system(size: 7, weight: .bold)).tracking(1.5)
            Text(stamped ? "済" : "旅").font(.system(size: 20, weight: .black, design: .serif))
            Text("2026.10").font(.system(size: 7, weight: .bold)).tracking(1)
        }
        .foregroundStyle(Color.accentColor)
        .frame(width: 64, height: 64)
        .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2))
        .blendMode(.multiply)
        .rotationEffect(.degrees(shown ? -12 : -30))
        .scaleEffect(shown || reduceMotion ? 1 : 2)
        .opacity(shown ? 0.9 : 0)
        .animation(.spring(duration: 0.4, bounce: 0.35), value: shown)
        .accessibilityHidden(true)
    }
}

extension UIApplication {
    func dismissKeyboard() {
        sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

extension UIViewController {
    func presentSignIn(_ context: LoginView.Context, onManual: (() -> Void)?, onSignedIn: @escaping () -> Void) {
        weak var host: UIViewController?
        let finish: (@escaping () -> Void) -> Void = { next in
            let panel = host
            Task { @MainActor in close(panel, then: next) }
        }
        let login = LoginView(style: .sheet, context: context, onManual: onManual.map { manual in { finish(manual) } }, onSignedIn: { finish(onSignedIn) })
        let controller = UIHostingController(rootView: login)
        controller.view.backgroundColor = .cardBackground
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
