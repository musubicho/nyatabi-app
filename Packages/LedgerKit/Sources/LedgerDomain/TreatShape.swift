import Foundation

public enum TreatShape: Equatable, Sendable {
    case none
    case whole(by: EntityID)
    case partial(by: EntityID, treated: [EntityID])
    case custom

    public init(_ consumers: [ConsumerDraft]) {
        guard consumers.allSatisfy({ $0.exactMinor == nil }) else { self = .none; return }
        let treated = consumers.filter { $0.weight == 0 }.map(\.participantId)
        let bearers = consumers.filter { $0.weight > 0 }
        if treated.isEmpty {
            self = bearers.allSatisfy { $0.weight == 1 } ? .none : .custom
        } else if bearers.count == 1 {
            self = .whole(by: bearers[0].participantId)
        } else if let by = bearers.first(where: { $0.weight == 1 + Int64(treated.count) }),
                  bearers.allSatisfy({ $0.participantId == by.participantId || $0.weight == 1 }) {
            self = .partial(by: by.participantId, treated: treated)
        } else {
            self = .custom
        }
    }

    public static func consumers(present: [EntityID], by: EntityID, treated: [EntityID]?) -> [ConsumerDraft]? {
        let treated = treated ?? present.filter { $0 != by }
        guard present.contains(by), !treated.isEmpty, !treated.contains(by), Set(treated).isSubset(of: present) else { return nil }
        return present.map { id in
            ConsumerDraft(id, weight: id == by ? 1 + Int64(Set(treated).count) : treated.contains(id) ? 0 : 1)
        }
    }
}
