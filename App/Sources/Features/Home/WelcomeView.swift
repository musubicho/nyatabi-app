import LedgerPersistence
import SwiftUI

struct WelcomeView: View {
    enum Choice { case trip, daily }

    var top: CGFloat
    var height: CGFloat
    var centered: Bool
    var focusesName: Bool
    var onChoose: (Choice, String, String?) throws -> Void
    var onPickAvatar: (String, String?, @escaping (String?) -> Void) -> Void
    @State private var name: String
    @State private var avatar: String?
    @State private var picked: Choice?
    @State private var nameMissing = false
    @State private var error: String?
    @FocusState private var nameFocused: Bool

    init(name: String, avatar: String?, top: CGFloat, height: CGFloat, centered: Bool = false, focusesName: Bool = false, onChoose: @escaping (Choice, String, String?) throws -> Void,
         onPickAvatar: @escaping (String, String?, @escaping (String?) -> Void) -> Void) {
        self.top = top
        self.height = height
        self.centered = centered
        self.focusesName = focusesName
        self.onChoose = onChoose
        self.onPickAvatar = onPickAvatar
        _name = State(initialValue: name)
        _avatar = State(initialValue: avatar)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                panel
                    .frame(maxWidth: 480)
                    .frame(maxWidth: .infinity, minHeight: max(height - top, 0), alignment: centered ? .center : .top)
                    .background {
                        UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
                            .fill(Color.pageBackground)
                            .ignoresSafeArea(edges: .bottom)
                    }
                    .id("panel")
                    .padding(.top, top)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: nameFocused) { _, focused in
                guard focused else { return }
                withAnimation(.smooth) { proxy.scrollTo("panel", anchor: .top) }
            }
        }
        .onChange(of: name) { if nameMissing, !trimmed.isEmpty { nameMissing = false } }
        .task {
            guard focusesName else { return }
            try? await Task.sleep(for: .seconds(1))
            nameFocused = true
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Group {
                BrandWordmark(height: 31)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("welcome-brand")
                Text("Whether you're traveling or just living, your spending gets recorded and split.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: Spacing.s) {
                HStack(spacing: Spacing.m) {
                    Button {
                        nameFocused = false
                        onPickAvatar(trimmed.isEmpty ? String(localized: "Me") : trimmed, avatar) { avatar = $0 }
                    } label: {
                        AvatarBadge(name: trimmed.isEmpty ? String(localized: "Me") : trimmed, avatar: avatar, size: 56)
                            .overlay(alignment: .bottomTrailing) {
                                MusubiIcon(symbol: "pencil", size: 14)
                                    .padding(Spacing.xs)
                                    .background(Color.cardBackground, in: Circle())
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Choose Avatar")
                    .accessibilityIdentifier("welcome-avatar")
                    TextField("Your name", text: $name)
                        .focused($nameFocused)
                        .submitLabel(.done)
                        .accessibilityIdentifier("welcome-name")
                        .modifier(CapsuleField())
                }
                if nameMissing {
                    Text("Tell me what to call you first").font(.footnote).foregroundStyle(.red)
                        .padding(.horizontal, Spacing.l)
                        .accessibilityIdentifier("welcome-name-missing")
                }
            }
            option(.trip, id: "welcome-trip")
            option(.daily, id: "welcome-daily")
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            Text("You can use both and add either anytime").font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("welcome-hint")
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.vertical, Spacing.l)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func option(_ choice: Choice, id: String) -> some View {
        Button { choose(choice) } label: {
            WelcomeOption(choice: choice)
                .contentShape(RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .scaleEffect(picked == choice ? 0.97 : 1)
        .animation(.easeOut(duration: 0.12), value: picked)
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
            try onChoose(choice, trimmed, avatar)
            picked = choice
            nameFocused = false
        } catch {
            self.error = NetworkFailure.message(error)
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
                Text(choice == .trip ? "Plan trips, scan receipts, split costs"
                     : "Track spending and split shared expenses")
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }
}
