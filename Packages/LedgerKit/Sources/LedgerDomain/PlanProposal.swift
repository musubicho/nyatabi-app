import Foundation

public struct PlanProposal: Hashable, Sendable, Codable {
    public struct Place: Hashable, Sendable, Codable {
        public var name: String
        public var area: String?

        public init(name: String, area: String? = nil) {
            self.name = name
            self.area = area
        }
    }

    public struct Item: Hashable, Sendable, Codable {
        public var kind: PlanKind
        public var title: String
        public var place: Place?
        public var note: String?
        public var startDate: String?
        public var startTime: String?
        public var endDate: String?
        public var endTime: String?

        public func draft(ledgerId: EntityID) -> PlanDraft {
            PlanDraft(ledgerId: ledgerId, kind: kind, title: title, startDate: startDate, startTime: startTime,
                      endDate: endDate ?? (endTime == nil ? nil : startDate), endTime: endTime, note: note)
        }
    }

    public var plans: [Item]

    public static func decode(_ json: String) throws -> PlanProposal {
        guard var proposal = try? JSONDecoder().decode(PlanProposal.self, from: Data(json.utf8)), (1...8).contains(proposal.plans.count) else {
            throw ProposalError.malformed(.planJSON)
        }
        for index in proposal.plans.indices {
            proposal.plans[index].title = proposal.plans[index].title.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return proposal
    }
}
