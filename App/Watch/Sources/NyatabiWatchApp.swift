import SwiftUI
import WatchConnectivity

@main
struct NyatabiWatchApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var recorder = WatchFootprintRecorder.shared

    var body: some Scene {
        WindowGroup {
            WatchFootprintView(recorder: recorder)
                .onAppear { recorder.foreground() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { recorder.foreground() }
                }
        }
        .backgroundTask(.watchConnectivity) {
            await WatchFootprintRecorder.shared.start()
            while !Task.isCancelled {
                let pending = await MainActor.run {
                    WCSession.default.activationState != .activated || WCSession.default.hasContentPending
                }
                if !pending { break }
                do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
            }
        }
    }
}
