import SwiftUI
import WatchConnectivity

@main
struct NyatabiWatchApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var recorder = WatchFootprintRecorder.shared
    @State private var page = 0
    @State private var path: [WatchJourneyPlan] = []

    var body: some Scene {
        WindowGroup {
            NavigationStack(path: $path) {
                TabView(selection: $page) {
                    WatchTodayView(recorder: recorder, openFootprints: { page = 1 }).tag(0)
                    WatchFootprintView(recorder: recorder).tag(1)
                }
                .tabViewStyle(.verticalPage)
                .navigationTitle(page == 0 ? String(localized: "Today") : String(localized: "Footprints"))
                .navigationDestination(for: WatchJourneyPlan.self) { plan in
                    WatchPlanDetailView(plan: plan, recorder: recorder)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { page = page == 0 ? 1 : 0 } label: {
                            Image(page == 0 ? "musubi-footprint" : "musubi-calendar")
                                .resizable().scaledToFit().frame(width: 20, height: 20)
                        }
                        .accessibilityLabel(page == 0 ? String(localized: "Footprints") : String(localized: "Today"))
                    }
                }
            }
                .tint(Color("WatchAccent"))
                .preferredColorScheme(.dark)
                .onOpenURL { url in path.removeAll(); page = url.host == "footprints" ? 1 : 0 }
                .onAppear { recorder.foreground() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { recorder.foreground() }
                }
        }
        .backgroundTask(.watchConnectivity) {
            await WatchFootprintRecorder.shared.start()
            for _ in 0..<50 {
                if Task.isCancelled { break }
                await Task.yield()
                let pending = await MainActor.run {
                    WCSession.default.activationState != .activated || WCSession.default.hasContentPending
                }
                if !pending { break }
                do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
            }
        }
    }
}
