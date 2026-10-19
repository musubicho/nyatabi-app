import ActivityKit
import CoreLocation
import SwiftUI
import UIKit

struct LiveActivitySettingsView: View {
    @State private var showsDuringTrips = TripActivitySettings.showsDuringTrips
    @State private var showsSpend = TripActivitySettings.showsSpend
    @State private var departureReminder = TripActivitySettings.departureReminder
    @State private var reminderMinutes = TripActivitySettings.reminderMinutes
    @State private var liveDistance = TripActivitySettings.liveDistance
    @State private var systemEnabled = ActivityAuthorizationInfo().areActivitiesEnabled

    var body: some View {
        Form {
            if !systemEnabled {
                Section {
                    HStack(alignment: .center, spacing: Spacing.m) {
                        Text("Live Activities are turned off for Nyatabi in iOS Settings.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                        .buttonStyle(.capsule(.tint))
                        .controlSize(.small)
                    }
                }
                .listRowBackground(Color.cardBackground)
            }
            Section {
                Toggle("Show During Trips", isOn: $showsDuringTrips).accessibilityIdentifier("live-activity-trips")
            } footer: {
                Text("While a trip is in progress and today has timed plans, the Lock Screen and Dynamic Island show your next stop. Without Always location access, it appears only after you open the app.")
            }
            .listRowBackground(Color.cardBackground)
            .disabled(!systemEnabled)
            Section {
                Toggle("Show Today's Spend", isOn: $showsSpend).accessibilityIdentifier("live-activity-spend")
            } header: {
                Text("Content")
            } footer: {
                Text("Whether amounts are hidden follows Widgets › Show Amounts on Lock Screen.")
            }
            .listRowBackground(Color.cardBackground)
            .disabled(!systemEnabled)
            Section {
                Toggle("Departure Reminder", isOn: $departureReminder).accessibilityIdentifier("live-activity-reminder")
                Picker("Remind Me", selection: $reminderMinutes) {
                    ForEach(TripActivitySettings.reminderChoices, id: \.self) { minutes in
                        Text("\(minutes) min before").tag(minutes)
                    }
                }
                .disabled(!departureReminder)
            } header: {
                Text("Reminder")
            } footer: {
                Text("Expands the Dynamic Island once before a flight, train or bus leaves, without a sound.")
            }
            .listRowBackground(Color.cardBackground)
            .disabled(!systemEnabled)
            Section {
                Toggle("Live Distance to Arrival", isOn: $liveDistance).accessibilityIdentifier("live-activity-distance")
            } header: {
                Text("On Board")
            } footer: {
                Text("Uses your location during a flight, train or bus plan to show how far you are from arriving, and stops when you get off. Uses more battery.")
            }
            .listRowBackground(Color.cardBackground)
            .disabled(!systemEnabled)
        }
        .settingsStyle()
        .onChange(of: showsDuringTrips) { _, value in TripActivitySettings.showsDuringTrips = value }
        .onChange(of: showsSpend) { _, value in TripActivitySettings.showsSpend = value }
        .onChange(of: departureReminder) { _, value in TripActivitySettings.departureReminder = value }
        .onChange(of: reminderMinutes) { _, value in TripActivitySettings.reminderMinutes = value }
        .onChange(of: liveDistance) { _, value in
            TripActivitySettings.liveDistance = value
            let status = CLLocationManager().authorizationStatus
            if value, status != .authorizedAlways, status != .authorizedWhenInUse { FootprintRecorder.shared.requestPermission() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            systemEnabled = ActivityAuthorizationInfo().areActivitiesEnabled
        }
    }
}

final class LiveActivitySettingsViewController: UIHostingController<LiveActivitySettingsView> {
    init() {
        super.init(rootView: LiveActivitySettingsView())
        title = String(localized: "Live Activities")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
