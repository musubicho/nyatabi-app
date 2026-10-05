import Foundation
import GRDB
import LedgerDomain
import LedgerSync
import OSLog
import UIKit
import UserNotifications

/// Remote alerts only route to existing, authorized Cloud conversations.
@MainActor
final class PushNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = PushNotifications()
    private let center = UNUserNotificationCenter.current()
    private let log = Logger(subsystem: "dev.innei.musubicho", category: "push")
    private var pending: Target?
    private var opening = false
    private var requesting = false

    struct Target: Sendable {
        let conversationId: EntityID
        let runId: EntityID
        let userId: String
        nonisolated init?(_ info: [AnyHashable: Any]) {
            guard info["kind"] as? String == "waitingForSync",
                  let chat = info["conversationId"] as? String, let conversationId = EntityID(chat),
                  let run = info["runId"] as? String, let runId = EntityID(run),
                  let userId = info["userId"] as? String, !userId.isEmpty else { return nil }
            self.conversationId = conversationId; self.runId = runId; self.userId = userId
        }
    }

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

    func receive(_ response: UNNotificationResponse) {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let target = Target(response.notification.request.content.userInfo) else { return }
        pending = target
        Task { await openPending() }
    }

    func openPending() async {
        guard !AppServices.isRestoring, (try? AppServices.store.backupRecoveryPending()) == false,
              !opening, let target = pending,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
              let navigation = scene.keyWindow?.rootViewController as? UINavigationController else { return }
        guard AISource.isCloud, let token = AISource.sessionToken else { pending = nil; return }
        let store = AppServices.store, sync = AppServices.sync, socket = AppServices.agentSocket
        opening = true
        defer { opening = false }
        do {
            guard let account = try await AppServices.relay.account(), account.userId == target.userId else { pending = nil; return }
            // Listing with the current session validates permission and excludes deleted conversations.
            guard let remote = try await AppServices.relay.conversations(sessionToken: token).first(where: { $0.id == target.conversationId }) else { pending = nil; return }
            guard AISource.sessionToken == token else { pending = nil; return }
            _ = await AccountModel.resume()
            guard AISource.sessionToken == token else { pending = nil; return }
            guard !AppServices.isRestoring, store === AppServices.store else { return }
            let scope: ChatScope
            if let ledgerId = remote.ledgerId {
                guard let ledger = try await store.writer.read({ try Ledger.fetchOne($0, key: ledgerId.description) }) else { return }
                scope = .ledger(ledger)
            } else { scope = .home }
            _ = try store.mirrorCloudConversation(remote)
            let controller = try ChatViewController(scope: scope)
            guard controller.session.conversation.id == target.conversationId else { return }
            if let shown = navigation.topViewController as? ChatViewController, shown.session.conversation.id == target.conversationId {
                shown.session.resume()
            } else {
                navigation.dismiss(animated: false)
                navigation.pushViewController(controller, animated: true)
            }
            pending = nil
            // Existing recovery checks the authoritative state and resumes the same run only if waiting.
            if await AIPrivacy.shared.allowsCloud(), !AppServices.isRestoring, store === AppServices.store {
                await CloudExecution.resumeAll(store: store, relay: AppServices.relay, socket: socket,
                                               sync: sync, token: token)
            }
        } catch {
            // Keep the target for the next foreground when offline; ordinary foreground recovery remains available.
            log.error("Could not open notification conversation; retrying on the next foreground")
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(notification.request.content.userInfo["kind"] as? String == "waitingForSync" ? [] : [.banner, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let target = response.actionIdentifier == UNNotificationDefaultActionIdentifier ? Target(response.notification.request.content.userInfo) : nil
        Task { @MainActor in
            if let target { self.pending = target; await self.openPending() }
        }
        completionHandler()
    }
}
