import AppIntents
import SwiftUI
import UIKit

struct SiriSettingsView: View {
    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    Text("Say “Hey Siri”, then Musubi and what you need. You don’t have to open the app.")
                    Text("Hey Siri, how much did I spend today in Musubi")
                        .font(.body.weight(.medium))
                        .padding(.horizontal, Spacing.m)
                        .padding(.vertical, Spacing.s)
                        .background(Color.pageBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                }
                .padding(.vertical, Spacing.xs)
            }
            .listRowBackground(Color.cardBackground)
            Section("Expenses") {
                phrase("“Log an expense in Musubi”", detail: "Say the amount and what it was for. It goes into your current trip.",
                       symbol: "square.and.pencil")
                phrase("“How much did I spend today in Musubi”", detail: "Today’s total spending", symbol: "yensign")
            }
            .listRowBackground(Color.cardBackground)
            Section("Plans") {
                phrase("“What’s on today in Musubi”", detail: "Reads out today’s plans", symbol: "calendar")
                phrase("“What’s next in Musubi”", detail: "Where and when your next plan is", symbol: "mappin.and.ellipse")
            }
            .listRowBackground(Color.cardBackground)
            Section("Footprint") {
                phrase("“How far did I go today in Musubi”", detail: "How far you moved today", symbol: "figure.walk")
            }
            .listRowBackground(Color.cardBackground)
            Section {
                phrase("“Where is everyone in Musubi”", detail: "Where your companions are now", symbol: "person.2")
                phrase("“Where’s Alex in Musubi”", detail: "Where one companion is", symbol: "location")
                phrase("“Where do we meet in Musubi”", detail: "Asks the group chat where to meet", symbol: "person.2.wave.2")
                phrase("“Tell everyone in Musubi”", detail: "Sends a message to the group chat", symbol: "bubble.left.and.bubble.right")
            } header: {
                Text("Companions · In Group Trips")
            } footer: {
                Text("You can say Nyatabi instead of Musubi. Speak in the language Siri is set to.")
            }
            .listRowBackground(Color.cardBackground)
            Section {
                ShortcutsLink()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            } footer: {
                Text("To use your own words, make a shortcut there. Its name is what you say.")
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            }
        }
        .settingsStyle()
    }

    private func phrase(_ text: LocalizedStringKey, detail: LocalizedStringKey, symbol: String) -> some View {
        HStack(spacing: Spacing.m) {
            IconTile(symbol: symbol, color: .accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(text).font(.body.weight(.medium))
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

final class SiriSettingsViewController: UIHostingController<SiriSettingsView> {
    init() {
        super.init(rootView: SiriSettingsView())
        title = String(localized: "Siri")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
