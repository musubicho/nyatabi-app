import CoreMotion
import Foundation
import LedgerDomain

extension FootprintRecorder {
    private static let motion = CMMotionActivityManager()
    private static let autoFineLookback: TimeInterval = 15 * 60

    func checkAutoFine(now: Date = Date()) {
        guard settings.autoFine, settings.everyday != nil, BillingModel.shared.isPro,
              CMMotionActivityManager.isActivityAvailable(), CMMotionActivityManager.authorizationStatus() == .authorized else {
            if autoFineMoving { autoFineMoving = false; refresh() }
            return
        }
        guard now.timeIntervalSince(autoFineCheckedAt) >= 60 else { return }
        autoFineCheckedAt = now
        Self.motion.queryActivityStarting(from: now.addingTimeInterval(-Self.autoFineLookback), to: now, to: .main) { [weak self] activities, _ in
            MainActor.assumeIsolated {
                guard let self, let activities else { return }
                let moving = FootprintAutoFine.decide(samples: activities.map(MotionSample.init), wasFine: self.autoFineMoving, now: Date())
                guard moving != self.autoFineMoving else { return }
                self.autoFineMoving = moving
                self.refresh()
            }
        }
    }
}

extension MotionSample {
    init(_ activity: CMMotionActivity) {
        let kind: MotionKind = if activity.walking || activity.running { .foot }
            else if activity.cycling { .cycle }
            else if activity.automotive { .vehicle }
            else if activity.stationary { .still }
            else { .unknown }
        self.init(kind: kind, startDate: activity.startDate)
    }
}
