import os
import UserNotifications

// Swiping Nyatabi away ends every location service, and iOS doesn't relaunch it for location until it is opened again.
// So while footprints are being recorded, termination posts a notification saying so; opening the app resumes recording.
enum FootprintTerminationNotice {
    static let identifier = "footprint-stopped"
    private static let log = Logger(subsystem: "dev.innei.musubicho", category: "footprint")

    @MainActor static func post() {
        guard FootprintRecorder.shared.isRecording else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Footprint recording stopped")
        content.body = String(localized: "Nyatabi was closed, so it can't record where you go. Open it to keep recording.")
        content.sound = .default
        content.userInfo = ["kind": identifier]
        // The process ends as soon as this returns, so wait briefly until the system has the request.
        let added = DispatchSemaphore(value: 0)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil)) { error in
            if let error {
                log.error("termination notice not posted: \((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public)")
            } else {
                log.info("termination notice posted")
            }
            added.signal()
        }
        if added.wait(timeout: .now() + 1) == .timedOut { log.error("termination notice timed out") }
    }

    // Once the app runs again, recording has resumed and the notice no longer holds.
    static func clear() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier])
    }
}
