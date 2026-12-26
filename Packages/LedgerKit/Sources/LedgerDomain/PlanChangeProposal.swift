import Foundation

public struct PlanChangeProposal: Hashable, Sendable, Codable {
    public enum Action: String, Hashable, Sendable, Codable {
        case reschedule, cancel, restore, relocate
        case editNote = "edit_note"
        case addAlternative = "add_alternative"
        case swapAlternative = "swap_alternative"
    }

    public struct Change: Hashable, Sendable, Codable {
        public var plan: String
        public var date: String?
        public var action: Action
        public var startDate: String?
        public var startTime: String?
        public var endDate: String?
        public var endTime: String?
        public var note: String?
        // Cards from before place existed carry the place as one line of text.
        public var location: String?
        public var place: PlaceHint?
        public var title: String?
        public var kind: PlanKind?
        public var alternative: String?

        public init(plan: String, date: String? = nil, action: Action, startDate: String? = nil, startTime: String? = nil,
                    endDate: String? = nil, endTime: String? = nil, note: String? = nil, location: String? = nil, place: PlaceHint? = nil,
                    title: String? = nil, kind: PlanKind? = nil, alternative: String? = nil) {
            self.plan = plan
            self.date = date
            self.action = action
            self.startDate = startDate
            self.startTime = startTime
            self.endDate = endDate
            self.endTime = endTime
            self.note = note
            self.location = location
            self.place = place
            self.title = title
            self.kind = kind
            self.alternative = alternative
        }

        // Where relocate or add_alternative puts the plan: the structured place, else an older card's location text.
        public var placeHint: PlaceHint? {
            if let place, !place.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return place }
            let text = (location ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : PlaceHint(name: text)
        }

        public func match(in plans: [Plan]) -> Plan? {
            let key = Self.key(plan)
            let found = plans.filter {
                $0.deletedAt == nil && Self.key($0.title) == key && (date == nil || $0.startDate == date) && ($0.canceledAt != nil) == (action == .restore)
            }
            return found.count == 1 ? found[0] : nil
        }

        public func applied(to plan: Plan) -> PlanDraft {
            var draft = plan.draft
            switch action {
            case .reschedule:
                let start = startDate ?? plan.startDate
                if let startDate { draft.startDate = startDate }
                if let startTime { draft.startTime = startTime }
                if let endTime { draft.endTime = endTime }
                if let endDate {
                    draft.endDate = endDate
                } else if let old = plan.startDate, let oldEnd = plan.endDate, let start, start != old {
                    draft.endDate = Self.shift(oldEnd, by: Self.days(from: old, to: start))
                }
            case .editNote:
                let note = (note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                draft.note = note.isEmpty ? nil : note
            case .addAlternative:
                draft.title = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                draft.kind = kind ?? plan.kind
                draft.placeId = nil
                draft.endPlaceId = nil
                draft.confirmation = nil
                if let startTime { draft.startTime = startTime }
                if let endTime { draft.endTime = endTime }
                let note = (note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                draft.note = note.isEmpty ? nil : note
            case .cancel, .restore, .relocate, .swapAlternative:
                break
            }
            return draft
        }

        public func matchAlternative(in alternatives: [PlanAlternative], of plan: Plan) -> PlanAlternative? {
            let key = Self.key(alternative ?? "")
            return alternatives.first { $0.planId == plan.id && $0.deletedAt == nil && Self.key($0.title) == key }
        }

        static func key(_ title: String) -> String {
            title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }

        private static let calendar: Calendar = {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            return calendar
        }()

        private static func day(_ text: String) -> Date? {
            let parts = text.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3 else { return nil }
            return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        }

        private static func days(from: String, to: String) -> Int {
            guard let a = day(from), let b = day(to) else { return 0 }
            return calendar.dateComponents([.day], from: a, to: b).day ?? 0
        }

        private static func shift(_ date: String, by days: Int) -> String {
            guard let value = day(date), let moved = calendar.date(byAdding: .day, value: days, to: value) else { return date }
            let parts = calendar.dateComponents([.year, .month, .day], from: moved)
            return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        }
    }

    public var changes: [Change]

    public init(changes: [Change]) {
        self.changes = changes
    }

    public static func decode(_ json: String) throws -> PlanChangeProposal {
        guard let proposal = try? JSONDecoder().decode(PlanChangeProposal.self, from: Data(json.utf8)), (1...8).contains(proposal.changes.count) else {
            throw ProposalError.malformed(.planChangeJSON)
        }
        return proposal
    }
}
