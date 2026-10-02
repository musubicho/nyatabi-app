import SwiftUI

struct WelcomeView: View {
    enum Choice { case trip, daily }

    var onChoose: (Choice, String) throws -> Void
    @State private var name: String
    @State private var nameMissing = false
    @State private var error: String?
    @FocusState private var nameFocused: Bool

    init(name: String, onChoose: @escaping (Choice, String) throws -> Void) {
        self.onChoose = onChoose
        _name = State(initialValue: name)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.l) {
                Text("Musubicho").font(.custom("HiraMinProN-W6", size: 34)).accessibilityAddTraits(.isHeader)
                Text("Whether you're traveling or just living, your spending gets recorded and split.").foregroundStyle(.secondary)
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
                option(.trip, title: "Travel Together", detail: "Plan the trip, snap receipts on the way, split costs when you're back", symbol: "airplane", id: "welcome-trip")
                option(.daily, title: "Everyday Spending", detail: "Jot down expenses and see what you spent this month; split with housemates too", symbol: "yensign", id: "welcome-daily")
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                Text("You can use both and add either anytime").font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, Spacing.s)
            }
            .padding(.horizontal, Spacing.xl)
            .padding(.top, 96)
            .padding(.bottom, Spacing.xl)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.pageBackground)
        .onChange(of: name) { if nameMissing, !trimmed.isEmpty { nameMissing = false } }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func option(_ choice: Choice, title: LocalizedStringKey, detail: LocalizedStringKey, symbol: String, id: String) -> some View {
        Button { choose(choice) } label: {
            HStack(spacing: Spacing.m) {
                IconTile(symbol: symbol, color: .accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.medium))
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private func choose(_ choice: Choice) {
        error = nil
        guard !trimmed.isEmpty else {
            nameMissing = true
            nameFocused = true
            return
        }
        do { try onChoose(choice, trimmed) } catch { self.error = error.localizedDescription }
    }
}
