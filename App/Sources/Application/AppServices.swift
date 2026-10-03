import Foundation
import LedgerDomain
import LedgerPersistence
import LedgerSync

enum AppServices {
    static let actorId: EntityID = {
        let key = "actorId"
        if let raw = UserDefaults.standard.string(forKey: key), let id = EntityID(raw) { return id }
        let id = EntityID()
        UserDefaults.standard.set(id.description, forKey: key)
        UserDefaults.standard.removeObject(forKey: RelayClient.tokenKey)
        return id
    }()

    static let store: LedgerStore = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        if DeveloperMode.isSandbox {
            let store = openSandbox(in: dir.appending(path: "Sandbox"))
            try? DebugSeed.seedIfEmpty(store)
            try? store.setBillingAccess(proExpiresAt: .distantFuture)
            return store
        }
        let store = try! LedgerStore.onDisk(at: dir.appending(path: "ledger.sqlite"), actorId: actorId)
        DeveloperMode.resetSyncIfPending(store)
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-debug-seed") { try! DebugSeed.seedIfEmpty(store) }
        #endif
        return store
    }()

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
