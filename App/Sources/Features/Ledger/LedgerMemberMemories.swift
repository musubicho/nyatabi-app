import GRDB
import LedgerAgent
import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI

@MainActor @Observable
final class LedgerMemberMemories {
    private(set) var byParticipant: [EntityID: [CloudMemory]] = [:]
    private(set) var me: EntityID?
    var error: String?
    let ledgerId: EntityID

    init(ledgerId: EntityID) {
        self.ledgerId = ledgerId
    }

    var isAvailable: Bool { AISource.isCloud && AISource.sessionToken != nil }

    func load() async {
        let ledgerId = ledgerId
        let actorId = AppServices.store.actorId
        me = try? await AppServices.store.writer.read { db in
            try Member.filter(Column("ledgerId") == ledgerId.description && Column("actorId") == actorId.description && Column("deletedAt") == nil)
                .fetchOne(db)?.participantId
        }
        guard isAvailable, let token = AISource.sessionToken else { return byParticipant = [:] }
        do {
            let shared = try await AppServices.relay.memories(sessionToken: token).filter { $0.ledgerId == ledgerId && $0.subjectParticipantId != nil }
            byParticipant = shared.reduce(into: [:]) { groups, memory in
                if let id = memory.subjectParticipantId { groups[id, default: []].append(memory) }
            }
            error = nil
        } catch {
            self.error = AppServices.syncMessage(for: error)
        }
    }

    func forget(_ memory: CloudMemory) async {
        error = await MemoryActions.run { try await $0.forgetMemory(sessionToken: $1, id: memory.id) }
        await load()
    }
}
