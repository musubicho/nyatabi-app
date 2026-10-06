import SwiftUI

struct WelcomeView: View {
    enum Choice { case trip, daily }

    var top: CGFloat = 0
    var onChoose: (Choice, String, CGRect) throws -> Void
    @State private var name: String
    @State private var picked: Choice?
    @State private var frames: [Choice: CGRect] = [:]
    @State private var panelHeight: CGFloat = 0
    @State private var nameMissing = false
    @State private var error: String?
    @FocusState private var nameFocused: Bool

    init(name: String, top: CGFloat = 0, onChoose: @escaping (Choice, String, CGRect) throws -> Void) {
        self.top = top
        self.onChoose = onChoose
        _name = State(initialValue: name)
    }

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    panel
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
                        .frame(minHeight: geo.size.height, alignment: .top)
                        .background {
                            UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
                                .fill(Color.pageBackground)
                                .ignoresSafeArea(edges: .bottom)
                        }
                        .id("panel")
                        .padding(.top, min(top, max(geo.size.height - panelHeight, 0)))
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: nameFocused) { _, focused in
                    guard focused else { return }
                    withAnimation(.smooth) { proxy.scrollTo("panel", anchor: .top) }
                }
            }
        }
        .ignoresSafeArea(.keyboard)
        .onChange(of: name) { if nameMissing, !trimmed.isEmpty { nameMissing = false } }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            Group {
                Image("Wordmark", label: Text(verbatim: "Nyatabi"))
                    .resizable().scaledToFit().frame(height: 31)
                    .accessibilityAddTraits(.isHeader)
                Text("Whether you're traveling or just living, your spending gets recorded and split.").foregroundStyle(.secondary)
            }
            .opacity(picked == nil ? 1 : 0)
            VStack(alignment: .leading, spacing: Spacing.s) {
                HStack(spacing: Spacing.m) {
                    Text("Your name")
                    TextField("Your name", text: $name)
                        .multilineTextAlignment(.trailing)
                        .focused($nameFocused)
                        .submitLabel(.done)
                        .accessibilityIdentifier("welcome-name")
                }
                .modifier(CapsuleField())
                if nameMissing {
                    Text("Tell me what to call you first").font(.footnote).foregroundStyle(.red)
                        .padding(.horizontal, Spacing.l)
                        .accessibilityIdentifier("welcome-name-missing")
                }
            }
            .padding(.top, Spacing.xl)
            .opacity(picked == nil ? 1 : 0)
            option(.trip, id: "welcome-trip")
            option(.daily, id: "welcome-daily")
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            Text("You can use both and add either anytime").font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.top, Spacing.s)
                .opacity(picked == nil ? 1 : 0)
        }
        .padding(Spacing.xl)
        .animation(.easeOut(duration: 0.26), value: picked)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func option(_ choice: Choice, id: String) -> some View {
        Button { choose(choice) } label: {
            WelcomeOption(choice: choice)
                .contentShape(RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames[choice] = $0 }
        .scaleEffect(picked == choice ? 1.03 : 1)
        .shadow(color: .black.opacity(picked == choice ? 0.12 : 0), radius: 16, y: 8)
        .opacity(picked == nil || picked == choice ? 1 : 0)
        .animation(.easeOut(duration: 0.17), value: picked)
    }

    private func choose(_ choice: Choice) {
        guard picked == nil else { return }
        error = nil
        guard !trimmed.isEmpty else {
            nameMissing = true
            nameFocused = true
            return
        }
        do {
            try onChoose(choice, trimmed, frames[choice] ?? .zero)
            picked = choice
            nameFocused = false
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct WelcomeOption: View {
    var choice: WelcomeView.Choice

    var body: some View {
        HStack(spacing: Spacing.m) {
            IconTile(symbol: choice == .trip ? "airplane" : "yensign", color: .accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(choice == .trip ? "Travel Together" : "Everyday Spending").font(.body.weight(.medium))
                Text(choice == .trip ? "Plan the trip, snap receipts on the way, split costs when you're back"
                     : "Jot down expenses and see what you spent this month; split with housemates too")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }
}
