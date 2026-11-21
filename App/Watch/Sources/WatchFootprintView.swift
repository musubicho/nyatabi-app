import SwiftUI

struct WatchFootprintView: View {
    var recorder: WatchFootprintRecorder
    @State private var confirmEnd = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image("musubi-footprint").resizable().scaledToFit().frame(width: 24, height: 24).accessibilityHidden(true)
                    Text(status).font(.headline)
                }
                if let recording = recorder.localRecording {
                    if let state = recorder.recordingState { WatchRecordingTimer(state: state).font(.system(.title, design: .rounded)) }
                    let journey = recorder.snapshot.journeys.first { $0.id == recording.journeyID }
                    if let journey { Text(journey.name).font(.footnote).foregroundStyle(.secondary) }
                    let distance = Measurement(value: recorder.recordingState?.meters ?? 0, unit: UnitLength.meters)
                    Text(distance, format: .measurement(width: .abbreviated, usage: .road))
                        .font(.headline).monospacedDigit().foregroundStyle(.secondary)
                    recordingControls
                } else {
                    if let journey = recorder.journey { Text(journey.name).font(.footnote).foregroundStyle(.secondary) }
                    if recorder.canRecord {
                        Button("Start Recording") { recorder.startRecording() }
                            .buttonStyle(.borderedProminent).foregroundStyle(.black).accessibilityIdentifier("watch.start-recording")
                    } else {
                        Text("Footprint recording comes with Pro. Refresh your access from iPhone.").font(.caption2).foregroundStyle(.secondary)
                        Button("Refresh from iPhone") { recorder.requestContext() }
                    }
                }
                if recorder.state == .needsPermission {
                    Button("Allow Location") { recorder.allowLocation() }
                    Text("Allow location access and Precise Location in Settings on Apple Watch.").font(.caption2).foregroundStyle(.secondary)
                }
                Button { recorder.checkIn() } label: {
                    if recorder.locating { ProgressView() } else { Text("Check In Here") }
                }
                .disabled(recorder.locating || !recorder.canRecord).accessibilityIdentifier("watch.check-in")
                if recorder.localRecording == nil {
                    Text("Record on Apple Watch. Your route stays here until it syncs to iPhone.").font(.caption2).foregroundStyle(.secondary)
                }
                if let workouts = recorder.readWorkouts, recorder.canRecord {
                    Toggle("Apple Watch Workouts", isOn: Binding(get: { workouts }, set: { recorder.setReadWorkouts($0) }))
                        .accessibilityIdentifier("watch.workouts")
                    Text("Routes of outdoor workouts appear in your footprint on iPhone.").font(.caption2).foregroundStyle(.secondary)
                }
                if let checkIn = recorder.lastCheckIn {
                    Divider()
                    Text("Last Check-in").font(.caption2).foregroundStyle(.secondary)
                    Text(checkIn.point.at, style: .time).font(.headline).monospacedDigit()
                    Text("Saved on Watch").font(.caption2).foregroundStyle(Color("WatchAccent"))
                }
                if recorder.pendingCount > 0 {
                    Text("\(recorder.pendingCount) items waiting to sync").font(.caption2).foregroundStyle(.secondary)
                } else { Text("Up to Date").font(.caption2).foregroundStyle(.secondary) }
                if let failure = recorder.failure {
                    Text(failure).font(.caption2).foregroundStyle(.red)
                    Button("Retry") { recorder.foreground() }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.bottom, 24)
        }
        .accessibilityIdentifier("watch.footprints")
        .confirmationDialog("End this recording?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End Recording", role: .destructive) { recorder.endRecording() }
        }
    }

    private var recordingControls: some View {
        VStack(spacing: 8) {
            if recorder.paused {
                Button("Resume") { recorder.setPaused(false) }.buttonStyle(.borderedProminent).foregroundStyle(.black)
            } else {
                Button("Pause") { recorder.setPaused(true) }
            }
            Button("End Recording", role: .destructive) { confirmEnd = true }
        }
    }

    private var status: String {
        switch recorder.state {
        case .off: String(localized: "Ready to Explore")
        case .needsOpen: String(localized: "Open to Resume")
        case .needsPermission: String(localized: "Location permission is required.")
        case .ready: String(localized: "Ready to Explore")
        case .recording: String(localized: "Recording Footprints")
        case .paused: String(localized: "Recording Paused")
        case .failed: String(localized: "Recording Interrupted")
        }
    }
}
