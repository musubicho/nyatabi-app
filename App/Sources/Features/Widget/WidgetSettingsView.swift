import SwiftUI
import UIKit
import WidgetKit

struct WidgetSettingsView: View {
    @State private var showsHome = WidgetStore.showsHomeAmounts
    @State private var showsLock = WidgetStore.showsLockAmounts
    @State private var paywall = false

    var body: some View {
        Form {
            if !BillingModel.shared.isPro {
                Section {
                    HStack(alignment: .top, spacing: Spacing.m) {
                        IconTile(symbol: "lock", color: .accentColor)
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            Text("Widgets need Pro").font(.body.weight(.medium))
                            Text("Without Pro, widgets you add show a locked card. Lock Screen and Control Center shortcuts stay free.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        Spacer()
                        Button("Get Pro") { paywall = true }.buttonStyle(.capsule(.primary))
                    }
                }
                .listRowBackground(Color.cardBackground)
            }
            Section {
                Toggle("Show Amounts on Home Screen", isOn: $showsHome).accessibilityIdentifier("widget-home-amounts")
                Toggle("Show Amounts on Lock Screen", isOn: $showsLock).accessibilityIdentifier("widget-lock-amounts")
            } header: {
                Text("Amounts")
            } footer: {
                Text("When off, amounts show as ••••. Expense counts and plans still show.")
            }
            .listRowBackground(Color.cardBackground)
            Section {
                Text("To choose a ledger, what to show, or the buttons, touch and hold a widget on the Home Screen and tap Edit Widget. Automatic follows the first card on Home.")
                    .foregroundStyle(.secondary)
            }
            .listRowBackground(Color.cardBackground)
        }
        .settingsStyle()
        .onChange(of: showsHome) { _, value in
            WidgetStore.showsHomeAmounts = value
            WidgetCenter.shared.reloadAllTimelines()
        }
        .onChange(of: showsLock) { _, value in
            WidgetStore.showsLockAmounts = value
            WidgetCenter.shared.reloadAllTimelines()
            NotificationCenter.default.post(name: TripActivitySettings.changed, object: nil)
        }
        .sheet(isPresented: $paywall) { PaywallSheet(context: .widgets) }
    }
}

final class WidgetSettingsViewController: UIHostingController<WidgetSettingsView> {
    init() {
        super.init(rootView: WidgetSettingsView())
        title = String(localized: "Widgets")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
