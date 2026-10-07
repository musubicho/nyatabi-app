import Foundation
import LedgerDomain
import LedgerPersistence
import LedgerSync
import Synchronization

enum AppServices {
    static let actorId: EntityID = {
        let key = "actorId"
        if let raw = UserDefaults.standard.string(forKey: key), let id = EntityID(raw) { return id }
        let id = EntityID()
        UserDefaults.standard.set(id.description, forKey: key)
        UserDefaults.standard.removeObject(forKey: RelayClient.tokenKey)
        return id
    }()

    static let dataRoot = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    static let dataset = BackupDataset(root: dataRoot)
    private static let restoring = Mutex(false)
    private static let recovery = Mutex(false)
    static var needsDataRecovery: Bool { recovery.withLock { $0 } }
    static var isRestoring: Bool { restoring.withLock { $0 } }

    private struct Runtime: Sendable {
        let store: LedgerStore
        let sync: SyncEngine
        let chat: ChatSync
        let socket: AgentSocket

        init(store: LedgerStore) {
            self.store = store
            chat = ChatSync(store: store, client: AppServices.relay)
            sync = SyncEngine(store: store, client: AppServices.relay, chat: chat)
            socket = AgentSocket {
                guard let token = AISource.sessionToken else { throw AgentSocketError.closed(4401) }
                return URLSessionAgentConnection(request: try AppServices.relay.agentSocketRequest(sessionToken: token))
            }
        }
    }
    private static let runtime = Mutex(Runtime(store: openStore()))
    static var store: LedgerStore { runtime.withLock { $0.store } }
    static var sync: SyncEngine { runtime.withLock { $0.sync } }
    static var chat: ChatSync { runtime.withLock { $0.chat } }
    static var agentSocket: AgentSocket { runtime.withLock { $0.socket } }

    static func openStore() -> LedgerStore {
        let dir = dataRoot
        if DeveloperMode.isSandbox {
            let store = openSandbox(in: dir.appending(path: "Sandbox"))
            try? DebugSeed.seedIfEmpty(store)
            try? store.setBillingAccess(proExpiresAt: .distantFuture)
            try? DebugSeedLive.keepCurrent(store)
            return store
        }
        do {
            try dataset.recoverInterruptedRestore()
            let store = try LedgerStore.onDisk(at: dataset.currentDirectory().appending(path: "ledger.sqlite"), actorId: actorId)
            try? dataset.pruneOrphans()
            DeveloperMode.resetSyncIfPending(store)
            if !DeveloperMode.isEnabled { try? store.clearUsage() }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-debug-seed") { try DebugSeed.seedIfEmpty(store) }
            #endif
            recovery.withLock { $0 = false }
            return store
        } catch {
            // Keep unreadable files untouched and expose only the backup recovery screen.
            recovery.withLock { $0 = true }
            return try! LedgerStore.inMemory(actorId: actorId)
        }
    }

    @MainActor static func installBackup(prepared: URL, accountId: String? = nil) async throws {
        guard restoring.withLock({ value in if value { return false }; value = true; return true }) else { throw BackupError.storeClosed }
        defer { restoring.withLock { $0 = false }; SceneDelegate.reloadAfterRestore() }
        let old = runtime.withLock { $0 }
        Toast.clear()
        SceneDelegate.showRestoreProgress()
        AIPrivacy.shared.stopAll()
        await old.socket.shutdown()
        await ChatSession.shutdownAll()
        await AccountModel.pauseForRestore()
        await stopSync()
        do {
            let currentAccount = Keychain.read(account: AccountModel.userIdKey).flatMap { $0.isEmpty ? nil : $0 }
            guard accountId == currentAccount else { throw BackupError.otherAccount }
            let replacement = try await Task.detached {
                try old.store.close()
                try dataset.install(prepared: prepared)
                do {
                    let store = try LedgerStore.onDisk(at: dataset.currentDirectory().appending(path: "ledger.sqlite"), actorId: actorId)
                    do { try dataset.commit() }
                    catch { try? store.close(); throw error }
                    return store
                } catch { try dataset.rollback(); throw error }
            }.value
            runtime.withLock { $0 = Runtime(store: replacement) }
            recovery.withLock { $0 = false }
            try? BillingModel.shared.reapplyAccess()
        } catch {
            try? dataset.rollback()
            let replacement = old.store.isClosed ? openStore() : old.store
            runtime.withLock { $0 = Runtime(store: replacement) }
            try? BillingModel.shared.reapplyAccess()
            throw error
        }
    }

    private static func openSandbox(in folder: URL) -> LedgerStore {
        let url = folder.appending(path: "sandbox.sqlite")
        if let store = try? LedgerStore.onDisk(at: url, actorId: actorId) { return store }
        try? FileManager.default.removeItem(at: folder)
        do {
            return try LedgerStore.onDisk(at: url, actorId: actorId)
        } catch {
            UserDefaults.standard.removeObject(forKey: DeveloperMode.sandboxKey)
            fatalError("Sample dataset failed to open: \(error)")
        }
    }
}
