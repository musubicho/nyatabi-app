import SwiftUI

struct WatchFootprintView: View {
    var recorder: WatchFootprintRecorder

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: "location.circle").font(.largeTitle).accessibilityHidden(true)
                Text("Background Footprints").font(.headline)
                Text(status).font(.callout).multilineTextAlignment(.center)
                if recorder.state == .recording {
                    Text("\(recorder.count) locations recorded").font(.caption).monospacedDigit()
                }
                if recorder.state == .needsPermission {
                    Button("Allow Location") { recorder.allowLocation() }
                    Text("Allow Always and Precise Location in iPhone Settings.").font(.caption)
                }
                if recorder.armed {
                    if recorder.paused {
                        Button("Resume") { recorder.setPaused(false) }
                    } else {
                        Button("Pause") { recorder.setPaused(true) }
                    }
                }
                if let failure = recorder.failure { Text(failure).font(.caption).foregroundStyle(.red) }
            }.padding()
        }
    }

    private var status: String {
        switch recorder.state {
        case .off: String(localized: "Enable Watch Background Footprints in Nyatabi's Experimental Features, then start a fine-track trip on iPhone.")
        case .needsOpen: String(localized: "Open this app to prepare background recording.")
        case .needsPermission: String(localized: "Location permission is required.")
        case .ready: String(localized: "Ready. Recording starts when iPhone is in the background.")
        case .recording: String(localized: "Recording for iPhone. Locations transfer in batches.")
        case .paused: String(localized: "Paused. iPhone handles location.")
        case .failed: String(localized: "Recording stopped. Open this app to try again.")
        }
    }
}
