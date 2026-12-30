import GRDB
import LedgerDomain
import LedgerPersistence

// What dictation in a ledger's composer is aligned to: its people and the names it has recorded (merchants, then places),
// newest first. Read when dictation starts; it stays on the device.
@MainActor
enum LedgerDictationVocabulary {
    static func rules(ledgerId: EntityID) -> LedgerDictationRules? {
        guard !LedgerAccess.shared.isLocked(ledgerId) else { return nil }
        let id = ledgerId.description
        let words = try? AppServices.store.writer.read { db -> (members: [String], names: [String]) in
            let members = try String.fetchAll(db, sql: "SELECT name FROM participant WHERE ledgerId = ? AND deletedAt IS NULL", arguments: [id])
            let merchants = try String.fetchAll(db, sql: """
                SELECT merchant FROM expense WHERE ledgerId = ? AND deletedAt IS NULL GROUP BY merchant ORDER BY MAX(occurredAt) DESC LIMIT 200
                """, arguments: [id])
            let places = try String.fetchAll(db, sql: "SELECT DISTINCT name FROM place WHERE ledgerId = ? LIMIT 200", arguments: [id])
            return (members, merchants + places)
        }
        guard let words, !words.members.isEmpty || !words.names.isEmpty else { return nil }
        return LedgerDictationRules(members: words.members, names: names(words.names))
    }

    // Names, not records: "道頓堀 たこ焼き" gives 道頓堀 and たこ焼き, "大阪周游卡 ×3" gives 大阪周游卡.
    nonisolated static func names(_ recorded: [String]) -> [String] {
        var seen = Set<String>()
        return recorded.flatMap { $0.split(whereSeparator: \.isWhitespace).map(String.init) }
            .filter { part in part.first.map { !$0.isNumber && $0 != "×" } ?? false }
            .filter { seen.insert($0).inserted }
    }
}
