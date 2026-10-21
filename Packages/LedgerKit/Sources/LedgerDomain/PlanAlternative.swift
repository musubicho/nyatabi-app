import Foundation

public struct PlanSwapReason: RawRepresentable, Hashable, Sendable, Codable {
    public static let rain = PlanSwapReason(rawValue: "rain")

    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }
}

public struct PlanAlternative: Hashable, Sendable, Codable, Identifiable {
    public static let limit = 3

    public var id: EntityID
    public var ledgerId: EntityID
    public var planId: EntityID
    public var kind: PlanKind
    public var title: String
    public var placeId: EntityID?
    public var endPlaceId: EntityID?
    public var startDate: String?
    public var startTime: String?
    public var endDate: String?
    public var endTime: String?
    public var timeZone: String?
    public var endTimeZone: String?
    public var confirmation: String?
    public var note: String?
    public var swappedAt: Date?
    public var swapReason: PlanSwapReason?
    public var sortIndex: Int
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?
    public var version: Int64
    public var createdBy: EntityID
    public var updatedBy: EntityID

    public init(id: EntityID, planId: EntityID, draft: PlanDraft, sortIndex: Int, createdAt: Date, version: Int64, createdBy: EntityID) {
        self.id = id
        self.ledgerId = draft.ledgerId
        self.planId = planId
        self.kind = draft.kind
        self.title = draft.title
        self.placeId = draft.placeId
        self.endPlaceId = draft.endPlaceId
        self.startDate = draft.startDate
        self.startTime = draft.startTime
        self.endDate = draft.endDate
        self.endTime = draft.endTime
        self.timeZone = draft.timeZone
        self.endTimeZone = draft.endTimeZone
        self.confirmation = draft.confirmation
        self.note = draft.note
        self.sortIndex = sortIndex
        self.createdAt = createdAt
        self.updatedAt = createdAt
        self.version = version
        self.createdBy = createdBy
        self.updatedBy = createdBy
    }

    public var draft: PlanDraft {
        get {
            PlanDraft(ledgerId: ledgerId, kind: kind, title: title, placeId: placeId, endPlaceId: endPlaceId,
                      startDate: startDate, startTime: startTime, endDate: endDate, endTime: endTime,
                      timeZone: timeZone, endTimeZone: endTimeZone, confirmation: confirmation, note: note)
        }
        set {
            kind = newValue.kind
            title = newValue.title
            placeId = newValue.placeId
            endPlaceId = newValue.endPlaceId
            startDate = newValue.startDate
            startTime = newValue.startTime
            endDate = newValue.endDate
            endTime = newValue.endTime
            timeZone = newValue.timeZone
            endTimeZone = newValue.endTimeZone
            confirmation = newValue.confirmation
            note = newValue.note
        }
    }
}
