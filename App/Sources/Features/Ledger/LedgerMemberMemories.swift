import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI

@MainActor @Observable
final class LedgerMemberMemories {
    private(set) var byParticipant: [EntityID: [AgentMemory]] = [:]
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
        guard isAvailable else { return byParticipant = [:] }
        do {
            let shared = try AppServices.store.memoryList().filter { $0.ledgerId == ledgerId && $0.subjectParticipantId != nil }
            byParticipant = shared.reduce(into: [:]) { groups, memory in
                if let id = memory.subjectParticipantId { groups[id, default: []].append(memory) }
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    func forget(_ memory: AgentMemory) async {
        error = MemoryActions.run { try $0.forgetMemory(id: memory.id) }
        await load()
    }
}
