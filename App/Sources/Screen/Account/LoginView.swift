import SwiftUI
import UIKit

struct LoginView: View {
    var onSignedIn: () -> Void = {}
    var onClose: () -> Void

    @State private var account = AccountModel.shared
    @State private var shown: Set<LoginStage> = []
    @State private var hop = 0
    @State private var cardHeight: CGFloat = 380
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                LoginScene(horizon: geo.size.height + geo.safeAreaInsets.top - cardHeight, shown: shown, hop: hop)
                card
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
                    .offset(y: shown.contains(.card) || reduceMotion ? 0 : cardHeight + 40)
            }
        }
        .background(Color.pageBackground)
        .overlay(alignment: .topLeading) {
            Button("关闭", systemImage: "xmark", action: onClose)
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .padding(Spacing.l)
        }
        .task { await play() }
        .onChange(of: account.isSignedIn) { _, signedIn in
            guard signedIn else { return }
            hop += 1
            Task {
                try? await Task.sleep(for: .seconds(1.1))
                onSignedIn()
                onClose()
            }
        }
    }

    private func play() async {
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.4)) { shown = Set(LoginStage.allCases) }
            return
        }
        let start = ContinuousClock.now + .seconds(LoginStage.lead)
        for step in LoginStage.timeline.sorted(by: { $0.at < $1.at }) {
            guard (try? await Task.sleep(until: start + .seconds(step.at), clock: .continuous)) != nil else { return }
            withAnimation(step.animation) { _ = shown.insert(step.stage) }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            HStack(alignment: .top, spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("登录 Musubicho").font(.system(.title2, design: .rounded, weight: .heavy))
                    Text("从这里出发，账本、AI 和记忆一路同行。").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                postage
            }
            VStack(spacing: 0) {
                benefit("icloud", "换手机也能找回账本", at: .line1)
                benefit("sparkles", "Musubicho Cloud AI，每月有免费额度", at: .line2)
                benefit("bookmark", "记住你的忌口和偏好", at: .line3)
            }
            VStack(spacing: Spacing.m) {
                if let message = account.message {
                    Text(message).font(.footnote).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
                }
                AppleSignInButton(height: 52)
                Text("不登录也能手动记账，账本只保存在这台 iPhone 上。")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.top, Spacing.xl + Spacing.xs)
        .padding(.bottom, Spacing.s)
        .background {
            PerforatedEdge()
                .fill(Color.cardBackground)
                .shadow(color: Color(red: 0.29, green: 0.16, blue: 0.13).opacity(0.12), radius: 15, y: -6)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private var postage: some View {
        Image("cover-fuji")
            .resizable().scaledToFit()
            .frame(width: 42, height: 42)
            .frame(width: 56, height: 66)
            .background(Color(red: 0.97, green: 0.90, blue: 0.84))
            .padding(4)
            .overlay(Rectangle().strokeBorder(Color(red: 0.85, green: 0.80, blue: 0.73), style: StrokeStyle(lineWidth: 2, dash: [2, 3])))
            .overlay(alignment: .bottomLeading) { postmark.offset(x: -30, y: 8) }
            .accessibilityHidden(true)
    }

    private var postmark: some View {
        VStack(spacing: 0) {
            Text("MUSUBICHO").font(.system(size: 7, weight: .bold)).tracking(1.5)
            Text(account.isSignedIn ? "済" : "旅").font(.system(size: 20, weight: .black, design: .serif))
            Text("2026.10").font(.system(size: 7, weight: .bold)).tracking(1)
        }
        .foregroundStyle(Color.accentColor)
        .frame(width: 64, height: 64)
        .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2))
        .blendMode(.multiply)
        .rotationEffect(.degrees(shown.contains(.postmark) ? -12 : -30))
        .scaleEffect(shown.contains(.postmark) || reduceMotion ? 1 : 2)
        .opacity(shown.contains(.postmark) ? 0.9 : 0)
    }

    private func benefit(_ symbol: String, _ text: String, at step: LoginStage) -> some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Color.accentColor).frame(width: 20)
            Text(text).font(.subheadline)
            Spacer(minLength: 0)
        }
        .frame(height: 38)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5) }
        .opacity(shown.contains(step) ? 1 : 0)
        .blur(radius: shown.contains(step) || reduceMotion ? 0 : 8)
    }
}

enum LoginStage: CaseIterable {
    case sky, fuji, town, card, cat, line1, line2, line3, postmark

    static let lead = 0.3
    static let timeline: [(stage: LoginStage, at: Double, animation: Animation)] = [
        (.sky, 0, .easeOut(duration: 0.7)),
        (.fuji, 0.12, .spring(duration: 0.8, bounce: 0.15)),
        (.town, 0.16, .spring(duration: 0.8, bounce: 0.15)),
        (.card, 0.2, .spring(duration: 0.65, bounce: 0.12)),
        (.cat, 0.52, .spring(duration: 0.6, bounce: 0.4)),
        (.line1, 0.82, .easeOut(duration: 0.5)),
        (.line2, 0.87, .easeOut(duration: 0.5)),
        (.line3, 0.92, .easeOut(duration: 0.5)),
        (.postmark, 0.55, .spring(duration: 0.4, bounce: 0.35)),
    ]
}

private struct PerforatedEdge: Shape {
    func path(in rect: CGRect) -> Path {
        let radius: CGFloat = 7
        let pitch: CGFloat = 20
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        var x = rect.minX + pitch / 2 - radius
        while x + radius * 2 <= rect.maxX {
            path.addLine(to: CGPoint(x: x, y: rect.minY))
            path.addArc(center: CGPoint(x: x + radius, y: rect.minY), radius: radius,
                        startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
            x += pitch
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

final class LoginViewController: UIHostingController<LoginView> {
    init(onSignedIn: @escaping () -> Void = {}) {
        super.init(rootView: LoginView(onSignedIn: onSignedIn, onClose: {}))
        rootView = LoginView(onSignedIn: onSignedIn) { [weak self] in self?.dismiss(animated: true) }
        modalPresentationStyle = .pageSheet
        sheetPresentationController?.detents = [.large()]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

extension UIViewController {
    func openAISetup(onSignedIn: @escaping () -> Void = {}) {
        if AISource.needsSignIn {
            present(LoginViewController(onSignedIn: onSignedIn), animated: true)
        } else {
            navigationController?.pushViewController(AISource.settingsController(), animated: true)
        }
    }
}
