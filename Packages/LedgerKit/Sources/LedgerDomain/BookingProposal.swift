import Foundation

public struct PlanDraftInput: Codable, Hashable, Sendable {
    public var kind: PlanKind
    public var title: String
    public var startDate: String?
    public var startTime: String?
    public var endDate: String?
    public var endTime: String?
    public var timeZone: String?
    public var endTimeZone: String?
    public var confirmation: String?
    public var note: String?
    public var place: PlaceHint?
    public var endPlace: PlaceHint?

    public init(kind: PlanKind, title: String, startDate: String? = nil, startTime: String? = nil, endDate: String? = nil, endTime: String? = nil,
                timeZone: String? = nil, endTimeZone: String? = nil, confirmation: String? = nil, note: String? = nil,
                place: PlaceHint? = nil, endPlace: PlaceHint? = nil) {
        self.kind = kind
        self.title = title
        self.startDate = startDate
        self.startTime = startTime
        self.endDate = endDate
        self.endTime = endTime
        self.timeZone = timeZone
        self.endTimeZone = endTimeZone
        self.confirmation = confirmation
        self.note = note
        self.place = place
        self.endPlace = endPlace
    }

    public func draft(ledgerId: EntityID) -> PlanDraft {
        PlanDraft(ledgerId: ledgerId, kind: kind, title: title, startDate: startDate, startTime: startTime,
                  endDate: endDate ?? (endTime == nil ? nil : startDate), endTime: endTime, timeZone: timeZone, endTimeZone: endTimeZone,
                  confirmation: confirmation, note: note)
    }
}

public struct BookingProposal: Hashable, Sendable, Codable {
    public var plan: String?
    public var planDate: String?
    public var booking: PlanDraftInput
    public var payment: ExpenseProposal?

    enum CodingKeys: String, CodingKey {
        case plan, booking, payment
        case planDate = "plan_date"
    }

    public init(plan: String? = nil, planDate: String? = nil, booking: PlanDraftInput, payment: ExpenseProposal? = nil) {
        self.plan = plan
        self.planDate = planDate
        self.booking = booking
        self.payment = payment
    }

    public static func decode(_ json: String) throws -> BookingProposal {
        guard let proposal = try? JSONDecoder().decode(BookingProposal.self, from: Data(json.utf8)), proposal.booking.startDate != nil else {
            throw ProposalError.malformed(.bookingJSON)
        }
        return proposal
    }

    public func matchPlan(in plans: [Plan]) -> Plan? {
        guard let plan else { return nil }
        let key = PlanChangeProposal.Change.key(plan)
        let found = plans.filter {
            $0.deletedAt == nil && $0.canceledAt == nil && PlanChangeProposal.Change.key($0.title) == key && (planDate == nil || $0.startDate == planDate)
        }
        guard found.count == 1, found[0].kind == booking.kind else { return nil }
        return found[0]
    }

    public func applied(to plan: Plan) -> PlanDraft {
        var draft = plan.draft
        let fresh = booking.draft(ledgerId: plan.ledgerId)
        draft.title = fresh.title
        draft.startDate = fresh.startDate
        draft.startTime = fresh.startTime
        draft.endDate = fresh.endDate
        draft.endTime = fresh.endTime
        draft.timeZone = fresh.timeZone
        draft.endTimeZone = fresh.endTimeZone
        if let confirmation = Self.text(booking.confirmation) { draft.confirmation = confirmation }
        if let note = Self.text(booking.note) { draft.note = note }
        return draft
    }

    private static func text(_ value: String?) -> String? {
        value.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
    }
}
