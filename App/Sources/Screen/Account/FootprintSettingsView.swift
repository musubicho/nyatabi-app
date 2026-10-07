import CoreLocation
import LedgerDomain
import SwiftUI
import UIKit

struct FootprintSettingsView: View {
    @State private var recorder = FootprintRecorder.shared
    @State private var confirmingClear = false
    @State private var showingStore = false

    var body: some View {
        Form {
            if !BillingModel.shared.isPro {
                Section {
                    Button { showingStore = true } label: {
                        TileRow("Nyatabi Pro", subtitle: String(localized: "Footprint records the cities and routes of your trips with Pro."), symbol: "crown", color: .accentColor, chevron: true)
                    }
                }
                .listRowBackground(Color.cardBackground)
            }
            Section {
                ForEach(TrackPrecision.allCases, id: \.self) { precision in
                    Button { recorder.settings.global = precision } label: {
                        TileRow(precision.title, subtitle: precision.detail, symbol: precision.symbol, color: precision == .fine ? .kin : .matcha) {
                            if recorder.settings.global == precision { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                        }
                    }
                    .accessibilityAddTraits(recorder.settings.global == precision ? .isSelected : [])
                }
            } header: {
                Text("Track Detail")
            } footer: {
                if recorder.settings.global == .fine {
                    Text("Fine tracks are recorded every travel day. In Low Power Mode they fall back to Battery Saver and come back once it ends. The map menu can change just today, and each trip can choose its own detail in Trip Settings.")
                } else {
                    Text("Records the route between cities. To keep one day's walk, turn on Fine Track Today in the map menu.")
                }
            }
            .listRowBackground(Color.cardBackground)
            Section {
                TileRow(String(localized: "During Trips"), symbol: "calendar", color: .accentColor) { Text("Automatic") }
                TileRow(String(localized: "Everyday"), symbol: "house", color: .secondary) { Text("Coming Soon") }
                Button { recorder.requestPermission() } label: {
                    TileRow(String(localized: "Location Access"), symbol: "location", color: .secondary, chevron: true) { Text(recorder.authorization.title) }
                }
            } header: {
                Text("Recording")
            }
            .listRowBackground(Color.cardBackground)
            Section {
                Button("Clear All Footprints", role: .destructive) { confirmingClear = true }
            } footer: {
                Text("Tracks stay on this iPhone. Cities you checked in to stay in each trip.")
            }
            .listRowBackground(Color.cardBackground)
        }
        .settingsStyle()
        .sheet(isPresented: $showingStore) { PaywallSheet(context: .settings(.pro)) }
        .confirmationDialog("Clear all footprints on this iPhone?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear All Footprints", role: .destructive) { recorder.clearAll() }
        }
    }
}

extension TrackPrecision {
    var title: String {
        switch self {
        case .saver: String(localized: "Battery Saver")
        case .fine: String(localized: "Fine")
        }
    }

    var detail: String {
        switch self {
        case .saver: String(localized: "Records the route between cities. Uses almost no battery.")
        case .fine: String(localized: "Records the streets you walk every day. Uses more battery.")
        }
    }

    var symbol: String { self == .fine ? "point.bottomleft.forward.to.point.topright.scurvepath" : "battery.75percent" }
}

extension CLAuthorizationStatus {
    var title: String {
        switch self {
        case .authorizedAlways: String(localized: "Always")
        case .authorizedWhenInUse: String(localized: "While Using")
        case .notDetermined: String(localized: "Not Asked")
        default: String(localized: "Off")
        }
    }
}

final class FootprintSettingsViewController: UIHostingController<FootprintSettingsView> {
    init() {
        super.init(rootView: FootprintSettingsView())
        title = String(localized: "Footprint")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
