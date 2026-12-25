import LedgerDomain
import LedgerPersistence
import XCTest
@testable import Nyatabi

@MainActor
final class ChatUsagePromptTests: XCTestCase {
    private func row(_ run: String, _ kind: String, _ prompt: String? = nil, _ response: String? = nil) -> UsageRow {
        UsageRow(runId: run, kind: kind, input: 0, cacheRead: 0, cacheWrite: 0, output: 0, requestInput: 0, requestCacheRead: 0,
                 requestCacheWrite: 0, searches: 0, cold: false, costMicros: nil, ttftMs: nil, durationMs: nil, createdAt: .now, prompt: prompt, response: response)
    }

    private func reply(_ id: Int64, run: Int64, status: String = "complete") throws -> Message {
        let json = #"{"id":"\#(id)","conversationId":"1","role":"assistant","text":"Lunch is logged.","status":"\#(status)","#
            + #""createdAt":0,"updatedAt":0,"kind":"text","agentRunId":"\#(run)"}"#
        return try JSONDecoder().decode(Message.self, from: Data(json.utf8))
    }

    // Developer mode: a finished reply carries its usage row from the first frame, with dashes until the numbers load, so nothing shifts.
    func testAFinishedReplyKeepsItsUsageRowBeforeTheNumbersLoad() throws {
        let usage = ChatUsage()
        usage.enabled = true
        let done = try reply(10, run: 5), streaming = try reply(11, run: 6, status: "streaming")
        let changed = usage.refresh([done.id: done, streaming.id: streaming], streaming: false)
        XCTAssertEqual(usage.anchors, [done.id])
        XCTAssertEqual(changed, [done.id])
        XCTAssertNil(usage.shown[done.id])

        let off = ChatUsage()
        off.enabled = false
        XCTAssertEqual(off.refresh([done.id: done], streaming: false), [], "outside Developer mode there is no row")
        XCTAssertTrue(off.anchors.isEmpty)
    }

    func testServerRowsTakeDevicePromptsInOrderPerRunAndKind() {
        let server = [row("1", "turn"), row("1", "jev"), row("1", "turn"), row("2", "turn"), row("1", "turn")]
        let device = [row("1", "turn", "a", "ra"), row("1", "turn", "b", "rb"), row("2", "turn", "c")]
        let merged = ChatUsage.withPrompts(server, from: device)
        XCTAssertEqual(merged.map(\.prompt), ["a", nil, "b", "c", nil])
        XCTAssertEqual(merged.map(\.response), ["ra", nil, "rb", nil, nil])
    }
}
