import GRDB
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
            byParticipant = Dictionary(grouping: shared) { $0.subjectParticipantId! }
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

struct MemberMemoryChips: View {
    var memories: [CloudMemory]
    var isMe: Bool
    var onForget: (CloudMemory) -> Void

    var body: some View {
        if isMe {
            Text("Only you can see your own memories. Manage them in AI Assistant › Saved Memories.")
                .font(.caption).foregroundStyle(.secondary)
        }
        ForEach(memories) { memory in
            HStack(spacing: Spacing.s) {
                Text(memory.text)
                    .font(.subheadline)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Color.pageBackground, in: Capsule())
                Text(MemoryLabels.recorded(memory))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button { onForget(memory) } label: {
                    Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Forget \(memory.text)")
            }
        }
    }
}
