import AgentClient
import Foundation
import LedgerDomain
import LedgerPersistence
import OSLog

/// One background worker. Failed jobs retry on the next launch/completed turn,
/// not in a tight loop. Extraction never blocks or mutates the active chat.
@MainActor
final class AgentMemoryExtractor {
    static let shared = AgentMemoryExtractor()
    private var task: Task<Void, Never>?
    private let log = Logger(subsystem: "dev.innei.musubicho", category: "memory")

    func start() {
        guard task == nil, !AISource.isCloud, AISource.unavailableReason == nil else { return }
        task = Task { [self] in
            defer { task = nil }
            let store = AppServices.store
            do {
                let (model, apiKey) = try await LocalAgent.credentials(conversationId: EntityID())
                let session = try HarnessSession(model: model, apiKey: apiKey, ports: { target, method, arguments in
                    try store.harnessCall(target: target, method: method, arguments: arguments)
                })
                try await session.extractMemories(environment: HarnessEnvironment(actorId: store.actorId.description))
                await session.close()
            } catch {
                log.error("Memory extraction failed; job remains retryable")
            }
        }
    }
}
