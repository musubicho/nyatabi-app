import Foundation
import GRDB
import LedgerDomain
import LedgerSync
import OSLog
import UIKit
import UserNotifications

@MainActor
final class PushNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = PushNotifications()
    private let center = UNUserNotificationCenter.current()
    private let log = Logger(subsystem: "dev.innei.musubicho", category: "push")
    private var requesting = false

    func start() { center.delegate = self }

    func refresh(requestPermission: Bool = false) async {
        guard Keychain.read(account: AccountModel.sessionKey) != nil else { return }
        var settings = await center.notificationSettings()
        if requestPermission && settings.authorizationStatus == .notDetermined && !requesting {
            requesting = true
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            requesting = false
            settings = await center.notificationSettings()
        }
        if settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional {
            UIApplication.shared.registerForRemoteNotifications()
        }
        await upload(enabled: settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional)
    }

    func replyReady() async {
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Reply ready")
        content.body = String(localized: "Musubi finished replying. Open Nyatabi to see it.")
        content.sound = .default
        try? await center.add(UNNotificationRequest(identifier: "reply-ready", content: content, trigger: nil))
    }

    func registered(_ token: Data) {
        UserDefaults.standard.set(token.map { String(format: "%02x", $0) }.joined(), forKey: "push.apnsToken")
        Task {
            let settings = await center.notificationSettings()
            await upload(enabled: settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional)
        }
    }

    private func upload(enabled: Bool) async {
        await DeveloperMode.prepare()
        guard Keychain.read(account: AccountModel.sessionKey) != nil,
              let token = UserDefaults.standard.string(forKey: "push.apnsToken"),
              let configured = Bundle.main.object(forInfoDictionaryKey: "APNsEnvironment") as? String,
              let environment = PushEnvironment(rawValue: configured) else { return }
        do { try await AppServices.relay.registerPush(token: token, environment: environment, enabled: enabled) }
        catch { log.error("Push registration failed; retrying on the next foreground") }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        if info["kind"] as? String == "groupMessage", let ledgerId = (info["ledgerId"] as? String).flatMap(EntityID.init) {
            let messageId = (info["messageId"] as? String).flatMap(EntityID.init)
            Task { @MainActor in GroupRoute.open(ledgerId, message: messageId) }
            return completionHandler()
        }
        let ledgerId = (info[CompanionShare.notificationLedgerKey] as? String).flatMap(EntityID.init)
        if let ledgerId { Task { @MainActor in CompanionRoute.open(ledgerId) } }
        completionHandler()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // A foreground device gets each group message over the socket and shows its own banner, so a late push must not show a second one.
        if notification.request.content.userInfo["kind"] as? String == "groupMessage" { return completionHandler([]) }
        guard notification.request.content.userInfo["kind"] as? String == "replyReady" else { return completionHandler([.banner, .sound]) }
        Task { @MainActor in CloudCapsules.resume() }
        completionHandler([])
    }
}
