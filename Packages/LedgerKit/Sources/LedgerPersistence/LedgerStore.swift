import Foundation
import GRDB
import LedgerDomain
import Synchronization

public final class LedgerStore: Sendable {
    public let writer: any DatabaseWriter
    public let receiptDirectory: URL
    public let attachmentDirectory: URL
    public let blobDirectory: URL
    public let actorId: EntityID
    let clock: @Sendable () -> Date
    // ponytail: one lock for attachment snapshots; split by file only if measured contention warrants it.
    let fileLock = NSRecursiveLock()
    private let closed = Mutex(false)
    let fileCache = MessageFileCache()
    public var isClosed: Bool { closed.withLock { $0 } }

    func withFiles<T>(_ body: () throws -> T) throws -> T {
        try fileLock.withLock {
            guard !closed.withLock({ $0 }) else { throw BackupError.storeClosed }
            return try body()
        }
    }

    public func close() throws {
        try fileLock.withLock {
            guard !isClosed else { return }
            try writer.close()
            closed.withLock { $0 = true }
        }
    }

    public init(writer: any DatabaseWriter, actorId: EntityID, receiptDirectory: URL = FileManager.default.temporaryDirectory.appendingPathComponent(EntityID().description),
                attachmentDirectory: URL = FileManager.default.temporaryDirectory.appendingPathComponent(EntityID().description),
                blobDirectory: URL = FileManager.default.temporaryDirectory.appendingPathComponent(EntityID().description),
                clock: @escaping @Sendable () -> Date = { Date() }) throws {
        self.receiptDirectory = receiptDirectory
        self.attachmentDirectory = attachmentDirectory
        self.blobDirectory = blobDirectory
        self.writer = writer
        self.actorId = actorId
        self.clock = clock
        try Migrations.migrator(attachmentDirectory: attachmentDirectory, receiptDirectory: receiptDirectory, blobDirectory: blobDirectory).migrate(writer)
        try? FileManager.default.removeItem(at: receiptDirectory)
        try sweepImageFiles()
        try sweepBlobs()
        try writer.read { db in
            if let highest = try Migrations.highestEntityID(db) { EntityID.advance(beyond: highest) }
        }
        try writer.write { db in
            try db.execute(sql: "INSERT OR IGNORE INTO billingActor (actorId) VALUES (?)", arguments: [actorId.description])
            try Self.failInterruptedStreams(db)
            try db.execute(sql: "UPDATE messageImage SET uploadState = 'failed' WHERE uploadState = 'pending'")
            try? Self.expireGoogleContent(db, now: clock())
            try Self.backfillProfile(db, actorId: actorId)
            try SyncLog.backfill(db)
            try SyncLog.flush(db, actorId: actorId, now: clock(), enforceReadOnly: false)
        }
    }

    public static func onDisk(at url: URL, actorId: EntityID, observesSuspension: Bool = false) throws -> LedgerStore {
        let receipts = url.deletingLastPathComponent().appendingPathComponent("Receipts")
        let attachments = url.deletingLastPathComponent().appendingPathComponent("Attachments")
        let blobs = url.deletingLastPathComponent().appendingPathComponent("Blobs")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if try Migrations.isLegacy(at: url) {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
            try? FileManager.default.removeItem(at: receipts)
            try? FileManager.default.removeItem(at: attachments)
            try? FileManager.default.removeItem(at: blobs)
        }
        var config = Configuration()
        config.foreignKeysEnabled = true
        config.observesSuspensionNotifications = observesSuspension
        return try LedgerStore(writer: try DatabasePool(path: url.path, configuration: config), actorId: actorId, receiptDirectory: receipts,
                               attachmentDirectory: attachments, blobDirectory: blobs)
    }

    public static func inMemory(actorId: EntityID = EntityID(), clock: @escaping @Sendable () -> Date = { Date() }) throws -> LedgerStore {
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

    static func insertLedger(_ db: Database, actorId: EntityID, name: String, type: String, currency: String, settlementCurrency: String?,
                             note: String?, startsOn: String?, endsOn: String?, members: [String], myName: String?, timeZone: String? = nil) throws -> (ledger: Ledger, me: Participant) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LedgerInputError.emptyName }
        try validateDates(startsOn, endsOn)
        try requireLedgerSlot(db, creator: actorId)
        let given = myName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let stored = try Profile.fetchOne(db, key: actorId.description)
        guard let myName = given.flatMap({ $0.isEmpty ? nil : $0 }) ?? stored?.displayName else { throw LedgerInputError.unknownMe }
        if stored == nil { try Profile(actorId: actorId, displayName: myName, updatedAt: Date()).insert(db) }
        let now = Date()
        let note = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let ledger = Ledger(id: EntityID(), name: name, type: type, defaultCurrency: currency, settlementCurrency: settlementCurrency ?? currency,
                            createdAt: now, updatedAt: now, note: note?.isEmpty == false ? note : nil, startsOn: startsOn, endsOn: endsOn,
                            timeZone: startsOn == nil ? nil : timeZone ?? TimeZone.current.identifier, version: 1, createdBy: actorId, updatedBy: actorId)
        let me = Participant(id: EntityID(), ledgerId: ledger.id, name: myName, avatar: stored?.avatar, createdAt: now, updatedAt: now, version: 1, createdBy: actorId, updatedBy: actorId)
        let member = Member(id: EntityID(), ledgerId: ledger.id, participantId: me.id, actorId: actorId, role: .owner, createdAt: now, updatedAt: now, version: 1, createdBy: actorId, updatedBy: actorId)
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
            let participant = Participant(id: EntityID(), ledgerId: ledger.id, name: member, createdAt: now, updatedAt: now, version: 1, createdBy: actorId, updatedBy: actorId)
            try participant.insert(db)
            try SyncLog.touch(db, .participant, participant.id)
        }
        return (ledger, me)
    }

    static func validateDates(_ startsOn: String?, _ endsOn: String?) throws {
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
    public func addParticipant(ledgerId: EntityID, name: String, isGuest: Bool = false) throws -> Participant {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LedgerInputError.emptyName }
        let now = Date()
        let participant = Participant(id: EntityID(), ledgerId: ledgerId, name: name, isGuest: isGuest, createdAt: now, updatedAt: now, version: 1, createdBy: actorId, updatedBy: actorId)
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

    static func insertExpense(_ db: Database, _ draft: ExpenseDraft, actorId: EntityID, id: EntityID = EntityID()) throws -> Expense {
        try requireOpenLedgerForNewEntry(db, ledgerId: draft.ledgerId)
        let draft = try resolveNewGuests(db, draft, actorId: actorId)
        let participantIds = try Participant
            .filter(Column("ledgerId") == draft.ledgerId.description && Column("deletedAt") == nil)
            .fetchAll(db)
            .map(\.id)
        try validatePlan(db, draft.planId, ledgerId: draft.ledgerId)
        let aggregate = try ExpenseBuilder.build(draft, ledgerParticipantIds: Set(participantIds), actorId: actorId, expenseId: id)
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
        case .emptyName: String(localized: "The name can't be empty", bundle: .module)
        case .unknownMe: String(localized: "We don't know who you are yet. Please enter your name first.", bundle: .module)
        case .invalidDates: String(localized: "Invalid dates, or the end is before the start", bundle: .module)
        }
    }
}
