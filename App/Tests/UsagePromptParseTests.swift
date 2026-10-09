import XCTest
@testable import Nyatabi

final class UsagePromptParseTests: XCTestCase {
    func testAnthropicBodyGroupsTurnsAndNamesToolResults() throws {
        let body = """
        {"messages":[
          {"role":"user","content":[{"type":"text","text":"<user_context>x</user_context>"},{"type":"text","text":"hi"}]},
          {"role":"assistant","content":[{"type":"text","text":"hello"}]},
          {"role":"user","content":"<sent_at>now</sent_at>\\ndinner 3200"},
          {"role":"assistant","content":[{"type":"tool_use","id":"t1","name":"propose_expense","input":{"amount":3200}}]},
          {"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"{\\"ok\\":true}","cache_control":{"type":"ephemeral"}}]}
        ],"tools":[{"name":"propose_expense","description":"d","input_schema":{"properties":{"amount":{},"title":{}}}}]}
        """
        let prompt = try XCTUnwrap(UsagePrompt.parse(body))
        XCTAssertEqual(prompt.turns.map { $0.map(\.kind) }, [
            [.context("user_context"), .user, .assistant],
            [.context("sent_at"), .user, .toolCall("propose_expense"), .toolResult("propose_expense")],
        ])
        XCTAssertEqual(prompt.turns[1][1].text, "dinner 3200")
        XCTAssertEqual(prompt.turns[1][2].arguments.map(\.key), ["amount"])
        XCTAssertEqual(prompt.turns[1][3].cacheMark, true)
        XCTAssertEqual(prompt.tools.map(\.parameters), [2])
    }

    func testRelayContextAndOpenAIBodiesParse() throws {
        let relay = """
        {"context":{"messages":[
          {"role":"user","content":"a"},
          {"role":"assistant","content":[{"type":"toolCall","id":"c","name":"calculate","arguments":{"x":1}}]},
          {"role":"toolResult","toolCallId":"c","toolName":"calculate","content":[{"type":"text","text":"1"}]}
        ],"tools":[{"name":"calculate","description":"","parameters":{}}]}}
        """
        XCTAssertEqual(try XCTUnwrap(UsagePrompt.parse(relay)).turns.map { $0.map(\.kind) },
                       [[.user, .toolCall("calculate"), .toolResult("calculate")]])

        let openAI = """
        {"messages":[
          {"role":"user","content":[{"type":"text","text":"a"}]},
          {"role":"assistant","content":null,"tool_calls":[{"id":"c","type":"function","function":{"name":"calculate","arguments":"{\\"x\\":1}"}}]},
          {"role":"tool","tool_call_id":"c","content":"1"},
          {"role":"user","content":"b"}
        ],"tools":[{"type":"function","function":{"name":"calculate","description":"","parameters":{"properties":{"x":{}}}}}]}
        """
        let prompt = try XCTUnwrap(UsagePrompt.parse(openAI))
        XCTAssertEqual(prompt.turns.map { $0.map(\.kind) }, [[.user, .toolCall("calculate"), .toolResult("calculate")], [.user]])
        XCTAssertEqual(prompt.turns[0][1].arguments.first?.value, "1")
        XCTAssertEqual(prompt.tools.first?.parameters, 1)
    }

    func testResponseParsesAssistantContent() {
        let blocks = UsagePrompt.response(#"[{"type":"thinking","thinking":"t"},{"type":"text","text":"done"}]"#)
        XCTAssertEqual(blocks.map(\.kind), [.thinking, .assistant])
    }
}
