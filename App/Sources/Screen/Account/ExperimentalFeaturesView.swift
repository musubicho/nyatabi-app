import SwiftUI
import UIKit

struct ExperimentalFeaturesView: View {
    @State private var features = ExperimentalFeatures.shared
    @State private var watch = WatchFootprints.shared

    var body: some View {
        Form {
            Section {
                Toggle("Watch Background Footprints", isOn: $features.watchFootprints)
                    .accessibilityIdentifier("experiment-watch-footprints")
            } header: {
                Text("Apple Watch")
            } footer: {
                Text("Uses Apple Watch for fine tracks only while iPhone is in the background. Foreground location, live sharing, and location requests from companions still use iPhone. Battery savings are not yet verified.")
            }
            .listRowBackground(Color.cardBackground)
            if features.watchFootprints {
                Section {
                    LabeledContent("Location Source", value: watch.usingWatch ? String(localized: "Apple Watch") : String(localized: "iPhone"))
                        .accessibilityIdentifier("experiment-location-source")
                    Text(status)
                    if let date = watch.lastReceived {
                        LabeledContent("Last Watch Update") { Text(date, style: .relative) }
                    }
                    if let failure = watch.failure { Text(failure).foregroundStyle(.secondary) }
                    Button("Location Access") { FootprintRecorder.shared.requestPermission() }
                } footer: {
                    Text("Install and open Nyatabi on your Watch during a fine-track trip to prepare recording. iPhone keeps recording until Watch locations arrive. Updates may be delayed; iPhone checks for fallback whenever it wakes. Turning this off stops new Watch recording; earlier points may still arrive.")
                }
                .listRowBackground(Color.cardBackground)
            }
            Section {
                Text("Experimental features are off by default and may change or be removed as testing continues.")
                    .foregroundStyle(.secondary)
            }
            .listRowBackground(Color.cardBackground)
        }
        .settingsStyle()
    }

    private var status: String {
        guard watch.installed else { return String(localized: "Install Nyatabi on your paired Apple Watch.") }
        switch watch.watchState {
        case .needsPermission: return String(localized: "Allow Always and Precise Location for Nyatabi on your Watch.")
        case .needsOpen: return String(localized: "Open Nyatabi on your Watch to prepare recording.")
        case .paused: return String(localized: "Watch recording is paused. Resume it on your Watch.")
        case .failed: return String(localized: "Watch recording is unavailable. iPhone continues recording.")
        default: return String(localized: "Watch is used only for passive background fine tracks. iPhone handles location while this app is open.")
        }
    }
}

final class ExperimentalFeaturesViewController: UIHostingController<ExperimentalFeaturesView> {
    init() {
        super.init(rootView: ExperimentalFeaturesView())
        title = String(localized: "Experimental Features")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
