import LedgerPersistence
import SwiftUI
import UIKit

struct WeatherReminderSettingsView: View {
    @State private var reminders = WeatherReminders.shared
    @State private var billing = BillingModel.shared
    @State private var failure: String?
    var openPro: () -> Void

    var body: some View {
        Form {
            if billing.isPro {
                Section {
                    Toggle("Weather Reminders", isOn: Binding(get: { reminders.enabled }, set: change))
                        .accessibilityIdentifier("weather-reminders")
                } footer: {
                    Text(failure ?? String(localized: "The night before and during the day, Musubi tells you when rain may hit an outdoor plan, and offers to switch to its backup."))
                }
                .listRowBackground(Color.cardBackground)
            } else {
                Section {
                    Button(action: openPro) {
                        TileRow(Brand.pro, subtitle: String(localized: "Weather reminders come with Pro."), symbol: "sparkles", color: .accentColor, chevron: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("weather-reminders-pro")
                }
                .listRowBackground(Color.cardBackground)
            }
        }
        .settingsStyle()
    }

    private func change(_ value: Bool) {
        failure = nil
        Task {
            do { try await reminders.set(value) } catch { failure = NetworkFailure.message(error) }
        }
    }
}

final class WeatherReminderSettingsViewController: UIHostingController<WeatherReminderSettingsView> {
    init() {
        super.init(rootView: WeatherReminderSettingsView(openPro: {}))
        rootView = WeatherReminderSettingsView(openPro: { [weak self] in self?.present(PaywallViewController(context: .settings(.pro)), animated: true) })
        title = String(localized: "Weather Reminders")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
