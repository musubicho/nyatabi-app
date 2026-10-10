import Foundation
import Observation

@MainActor @Observable
final class ExperimentalFeatures {
    static let shared = ExperimentalFeatures()
    private static let watchKey = "experiments.watchFootprints"

    var watchFootprints: Bool {
        didSet {
            UserDefaults.standard.set(watchFootprints, forKey: Self.watchKey)
            FootprintRecorder.shared.refresh()
        }
    }

    private init() {
        watchFootprints = UserDefaults.standard.bool(forKey: Self.watchKey)
    }
}
