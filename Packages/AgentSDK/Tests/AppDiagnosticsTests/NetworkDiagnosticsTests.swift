import Foundation
import Testing
@testable import AppDiagnostics

@Test func diagnosticsRedactSecretsAndKeepFailureEvidence() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let log = NetworkDiagnostics(directory: directory)
    var request = URLRequest(url: URL(string: "https://example.com/api/invites/secret-token?query=private-message")!)
    request.setValue("Bearer private-credential", forHTTPHeaderField: "Authorization")
    request.httpBody = Data("private-body".utf8)
    let trace = NetworkDiagnostics.Request("relay", request: request)
    await log.record(trace, phase: "started")
    let response = HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: nil, headerFields: ["x-request-id": "server-id"])!
    await log.record(trace, phase: "headers", response: response)
    await log.record(trace, phase: "failed", error: NSError(domain: NSURLErrorDomain, code: -1001, userInfo: [NSLocalizedDescriptionKey: "private-error"]))
    let exported = try await log.export()
    let text = try String(contentsOf: exported, encoding: .utf8)
    for secret in ["secret-token", "private-message", "private-credential", "private-body", "private-error"] { #expect(!text.contains(secret)) }
    #expect(text.contains("-1001"))
    #expect(text.contains("503"))
    #expect(text.contains("server-id"))
    #expect(text.components(separatedBy: trace.id).count == 4)
    try await log.clear()
}

@Test func diagnosticsRotateAndSurviveReopening() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let log = NetworkDiagnostics(directory: directory, maxBytes: 1800)
    for _ in 0..<30 { await log.record(.init("test"), phase: "completed") }
    let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
    let bytes = try files.reduce(0) { try $0 + $1.resourceValues(forKeys: [.fileSizeKey]).fileSize! }
    #expect(bytes <= 1800)
    let reopened = NetworkDiagnostics(directory: directory, maxBytes: 1800)
    let text = try String(contentsOf: await reopened.export(), encoding: .utf8)
    #expect(text.contains("completed"))
    #expect(text.components(separatedBy: "requestID").count < 31)
    try await reopened.clear()
    #expect(!FileManager.default.fileExists(atPath: directory.path))
}

@Test func diagnosticsExpireOldEntries() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let past = Date(timeIntervalSince1970: 1000)
    let old = NetworkDiagnostics(directory: directory, now: { past })
    let trace = NetworkDiagnostics.Request("old")
    await old.record(trace, phase: "failed")
    let current = NetworkDiagnostics(directory: directory, now: { past.addingTimeInterval(8 * 86400) })
    await current.record(.init("new"), phase: "completed")
    let text = try String(contentsOf: await current.export(), encoding: .utf8)
    #expect(!text.contains(trace.id))
    #expect(text.contains("completed"))
    try await current.clear()
}

@Test func diagnosticsCorrelateChatOperationsWithoutArbitraryText() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let log = NetworkDiagnostics(directory: directory)
    await NetworkDiagnostics.$operationID.withValue("123456789012345678") {
        await log.record(.init("chat.upload"), phase: "started")
        await log.record(.init("chat.stream"), phase: "failed", error: URLError(.cancelled))
    }
    await log.record(.init("chat.stream", operationID: "private-conversation-text"), phase: "started")
    let text = try String(contentsOf: await log.export(), encoding: .utf8)
    #expect(text.components(separatedBy: "123456789012345678").count == 3)
    #expect(!text.contains("private-conversation-text"))
    #expect(text.contains("cancelled"))
    try await log.clear()
}

@Test func diagnosticsExportOnlyTheChosenWindow() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let start = Date(timeIntervalSince1970: 100_000)
    let earlier = NetworkDiagnostics(directory: directory, now: { start })
    let stale = NetworkDiagnostics.Request("stale")
    await earlier.record(stale, phase: "failed")
    let later = NetworkDiagnostics(directory: directory, now: { start.addingTimeInterval(2 * 3600) })
    let fresh = NetworkDiagnostics.Request("fresh")
    await later.record(fresh, phase: "completed")
    #expect(try await later.count(since: 3600) == 1)
    #expect(try await later.count(since: nil) == 2)
    let recent = try String(contentsOf: await later.export(since: 3600), encoding: .utf8)
    #expect(recent.contains(fresh.id))
    #expect(!recent.contains(stale.id))
    let all = try String(contentsOf: await later.export(), encoding: .utf8)
    #expect(all.contains(stale.id))
    try await later.clear()
}

@Test func diagnosticsKeepAppErrorCodesAndTheUnderlyingCause() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let log = NetworkDiagnostics(directory: directory)
    let cause = NSError(domain: "GRDB.DatabaseError", code: 13, userInfo: [NSLocalizedDescriptionKey: "private-sql"])
    await log.record(.init("test"), phase: "failed", error: NSError(domain: "AgentClient.AgentError", code: 1, userInfo: [NSUnderlyingErrorKey: cause]))
    await log.record(.init("test"), phase: "failed", error: NSError(domain: "Unlisted.Error", code: 7))
    let text = try String(contentsOf: await log.export(), encoding: .utf8)
    #expect(text.contains(#""errorDomain":"AgentClient.AgentError""#))
    #expect(text.contains(#""underlyingDomain":"GRDB.DatabaseError""#))
    #expect(text.contains(#""underlyingCode":13"#))
    #expect(text.contains(#""errorDomain":"ApplicationError""#))
    #expect(!text.contains("private-sql"))
    #expect(!text.contains("Unlisted"))
    try await log.clear()
}

@Test func diagnosticsKeepTheServerCodeButNotFreeText() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let log = NetworkDiagnostics(directory: directory)
    await log.record(.init("coded"), phase: "failed", error: NSError(domain: "LedgerSync.RelayError", code: 4403, userInfo: ["NyatabiServerCode": "AI_CONSENT_REQUIRED"]))
    await log.record(.init("free"), phase: "failed", error: NSError(domain: "LedgerSync.RelayError", code: 4403, userInfo: ["NyatabiServerCode": "private message text"]))
    let text = try String(contentsOf: await log.export(), encoding: .utf8)
    #expect(text.contains("\"serverCode\":\"AI_CONSENT_REQUIRED\""))
    #expect(!text.contains("private message text"))
    try await log.clear()
}
