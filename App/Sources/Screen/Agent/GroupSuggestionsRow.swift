import SwiftUI

struct GroupSuggestionsRow: View {
    @State private var sync = GroupAgentSync.shared
    @State private var billing = BillingModel.shared
    @State private var account = AccountModel.shared
    @State private var ai = AIPreference.shared

    private var title: String { String(localized: "Show Musubi suggestions in group chats") }

    private var isOn: Binding<Bool> {
        Binding(
            get: { GroupSuggestionsSetting.isOn(stored: sync.suggestions, isPro: billing.isPro) },
            set: { value in Task { try? await sync.setSuggestions(value) } }
        )
    }

    var body: some View {
        TileRow(title, symbol: "sparkles", color: .accentColor) {
            Toggle(title, isOn: isOn).labelsHidden()
                .disabled(!GroupSuggestionsSetting.isEnabled(aiEnabled: ai.isEnabled, source: AISource.current, signedIn: account.isSignedIn))
                .accessibilityIdentifier("group-suggestions")
        }
    }
}

struct GroupSuggestionsFooter: View {
    @State private var account = AccountModel.shared
    @State private var ai = AIPreference.shared

    var body: some View {
        Text(GroupSuggestionsSetting.footer(enabled: ai.isEnabled, source: AISource.current, signedIn: account.isSignedIn))
    }
}
