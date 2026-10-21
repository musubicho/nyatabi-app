import Foundation
import GRDB
import LedgerDomain

extension LedgerStore {
    @discardableResult
    public func adoptWeatherNotices(_ notices: [WeatherNotice]) throws -> [EntityID] {
        try writer.write { db in
            var added: [EntityID] = []
            for notice in notices {
                guard try Ledger.fetchOne(db, key: notice.ledgerId.description)?.deletedAt == nil, try Ledger.exists(db, key: notice.ledgerId.description) else { continue }
                if let card = try Self.weatherCard(db, noticeId: notice.id) {
                    guard card.proposalState == .pending, let state = Self.state(notice.resolution) else { continue }
                    try db.execute(sql: "UPDATE message SET proposalState = ?, updatedAt = ? WHERE id = ?", arguments: [state.rawValue, Date(), card.id.description])
                    continue
                }
                guard notice.resolution == nil else { continue }
                let conversation = try Self.openConversation(db, scope: .ledger(notice.ledgerId))
                let now = Date()
                let card = Message(id: EntityID(), conversationId: conversation.id, role: .assistant, text: "", status: .complete,
                                   createdAt: now, updatedAt: now, kind: .weatherNotice, payload: notice.payload, proposalState: .pending)
                try card.insert(db)
                try db.execute(sql: "UPDATE conversation SET updatedAt = ? WHERE id = ?", arguments: [now, conversation.id.description])
                added.append(card.id)
            }
            return added
        }
    }

    public func acceptWeatherNotice(messageId: EntityID) throws {
        try syncWrite { db in
            guard let message = try Message.fetchOne(db, key: messageId.description), message.kind == .weatherNotice,
                  message.proposalState == .pending, let payload = message.payload else { throw ProposalError.notPending(.weatherCard) }
            try Self.switchForWeather(db, try WeatherNotice.decode(payload), actorId: actorId)
            try db.execute(sql: "UPDATE message SET proposalState = 'accepted', updatedAt = ? WHERE id = ?", arguments: [Date(), messageId.description])
        }
    }

    @discardableResult
    public func switchForWeather(_ notice: WeatherNotice) throws -> Bool {
        try syncWrite { db in try Self.switchForWeather(db, notice, actorId: actorId) }
    }

    @discardableResult
    private static func switchForWeather(_ db: Database, _ notice: WeatherNotice, actorId: EntityID) throws -> Bool {
        guard let id = notice.alternativeId, let alternative = try PlanAlternative.fetchOne(db, key: id.description), alternative.deletedAt == nil,
              alternative.planId == notice.planId, let plan = try Plan.fetchOne(db, key: notice.planId.description), plan.deletedAt == nil
        else { throw PlanError.notFound(.alternative) }
        if alternative.swappedAt != nil, plan.title == notice.alternativeTitle, alternative.title == notice.planTitle { return false }
        guard alternative.swappedAt == nil, plan.title == notice.planTitle, alternative.title == notice.alternativeTitle else { throw PlanError.notFound(.alternative) }
        try swapAlternative(db, id: id, reason: .rain, actorId: actorId)
        return true
    }

    public func settleWeatherNotice(messageId: EntityID, resolution: String) throws {
        guard let state = Self.state(resolution) else { return }
        try writer.write { db in
            try db.execute(sql: "UPDATE message SET proposalState = ?, updatedAt = ? WHERE id = ? AND kind = 'weatherNotice' AND proposalState = 'pending'",
                           arguments: [state.rawValue, Date(), messageId.description])
        }
    }

    private static func weatherCard(_ db: Database, noticeId: String) throws -> Message? {
        try Message.fetchOne(db, sql: "SELECT * FROM message WHERE kind = 'weatherNotice' AND json_extract(payload, '$.id') = ?", arguments: [noticeId])
    }

    private static func state(_ resolution: String?) -> ProposalState? {
        switch resolution {
        case "applied": .accepted
        case "dismissed": .dismissed
        default: nil
        }
    }
}
