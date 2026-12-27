import Foundation

public enum PlanKind: String, Sendable, Codable, CaseIterable {
    case flight, train, bus, lodging, meal, sight, other

    public var isTransport: Bool { self == .flight || self == .train || self == .bus }
}

public enum PlanError: Error, Equatable, Sendable, LocalizedError, CustomNSError {
    // Codes reach exported diagnostics. Append new reasons; never renumber.
    public enum Reason: Int, Sendable { case update = 1, planChange, bookingPlan, changePlan, linkedPlan, alternativePlan, alternative }

    case emptyTitle
    case invalidDate
    case invalidTime
    case invalidTimeZone
    case missingStartDate
    case endBeforeStart
    case tooManyAlternatives
    case notFound(Reason)

    public static var errorDomain: String { "LedgerDomain.PlanError" }

    public var errorCode: Int {
        switch self {
        case .emptyTitle: 1
        case .invalidDate: 2
        case .invalidTime: 3
        case .invalidTimeZone: 4
        case .missingStartDate: 5
        case .endBeforeStart: 6
        case .tooManyAlternatives: 7
        case .notFound(let reason): 1000 + reason.rawValue
        }
    }

    public var errorDescription: String? {
        switch self {
        case .emptyTitle: String(localized: "The title can't be empty", bundle: .module)
        case .invalidDate: String(localized: "Invalid date format", bundle: .module)
        case .invalidTime: String(localized: "Invalid time format", bundle: .module)
        case .invalidTimeZone: String(localized: "Invalid time zone", bundle: .module)
        case .missingStartDate: String(localized: "Choose a start date first", bundle: .module)
        case .endBeforeStart: String(localized: "The end is before the start", bundle: .module)
        case .tooManyAlternatives: String(localized: "A plan can have up to 3 backups", bundle: .module)
        case .notFound: String(localized: "This plan can't be found", bundle: .module)
        }
    }
}

public struct Plan: Hashable, Sendable, Codable, Identifiable {
    public var id: EntityID
    public var ledgerId: EntityID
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
    public var canceledAt: Date?
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?
    public var version: Int64
    public var createdBy: EntityID
    public var updatedBy: EntityID

    public init(id: EntityID, draft: PlanDraft, canceledAt: Date? = nil, createdAt: Date, updatedAt: Date, deletedAt: Date? = nil,
                version: Int64, createdBy: EntityID, updatedBy: EntityID) {
        self.id = id
        self.ledgerId = draft.ledgerId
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
        self.canceledAt = canceledAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.version = version
        self.createdBy = createdBy
        self.updatedBy = updatedBy
    }

    public static func choices(on date: Date, in timeZone: TimeZone, plans: [Plan], keeping selected: EntityID?) -> [Plan] {
        let day = LocalClock.string(date, in: timeZone)
        func key(_ plan: Plan) -> (Int, String, Date) { (plan.canceledAt == nil ? 0 : 1, plan.startTime ?? "", plan.createdAt) }
        return plans.filter { $0.startDate == day || $0.id == selected }.sorted { key($0) < key($1) }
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

public struct PlanDraft: Hashable, Sendable {
    public var ledgerId: EntityID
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

    public init(ledgerId: EntityID, kind: PlanKind, title: String, placeId: EntityID? = nil, endPlaceId: EntityID? = nil,
                startDate: String? = nil, startTime: String? = nil, endDate: String? = nil, endTime: String? = nil,
                timeZone: String? = nil, endTimeZone: String? = nil, confirmation: String? = nil, note: String? = nil) {
        self.ledgerId = ledgerId
        self.kind = kind
        self.title = title
        self.placeId = placeId
        self.endPlaceId = endPlaceId
        self.startDate = startDate
        self.startTime = startTime
        self.endDate = endDate
        self.endTime = endTime
        self.timeZone = timeZone
        self.endTimeZone = endTimeZone
        self.confirmation = confirmation
        self.note = note
    }

    public func startInstant(defaultTimeZone: String) -> Date? {
        LocalClock.instant(startDate, startTime, timeZone ?? defaultTimeZone)
    }

    public func endInstant(defaultTimeZone: String) -> Date? {
        LocalClock.instant(endDate, endTime, endTimeZone ?? timeZone ?? defaultTimeZone)
    }

    public func postponed(minutes: Int) -> PlanDraft {
        var draft = self
        if let (date, time) = LocalClock.adding(minutes: minutes, to: startDate, startTime) {
            (draft.startDate, draft.startTime) = (date, time)
        }
        if let (date, time) = LocalClock.adding(minutes: minutes, to: endDate, endTime) {
            (draft.endDate, draft.endTime) = (date, time)
        }
        return draft
    }

    public func moved(to date: String) -> PlanDraft {
        var draft = self
        if let startDate, let endDate, let span = LocalClock.days(from: startDate, to: endDate) {
            draft.endDate = LocalClock.adding(days: span, to: date)
        }
        draft.startDate = date
        return draft
    }

    public func asIdea() -> PlanDraft {
        var draft = self
        draft.startDate = nil
        draft.startTime = nil
        draft.endDate = nil
        draft.endTime = nil
        draft.timeZone = nil
        draft.endTimeZone = nil
        return draft
    }

    public func validated(defaultTimeZone: String) throws -> PlanDraft {
        var draft = self
        draft.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draft.title.isEmpty else { throw PlanError.emptyTitle }
        func blankToNil(_ value: String?) -> String? {
            value.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        draft.confirmation = blankToNil(confirmation)
        draft.note = blankToNil(note)
        for date in [draft.startDate, draft.endDate].compactMap({ $0 }) where LocalClock.day(date) == nil { throw PlanError.invalidDate }
        for time in [draft.startTime, draft.endTime].compactMap({ $0 }) where LocalClock.minutes(time) == nil { throw PlanError.invalidTime }
        for zone in [draft.timeZone, draft.endTimeZone, defaultTimeZone].compactMap({ $0 }) where TimeZone(identifier: zone) == nil {
            throw PlanError.invalidTimeZone
        }
        if draft.startDate == nil, draft.startTime != nil || draft.endDate != nil || draft.endTime != nil { throw PlanError.missingStartDate }
        if draft.endDate == nil, draft.endTime != nil { throw PlanError.missingStartDate }
        if let startDate = draft.startDate, let endDate = draft.endDate {
            if kind == .lodging ? endDate <= startDate : endDate < startDate { throw PlanError.endBeforeStart }
        }
        if let start = draft.startInstant(defaultTimeZone: defaultTimeZone), let end = draft.endInstant(defaultTimeZone: defaultTimeZone), end < start {
            throw PlanError.endBeforeStart
        }
        return draft
    }
}

public enum LocalClock {
    private static let utc = TimeZone.gmt

    private static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    public static func day(_ value: String) -> DateComponents? {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard value.count == 10, parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        let components = DateComponents(year: year, month: month, day: day)
        guard let date = calendar(utc).date(from: components), calendar(utc).dateComponents([.year, .month, .day], from: date) == components else { return nil }
        return components
    }

    public static func minutes(_ value: String) -> Int? {
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard value.count == 5, parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return hour * 60 + minute
    }

    public static func instant(_ date: String?, _ time: String?, _ zone: String) -> Date? {
        guard let date, let time, var components = day(date), let minutes = minutes(time), let zone = TimeZone(identifier: zone) else { return nil }
        components.hour = minutes / 60
        components.minute = minutes % 60
        return calendar(zone).date(from: components)
    }

    // An expense stored at exactly local midnight in its own time zone was recorded without a time of day.
    public static func isDateOnly(_ date: Date, in zone: String) -> Bool {
        guard let zone = TimeZone(identifier: zone) else { return false }
        return calendar(zone).startOfDay(for: date) == date
    }

    public static func startOfDay(_ date: Date, in zone: String) -> Date {
        calendar(TimeZone(identifier: zone) ?? .current).startOfDay(for: date)
    }

    public static func string(_ date: Date, in zone: TimeZone) -> String {
        let components = calendar(zone).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }

    public static func adding(days: Int, to date: String) -> String? {
        guard let components = day(date), let base = calendar(utc).date(from: components),
              let shifted = calendar(utc).date(byAdding: .day, value: days, to: base) else { return nil }
        return string(shifted, in: utc)
    }

    public static func days(from start: String, to end: String) -> Int? {
        guard let start = day(start).flatMap({ calendar(utc).date(from: $0) }), let end = day(end).flatMap({ calendar(utc).date(from: $0) }) else { return nil }
        return calendar(utc).dateComponents([.day], from: start, to: end).day
    }

    static func adding(minutes delta: Int, to date: String?, _ time: String?) -> (String, String)? {
        guard let date, let time, let minutes = minutes(time) else { return nil }
        let total = minutes + delta
        let carry = Int((Double(total) / 1_440).rounded(.down))
        let remainder = total - carry * 1_440
        guard let shifted = adding(days: carry, to: date) else { return nil }
        return (shifted, String(format: "%02d:%02d", remainder / 60, remainder % 60))
    }
}
