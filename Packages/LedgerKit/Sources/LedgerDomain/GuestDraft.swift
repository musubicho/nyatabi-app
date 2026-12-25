import Foundation

public struct GuestDraft: Hashable, Sendable, Codable, Identifiable {
    public var id: EntityID
    public var name: String

    public init(id: EntityID = EntityID(), name: String) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func participant(ledgerId: EntityID, actorId: EntityID, now: Date = Date()) -> Participant {
        Participant(id: id, ledgerId: ledgerId, name: name, isGuest: true, createdAt: now, updatedAt: now,
                    version: 1, createdBy: actorId, updatedBy: actorId)
    }
}
