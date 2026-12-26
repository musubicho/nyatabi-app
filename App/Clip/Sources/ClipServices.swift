import Foundation
import LedgerDomain
import LedgerPersistence
import LedgerSync

enum ClipServices {
    static let container: ClipContainer = {
        if let shared = ClipContainer.shared() { return shared }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return ClipContainer(root: support.appending(path: "Clip", directoryHint: .isDirectory), defaults: .standard)
    }()

    static let actorId: EntityID = {
        let defaults = container.defaults
        if let raw = defaults.string(forKey: ClipContainer.actorIdKey), let id = EntityID(raw) { return id }
        let id = EntityID()
        defaults.set(id.description, forKey: ClipContainer.actorIdKey)
        defaults.removeObject(forKey: RelayClient.tokenKey)
        return id
    }()

    static let relayBaseURL: URL = {
        #if DEBUG
        if let raw = UserDefaults.standard.string(forKey: "relayBaseURL"), let url = URL(string: raw) { return url }
        guard let url = URL(string: "http://localhost:3000") else { preconditionFailure("invalid relay URL") }
        return url
        #else
        guard let url = URL(string: "https://\(JoinLink.apiHost)") else { preconditionFailure("invalid relay host \(JoinLink.apiHost)") }
        return url
        #endif
    }()

    static let relay = RelayClient(baseURL: relayBaseURL, actorId: actorId, defaults: container.defaults)

    static let store: LedgerStore = {
        do { return try LedgerStore.onDisk(at: container.databaseURL, actorId: actorId, observesSuspension: true) } catch {
            do { return try LedgerStore.inMemory(actorId: actorId) } catch { fatalError("in-memory ledger store unavailable: \(error)") }
        }
    }()

    static let sync = SyncEngine(store: store, client: relay)

    @MainActor private static var syncTask: Task<Void, Never>?

    @MainActor static func startSync() {
        guard syncTask == nil else { return }
        let engine = sync
        syncTask = Task.detached { await engine.run() }
    }

    static var lastLedgerId: EntityID? {
        get { container.defaults.string(forKey: ClipContainer.lastLedgerKey).flatMap { EntityID($0) } }
        set { container.defaults.set(newValue?.description, forKey: ClipContainer.lastLedgerKey) }
    }

    static func ledgerId(forInvite token: String) -> EntityID? {
        (container.defaults.dictionary(forKey: ClipContainer.invitesKey)?[token] as? String).flatMap { EntityID($0) }
    }

    static func remember(invite token: String, ledgerId: EntityID) {
        var invites = container.defaults.dictionary(forKey: ClipContainer.invitesKey) ?? [:]
        invites[token] = ledgerId.description
        container.defaults.set(invites, forKey: ClipContainer.invitesKey)
    }

    static func message(for error: Error) -> String {
        let text: String? = switch error as? RelayError {
        case .gone: String(localized: "This invite has expired. Ask them to share it again.")
        case .offline: String(localized: "No network connection. Connect and try again.")
        case .identityLost: String(localized: "This device's sync identity is no longer valid. Open the invite link again to rejoin.")
        case .membershipRemoved: String(localized: "You're no longer a member.")
        default: nil
        }
        return text.map { NetworkFailure.withCode($0, error) } ?? NetworkFailure.message(error)
    }
}
