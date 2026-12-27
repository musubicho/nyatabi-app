import AgentClient
import AppDiagnostics
import Foundation
import GRDB
import LedgerAgent
import LedgerDomain
import LedgerPersistence
import LedgerSync

// Learns from the memory jobs waiting on this phone, from personal chats and group runs alike, one batch at a time.
// Jev and the memory model go through Nyatabi Cloud; what is remembered stays in the ledger database.
@MainActor
final class MemoryProcessor {
    static let shared = MemoryProcessor()
    private static let importedKey = "memory.cloudImported"

    private var observed: ObjectIdentifier?
    private var observation: Task<Void, Never>?
    private var running: Task<Void, Never>?
    private var again = false

    // At launch and on every return to the foreground: watches the queue of the current store, and retries jobs that failed earlier.
    func start() {
        let store = AppServices.store
        if observed != ObjectIdentifier(store) {
            observed = ObjectIdentifier(store)
            observation?.cancel()
            observation = Task { [weak self] in
                let counts = ValueObservation.tracking(LedgerStore.pendingMemoryJobCount).removeDuplicates().values(in: store.writer)
                do {
                    for try await count in counts where count > 0 { self?.process() }
                } catch {
                    await NetworkDiagnostics.shared.record(.init("memory.observe"), phase: "failed", error: error)
                }
            }
        }
        process()
    }

    func process() {
        guard running == nil else { return again = true }
        running = Task { [weak self] in
            repeat {
                self?.again = false
                await self?.runOnce()
            } while self?.again == true
            self?.running = nil
        }
    }

    private func runOnce() async {
        guard !AppServices.isRestoring, !AppServices.needsDataRecovery, !DeveloperMode.isSandbox, AISource.isCloud,
              AccountModel.shared.hasLiveSession, let token = AISource.sessionToken else { return }
        let store = AppServices.store
        let relay = AppServices.relay
        do {
            try await importOnce(store: store, relay: relay, token: token)
        } catch {
            await NetworkDiagnostics.shared.record(.init("memory.import"), phase: "failed", error: error)
        }
        do {
            guard try store.nextMemoryJob() != nil, await AIPrivacy.shared.allowsCloud() else { return }
            let config = try await relay.agentConfig(sessionToken: token)
            guard config.memoryEnabled else { return try store.skipWaitingMemoryJobs() }
            let id = EntityID().description
            let transport = HarnessRelay(url: relay.baseURL.appending(path: "api/agent/model"), token: token, runId: id, conversationId: id, turnId: id,
                                         timeZone: TimeZone.current.identifier, headers: [RelayClient.appVersionHeader: RelayClient.appVersion])
            let session = try HarnessSession(model: config.model, apiKey: "cloud", relay: transport, channel: AppServices.agentChannel, memoryEnabled: true,
                                             ports: { target, method, arguments in try store.harnessCall(target: target, method: method, arguments: arguments) })
            do {
                // A job that fails is marked failed by the harness and stays so after its third attempt.
                _ = try await session.runMemoryJobs(jevBaseURL: relay.baseURL.appending(path: "api/agent/jev"),
                                                    environment: HarnessEnvironment(actorId: store.actorId.description, locale: .reply))
            } catch {
                await session.close()
                throw error
            }
            await session.close()
        } catch {
            await NetworkDiagnostics.shared.record(.init("memory.process"), phase: "failed", error: error)
        }
        // Jobs finished before a failure still show what they remembered.
        try? store.deliverMemoryNotices()
    }

    // Memories the server kept before they moved onto the phone come over once; a failed import is tried again next time.
    private func importOnce(store: LedgerStore, relay: RelayClient, token: String) async throws {
        guard !UserDefaults.standard.bool(forKey: Self.importedKey) else { return }
        try store.importMemories(try await relay.exportMemories(sessionToken: token))
        UserDefaults.standard.set(true, forKey: Self.importedKey)
    }
}
