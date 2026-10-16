import AppDiagnostics
import Foundation
import LedgerAgent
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
        let group: GroupSync
        let agent: AgentRelayChannel

        init(store: LedgerStore) {
            self.store = store
            chat = ChatSync(store: store, client: AppServices.relay)
            Task { [chat] in await chat.onTransferRequest { await ChatHistoryTransfer.confirm($0) } }
            group = GroupSync(store: AppServices.groupStore, client: AppServices.relay, draftDirectory: AppServices.groupDrafts,
                              userId: Keychain.read(account: AccountModel.userIdKey).flatMap { $0.isEmpty ? nil : $0 }, photoStore: store)
            Task { [group] in await GroupNotices.attach(group) }
            sync = SyncEngine(store: store, client: AppServices.relay, chat: chat, group: group)
            agent = AgentRelayChannel(engine: sync, client: AppServices.relay)
            let owner = AppServices.photoOwner
            Task.detached(priority: .utility) { [group] in
                for message in (try? AppServices.groupStore.photoMessages()) ?? [] {
                    guard AppServices.photoOwner == owner else { return }
                    for image in message.images where !image.isDeleted {
                        try? store.rememberGroupPhoto(owner: owner, ledgerId: message.ledgerId, image: image, at: message.createdAt)
                        for hash in [image.sha256, image.thumb] {
                            let file = AppServices.groupImages.appending(path: "\(message.ledgerId)/\(hash).jpg")
                            if let data = try? Data(contentsOf: file),
                               (try? store.saveGroupPhotoFile(owner: owner, ledgerId: message.ledgerId, sha256: hash, data: data)) == true {
                                try? FileManager.default.removeItem(at: file)
                            }
                        }
                    }
                }
                await group.downloadPendingPhotos()
            }
        }
    }
    private static let runtime = Mutex(Runtime(store: openStore()))
    static var store: LedgerStore { runtime.withLock { $0.store } }
    static var sync: SyncEngine { runtime.withLock { $0.sync } }
    static var chat: ChatSync { runtime.withLock { $0.chat } }
    static var group: GroupSync { runtime.withLock { $0.group } }
    static var agentChannel: AgentRelayChannel { runtime.withLock { $0.agent } }

    // Group messages are owned by the server, so this cache lives outside the backup dataset and is never restored.
    static let groupStore: GroupStore = {
        let file = dataRoot.appending(path: DeveloperMode.isSandbox ? "Sandbox/group.sqlite" : "group.sqlite")
        if let store = try? GroupStore.onDisk(at: file) { return store }
        do { return try GroupStore.inMemory() } catch { fatalError("in-memory group store unavailable: \(error)") }
    }()
    static let groupDrafts = dataRoot.appending(path: DeveloperMode.isSandbox ? "Sandbox/GroupDrafts" : "GroupDrafts")
    static let groupImages = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "GroupImages")
    static var photoOwner: String {
        Keychain.read(account: AccountModel.userIdKey).flatMap { $0.isEmpty ? nil : $0 } ?? "device:\(actorId.description)"
    }

    static func openStore() -> LedgerStore {
        let dir = dataRoot
        if DeveloperMode.isSandbox {
            let store = openSandbox(in: dir.appending(path: "Sandbox"))
            #if DEBUG
            if let scene = PromoScene.launched {
                PromoSeed.prepare(store, for: scene)
                return store
            }
            #endif
            try? DebugSeed.seedIfEmpty(store)
            DebugSeedTrail.seedIfEmpty(store, footprintFolder: dir.appending(path: "Sandbox/Footprint"))
            try? store.setBillingAccess(proExpiresAt: .distantFuture)
            try? DebugSeedLive.keepCurrent(store)
            return store
        }
        do {
            try dataset.recoverInterruptedRestore()
            let store = try LedgerStore.onDisk(at: dataset.currentDirectory().appending(path: "ledger.sqlite"), actorId: actorId)
            try? dataset.pruneOrphans()
            DeveloperMode.noteRelay(relayBaseURL)
            DeveloperMode.resetSyncIfPending(store)
            if !DeveloperMode.isEnabled { try? store.clearUsage() }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-debug-seed") { try DebugSeed.seedIfEmpty(store) }
            if let note = UserDefaults.standard.string(forKey: "debug-seed-history") { try DebugSeedHistory.seed(store, text: note) }
            if ProcessInfo.processInfo.arguments.contains("-debug-seed-live") {
                let proExpiresAt = try store.writer.read { try Date.fetchOne($0, sql: "SELECT proExpiresAt FROM billingAccess WHERE id = 1") }
                try store.setBillingAccess(proExpiresAt: .distantFuture)
                try DebugSeedLive.keepCurrent(store)
                try store.setBillingAccess(proExpiresAt: proExpiresAt)
            }
            #endif
            recovery.withLock { $0 = false }
            Task.detached(priority: .utility) { try? store.prepareChatHistoryText() }
            return store
        } catch {
            Task { await NetworkDiagnostics.shared.record(.init("store.open"), phase: "failed", error: error) }
            // Keep unreadable files untouched and expose only the backup recovery screen.
            recovery.withLock { $0 = true }
            do { return try LedgerStore.inMemory(actorId: actorId) } catch { fatalError("in-memory ledger store unavailable: \(error)") }
        }
    }

    @discardableResult
    @MainActor static func installBackup(prepared: URL, accountId: String? = nil) async throws -> [EntityID] {
        guard restoring.withLock({ value in if value { return false }; value = true; return true }) else { throw BackupError.storeClosed }
        defer { restoring.withLock { $0 = false }; SceneDelegate.reloadAfterRestore() }
        let old = runtime.withLock { $0 }
        Toast.clear()
        SceneDelegate.showRestoreProgress()
        AIPrivacy.shared.stopAll()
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
            guard accountId == nil else { return [] }
            do { return try replacement.adoptBackupAuthorship() } catch {
                await NetworkDiagnostics.shared.record(.init("restore.identity"), phase: "failed", error: error)
                return []
            }
        } catch {
            do { try dataset.rollback() } catch { await NetworkDiagnostics.shared.record(.init("restore.rollback"), phase: "failed", error: error) }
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
