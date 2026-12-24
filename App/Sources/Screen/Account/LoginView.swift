import SwiftUI
import UIKit

struct LoginView: View {
    enum Style { case full, sheet, inline }
    enum Context { case compose(String?), receipt, form }

    var style = Style.full
    var context = Context.compose(nil)
    var compact = false
    var onManual: (() -> Void)?
    var onSignedIn: () -> Void
    var onFit: ((CGFloat) -> Void)?

    @State private var account = AccountModel.shared
    @State private var shown: Set<LoginStage> = []
    @State private var hop = 0
    @State private var cardHeight: CGFloat = 380
    @State private var confirmsTurnOff = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(style: Style, context: Context = .compose(nil), compact: Bool = false, onManual: (() -> Void)?, onSignedIn: @escaping () -> Void) {
        self.style = style
        self.context = context
        self.compact = compact
        self.onManual = onManual
        self.onSignedIn = onSignedIn
    }

    var body: some View {
        Group {
            switch style {
            case .full: postcard
            case .sheet: LoginSheetCard(context: context, stamped: account.hasLiveSession, onManual: onManual, onFit: onFit)
            case .inline: LoginInlineCard(compact: compact, onManual: onManual)
            }
        }
        .lobeHubVerificationSheet()
        .onChange(of: account.hasLiveSession) { _, signedIn in
            guard signedIn else { return }
            guard style != .inline else { return onSignedIn() }
            hop += 1
            Task {
                try? await Task.sleep(for: .seconds(1.1))
                onSignedIn()
            }
        }
    }

    private var postcard: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                LoginScene(horizon: max(0, geo.size.height + geo.safeAreaInsets.top - cardHeight), shown: shown, hop: hop)
                card
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
                    .offset(y: shown.contains(.card) || reduceMotion ? 0 : cardHeight + 40)
            }
        }
        .background(Color.pageBackground)
        .overlay(alignment: .topLeading) {
            Button("Close", systemImage: "xmark") { (onManual ?? onSignedIn)() }
                .accessibilityIdentifier("login-close")
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .padding(Spacing.l)
        }
        .task { await play() }
        .alert("Turn Off AI?", isPresented: $confirmsTurnOff) {
            Button("Cancel", role: .cancel) {}
            Button("Turn Off", role: .destructive) {
                AIPreference.shared.isEnabled = false
                (onManual ?? onSignedIn)()
            }
        } message: {
            Text("Recording with AI, receipt reading and chat are hidden. Manual entry isn't affected. You can turn AI back on in Settings.")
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
            HStack(alignment: .center, spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Sign In to Nyatabi").font(.system(.title2, design: .rounded, weight: .heavy)).accessibilityIdentifier("login-title")
                    Text("One account for all your trips and ledgers").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                PostageStamp(stamped: account.hasLiveSession, shown: shown.contains(.postmark))
            }
            VStack(spacing: 0) {
                benefit("icloud", String(localized: "Get your ledgers back on a new phone"), at: .line1)
                benefit("sparkles", String(localized: "Musubi plans trips and records expenses, with a one-time gift of free AI points"), at: .line2)
                benefit("bookmark", String(localized: "Remembers your food restrictions and preferences"), at: .line3)
            }
            VStack(spacing: Spacing.m) {
                LoginButtons(height: 52)
                Text("You can record expenses without signing in; ledgers stay on this iPhone only.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                if AISource.needsSignIn {
                    Button("Don't need AI? **Turn Off AI**") { confirmsTurnOff = true }
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(minHeight: 32)
                        .accessibilityIdentifier("login-turn-off-ai")
                }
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

    private func benefit(_ symbol: String, _ text: String, at step: LoginStage) -> some View {
        HStack(spacing: Spacing.m) {
            MusubiIcon(symbol: symbol, size: 20)
            Text(text).font(.subheadline)
            Spacer(minLength: 0)
        }
        .padding(.vertical, Spacing.s)
        .frame(minHeight: 38)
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

struct PerforatedEdge: Shape {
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
