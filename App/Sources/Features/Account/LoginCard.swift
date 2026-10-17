import SwiftUI
import UIKit

struct LoginSheetCard: View {
    var context: LoginView.Context
    var stamped: Bool
    var onManual: (() -> Void)?
    var onFit: ((CGFloat) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            HStack(alignment: .top, spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(title)
                        .font(.system(.title2, design: .rounded, weight: .heavy))
                        .accessibilityIdentifier("sign-in-title")
                    Text("Ledgers follow your account, even to a new phone").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                PostageStamp(stamped: stamped, shown: stamped).rotationEffect(.degrees(4))
            }
            if case .compose(let text?) = context {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(text).font(.subheadline).accessibilityIdentifier("sign-in-pending-text")
                    Text("Your message is saved and will be sent after you sign in").font(.footnote).foregroundStyle(.secondary)
                }
                .padding(Spacing.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.pageBackground, in: RoundedRectangle(cornerRadius: Spacing.m, style: .continuous))
            }
            LoginButtons(height: 50)
            if let onManual { ManualButton(action: onManual) }
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.top, Spacing.xl + Spacing.xs)
        .padding(.bottom, Spacing.s)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onFit?($0) }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.cardBackground)
    }

    private var title: String {
        switch context {
        case .compose: String(localized: "Sign in and Musubi will pick up from here")
        case .receipt: String(localized: "Receipt saved; it's read as soon as you sign in")
        case .form: String(localized: "Sign in and Musubi will fill it in")
        }
    }
}

struct LoginInlineCard: View {
    var compact: Bool
    var onManual: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(compact ? "Sign in and Musubi will fill this in" : "Sign in and Musubi will fill it in")
                    .font(compact ? .subheadline.weight(.semibold) : .headline)
                    .accessibilityIdentifier("sign-in-title")
                if !compact {
                    Text("Your message is saved and will be sent after you sign in").font(.footnote).foregroundStyle(.secondary)
                }
            }
            LoginButtons(compact: true, height: 44)
            if let onManual { ManualButton(action: onManual) }
        }
    }
}

struct LoginButtons: View {
    var compact = false
    var fill: Color = .pageBackground
    var height: CGFloat
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var account = AccountModel.shared
    @State private var lobehub = LobeHubAccount.shared
    @State private var pending: AccountModel.Provider?
    @State private var showsEmail = false

    var body: some View {
        VStack(spacing: Spacing.s) {
            #if DEV
            DevAccountButtons(height: height, fill: fill)
            #else
            let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: Spacing.m)) : AnyLayout(HStackLayout(spacing: compact ? Spacing.s : Spacing.m))
            layout {
                Button {
                    pending = .apple
                    account.signInWithApple()
                } label: {
                    Label { Text("Apple") } icon: { icon(.apple) { Image(systemName: "apple.logo") } }
                }
                .accessibilityLabel("Sign in with Apple")
                .accessibilityIdentifier("sign-in-apple")
                .opacity(account.isBusy && pending != .apple ? 0.5 : 1)
                Button {
                    pending = .lobehub
                    account.signInWithLobeHub()
                } label: {
                    Label { Text("LobeHub") } icon: { icon(.lobehub) { LobeHubIcon(size: compact ? 20 : 22) } }
                }
                .accessibilityLabel("Sign in with LobeHub")
                .accessibilityIdentifier("sign-in-lobehub")
                .opacity(account.isBusy && pending != .lobehub ? 0.5 : 1)
            }
            .font(compact ? .subheadline.weight(.semibold) : .headline)
            .buttonStyle(ProviderButtonStyle(height: height, fill: fill))
            #endif
            Button {
                account.message = nil
                showsEmail = true
            } label: {
                Text("Email sign-in")
                    .font(.footnote)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("sign-in-email")
            #if DEBUG
            if let session = Self.debugSession {
                Button("Debug Sign In") { account.signIn(debugSession: session) }.font(.footnote).accessibilityIdentifier("signin-debug")
            }
            #endif
        }
        .disabled(account.isBusy)
        .sheet(isPresented: $showsEmail) { EmailSignInView() }
        .onChange(of: account.message) { _, message in if let message, !showsEmail { Toast.show(message, style: .failure) } }
        .onChange(of: lobehub.message) { _, message in if let message { Toast.show(message, style: .failure) } }
    }

    @ViewBuilder
    private func icon(_ provider: AccountModel.Provider, @ViewBuilder _ image: () -> some View) -> some View {
        if account.isBusy, pending == provider { ProgressView() } else { image().font(.system(size: compact ? 20 : 22)) }
    }

    #if DEBUG
    private static var debugSession: String? {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.firstIndex(of: "-debug-panel-session").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    }
    #endif
}

struct ProviderButtonStyle: ButtonStyle {
    var height: CGFloat
    var fill: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(ProviderLabelStyle())
            .foregroundStyle(Color.primary)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(fill, in: Capsule())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

private struct ProviderLabelStyle: LabelStyle {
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
        Button("Fill It In Myself First", action: action)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("sign-in-manual")
    }
}

struct PostageStamp: View {
    var stamped: Bool
    var shown: Bool

    var body: some View {
        Image(LoginBackdrop.current.stamp)
            .resizable().scaledToFit()
            .frame(width: 42, height: 42)
            .frame(width: 56, height: 66)
            .background(Color(red: 0.97, green: 0.90, blue: 0.84))
            .padding(4)
            .overlay(Rectangle().strokeBorder(Color(red: 0.85, green: 0.80, blue: 0.73), style: StrokeStyle(lineWidth: 2, dash: [2, 3])))
            .overlay(alignment: .bottomLeading) {
                Postmark(stamped: stamped, shown: shown).offset(x: -30, y: 8)
            }
            .accessibilityHidden(true)
    }
}

struct Postmark: View {
    var stamped: Bool
    var shown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            BrandWordmark(height: 8)
            Text(verbatim: stamped ? "済" : "旅").font(.system(size: 20, weight: .black, design: .serif))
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
    enum SignInStyle { case sheet, full }

    func presentSignIn(_ context: LoginView.Context = .compose(nil), style: SignInStyle = .sheet,
                       onSignedIn: @escaping () -> Void = {}, onManual: (() -> Void)? = nil) {
        weak var host: UIViewController?
        let finish: (@escaping () -> Void) -> Void = { next in
            let panel = host
            Task { @MainActor in close(panel, then: next) }
        }
        var login = LoginView(style: style == .full ? .full : .sheet, context: context,
                              onManual: onManual.map { manual in { finish(manual) } }, onSignedIn: { finish(onSignedIn) })
        if style == .full {
            login.onManual = { finish(onManual ?? {}) }
        } else {
            login.onFit = { height in
                guard let host, let sheet = host.sheetPresentationController, host.preferredContentSize.height != height else { return }
                host.preferredContentSize.height = height
                sheet.animateChanges { sheet.invalidateDetents() }
            }
        }
        let controller = UIHostingController(rootView: login)
        controller.modalPresentationStyle = .pageSheet
        if style == .full {
            controller.sheetPresentationController?.detents = [.large()]
        } else {
            controller.view.backgroundColor = .cardBackground
            controller.sheetPresentationController?.detents = [.custom { [weak controller] context in
                let height = controller?.preferredContentSize.height ?? 0
                return height > 0 ? min(height, context.maximumDetentValue) : context.maximumDetentValue / 2
            }]
            controller.sheetPresentationController?.prefersGrabberVisible = true
        }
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
