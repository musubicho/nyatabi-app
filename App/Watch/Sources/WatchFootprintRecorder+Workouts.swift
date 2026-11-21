import HealthKit
import WatchConnectivity

extension WatchFootprintRecorder {
    func setReadWorkouts(_ enabled: Bool) {
        Task {
            if enabled, HKHealthStore.isHealthDataAvailable() {
                do {
                    try await HKHealthStore().requestAuthorization(toShare: [], read: [HKObjectType.workoutType(), HKSeriesType.workoutRoute()])
                } catch {
                    failure = error.localizedDescription
                    return
                }
            }
            readWorkouts = enabled
            UserDefaults.standard.set(enabled, forKey: WatchWorkoutsSetting.key)
            guard WCSession.default.activationState == .activated else { return }
            WCSession.default.transferUserInfo(WatchWorkoutsSetting.payload(enabled))
        }
    }
}
