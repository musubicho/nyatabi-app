import Foundation
import GRDB
import LedgerDomain

public final class LedgerStore: Sendable {
    public let writer: any DatabaseWriter
    public let receiptDirectory: URL
    public let actorId: UUID
    let clock: @Sendable () -> Date

    public init(writer: any DatabaseWriter, actorId: UUID, receiptDirectory: URL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
                clock: @escaping @Sendable () -> Date = { Date() }) throws {
        self.receiptDirectory = receiptDirectory
        self.writer = writer
        self.actorId = actorId
        self.clock = clock
        try Migrations.migrator.migrate(writer)
        try writer.write { db in
            try Self.failInterruptedStreams(db)
            try Self.backfillProfile(db, actorId: actorId)
            try SyncLog.backfill(db)
            try SyncLog.flush(db, actorId: actorId, now: clock(), enforceReadOnly: false)
        }
    }

    public static func onDisk(at url: URL, actorId: UUID) throws -> LedgerStore {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var config = Configuration()
        config.foreignKeysEnabled = true
        return try LedgerStore(writer: try DatabasePool(path: url.path, configuration: config), actorId: actorId, receiptDirectory: url.deletingLastPathComponent().appendingPathComponent("Receipts"))
    }

    public static func inMemory(actorId: UUID = UUID(), clock: @escaping @Sendable () -> Date = { Date() }) throws -> LedgerStore {
        var config = Configuration()
        config.foreignKeysEnabled = true
        return try LedgerStore(writer: try DatabaseQueue(configuration: config), actorId: actorId, clock: clock)
    }

    @discardableResult
    public func createLedger(name: String, type: String = "trip", currency: String, settlementCurrency: String? = nil,
                             note: String? = nil, startsOn: String? = nil, endsOn: String? = nil,
                             members: [String] = [], myName: String? = nil) throws -> (ledger: Ledger, me: Participant) {
        try syncWrite { db in
            try Self.insertLedger(db, actorId: actorId, name: name, type: type, currency: currency, settlementCurrency: settlementCurrency,
                                  note: note, startsOn: startsOn, endsOn: endsOn, members: members, myName: myName)
        }
    }

    static func insertLedger(_ db: Database, actorId: UUID, name: String, type: String, currency: String, settlementCurrency: String?,
                             note: String?, startsOn: String?, endsOn: String?, members: [String], myName: String?) throws -> (ledger: Ledger, me: Participant) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LedgerInputError.emptyName }
        try validateDates(startsOn, endsOn)
        let given = myName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let stored = try Profile.fetchOne(db, key: actorId.uuidString)
        guard let myName = given.flatMap({ $0.isEmpty ? nil : $0 }) ?? stored?.displayName else { throw LedgerInputError.unknownMe }
        if stored == nil { try Profile(actorId: actorId, displayName: myName, updatedAt: Date()).insert(db) }
        let now = Date()
        let note = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let ledger = Ledger(id: UUID(), name: name, type: type, defaultCurrency: currency, settlementCurrency: settlementCurrency ?? currency,
                            createdAt: now, updatedAt: now, note: note?.isEmpty == false ? note : nil, startsOn: startsOn, endsOn: endsOn,
                            version: 1, createdBy: actorId, updatedBy: actorId)
        let me = Participant(id: UUID(), ledgerId: ledger.id, name: myName, createdAt: now, updatedAt: now, version: 1, createdBy: actorId, updatedBy: actorId)
        let member = Member(id: UUID(), ledgerId: ledger.id, participantId: me.id, actorId: actorId, role: .owner, createdAt: now, updatedAt: now, version: 1, createdBy: actorId, updatedBy: actorId)
        try ledger.insert(db)
        try me.insert(db)
        try member.insert(db)
        try SyncLog.touch(db, .ledger, ledger.id)
        try SyncLog.touch(db, .participant, me.id)
        try SyncLog.touch(db, .member, member.id)
        var seen: Set<String> = [myName.lowercased()]
        for raw in members {
            let member = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !member.isEmpty, seen.insert(member.lowercased()).inserted else { continue }
            let participant = Participant(id: UUID(), ledgerId: ledger.id, name: member, createdAt: now, updatedAt: now, version: 1, createdBy: actorId, updatedBy: actorId)
            try participant.insert(db)
            try SyncLog.touch(db, .participant, participant.id)
        }
        return (ledger, me)
    }

    private static func validateDates(_ startsOn: String?, _ endsOn: String?) throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        for value in [startsOn, endsOn].compactMap({ $0 }) {
            guard value.count == 10, formatter.date(from: value) != nil else { throw LedgerInputError.invalidDates }
        }
        if let startsOn, let endsOn, startsOn > endsOn { throw LedgerInputError.invalidDates }
    }

    @discardableResult
    public func addParticipant(ledgerId: UUID, name: String) throws -> Participant {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LedgerInputError.emptyName }
        let now = Date()
        let participant = Participant(id: UUID(), ledgerId: ledgerId, name: name, createdAt: now, updatedAt: now, version: 1, createdBy: actorId, updatedBy: actorId)
        try syncWrite { db in
            try participant.insert(db)
            try SyncLog.touch(db, .participant, participant.id)
        }
        return participant
    }

    @discardableResult
    public func createExpense(_ draft: ExpenseDraft) throws -> Expense {
        try syncWrite { try Self.insertExpense($0, draft, actorId: actorId) }
    }

    static func insertExpense(_ db: Database, _ draft: ExpenseDraft, actorId: UUID) throws -> Expense {
        let participantIds = try Participant
            .filter(Column("ledgerId") == draft.ledgerId.uuidString && Column("deletedAt") == nil)
            .fetchAll(db)
            .map(\.id)
        let aggregate = try ExpenseBuilder.build(draft, ledgerParticipantIds: Set(participantIds), actorId: actorId)
        try aggregate.expense.insert(db)
        for line in aggregate.lines { try line.insert(db) }
        for consumer in aggregate.consumers { try consumer.insert(db) }
        for payment in aggregate.payments { try payment.insert(db) }
        try aggregate.journalTx.insert(db)
        for entry in aggregate.entries { try entry.insert(db) }
        try SyncLog.touch(db, .expense, aggregate.expense.id)
        return aggregate.expense
    }
}

public enum LedgerInputError: Error, Equatable, Sendable, LocalizedError {
    case emptyName
    case unknownMe
    case invalidDates

    public var errorDescription: String? {
        switch self {
        case .emptyName: "名字不能为空"
        case .unknownMe: "还不知道你是谁，请先填写你的名字"
        case .invalidDates: "日期格式不对，或结束早于开始"
        }
    }
}
