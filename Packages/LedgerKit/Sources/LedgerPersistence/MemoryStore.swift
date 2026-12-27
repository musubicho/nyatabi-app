import Foundation
import GRDB
import LedgerDomain

// The latest version of one memory. Times are epoch milliseconds, as the harness and the server count them.
public struct AgentMemory: Sendable, Identifiable, Hashable {
    public struct Source: Sendable, Hashable {
        public var evidence: String
        public var at: Double
        public var ledgerId: EntityID?
        public var scope: String { ledgerId == nil ? "home" : "ledger" }
    }

    public var id: String
    public var version: Int
    public var subjectParticipantId: EntityID?
    public var ledgerId: EntityID?
    public var feature: String
    public var lifetime: String
    public var source: String
    public var observations: Int
    public var expiresAt: Double?
    public var text: String
    public var evidence: String
    public var deleted: Bool
    public var sourceMessageId: String?
    public var sourceLedgerId: EntityID?
    public var createdAt: Double
    public var recordedAt: Double
    public var writerName: String?
    public var mine: Bool

    public var dimension: String { feature.split(separator: ".").first.map(String.init) ?? feature }
    // Shared with the model in every chat; the rest only when their topic comes up.
    public var resident: Bool { ledgerId != nil || MemoryFeature.catalog[feature]?.resident == true }

    public init(id: String, version: Int = 1, subjectParticipantId: EntityID? = nil, ledgerId: EntityID? = nil, feature: String, lifetime: String = "long",
                source: String = "stated", observations: Int = 1, expiresAt: Double? = nil, text: String, evidence: String = "", deleted: Bool = false,
                sourceMessageId: String? = nil, sourceLedgerId: EntityID? = nil, createdAt: Double, recordedAt: Double, writerName: String? = nil, mine: Bool = true) {
        self.id = id; self.version = version; self.subjectParticipantId = subjectParticipantId; self.ledgerId = ledgerId; self.feature = feature
        self.lifetime = lifetime; self.source = source; self.observations = observations; self.expiresAt = expiresAt; self.text = text
        self.evidence = evidence; self.deleted = deleted; self.sourceMessageId = sourceMessageId; self.sourceLedgerId = sourceLedgerId
        self.createdAt = createdAt; self.recordedAt = recordedAt; self.writerName = writerName; self.mine = mine
    }

    init(row: Row) {
        id = row["id"]
        version = row["version"]
        subjectParticipantId = (row["subjectParticipantId"] as String?).flatMap(EntityID.init)
        ledgerId = (row["ledgerId"] as String?).flatMap(EntityID.init)
        feature = row["feature"]
        lifetime = row["lifetime"]
        source = row["source"]
        observations = row["observations"]
        expiresAt = row["expiresAt"]
        text = row["text"]
        evidence = row["evidence"]
        deleted = row["deleted"]
        sourceMessageId = row["sourceMessageId"]
        sourceLedgerId = (row["sourceLedgerId"] as String?).flatMap(EntityID.init)
        createdAt = row["createdAt"]
        recordedAt = row["recordedAt"]
        writerName = row["writerName"]
        mine = row["mine"]
    }

    var harnessJSON: [String: Any] {
        ["id": id, "version": version, "subjectParticipantId": orNull(subjectParticipantId?.description), "ledgerId": orNull(ledgerId?.description),
         "feature": feature, "lifetime": lifetime, "source": source, "observations": observations, "expiresAt": orNull(expiresAt), "text": text,
         "deleted": deleted, "sourceSessionId": NSNull()]
    }
}

// Mirrors Packages/Harness/src/memory/catalog.ts.
public enum MemoryFeature {
    public struct Info: Sendable {
        public var resident: Bool
        public var participants: Bool
        public var statedOnly: Bool
    }

    public static let catalog: [String: Info] = [
        "diet.restriction": Info(resident: true, participants: true, statedOnly: true),
        "diet.allergy": Info(resident: true, participants: true, statedOnly: true),
        "diet.avoid": Info(resident: true, participants: true, statedOnly: true),
        "diet.taste": Info(resident: false, participants: true, statedOnly: false),
        "profile.health": Info(resident: true, participants: true, statedOnly: false),
        "profile.basics": Info(resident: true, participants: false, statedOnly: false),
        "profile.party": Info(resident: false, participants: false, statedOnly: false),
        "travel.lodging": Info(resident: false, participants: false, statedOnly: false),
        "travel.transport": Info(resident: false, participants: false, statedOnly: false),
        "travel.pace": Info(resident: false, participants: false, statedOnly: false),
        "travel.interests": Info(resident: false, participants: false, statedOnly: false),
        "travel.budget": Info(resident: false, participants: false, statedOnly: false),
        "style.reply": Info(resident: true, participants: false, statedOnly: false),
        "style.planning": Info(resident: false, participants: false, statedOnly: false),
    ]
}

public enum MemoryEditError: Error, Equatable, Sendable, LocalizedError {
    case notFound, invalid

    public var errorDescription: String? {
        switch self {
        case .notFound: String(localized: "This memory has already changed. Pull to refresh and try again.", bundle: .module)
        case .invalid: String(localized: "Write the memory in 200 characters or fewer.", bundle: .module)
        }
    }
}

// A job the store cannot take: unknown, or ops that break the server's rules. The harness records the job as failed.
public enum MemoryJobError: Error, Equatable, Sendable {
    case unknownJob, invalidOp
}

private enum MemoryScope {
    case home, ledger(String), all
}

private func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
private func trimmed(_ value: Any?) -> String { (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }

extension LedgerStore {
    private var nowMilliseconds: Double { HarnessJSON.milliseconds(clock()) }

    private static func visible(_ db: Database, _ scope: MemoryScope) throws -> [AgentMemory] {
        let (filter, arguments): (String, StatementArguments) = switch scope {
        case .home: ("m.subjectParticipantId IS NULL AND m.mine AND m.ledgerId IS NULL", [])
        case .ledger(let id): ("""
            (m.subjectParticipantId IS NULL AND m.mine AND (m.ledgerId IS NULL OR m.ledgerId = ?)) OR (m.subjectParticipantId IS NOT NULL AND m.ledgerId = ?)
            """, [id, id])
        case .all: ("""
            (m.subjectParticipantId IS NULL AND m.mine)
              OR (m.subjectParticipantId IS NOT NULL AND m.ledgerId IN (SELECT CAST(id AS TEXT) FROM ledger WHERE deletedAt IS NULL))
            """, [])
        }
        return try Row.fetchAll(db, sql: """
            SELECT m.* FROM memory m WHERE m.version = (SELECT MAX(v.version) FROM memory v WHERE v.id = m.id) AND (\(filter))
            ORDER BY m.createdAt, m.id
            """, arguments: arguments).map(AgentMemory.init)
    }

    private static func insert(_ db: Database, _ memory: AgentMemory) throws {
        try db.execute(sql: """
            INSERT INTO memory (id, version, subjectParticipantId, ledgerId, feature, lifetime, source, observations, expiresAt, text, evidence, deleted,
              sourceMessageId, sourceLedgerId, createdAt, recordedAt, writerName, mine)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, arguments: [memory.id, memory.version, memory.subjectParticipantId?.description, memory.ledgerId?.description, memory.feature,
                             memory.lifetime, memory.source, memory.observations, memory.expiresAt, memory.text, memory.evidence, memory.deleted,
                             memory.sourceMessageId, memory.sourceLedgerId?.description, memory.createdAt, memory.recordedAt, memory.writerName, memory.mine])
    }

    private static func addSource(_ db: Database, id: String, evidence: String, sourceMessageId: String?, ledgerId: String?, at: Double) throws {
        guard !evidence.isEmpty else { return }
        try db.execute(sql: "INSERT OR IGNORE INTO memorySource (memoryId, evidence, sourceMessageId, sourceLedgerId, at) VALUES (?, ?, ?, ?, ?)",
                       arguments: [id, evidence, sourceMessageId ?? "", ledgerId, at])
    }

    // Every change is a new version on top of the latest; a forget is a deleted version, so it can be restored.
    private func writeVersion(_ db: Database, _ previous: AgentMemory, change: (inout AgentMemory) -> Void) throws {
        var next = previous
        change(&next)
        next.version = previous.version + 1
        next.createdAt = nowMilliseconds
        try Self.insert(db, next)
    }


    // What the harness sees for a chat in this ledger (or Home when nil): deleted and expired versions included, as on the server.
    public func memories(ledgerId: String?) throws -> [AgentMemory] {
        try writer.read { try Self.visible($0, ledgerId.map(MemoryScope.ledger) ?? .home) }
    }

    // The same as the harness's Memory JSON, for a group run's capsule input.
    public func harnessMemories(ledgerId: String?) throws -> [[String: Any]] {
        try memories(ledgerId: ledgerId).map(\.harnessJSON)
    }

    // Every live memory the user can manage: their own and their companions' in ledgers on this phone.
    public func memoryList() throws -> [AgentMemory] {
        let now = nowMilliseconds
        return try writer.read { try Self.visible($0, .all) }.filter { !$0.deleted && ($0.expiresAt ?? .infinity) > now }
    }

    public func memorySources(id: String) throws -> [AgentMemory.Source] {
        try writer.read { db in
            try Row.fetchAll(db, sql: "SELECT evidence, at, sourceLedgerId FROM memorySource WHERE memoryId = ? ORDER BY at, rowid", arguments: [id]).map {
                AgentMemory.Source(evidence: $0["evidence"], at: $0["at"], ledgerId: ($0["sourceLedgerId"] as String?).flatMap(EntityID.init))
            }
        }
    }


    private func live(_ db: Database, _ id: String, deleted: Bool = false) throws -> AgentMemory {
        guard let memory = try Self.visible(db, .all).first(where: { $0.id == id && $0.deleted == deleted }) else { throw MemoryEditError.notFound }
        return memory
    }

    public func forgetMemory(id: String) throws {
        try writer.write { db in try writeVersion(db, live(db, id)) { $0.deleted = true } }
    }

    public func restoreMemory(id: String) throws {
        try writer.write { db in try writeVersion(db, live(db, id, deleted: true)) { $0.deleted = false } }
    }

    public func confirmMemory(id: String) throws {
        try writer.write { db in
            let memory = try live(db, id)
            if memory.source != "stated" { try writeVersion(db, memory) { $0.source = "stated" } }
        }
    }

    // The user's own words count as something they said.
    public func rewriteMemory(id: String, text: String) throws {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 200 else { throw MemoryEditError.invalid }
        try writer.write { db in
            let memory = try live(db, id)
            if memory.text != clean || memory.source != "stated" {
                try writeVersion(db, memory) { $0.text = clean; $0.source = "stated" }
            }
        }
    }


    public static func pendingMemoryJobCount(_ db: Database) throws -> Int {
        try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM memoryJob WHERE status = 'pending'") ?? 0
    }

    // Queues what one message may teach. A chat run's job is learned from its user message; a group job from the message it names.
    public func queueMemoryJob(runId: String, ledgerId: String?, input: Data) throws {
        guard var object = try JSONSerialization.jsonObject(with: input) as? [String: Any] else { throw MemoryJobError.invalidOp }
        object["runId"] = nil
        object["ledgerId"] = nil
        let json = try HarnessJSON.encode(object)
        try writer.write { db in
            let source = try String.fetchOne(db, sql: "SELECT CAST(userMessageId AS TEXT) FROM agentRun WHERE id = ?", arguments: [runId]) ?? runId
            try db.execute(sql: "INSERT OR IGNORE INTO memoryJob (runId, sourceMessageId, ledgerId, input, createdAt) VALUES (?, ?, ?, ?, ?)",
                           arguments: [runId, source, ledgerId, json, clock()])
        }
    }

    // The jobs a group run returns: MemoryJob objects, each with its own runId and ledgerId.
    public func queueMemoryJobs(_ jobs: Data) throws {
        for job in try JSONSerialization.jsonObject(with: jobs) as? [[String: Any]] ?? [] {
            guard let runId = job["runId"] as? String else { throw MemoryJobError.invalidOp }
            try queueMemoryJob(runId: runId, ledgerId: job["ledgerId"] as? String, input: JSONSerialization.data(withJSONObject: job))
        }
    }

    // Failed jobs are tried again, three attempts in all.
    public func nextMemoryJob() throws -> [String: Any]? {
        try writer.read { db in
            guard let row = try Row.fetchOne(db, sql: """
                SELECT runId, ledgerId, input FROM memoryJob WHERE status IN ('pending', 'failed') AND attempts < 3 ORDER BY createdAt, runId LIMIT 1
                """) else { return nil }
            var job = try JSONSerialization.jsonObject(with: Data((row["input"] as String).utf8)) as? [String: Any] ?? [:]
            job["runId"] = row["runId"] as String
            job["ledgerId"] = orNull(row["ledgerId"] as String?)
            return job
        }
    }

    public func failMemoryJob(runId: String, error: String) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE memoryJob SET status = 'failed', attempts = attempts + 1, error = ? WHERE runId = ? AND status <> 'complete'",
                           arguments: [String(error.prefix(500)), runId])
        }
    }

    public func skipMemoryJob(runId: String) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE memoryJob SET status = 'skipped' WHERE runId = ? AND status <> 'complete'", arguments: [runId])
        }
    }

    // Memory is off for this account: nothing waiting is learned from, as the server skipped jobs it was not allowed to run.
    public func skipWaitingMemoryJobs() throws {
        try writer.write { db in try db.execute(sql: "UPDATE memoryJob SET status = 'skipped' WHERE status IN ('pending', 'failed')") }
    }

    // Applies a job's ops all or nothing, keeping the notices its chat shows.
    public func completeMemoryJob(runId: String, ops: [[String: Any]]) throws {
        guard ops.count <= 5 else { throw MemoryJobError.invalidOp }
        try writer.write { db in
            guard let job = try Row.fetchOne(db, sql: "SELECT * FROM memoryJob WHERE runId = ?", arguments: [runId]) else { throw MemoryJobError.unknownJob }
            if job["status"] as String == "complete" { return }
            let input = try JSONSerialization.jsonObject(with: Data((job["input"] as String).utf8)) as? [String: Any] ?? [:]
            let text = input["text"] as? String ?? ""
            let sentAt = number(input["sentAt"]) ?? 0
            let ledgerId = job["ledgerId"] as String?
            let sourceMessageId = job["sourceMessageId"] as String
            let participants = input["participants"] as? [[String: Any]] ?? []
            let subject = { (id: EntityID?) -> Any in orNull(participants.first { $0["id"] as? String == id?.description }?["name"]) }
            let visible = Dictionary(try Self.visible(db, ledgerId.map(MemoryScope.ledger) ?? .home).map { ($0.id, $0) }) { $1 }
            let now = nowMilliseconds
            var notices: [[String: Any]] = []
            func notice(_ memory: AgentMemory, _ op: String) {
                notices.append(["id": memory.id, "op": op, "text": memory.text, "feature": memory.feature, "dimension": memory.dimension,
                                "lifetime": memory.lifetime, "source": memory.source, "observations": memory.observations,
                                "subject": subject(memory.subjectParticipantId)])
            }
            for op in ops {
                let evidence = op["evidence"] as? String ?? ""
                guard !trimmed(evidence).isEmpty, text.contains(evidence), evidence.count <= 1024 else { throw MemoryJobError.invalidOp }
                if op["op"] as? String == "add" {
                    let subjectId = op["subjectParticipantId"] as? String
                    let opLedger = op["ledgerId"] as? String
                    let feature = op["feature"] as? String ?? ""
                    let body = op["text"] as? String ?? ""
                    let ledgerOk = subjectId == nil ? opLedger == nil || opLedger == ledgerId : opLedger == ledgerId
                    guard let known = MemoryFeature.catalog[feature], ledgerOk,
                          subjectId == nil || (known.participants && subjectId.flatMap(EntityID.init) != nil),
                          !known.statedOnly || op["source"] as? String == "stated", ["stated", "inferred"].contains(op["source"] as? String ?? ""),
                          ["long", "trip", "recent"].contains(op["lifetime"] as? String ?? ""),
                          !trimmed(body).isEmpty, body.count <= 200 else { throw MemoryJobError.invalidOp }
                    let same = visible.values.contains {
                        !$0.deleted && $0.subjectParticipantId?.description == subjectId && $0.feature == feature && $0.ledgerId?.description == opLedger && $0.text == body
                    }
                    if same { continue }
                    let row: Row = ["id": EntityID().description, "version": 1, "subjectParticipantId": subjectId, "ledgerId": opLedger, "feature": feature,
                           "lifetime": op["lifetime"] as? String, "source": op["source"] as? String, "observations": 1, "expiresAt": number(op["expiresAt"]),
                           "text": body, "evidence": evidence, "deleted": false, "sourceMessageId": sourceMessageId, "sourceLedgerId": ledgerId,
                           "createdAt": now, "recordedAt": now, "writerName": nil as String?, "mine": true]
                    let memory = AgentMemory(row: row)
                    try Self.insert(db, memory)
                    try Self.addSource(db, id: memory.id, evidence: evidence, sourceMessageId: sourceMessageId, ledgerId: ledgerId, at: now)
                    notice(memory, "add")
                    continue
                }
                guard let kind = op["op"] as? String, ["update", "reinforce", "delete"].contains(kind),
                      let memory = visible[op["id"] as? String ?? ""] else { throw MemoryJobError.invalidOp }
                if memory.createdAt > sentAt || memory.deleted { continue }
                if kind == "update" {
                    let body = op["text"] as? String ?? ""
                    guard !trimmed(body).isEmpty, body.count <= 200 else { throw MemoryJobError.invalidOp }
                }
                var next = memory
                switch kind {
                case "update":
                    next.text = op["text"] as? String ?? ""
                    next.source = op["source"] as? String ?? memory.source
                case "reinforce": next.observations += 1
                default: next.deleted = true
                }
                if kind != "delete" {
                    next.evidence = evidence
                    next.sourceMessageId = sourceMessageId
                    next.sourceLedgerId = ledgerId.flatMap(EntityID.init)
                    try Self.addSource(db, id: memory.id, evidence: evidence, sourceMessageId: sourceMessageId, ledgerId: ledgerId, at: now)
                }
                try writeVersion(db, memory) { $0 = next }
                notice(next, kind)
            }
            try db.execute(sql: "UPDATE memoryJob SET status = 'complete', error = NULL, notices = ? WHERE runId = ?",
                           arguments: [try HarnessJSON.encode(notices), runId])
        }
    }

    // Shows what each newly finished job remembered in the chat whose run it learned from, once.
    public func deliverMemoryNotices() throws {
        let finished = try writer.write { db -> [(runId: String, notices: String)] in
            let rows = try Row.fetchAll(db, sql: "SELECT runId, notices FROM memoryJob WHERE status = 'complete' AND NOT noticed")
            try db.execute(sql: "UPDATE memoryJob SET noticed = 1 WHERE status = 'complete' AND NOT noticed")
            return rows.map { ($0["runId"], $0["notices"] ?? "[]") }
        }
        for job in finished where job.notices != "[]" {
            guard let runId = EntityID(job.runId),
                  let run = try writer.read({ try AgentRunRecord.fetchOne($0, key: job.runId) }) else { continue }
            try insertMemoryNotice(conversationId: run.conversationId, runId: runId, kind: .memoryWritten, items: Data(job.notices.utf8))
        }
    }


    // Merges the server's export by id, keeping whichever side has the higher version.
    public func importMemories(_ data: Data) throws {
        let object = try JSONSerialization.jsonObject(with: data)
        let exported = (object as? [String: Any])?["memories"] as? [[String: Any]] ?? object as? [[String: Any]] ?? []
        try writer.write { db in
            for item in exported {
                guard let id = item["id"] as? String, let version = number(item["version"]).map(Int.init) else { continue }
                let current = try Int.fetchOne(db, sql: "SELECT MAX(version) FROM memory WHERE id = ?", arguments: [id])
                if current.map({ version > $0 }) ?? true {
                    let row: Row = ["id": id, "version": version, "subjectParticipantId": item["subjectParticipantId"] as? String,
                                    "ledgerId": item["ledgerId"] as? String, "feature": item["feature"] as? String ?? "", "lifetime": item["lifetime"] as? String ?? "long",
                                    "source": item["source"] as? String ?? "inferred", "observations": number(item["observations"]).map(Int.init) ?? 1,
                                    "expiresAt": number(item["expiresAt"]), "text": item["text"] as? String ?? "", "evidence": item["evidence"] as? String ?? "",
                                    "deleted": item["deleted"] as? Bool ?? false, "sourceMessageId": item["sourceMessageId"] as? String,
                                    "sourceLedgerId": item["sourceLedgerId"] as? String, "createdAt": number(item["createdAt"]) ?? 0,
                                    "recordedAt": number(item["recordedAt"]) ?? number(item["createdAt"]) ?? 0, "writerName": item["writerName"] as? String,
                                    "mine": item["mine"] as? Bool ?? true]
                    try Self.insert(db, AgentMemory(row: row))
                }
                for source in item["sources"] as? [[String: Any]] ?? [] {
                    try Self.addSource(db, id: id, evidence: source["evidence"] as? String ?? "", sourceMessageId: source["sourceMessageId"] as? String,
                                       ledgerId: source["ledgerId"] as? String, at: number(source["at"]) ?? 0)
                }
            }
        }
    }
}
