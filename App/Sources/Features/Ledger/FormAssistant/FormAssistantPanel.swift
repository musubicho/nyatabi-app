import LedgerDomain
import SwiftUI

enum FormAssistantMotion {
    static let scale: Double = {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-debug-slow-motion") ? 5 : 1
        #else
        1
        #endif
    }()
    static let curve = Spring(duration: 0.45 * scale, bounce: 0.18)
    static let spring = Animation.spring(curve)
    static let fade = Animation.easeOut(duration: 0.25 * scale)
}

struct FormAssistantPanel<Draft: Decodable & Sendable, Footer: View>: View {
    var assistant: FormAssistant<Draft>
    var title: String
    var placeholder: String
    var available: CGFloat
    var compactSignIn = false
    var attachmentActions: [UIAction]?
    @Binding var text: String
    var send: (String) -> Void
    var onManual: () -> Void = {}
    var onSignedIn: () -> Void
    @ViewBuilder var footer: Footer

    private enum FlightKey: Hashable {
        case origin
        case message(EntityID)
    }

    private struct Flight {
        let id: EntityID
        let text: String
        let origin: CGRect
        var landed = false
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var namespace
    @State private var expanded = false
    @State private var showsStore = false
    @State private var large = false
    @GestureState(resetTransaction: Transaction(animation: FormAssistantMotion.spring)) private var drag: CGFloat = 0
    @State private var transcriptHeight: CGFloat = 0
    @State private var composerHeight: CGFloat = 60
    @State private var composerFrame: CGRect = .zero
    @State private var flight: Flight?

    private static var space: String { "form-assistant-panel" }

    private var showsHeader: Bool { expanded || !assistant.messages.prefix { $0.id != flight?.id }.isEmpty }

    private var contentHeight: CGFloat {
        guard expanded else { return 0 }
        let standard = max(available * 0.46, min(available - 160, 300))
        let fitsSignIn = assistant.pendingSignIn != nil ? transcriptHeight + 56 + composerHeight : 0
        let target = large ? available - Spacing.xl : max(standard, min(fitsSignIn, available - Spacing.xl))
        return min(max(target - drag, composerHeight + 60), available) - composerHeight
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                if showsHeader { header.transition(.opacity.animation(FormAssistantMotion.fade)) }
                if expanded || flight != nil {
                    conversation
                        .frame(height: expanded ? nil : 0)
                        .transition(.opacity.animation(FormAssistantMotion.fade))
                }
            }
            .frame(maxWidth: .infinity)
            .transaction { if reduceMotion { $0.animation = nil } } body: {
                $0.frame(height: expanded ? contentHeight : nil, alignment: .top)
            }
            .clipped()
            LedgerFormComposer(text: $text, height: $composerHeight, isRunning: assistant.isRunning,
                               showsConversation: expanded, showsEdgeFade: !showsHeader,
                               hidesPlaceholder: flight?.landed == false, onFocus: {}, onSend: submit,
                               onStop: assistant.stop, placeholder: placeholder, attachmentActions: attachmentActions)
                .frame(height: composerHeight)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { composerFrame = $0 }
        }
        .background(alignment: .bottom) {
            Color.clear
                .glassEffect(.regular, in: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous))
                .animation(reduceMotion ? FormAssistantMotion.fade : FormAssistantMotion.spring) { $0.opacity(showsHeader ? 1 : 0) }
                .ignoresSafeArea(.container, edges: .bottom)
        }
        .background(Color.pageBackground.opacity(showsHeader ? 0 : 1))
        .overlay(alignment: .topLeading) { flyingBubble }
        .coordinateSpace(.named(Self.space))
        .sheet(isPresented: $showsStore) { PaywallSheet(context: assistant.offersImageCredits ? .imageQuota(pro: BillingModel.shared.isPro, resetsAt: BillingModel.shared.status?.images.resetsAt) : .settings(.pro)) }
        .onChange(of: assistant.messages.count) { old, new in
            guard new > old, flight == nil, !expanded else { return }
            expand()
        }
    }

    private var header: some View {
        VStack(spacing: Spacing.s) {
            Capsule().fill(.tertiary).frame(width: 40, height: 5)
            HStack {
                Text(title).accessibilityIdentifier("form-assistant-title")
                Spacer()
                Button {
                    if expanded { collapse() } else { expand() }
                } label: {
                    Text("\(expanded ? String(localized: "Collapse") : String(localized: "Expand")) \(Image(systemName: expanded ? "chevron.down" : "chevron.up"))")
                        .padding(.vertical, Spacing.xs)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(expanded ? "form-assistant-collapse" : "form-assistant-expand")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding(.top, Spacing.s)
        .padding(.horizontal, Spacing.l)
        .padding(.bottom, Spacing.xs)
        .contentShape(Rectangle())
        .onTapGesture { if !expanded { expand() } }
        .gesture(DragGesture(minimumDistance: 8)
            .updating($drag) { value, drag, _ in if expanded { drag = value.translation.height } }
            .onEnded { value in
                let distance = value.predictedEndTranslation.height
                guard expanded else {
                    if distance < -40 { expand() }
                    return
                }
                if distance < -80 { animate { large = true } }
                else if distance > 80 { if large { animate { large = false } } else { collapse() } }
            })
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    ForEach(visibleMessages) { message in
                        if message.isUser { userBubble(message) } else { reply(message.text) }
                    }
                    if flight == nil { footer }
                    if assistant.pendingSignIn != nil {
                        LoginView(style: .inline, context: .form, compact: compactSignIn, onManual: manual, onSignedIn: onSignedIn)
                            .padding(compactSignIn ? Spacing.m : Spacing.l)
                            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                            .opacity(flight == nil ? 1 : 0)
                            .allowsHitTesting(flight == nil)
                            .accessibilityHidden(flight != nil)
                    }
                    Color.clear.frame(height: 1).id("form-assistant-bottom")
                    if assistant.offersUpgrade { Button(assistant.offersImageCredits ? "Buy More Recognitions" : "Upgrade to Pro") { showsStore = true } }
                }
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.s)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { transcriptHeight = $0 }
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.06)], startPoint: .top, endPoint: .bottom) }
            .onChange(of: assistant.messages.last?.text) { _, _ in proxy.scrollTo("form-assistant-bottom", anchor: .bottom) }
            .onChange(of: contentHeight + transcriptHeight) { _, _ in proxy.scrollTo("form-assistant-bottom", anchor: .bottom) }
            .onChange(of: flight == nil) { _, landed in
                guard landed else { return }
                withAnimation(FormAssistantMotion.fade) { proxy.scrollTo("form-assistant-bottom", anchor: .bottom) }
            }
        }
    }

    private var visibleMessages: [FormAssistant<Draft>.Message] {
        guard let flight, let index = assistant.messages.firstIndex(where: { $0.id == flight.id }) else { return assistant.messages }
        return Array(assistant.messages[...index])
    }

    private func userBubble(_ message: FormAssistant<Draft>.Message) -> some View {
        HStack {
            Spacer(minLength: 48)
            bubble(message.text, filled: true)
                .matchedGeometryEffect(id: FlightKey.message(message.id), in: namespace)
                .opacity(flight?.id == message.id ? 0 : 1)
                .animation(nil, value: flight?.id)
        }
        .transition(.opacity.animation(FormAssistantMotion.fade))
    }

    private func bubble(_ text: String, filled: Bool) -> some View {
        Text(text)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .foregroundStyle(filled ? Color.white : Color.primary)
            .background(Color.accentColor.opacity(filled ? 1 : 0), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func reply(_ text: String) -> some View {
        ZStack(alignment: .leading) {
            if text.isEmpty {
                TypingDots().transition(.opacity)
            } else {
                Text((try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text))
                    .textSelection(.enabled)
                    .transition(.opacity)
            }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(FormAssistantMotion.fade, value: text.isEmpty)
        .accessibilityIdentifier("form-assistant-reply")
        .transition(.opacity.animation(FormAssistantMotion.fade))
    }

    @ViewBuilder private var flyingBubble: some View {
        if let flight {
            Color.clear
                .frame(width: flight.origin.width, height: flight.origin.height)
                .matchedGeometryEffect(id: FlightKey.origin, in: namespace)
                .position(x: flight.origin.midX, y: flight.origin.midY)
            bubble(flight.text, filled: flight.landed)
                .matchedGeometryEffect(id: flight.landed ? FlightKey.message(flight.id) : .origin, in: namespace, isSource: false)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.identity)
        }
    }

    private func submit(_ value: String, origin: CGRect?) {
        let count = assistant.messages.count
        send(value)
        guard assistant.messages.count > count else { return }
        let message = assistant.messages[count]
        if assistant.isRunning || assistant.pendingSignIn != nil { text = "" }
        if assistant.pendingSignIn != nil { UIApplication.shared.dismissKeyboard() }
        guard let origin, !reduceMotion else { return expand() }
        flight = Flight(id: message.id, text: message.text, origin: origin.offsetBy(dx: composerFrame.minX, dy: composerFrame.minY))
        DispatchQueue.main.async {
            withAnimation(FormAssistantMotion.spring) {
                flight?.landed = true
                expanded = true
            }
        }
        // withAnimation's completion for this transaction fired seconds late when the keyboard dropped at the same time, so land when the spring settles.
        DispatchQueue.main.asyncAfter(deadline: .now() + FormAssistantMotion.curve.settlingDuration) {
            guard flight?.id == message.id else { return }
            withAnimation(FormAssistantMotion.fade) { flight = nil }
        }
    }

    private func animate(_ change: () -> Void) {
        if reduceMotion { change() } else { withAnimation(FormAssistantMotion.spring, change) }
    }

    private func expand() {
        animate { expanded = true }
    }

    private func manual() {
        onManual()
        collapse()
    }

    private func collapse() {
        guard flight == nil else { return }
        animate {
            expanded = false
            large = false
        }
    }
}

private struct TypingDots: View {
    @State private var lit = false

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .frame(width: 7, height: 7)
                    .opacity(lit ? 1 : 0.25)
                    .animation(.easeInOut(duration: 0.5).repeatForever().delay(Double(index) * 0.18), value: lit)
            }
        }
        .foregroundStyle(.secondary)
        .padding(.vertical, Spacing.s)
        .onAppear { lit = true }
        .accessibilityElement()
        .accessibilityLabel("Typing")
        .accessibilityIdentifier("form-assistant-typing")
    }
}
