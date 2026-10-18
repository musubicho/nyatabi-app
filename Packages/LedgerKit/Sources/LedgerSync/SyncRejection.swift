import AppDiagnostics
import Foundation

struct SyncRejection: Error, CustomNSError {
    enum Source: Int, Sendable { case ack = 1, frame, local }
    enum LocalReason: Int, Sendable { case tooLarge = 1, notObject }

    // Codes reach exported diagnostics. Append new codes; never renumber.
    private static let codes: [String: Int] = [
        "VALIDATION_FAILED": 1, "ACTION_ID_CONFLICT": 2, "NOT_MEMBER": 3, "MEMBERSHIP_REMOVED": 4, "NOT_OWNER": 5, "LEDGER_COMPLETED": 6,
        "RATE_LIMITED": 7, "BAD_MESSAGE": 8, "INTERNAL_ERROR": 9, "CLOUD_SYNC_OFF": 10, "PAYLOAD_TOO_LARGE": 11, "STORAGE_FULL": 12,
        "GROUP_UNAVAILABLE": 13, "FORBIDDEN": 14, "NOT_FOUND": 15, "UNAUTHORIZED": 16, "BAD_REQUEST": 17, "CARD_NOT_PENDING": 18,
        "AGENT_BUSY": 19, "AI_QUOTA_EXCEEDED": 20, "SESSION_STALE": 21, "POLL_CLOSED": 22, "POLL_NOT_OWNER": 23, "POLL_LIMIT": 24,
        "POLL_PRO_REQUIRED": 25,
    ]

    let source: Source
    let code: Int

    init(_ source: Source, server code: String) {
        self.source = source
        self.code = Self.codes[code] ?? 0
    }

    init(local reason: LocalReason) {
        source = .local
        code = reason.rawValue
    }

    static var errorDomain: String { "LedgerSync.SyncRejection" }
    var errorCode: Int { source.rawValue * 1000 + code }

    func record() {
        let error = self
        Task { await NetworkDiagnostics.shared.record(.init("sync.rejected"), phase: "failed", error: error) }
    }
}
